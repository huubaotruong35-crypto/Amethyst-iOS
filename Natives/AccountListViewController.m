#import <AuthenticationServices/AuthenticationServices.h>

#import "authenticator/BaseAuthenticator.h"
#import "AccountListViewController.h"
#import "AFNetworking.h"
#import "LauncherPreferences.h"
#import "UIImageView+AFNetworking.h"
#import "ios_uikit_bridge.h"
#import "utils.h"
#import "ZLauncherTheme.h"

@interface AccountListViewController()<ASWebAuthenticationPresentationContextProviding>

@property(nonatomic, strong) NSMutableArray *accountList;
@property(nonatomic) ASWebAuthenticationSession *authVC;
- (BOOL)isEditableLocalAccount:(NSDictionary *)account;
- (void)renameLocalAccountAtIndexPath:(NSIndexPath *)indexPath newUsername:(NSString *)newUsername;

@end

@implementation AccountListViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    ZLApplyThemeToViewController(self);
    self.tableView.backgroundColor = ZLThemeBackgroundColor();
    self.tableView.separatorColor = ZLThemeOutlineColor();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 72.0;

    if (self.accountList == nil) {
        self.accountList = [NSMutableArray array];
    } else {
        [self.accountList removeAllObjects];
    }

    // List accounts
    NSString *listPath = [NSString stringWithFormat:@"%s/accounts", getenv("AME_HOME")];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *files = [fm contentsOfDirectoryAtPath:listPath error:nil];
    for(NSString *file in files) {
        NSString *path = [listPath stringByAppendingPathComponent:file];
        BOOL isDir = NO;
        [fm fileExistsAtPath:path isDirectory:(&isDir)];
        if(!isDir && [file hasSuffix:@".json"]) {
            [self.accountList addObject:parseJSONFromFile(path)];
        }
    }

    [self.tableView setSeparatorStyle:UITableViewCellSeparatorStyleSingleLine];
}

- (void)styleZLauncherAccountCell:(UITableViewCell *)cell {
    cell.backgroundColor = ZLThemeSurfaceColor();
    cell.contentView.backgroundColor = ZLThemeSurfaceColor();
    cell.textLabel.textColor = ZLThemeTextColor();
    cell.textLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    cell.detailTextLabel.textColor = ZLThemeSecondaryTextColor();
    cell.layer.cornerRadius = 15.0;
    cell.layer.cornerCurve = kCACornerCurveContinuous;
    cell.clipsToBounds = YES;
}

