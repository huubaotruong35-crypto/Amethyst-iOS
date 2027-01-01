#import <Security/Security.h>
#import "BaseAuthenticator.h"
#import "../LauncherPreferences.h"
#import "../ios_uikit_bridge.h"
#import "../utils.h"

@implementation BaseAuthenticator

static BaseAuthenticator *current = nil;

+ (id)current {
    if (current == nil) {
        [self loadSavedName:getPrefObject(@"internal.selected_account")];
    }
    return current;
}

+ (void)setCurrent:(BaseAuthenticator *)auth {
    current = auth;
}

+ (id)loadSavedName:(NSString *)name {
    NSMutableDictionary *authData = parseJSONFromFile([NSString stringWithFormat:@"%s/accounts/%@.json", getenv("AME_HOME"), name]);
    if (authData[@"NSErrorObject"] != nil) {
        NSError *error = ((NSError *)authData[@"NSErrorObject"]);
        if (error.code != NSFileReadNoSuchFileError) {
            showDialog(localize(@"Error", nil), error.localizedDescription);
        }
        return nil;
    }

    if ([authData[@"expiresAt"] longValue] == 0) {
        return [[LocalAuthenticator alloc] initWithData:authData];
    } else { 
        return [[MicrosoftAuthenticator alloc] initWithData:authData];
    }
}

- (id)initWithData:(NSMutableDictionary *)data {
    current = self = [self init];
    self.authData = data;
    return self;
}

- (id)initWithInput:(NSString *)string {
    NSMutableDictionary *data = [[NSMutableDictionary alloc] init];
    data[@"input"] = string;
    return [self initWithData:data];
}

- (void)loginWithCallback:(Callback)callback {
}

- (void)refreshTokenWithCallback:(Callback)callback {
}

- (BOOL)saveChanges {
    NSError *error = nil;
    [self.authData removeObjectForKey:@"input"];

    NSString *username = self.authData[@"username"];
    NSString *oldUsername = self.authData[@"oldusername"];
    if (![username isKindOfClass:NSString.class] || username.length == 0 ||
        [username containsString:@"/"] || [username containsString:@"\\"] ||
        [username containsString:@":"] || [username rangeOfString:@".."].location != NSNotFound) {
        showDialog(@"Error while saving file", @"The account filename is invalid.");
        return NO;
    }

    NSString *accountsDirectory = [NSString stringWithFormat:@"%s/accounts", getenv("AME_HOME")];
    NSString *newPath = [accountsDirectory stringByAppendingPathComponent:[username stringByAppendingString:@".json"]];
    NSString *oldPath = nil;
    BOOL movedOldFile = NO;

    if ([oldUsername isKindOfClass:NSString.class] && oldUsername.length > 0 &&
        ![username isEqualToString:oldUsername]) {
        if ([oldUsername containsString:@"/"] || [oldUsername containsString:@"\\"] ||
            [oldUsername containsString:@":"] || [oldUsername rangeOfString:@".."].location != NSNotFound) {
            showDialog(@"Error while saving file", @"The previous account filename is invalid.");
            return NO;
        }
        oldPath = [accountsDirectory stringByAppendingPathComponent:[oldUsername stringByAppendingString:@".json"]];
        if ([NSFileManager.defaultManager fileExistsAtPath:newPath]) {
            showDialog(@"Error while saving file", @"Another account already uses the new filename.");
            return NO;
        }
        NSDictionary *oldAttributes = [NSFileManager.defaultManager attributesOfItemAtPath:oldPath error:nil];
        if ([oldAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
            showDialog(@"Error while saving file", @"The previous account file is a symbolic link and was left untouched.");
            return NO;
        }
        if ([NSFileManager.defaultManager fileExistsAtPath:oldPath]) {
            if (![NSFileManager.defaultManager moveItemAtPath:oldPath toPath:newPath error:&error]) {
                showDialog(@"Error while saving file", error.localizedDescription ?: @"Could not rename the previous account file.");
                return NO;
            }
            movedOldFile = YES;
        }
    }

    [self.authData removeObjectForKey:@"oldusername"];
    error = saveJSONToFile(self.authData, newPath);
    if (error != nil && movedOldFile) {
        NSError *rollbackError = nil;
        [NSFileManager.defaultManager moveItemAtPath:newPath toPath:oldPath error:&rollbackError];
        if (rollbackError != nil) {
            NSLog(@"[ZLauncherAccount] Account save failed and rollback failed: %@", rollbackError);
        }
    }
    if (error != nil) {
        showDialog(@"Error while saving file", error.localizedDescription);
    }
    return error == nil;
}

@end
