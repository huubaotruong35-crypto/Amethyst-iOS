#import "BaseAuthenticator.h"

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

- (void)loginWithCallback:(Callback)callback {
    NSString *username = self.authData[@"input"];
    if (![LocalAuthenticator isValidOfflineUsername:username]) {
        NSError *error = [NSError errorWithDomain:@"ZLauncherOfflineAccountError"
                                             code:1
                                         userInfo:@{NSLocalizedDescriptionKey:
                                             @"Offline usernames must be 3-16 characters and use only letters, numbers, or underscores."}];
        callback(error, NO);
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