- (BOOL)hasPreviouslyAuthenticatedMicrosoftAccount {
    for (NSDictionary *account in self.accountList) {
        NSString *profile = account[@"xuid"];
        if ([profile isKindOfClass:NSString.class] && profile.length > 0 &&
            [MicrosoftAuthenticator tokenDataOfProfile:profile] != nil) {
            return YES;
        }
    }
    return NO;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return self.accountList.count + 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
    }

    if (indexPath.row == self.accountList.count) {
        cell.imageView.image = [UIImage systemImageNamed:@"person.badge.plus"];
        cell.imageView.tintColor = ZLThemePrimaryColor();
        cell.textLabel.text = localize(@"login.option.add", nil);
        [self styleZLauncherAccountCell:cell];
        return cell;
    }

    NSDictionary *selected = self.accountList[indexPath.row];
    // By default, display the saved username
    cell.textLabel.text = selected[@"username"];
    cell.accessoryType = [self isEditableLocalAccount:selected] ? UITableViewCellAccessoryDetailButton : UITableViewCellAccessoryNone;
    if ([selected[@"username"] hasPrefix:@"Demo."]) {
        // Remove the prefix "Demo."
        cell.textLabel.text = [selected[@"username"] substringFromIndex:5];
        cell.detailTextLabel.text = localize(@"login.option.demo", nil);
    } else if (selected[@"xboxGamertag"] == nil) {
        cell.detailTextLabel.text = localize(@"login.option.local", nil);
    } else {
        // Display the Xbox gamertag for online accounts
        cell.detailTextLabel.text = selected[@"xboxGamertag"];
    }

    [self styleZLauncherAccountCell:cell];
    cell.imageView.contentMode = UIViewContentModeCenter;
    [cell.imageView setImageWithURL:[NSURL URLWithString:[selected[@"profilePicURL"] stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"]] placeholderImage:[UIImage imageNamed:@"DefaultAccount"]];

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];

    if (indexPath.row == self.accountList.count) {
        [self actionAddAccount:cell];
        return;
    }

    NSString *savedUsername = self.accountList[indexPath.row][@"username"];
    if (![savedUsername isKindOfClass:NSString.class] || savedUsername.length == 0) {
        showDialog(@"Invalid account", @"This account file has no valid saved username.");
        return;
    }

    self.modalInPresentation = YES;
    self.tableView.userInteractionEnabled = NO;
    [self addActivityIndicatorTo:cell];

    BaseAuthenticator *authenticator = [BaseAuthenticator loadSavedName:savedUsername];
    if (authenticator == nil) {
        self.modalInPresentation = NO;
        self.tableView.userInteractionEnabled = YES;
        [self removeActivityIndicatorFrom:cell];
        showDialog(@"Could not load account", @"The saved account file could not be opened.");
        return;
    }

    id callback = ^(id status, BOOL success) {
        dispatch_async(dispatch_get_main_queue(), ^(){
            [self callbackMicrosoftAuth:status success:success forCell:cell];
        });
    };
    [authenticator refreshTokenWithCallback:callback];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete) {
        if (indexPath.row >= self.accountList.count) return;
        // TODO: invalidate token

        NSString *str = self.accountList[indexPath.row][@"username"];
        if (![str isKindOfClass:NSString.class] || str.length == 0 ||
            [str containsString:@"/"] || [str containsString:@"\\"] ||
            [str containsString:@":"] || [str rangeOfString:@".."].location != NSNotFound) {
            showDialog(@"Cannot delete account", @"The account filename is invalid.");
            return;
        }
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *path = [NSString stringWithFormat:@"%s/accounts/%@.json", getenv("AME_HOME"), str];
        NSDictionary *attributes = [fm attributesOfItemAtPath:path error:nil];
        if ([attributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) {
            showDialog(@"Cannot delete account", @"The account file is a symbolic link and was left untouched.");
            return;
        }
        NSError *deleteError = nil;
        if (![fm removeItemAtPath:path error:&deleteError]) {
            showDialog(@"Delete failed", deleteError.localizedDescription ?: @"Unable to remove the account file.");
            return;
        }
        NSString *xuid = self.accountList[indexPath.row][@"xuid"];
        if (xuid) [MicrosoftAuthenticator clearTokenDataOfProfile:xuid];
        if ([getPrefObject(@"internal.selected_account") isEqualToString:str]) {
            setPrefObject(@"internal.selected_account", @"");
            BaseAuthenticator.current = nil;
        }
        if (self.whenDelete != nil) self.whenDelete(str);
        [self.accountList removeObjectAtIndex:indexPath.row];
        [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
    }
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.row == self.accountList.count) {
        return UITableViewCellEditingStyleNone;
    } else {
        return UITableViewCellEditingStyleDelete;
    }
}

- (BOOL)isEditableLocalAccount:(NSDictionary *)account {
    if (![account isKindOfClass:NSDictionary.class] || account[@"xuid"] != nil) return NO;
    id expiresAt = account[@"expiresAt"];
    return expiresAt == nil || ([expiresAt respondsToSelector:@selector(longValue)] && [expiresAt longValue] == 0);
}

- (void)tableView:(UITableView *)tableView accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row >= self.accountList.count) return;
    NSDictionary *account = self.accountList[indexPath.row];
    if (![self isEditableLocalAccount:account]) return;

    NSString *oldUsername = account[@"username"];
    UIAlertController *editor = [UIAlertController alertControllerWithTitle:@"Edit offline profile"
                                                                     message:@"Change the local profile name. This does not grant Minecraft ownership or online-server access."
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [editor addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = oldUsername;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.spellCheckingType = UITextSpellCheckingTypeNo;
        field.keyboardType = UIKeyboardTypeASCIICapable;
    }];
    [editor addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                               style:UIAlertActionStyleCancel
                                             handler:nil]];
    [editor addAction:[UIAlertAction actionWithTitle:@"Save"
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *action) {
        [self renameLocalAccountAtIndexPath:indexPath newUsername:editor.textFields.firstObject.text];
    }]];
    [self presentViewController:editor animated:YES completion:nil];
}

