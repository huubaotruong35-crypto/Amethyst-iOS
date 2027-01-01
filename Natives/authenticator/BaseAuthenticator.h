#import "Foundation/Foundation.h"

typedef void(^Callback)(id status, BOOL success);

@interface BaseAuthenticator : NSObject

@property(class) BaseAuthenticator *current;

@property NSMutableDictionary *authData;

+ (id)loadSavedName:(NSString *)name;

- (id)initWithInput:(NSString *)string;
- (void)loginWithCallback:(Callback)callback;
- (void)refreshTokenWithCallback:(Callback)callback;
- (BOOL)saveChanges;

@end

@interface LocalAuthenticator : BaseAuthenticator
+ (BOOL)isValidOfflineUsername:(NSString *)username;
+ (BOOL)renameSavedAccount:(NSString *)oldUsername toUsername:(NSString *)newUsername error:(NSError **)error;
@end

@interface MicrosoftAuthenticator : BaseAuthenticator

+ (NSDictionary *)tokenDataOfProfile:(NSString *)profile;
+ (void)clearTokenDataOfProfile:(NSString *)profile;

@end
