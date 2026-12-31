#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "LauncherPrefGameDirViewController.h"
#import "NSFileManager+NRFileManager.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

#include <errno.h>
#include <string.h>
#include <sys/stat.h>

@interface LauncherPrefGameDirViewController ()<UITextFieldDelegate>
@property(nonatomic) NSMutableArray *array;
@end

@implementation LauncherPrefGameDirViewController

- (NSString *)instancesRootDirectory {
    const char *home = getenv("AME_HOME");
    if (home == NULL || strlen(home) == 0) return nil;
    return [[NSString stringWithFormat:@"%s/instances", home] stringByStandardizingPath];
}

- (BOOL)isValidInstanceDirectoryName:(NSString *)name {
    if (![name isKindOfClass:NSString.class] || name.length == 0 || name.length > 64 ||
        [name isEqualToString:@"."] || [name isEqualToString:@".."]) return NO;
    NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@"/\\\\:"];
    if ([name rangeOfCharacterFromSet:invalid].location != NSNotFound ||
        [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return NO;
    return YES;
}

- (NSString *)validatedInstancePathForName:(NSString *)name requireDirectory:(BOOL)requireDirectory error:(NSError **)error {
    NSString *root = [self instancesRootDirectory];
    if (root.length == 0 || ![self isValidInstanceDirectoryName:name]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherInstances" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"The game-data folder name is invalid."}];
        return nil;
    }
    NSString *target = [[root stringByAppendingPathComponent:name] stringByStandardizingPath];
    if ([target isEqualToString:root] || ![ZLauncherGameDataUtils isPath:target insideDirectory:root]) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherInstances" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"The game-data folder must remain inside the launcher instances directory."}];
        return nil;
    }
    struct stat pathStat;
    if (lstat(target.fileSystemRepresentation, &pathStat) == 0 && S_ISLNK(pathStat.st_mode)) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherInstances" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"Symbolic-link game-data folders cannot be selected or modified here."}];
        return nil;
    }
    BOOL isDirectory = NO;
    BOOL exists = [NSFileManager.defaultManager fileExistsAtPath:target isDirectory:&isDirectory];
    if (requireDirectory && (!exists || !isDirectory)) {
        if (error) *error = [NSError errorWithDomain:@"ZLauncherInstances" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"The selected game-data folder does not exist or is not a directory."}];
        return nil;
    }
    return target;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [self setTitle:localize(@"preference.title.game_directory", nil)];

    self.array = [[NSMutableArray alloc] init];
    [self.array addObject:@"default"];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.tableView.sectionFooterHeight = 50;

    NSString *path = [self instancesRootDirectory];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *files = path.length > 0 ? [fm contentsOfDirectoryAtPath:path error:nil] : @[];
    for (NSString *file in files) {
        if ([file isEqualToString:@"default"] || ![self isValidInstanceDirectoryName:file]) continue;
        NSError *pathError = nil;
        NSString *instancePath = [self validatedInstancePathForName:file requireDirectory:YES error:&pathError];
        if (instancePath.length > 0) [self.array addObject:file];
    }
}