- (void)renameLocalAccountAtIndexPath:(NSIndexPath *)indexPath newUsername:(NSString *)newUsername {
    if (indexPath.row >= self.accountList.count) return;
    NSDictionary *account = self.accountList[indexPath.row];
    if (![self isEditableLocalAccount:account]) return;

    NSString *oldUsername = account[@"username"];
    if (![LocalAuthenticator isValidOfflineUsername:oldUsername]) {
        showDialog(@"Cannot edit profile", @"The saved profile name is invalid.");
        return;
    }
    newUsername = [newUsername stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![LocalAuthenticator isValidOfflineUsername:newUsername]) {
        showDialog(@"Invalid profile name", @"Use 3-16 characters: A-Z, a-z, 0-9, or underscore only.");
        return;
    }
    if ([oldUsername isEqualToString:newUsername]) return;

    NSString *accountsDirectory = [NSString stringWithFormat:@"%s/accounts", getenv("AME_HOME")];
    NSString *oldPath = [accountsDirectory stringByAppendingPathComponent:[oldUsername stringByAppendingString:@".json"]];
    NSString *newPath = [accountsDirectory stringByAppendingPathComponent:[newUsername stringByAppendingString:@".json"]];
    NSFileManager *manager = NSFileManager.defaultManager;
    NSDictionary *oldAttributes = [manager attributesOfItemAtPath:oldPath error:nil];
    if ([oldAttributes[NSFileType] isEqualToString:NSFileTypeSymbolicLink] ||
        ![manager fileExistsAtPath:oldPath]) {
        showDialog(@"Cannot edit profile", @"The saved profile file is missing or unsafe.");
        return;
    }
    if ([manager fileExistsAtPath:newPath]) {
        showDialog(@"Name already exists", @"Another saved account already uses this filename.");
        return;
    }

    NSMutableDictionary *updated = [account mutableCopy];
    updated[@"username"] = newUsername;
    [updated removeObjectForKey:@"oldusername"];
    NSError *serializationError = nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:updated
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&serializationError];
    if (json == nil) {
        showDialog(@"Could not edit profile", serializationError.localizedDescription ?: @"The profile could not be encoded.");
        return;
    }

    NSString *backupPath = [oldPath stringByAppendingFormat:@".rename-backup-%@", NSUUID.UUID.UUIDString];
    NSError *moveError = nil;
    if (![manager moveItemAtPath:oldPath toPath:backupPath error:&moveError]) {
        showDialog(@"Could not edit profile", moveError.localizedDescription ?: @"The original profile could not be protected.");
        return;
    }

    NSError *writeError = nil;
    if (![json writeToFile:newPath options:NSDataWritingAtomic error:&writeError]) {
        NSError *rollbackError = nil;
        [manager moveItemAtPath:backupPath toPath:oldPath error:&rollbackError];
        NSString *message = writeError.localizedDescription ?: @"The renamed profile could not be saved.";
        if (rollbackError != nil) message = [message stringByAppendingFormat:@" Rollback also failed: %@", rollbackError.localizedDescription];
        showDialog(@"Could not edit profile", message);
        return;
    }

    NSError *cleanupError = nil;
    if (![manager removeItemAtPath:backupPath error:&cleanupError]) {
        NSLog(@"[ZLauncherAccount] Saved renamed profile but could not remove backup %@: %@", backupPath, cleanupError);
    }

    if ([getPrefObject(@"internal.selected_account") isEqualToString:oldUsername]) {
        setPrefObject(@"internal.selected_account", newUsername);
    }
    if ([BaseAuthenticator.current.authData[@"username"] isEqualToString:oldUsername]) {
        BaseAuthenticator.current.authData[@"username"] = newUsername;
    }
    self.accountList[indexPath.row] = updated;
    [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (NSDictionary *)parseQueryItems:(NSString *)url {
    NSMutableDictionary *result = [NSMutableDictionary new];
    NSArray<NSURLQueryItem *> *queryItems = [NSURLComponents componentsWithString:url].queryItems;
    for (NSURLQueryItem *item in queryItems) {
        result[item.name] = item.value;
    }
    return result;
}

- (void)actionAddAccount:(UITableViewCell *)sender {
    UIAlertController *picker = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    UIAlertAction *actionMicrosoft = [UIAlertAction actionWithTitle:localize(@"login.option.microsoft", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self actionLoginMicrosoft:sender];
    }];
    [picker addAction:actionMicrosoft];
    UIAlertAction *actionLocal = [UIAlertAction actionWithTitle:localize(@"login.option.local", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self actionLoginLocal:sender];
    }];
    [picker addAction:actionLocal];
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil];
    [picker addAction:cancel];

    picker.popoverPresentationController.sourceView = sender;
    picker.popoverPresentationController.sourceRect = sender.bounds;

    [self presentViewController:picker animated:YES completion:nil];
}

