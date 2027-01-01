#import "BaseAuthenticator.h"
#import <errno.h>
#import <stdlib.h>
#import <sys/stat.h>

static NSError *ZLLocalAccountError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"ZLauncherOfflineAccountError"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"Unable to update the offline account."}];
}

static NSString *ZLAccountsDirectoryPath(void) {
    const char *home = getenv("AME_HOME");
    if (home == NULL || home[0] == '\0') return nil;
    NSString *homePath = [NSString stringWithUTF8String:home];
    if (homePath.length == 0) return nil;
    return [[homePath stringByAppendingPathComponent:@"accounts"] stringByStandardizingPath];
}

static BOOL ZLPathExistsIncludingSymlinks(NSString *path) {
    struct stat info;
    return path.length > 0 && lstat(path.fileSystemRepresentation, &info) == 0;
}

@implementation LocalAuthenticator

+ (BOOL)isValidOfflineUsername:(NSString *)username {
    if (![username isKindOfClass:NSString.class] || username.length < 3 || username.length > 16) {
        return NO;
    }

    // Minecraft offline names are ASCII letters, digits, and underscores only.
    static NSCharacterSet *invalidCharacters;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSCharacterSet *allowedCharacters = [NSCharacterSet characterSetWithCharactersInString:
            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"];
        invalidCharacters = [allowedCharacters invertedSet];
    });

    return [username rangeOfCharacterFromSet:invalidCharacters].location == NSNotFound;
}

+ (BOOL)renameSavedAccount:(NSString *)oldUsername
               toUsername:(NSString *)newUsername
                    error:(NSError **)error {
    if (![self isValidOfflineUsername:oldUsername] ||
        ![self isValidOfflineUsername:newUsername]) {
        if (error) *error = ZLLocalAccountError(1,
            @"Offline usernames must be 3-16 characters and use only letters, numbers, or underscores.");
        return NO;
    }
    if ([oldUsername isEqualToString:newUsername]) return YES;

    NSString *accountsDirectory = ZLAccountsDirectoryPath();
    struct stat directoryInfo;
    if (accountsDirectory.length == 0 ||
        lstat(accountsDirectory.fileSystemRepresentation, &directoryInfo) != 0 ||
        !S_ISDIR(directoryInfo.st_mode)) {
        if (error) *error = ZLLocalAccountError(2, @"The account storage directory is unavailable or is not a real directory.");
        return NO;
    }

    NSString *oldPath = [accountsDirectory stringByAppendingPathComponent:
        [oldUsername stringByAppendingString:@".json"]];
    NSString *newPath = [accountsDirectory stringByAppendingPathComponent:
        [newUsername stringByAppendingString:@".json"]];

    struct stat oldInfo;
    if (lstat(oldPath.fileSystemRepresentation, &oldInfo) != 0 || !S_ISREG(oldInfo.st_mode)) {
        if (error) *error = ZLLocalAccountError(3, @"The original offline account file is missing or is not a regular file.");
        return NO;
    }

    struct stat newInfo;
    if (lstat(newPath.fileSystemRepresentation, &newInfo) == 0) {
        if (error) *error = ZLLocalAccountError(4, @"An account with that name already exists. Choose another name.");
        return NO;
    }
    if (errno != ENOENT) {
        if (error) *error = ZLLocalAccountError(5, @"The new account filename could not be checked safely.");
        return NO;
    }

    NSError *readError = nil;
    NSData *oldData = [NSData dataWithContentsOfFile:oldPath
                                             options:NSDataReadingMappedIfSafe
                                               error:&readError];
    id parsed = oldData ? [NSJSONSerialization JSONObjectWithData:oldData
                                                          options:NSJSONReadingMutableContainers
                                                            error:&readError] : nil;
    if (![parsed isKindOfClass:NSDictionary.class] ||
        [parsed[@"expiresAt"] longLongValue] != 0) {
        if (error) *error = readError ?: ZLLocalAccountError(6,
            @"Only Offline/Local accounts can be renamed here. Microsoft accounts are left unchanged.");
        return NO;
    }

    NSMutableDictionary *updatedAccount = [parsed mutableCopy];
    updatedAccount[@"username"] = newUsername;
    [updatedAccount removeObjectForKey:@"oldusername"];
    [updatedAccount removeObjectForKey:@"input"];

    NSError *serializationError = nil;
    NSData *updatedData = [NSJSONSerialization dataWithJSONObject:updatedAccount
                                                          options:0
                                                            error:&serializationError];
    if (updatedData == nil) {
        if (error) *error = serializationError ?: ZLLocalAccountError(7, @"The offline account data could not be encoded.");
        return NO;
    }

    NSError *moveError = nil;
    if (![NSFileManager.defaultManager moveItemAtPath:oldPath toPath:newPath error:&moveError]) {
        if (error) *error = moveError ?: ZLLocalAccountError(8, @"The account file could not be renamed.");
        return NO;
    }

    NSError *writeError = nil;
    if (![updatedData writeToFile:newPath options:NSDataWritingAtomic error:&writeError]) {
        NSError *rollbackError = nil;
        BOOL rolledBack = [NSFileManager.defaultManager moveItemAtPath:newPath toPath:oldPath error:&rollbackError];
        if (error) {
            *error = rolledBack
                ? (writeError ?: ZLLocalAccountError(9, @"The renamed account could not be saved."))
                : ZLLocalAccountError(10, [NSString stringWithFormat:
                    @"Saving the renamed account failed (%@), and restoring the original filename also failed (%@).",
                    writeError.localizedDescription ?: @"unknown error",
                    rollbackError.localizedDescription ?: @"unknown error"]);
        }
        return NO;
    }

    return YES;
}

- (void)loginWithCallback:(Callback)callback {
    NSString *username = self.authData[@"input"];
    if (![LocalAuthenticator isValidOfflineUsername:username]) {
        NSError *error = ZLLocalAccountError(1,
            @"Offline usernames must be 3-16 characters and use only letters, numbers, or underscores.");
        callback(error, NO);
        return;
    }

    NSString *accountsDirectory = ZLAccountsDirectoryPath();
    if (accountsDirectory.length == 0) {
        callback(ZLLocalAccountError(2, @"The account storage directory is unavailable."), NO);
        return;
    }

    NSError *directoryError = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:accountsDirectory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&directoryError]) {
        callback(directoryError ?: ZLLocalAccountError(3, @"The account storage directory could not be created."), NO);
        return;
    }

    struct stat directoryInfo;
    if (lstat(accountsDirectory.fileSystemRepresentation, &directoryInfo) != 0 ||
        !S_ISDIR(directoryInfo.st_mode)) {
        callback(ZLLocalAccountError(3, @"The account storage path must be a real directory, not a symbolic link."), NO);
        return;
    }

    NSString *accountPath = [accountsDirectory stringByAppendingPathComponent:
        [username stringByAppendingString:@".json"]];
    if (ZLPathExistsIncludingSymlinks(accountPath)) {
        callback(ZLLocalAccountError(4,
            @"An account with that name already exists. Select it from the account list or choose a different name."), NO);
        return;
    }
    if (errno != ENOENT) {
        callback(ZLLocalAccountError(5, @"The account filename could not be checked safely."), NO);
        return;
    }

    self.authData[@"oldusername"] = self.authData[@"username"] = username;
    self.authData[@"profileId"] = @"00000000-0000-0000-0000-000000000000";
    callback(nil, [super saveChanges]);
}

- (void)refreshTokenWithCallback:(Callback)callback {
    // Local accounts do not need a network token refresh.
    callback(nil, YES);
}

@end