- (void)changeSelectionTo:(NSString *)name {
    if (getenv("DEMO_LOCK")) return;

    NSError *pathError = nil;
    NSString *multidirPath = [self validatedInstancePathForName:name requireDirectory:YES error:&pathError];
    if (multidirPath.length == 0) {
        showDialog(localize(@"Error", nil), pathError.localizedDescription ?: @"The selected game-data folder is invalid.");
        return;
    }

    const char *gameDirValue = getenv("GAME_DIR");
    if (gameDirValue == NULL || strlen(gameDirValue) == 0) {
        showDialog(localize(@"Error", nil), @"The launcher game-data link is unavailable.");
        return;
    }
    NSString *lasmPath = [NSString stringWithUTF8String:gameDirValue];
    struct stat gameDirStat;
    if (lstat(lasmPath.fileSystemRepresentation, &gameDirStat) == 0) {
        if (!S_ISLNK(gameDirStat.st_mode)) {
            showDialog(localize(@"Cannot switch game-data folder", nil),
                       @"The current Minecraft data path is a real folder, not a launcher symlink. To protect existing saves and files, Z Launcher will not remove or replace it automatically. Back up or migrate that folder first.");
            return;
        }
    } else if (errno != ENOENT) {
        showDialog(localize(@"Error", nil), @"The current Minecraft data path could not be checked safely.");
        return;
    }

    NSError *linkError = nil;
    [NSFileManager.defaultManager removeItemAtPath:lasmPath error:&linkError];
    if (linkError && [NSFileManager.defaultManager fileExistsAtPath:lasmPath]) {
        showDialog(localize(@"Error", nil), linkError.localizedDescription);
        return;
    }
    linkError = nil;
    if (![NSFileManager.defaultManager createSymbolicLinkAtPath:lasmPath withDestinationPath:multidirPath error:&linkError]) {
        showDialog(localize(@"Error", nil), linkError.localizedDescription ?: @"Could not switch the game-data folder.");
        return;
    }
    if (![NSFileManager.defaultManager changeCurrentDirectoryPath:lasmPath]) {
        showDialog(localize(@"Error", nil), @"Could not open the selected game-data folder.");
        return;
    }

    setPrefObject(@"general.game_directory", name);
    toggleIsolatedPref(NO);
    [self.navigationController performSelector:@selector(reloadProfileList)];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return self.array.count;
}

- (UITableViewCell *)tableView:(nonnull UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITextField *view;
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
        view = [[UITextField alloc] initWithFrame:CGRectMake(20, 10, (cell.bounds.size.width-40)/2, cell.bounds.size.height-20)];
        [view addTarget:view action:@selector(resignFirstResponder) forControlEvents:UIControlEventEditingDidEndOnExit];
        view.autocorrectionType = UITextAutocorrectionTypeNo;
        view.autocapitalizationType = UITextAutocapitalizationTypeNone;
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        view.delegate = self;
        view.returnKeyType = UIReturnKeyDone;
        view.userInteractionEnabled = indexPath.row != 0;
        [cell.contentView addSubview:view];
        cell.detailTextLabel.text = @"...";
    }
    view = cell.contentView.subviews.firstObject;
    view.placeholder = self.array[indexPath.row];
    view.text = self.array[indexPath.row];
    cell.textLabel.hidden = YES;
    cell.textLabel.text = view.text;

    // Calculate the instance size
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        unsigned long long folderSize = 0;
        NSString *directory = [NSString stringWithFormat:@"%s/instances/%@", getenv("AME_HOME"), self.array[indexPath.row]];
        [NSFileManager.defaultManager nr_getAllocatedSize:&folderSize ofDirectoryAtURL:[NSURL fileURLWithPath:directory] error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            cell.detailTextLabel.text = [NSByteCountFormatter stringFromByteCount:folderSize countStyle:NSByteCountFormatterCountStyleMemory];
        });
    });

    if ([getPrefObject(@"general.game_directory") isEqualToString:self.array[indexPath.row]]) {
        cell.accessoryType = UITableViewCellAccessoryCheckmark;
    } else {
        cell.accessoryType = UITableViewCellAccessoryNone;
    }
    
    return cell;
}

- (UIView *)tableView:(UITableView *)tableView 
viewForFooterInSection:(NSInteger)section
{
    UITextField *view = [[UITextField alloc] init];
    [view addTarget:view action:@selector(resignFirstResponder) forControlEvents:UIControlEventEditingDidEndOnExit];
    view.autocorrectionType = UITextAutocorrectionTypeNo;
    view.autocapitalizationType = UITextAutocapitalizationTypeNone;
    view.delegate = self;
    view.placeholder = localize(@"preference.multidir.add_directory", nil);
    view.returnKeyType = UIReturnKeyDone;
    return view;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [self changeSelectionTo:self.array[indexPath.row]];
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    for (int i = 0; i < self.array.count; i++) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0]];
        if (i == indexPath.row) {
            cell.accessoryType = UITableViewCellAccessoryCheckmark;
        } else {
            cell.accessoryType = UITableViewCellAccessoryNone;
        }
    }
}