- (void)actionLoginLocal:(UIView *)sender {
    if (getPrefBool(@"warnings.local_warn")) {
        setPrefBool(@"warnings.local_warn", NO);
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:localize(@"login.warn.title.localmode", nil) message:localize(@"login.warn.message.localmode", nil) preferredStyle:UIAlertControllerStyleActionSheet];
        alert.popoverPresentationController.sourceView = sender;
        alert.popoverPresentationController.sourceRect = sender.bounds;
        UIAlertAction *ok = [UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {[self actionLoginLocal:sender];}];
        [alert addAction:ok];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    if (![self hasPreviouslyAuthenticatedMicrosoftAccount]) {
        UIAlertController *required = [UIAlertController
            alertControllerWithTitle:@"Microsoft account required"
            message:@"To create an offline profile, first sign in with a Microsoft account that owns Minecraft: Java Edition. After it is verified, the saved profile can be used when the device is offline."
            preferredStyle:UIAlertControllerStyleAlert];
        [required addAction:[UIAlertAction actionWithTitle:@"Sign in with Microsoft"
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *action) {
            [self actionLoginMicrosoft:(UITableViewCell *)sender];
        }]];
        [required addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
                                                      style:UIAlertActionStyleCancel
                                                    handler:nil]];
        [self presentViewController:required animated:YES completion:nil];
        return;
    }

    UIAlertController *controller = [UIAlertController alertControllerWithTitle:localize(@"Sign in", nil) message:localize(@"login.option.local", nil) preferredStyle:UIAlertControllerStyleAlert];
    [controller addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = localize(@"login.alert.field.username", nil);
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
        textField.borderStyle = UITextBorderStyleRoundedRect;
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
        textField.spellCheckingType = UITextSpellCheckingTypeNo;
        textField.keyboardType = UIKeyboardTypeASCIICapable;
    }];
    [controller addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSArray *textFields = controller.textFields;
        UITextField *usernameField = textFields[0];
        if (![LocalAuthenticator isValidOfflineUsername:usernameField.text]) {
            controller.message = @"Use 3-16 characters: A-Z, a-z, 0-9, or underscore only.";
            [self presentViewController:controller animated:YES completion:nil];
            return;
        }

        id callback = ^(id status, BOOL success) {
            if (!success) {
                if (status != nil) {
                    showDialog(localize(@"Error", nil), [status description]);
                }
                return;
            }
            if (self.whenItemSelected) {
                self.whenItemSelected();
            }
            [self dismissViewControllerAnimated:YES completion:nil];
        };
        [[[LocalAuthenticator alloc] initWithInput:usernameField.text] loginWithCallback:callback];
    }]];
    [controller addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:controller animated:YES completion:nil];
}

- (void)actionLoginMicrosoft:(UITableViewCell *)sender {
    NSURL *url = [NSURL URLWithString:@"https://login.live.com/oauth20_authorize.srf?client_id=00000000402b5328&response_type=code&scope=service%3A%3Auser.auth.xboxlive.com%3A%3AMBI_SSL&redirect_url=https%3A%2F%2Flogin.live.com%2Foauth20_desktop.srf"];

    self.authVC =
        [[ASWebAuthenticationSession alloc] initWithURL:url
        callbackURLScheme:@"ms-xal-00000000402b5328"
        completionHandler:^(NSURL * _Nullable callbackURL, NSError * _Nullable error)
    {
        if (callbackURL == nil) {
            if (error.code != ASWebAuthenticationSessionErrorCodeCanceledLogin) {
                showDialog(localize(@"Error", nil), error.localizedDescription);
            }
            return;
        }
        // NSLog(@"URL returned = %@", [callbackURL absoluteString]);

        NSDictionary *queryItems = [self parseQueryItems:callbackURL.absoluteString];
        if (queryItems[@"code"]) {
            dispatch_async(dispatch_get_main_queue(), ^(){
                self.modalInPresentation = YES;
                self.tableView.userInteractionEnabled = NO;
                [self addActivityIndicatorTo:sender];
            });
            id callback = ^(id status, BOOL success) {
                if ([status isKindOfClass:NSString.class] && [status isEqualToString:@"DEMO"] && success) {
                    showDialog(localize(@"login.warn.title.demomode", nil), localize(@"login.warn.message.demomode", nil));
                }
                dispatch_async(dispatch_get_main_queue(), ^(){
                    [self callbackMicrosoftAuth:status success:success forCell:sender];
                });
            };
            [[[MicrosoftAuthenticator alloc] initWithInput:queryItems[@"code"]] loginWithCallback:callback];
        } else {
            if ([queryItems[@"error"] hasPrefix:@"access_denied"]) {
                // Ignore access denial responses
                return;
            }
            showDialog(localize(@"Error", nil), queryItems[@"error_description"]);
        }
    }];

    self.authVC.prefersEphemeralWebBrowserSession = YES;
    self.authVC.presentationContextProvider = self;

    if ([self.authVC start] == NO) {
        showDialog(localize(@"Error", nil), @"Unable to open Safari");
    }
}

- (void)addActivityIndicatorTo:(UITableViewCell *)cell {
    UIActivityIndicatorViewStyle indicatorStyle = UIActivityIndicatorViewStyleMedium;
    UIActivityIndicatorView *indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:indicatorStyle];
    cell.accessoryView = indicator;
    [indicator sizeToFit];
    [indicator startAnimating];
}

- (void)removeActivityIndicatorFrom:(UITableViewCell *)cell {
    UIActivityIndicatorView *indicator = (id)cell.accessoryView;
    [indicator stopAnimating];
    cell.accessoryView = nil;
}

- (void)callbackMicrosoftAuth:(id)status success:(BOOL)success forCell:(UITableViewCell *)cell {
    if (status != nil) {
        if (success) {
            cell.detailTextLabel.text = status;
        } else {
            self.modalInPresentation = NO;
            self.tableView.userInteractionEnabled = YES;
            [self removeActivityIndicatorFrom:cell];
            cell.detailTextLabel.text = [status localizedDescription];
            NSData *errorData = ((NSError *)status).userInfo[AFNetworkingOperationFailingURLResponseDataErrorKey];
            NSString *errorStr = [[NSString alloc] initWithData:errorData encoding:NSUTF8StringEncoding];
            NSLog(@"[MSA] Error: %@", errorStr);
            showDialog(localize(@"Error", nil), errorStr);
        }
    } else if (success) {
        self.whenItemSelected();
        [self removeActivityIndicatorFrom:cell];
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

#pragma mark - UIPopoverPresentationControllerDelegate
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traitCollection {
    return UIModalPresentationNone;
}

#pragma mark - ASWebAuthenticationPresentationContextProviding
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session {
    return UIApplication.sharedApplication.windows.firstObject;
}

@end