- (id)createOpenScheme:(NSString *)scheme at:(NSString *)directory {
    return ^(UIAction *action) {
        [UIApplication.sharedApplication
            openURL:[NSURL URLWithString:[NSString stringWithFormat:@"%@://%@", scheme, directory]]
            options:@{} completionHandler:nil];
    };
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point 
{
    NSArray *menuItems;
    NSMutableArray *openItems = [[NSMutableArray alloc] init];

    NSString *directory = [NSString stringWithFormat:@"%s/instances/%@", getenv("AME_HOME"), self.array[indexPath.row]];
    NSDictionary *apps = @{
        @"shareddocuments": @"Files",
        @"filza": @"Filza",
        @"santander": @"Santander",
    };
    for (NSString *key in apps.allKeys) {
        NSString *url = [NSString stringWithFormat:@"%@://", key];
        if ([UIApplication.sharedApplication canOpenURL:[NSURL URLWithString:url]]) {
            [openItems addObject:[UIAction
                actionWithTitle:apps[key]
                image:nil
                identifier:nil
                handler:[self createOpenScheme:key at:directory]]];
        }
    }
    UIMenu *open = [UIMenu
        menuWithTitle:@""
        image:nil
        identifier:nil
        options:UIMenuOptionsDisplayInline
        children:openItems];

    if (indexPath.row == 0) {
        // You can't delete or rename the default instance, though there will be a reset action (TODO)
        menuItems = @[open];
    } else {
        UIAction *rename = [UIAction
            actionWithTitle:localize(@"Rename", nil)
            image:[UIImage systemImageNamed:@"pencil"]
            identifier:nil
            handler:^(UIAction *action) {
                UITableViewCell *view = [self.tableView cellForRowAtIndexPath:indexPath];
                [view.contentView.subviews.firstObject becomeFirstResponder];
            }
        ];

        UIAction *delete = [UIAction
            actionWithTitle:localize(@"Delete", nil)
            image:[UIImage systemImageNamed:@"trash"]
            identifier:nil
            handler:^(UIAction *action) {
                [self actionDeleteAtIndexPath:indexPath];
            }
        ];
        delete.attributes = UIMenuElementAttributesDestructive;

        menuItems = @[open, rename, delete];
    }

    return [UIContextMenuConfiguration
        configurationWithIdentifier:nil
        previewProvider:nil
        actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
            return [UIMenu menuWithTitle:self.array[indexPath.row] children:menuItems];
        }
    ];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (editingStyle == UITableViewCellEditingStyleDelete) {
        [self actionDeleteAtIndexPath:indexPath];
    }
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.row == 0) {
        // TODO: Reset action?
        return UITableViewCellEditingStyleNone;
    } else {
        return UITableViewCellEditingStyleDelete;
    }
}

- (void)actionDeleteAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *view = [self.tableView cellForRowAtIndexPath:indexPath];
    NSString *title = localize(@"preference.title.confirm", nil);
    NSString *message = [NSString stringWithFormat:localize(@"preference.title.confirm.delete_game_directory", nil), self.array[indexPath.row]];
    UIAlertController *confirmAlert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleActionSheet];
    confirmAlert.popoverPresentationController.sourceView = view;
    confirmAlert.popoverPresentationController.sourceRect = view.bounds;
    UIAlertAction *ok = [UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        NSString *directoryName = self.array[indexPath.row];
        NSError *error = nil;
        NSString *directory = [self validatedInstancePathForName:directoryName requireDirectory:YES error:&error];
        if (directory.length == 0) {
            showDialog(localize(@"Error", nil), error.localizedDescription ?: @"The selected folder is invalid.");
            return;
        }
        if([NSFileManager.defaultManager removeItemAtPath:directory error:&error]) {
            if ([getPrefObject(@"general.game_directory") isEqualToString:self.array[indexPath.row]]) {
                [self changeSelectionTo:self.array[0]];
                [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]].accessoryType = UITableViewCellAccessoryCheckmark;
            }
            [self.array removeObjectAtIndex:indexPath.row];
            [self.tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
        } else {
            showDialog(localize(@"Error", nil), error.localizedDescription);
        }
    }];
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil];
    [confirmAlert addAction:cancel];
    [confirmAlert addAction:ok];
    [self presentViewController:confirmAlert animated:YES completion:nil];
}

- (void) dismissModalViewController {
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark UITextField

- (void)textFieldDidEndEditing:(UITextField *)sender {
    BOOL isFooterView = sender.superview == self.tableView;
    if (!sender.hasText || [sender.text isEqualToString:sender.placeholder]) {
        if (isFooterView) {
            return;
        }
        sender.text = sender.placeholder;
        return;
    }

    NSError *error = nil;
    if (![self isValidInstanceDirectoryName:sender.text] ||
        [self.array containsObject:sender.text] && (isFooterView || ![sender.text isEqualToString:sender.placeholder])) {
        if (!isFooterView) sender.text = sender.placeholder;
        showDialog(localize(@"Error", nil), @"Folder names must be unique, contain 1-64 characters, and cannot include path separators or control characters.");
        return;
    }

    NSString *dest = [[self.instancesRootDirectory stringByAppendingPathComponent:sender.text] stringByStandardizingPath];
    NSString *root = self.instancesRootDirectory;
    if (root.length == 0 || [dest isEqualToString:root] || ![ZLauncherGameDataUtils isPath:dest insideDirectory:root]) {
        if (!isFooterView) sender.text = sender.placeholder;
        showDialog(localize(@"Error", nil), @"The folder must remain inside the launcher instances directory.");
        return;
    }
    if (isFooterView) {
        [NSFileManager.defaultManager createDirectoryAtPath:dest withIntermediateDirectories:NO attributes:nil error:&error];
    } else {
        NSString *source = [self validatedInstancePathForName:sender.placeholder requireDirectory:YES error:&error];
        if (source.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:dest]) {
            error = [NSError errorWithDomain:@"ZLauncherInstances" code:5
                userInfo:@{NSLocalizedDescriptionKey:@"A folder with that name already exists."}];
        }
        if (source.length > 0 && error == nil) {
            [NSFileManager.defaultManager moveItemAtPath:source toPath:dest error:&error];
        }
    }

    if (error == nil) {
        [self changeSelectionTo:sender.text];
        if (isFooterView) {
            NSIndexPath *indexPath = [NSIndexPath indexPathForRow:self.array.count inSection:0];
            [self.array addObject:sender.text];
            [self.tableView beginUpdates];
            [self.tableView insertRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
            [self.tableView endUpdates];
            [self tableView:self.tableView didSelectRowAtIndexPath:indexPath];
            // Clear text
            sender.text = @"";
        } else {
            int index = [self.array indexOfObject:sender.placeholder];
            self.array[index] = sender.placeholder = sender.text;
            NSIndexPath *indexPath = [NSIndexPath indexPathForRow:index inSection:0];
            [self tableView:self.tableView didSelectRowAtIndexPath:indexPath];
        }
    } else {
        // Restore to the previous name if we encounter an error
        if (!isFooterView) {
            sender.text = sender.placeholder;
        }
        showDialog(localize(@"Error", nil), error.localizedDescription);
    }
}

- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
    [textField invalidateIntrinsicContentSize];
    CGRect frame = textField.frame;
    frame.size.width = MAX(50, textField.intrinsicContentSize.width + 10);
    textField.frame = frame;
    return YES;
}

@end
