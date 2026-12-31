#import "LauncherTextEditorViewController.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"

@interface LauncherTextEditorViewController ()
@property(nonatomic, copy) NSString *filePath;
@property(nonatomic, copy) NSString *rootDirectory;
@property(nonatomic, strong) UITextView *textView;
@property(nonatomic) BOOL dirty;
@property(nonatomic) BOOL loadFailed;
- (BOOL)persistDocument;
@end

@implementation LauncherTextEditorViewController

- (instancetype)initWithFilePath:(NSString *)filePath rootDirectory:(NSString *)rootDirectory {
    self = [super init];
    if (self) {
        _filePath = filePath.copy;
        _rootDirectory = rootDirectory.copy;
        self.title = filePath.lastPathComponent ?: @"Text editor";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Close"
                                                                            style:UIBarButtonItemStylePlain
                                                                           target:self
                                                                           action:@selector(closeEditor)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Save"
                                                                               style:UIBarButtonItemStyleDone
                                                                              target:self
                                                                              action:@selector(saveDocument)];

    self.textView = [UITextView new];
    self.textView.translatesAutoresizingMaskIntoConstraints = NO;
    self.textView.delegate = self;
    self.textView.font = [UIFont monospacedSystemFontOfSize:14.0 weight:UIFontWeightRegular];
    self.textView.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.textView.textColor = UIColor.labelColor;
    self.textView.autocorrectionType = UITextAutocorrectionTypeNo;
    self.textView.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.textView.spellCheckingType = UITextSpellCheckingTypeNo;
    self.textView.smartQuotesType = UITextSmartQuotesTypeNo;
    self.textView.smartDashesType = UITextSmartDashesTypeNo;
    self.textView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.textView.layer.cornerRadius = 12.0;
    [self.view addSubview:self.textView];

    [NSLayoutConstraint activateConstraints:@[
        [self.textView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:10.0],
        [self.textView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:10.0],
        [self.textView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-10.0],
        [self.textView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-10.0]
    ]];

    [self loadDocument];
}

- (void)loadDocument {
    if (![ZLauncherGameDataUtils isPath:self.filePath insideDirectory:self.rootDirectory]) {
        [self showMessage:@"File blocked" message:@"This file resolves outside the selected installation's data directory."];
        self.loadFailed = YES;
        self.textView.editable = NO;
        return;
    }

    NSError *attributeError = nil;
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:self.filePath error:&attributeError];
    unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
    if (attributeError || size > 2ULL * 1024ULL * 1024ULL) {
        [self showMessage:@"Cannot edit file" message:attributeError.localizedDescription ?: @"Text editing is limited to files up to 2 MB."];
        self.loadFailed = YES;
        self.textView.editable = NO;
        return;
    }

    NSError *readError = nil;
    NSData *data = [NSData dataWithContentsOfFile:self.filePath options:NSDataReadingMappedIfSafe error:&readError];
    NSString *content = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (content == nil) {
        [self showMessage:@"Unsupported text encoding" message:readError.localizedDescription ?: @"This file is not valid UTF-8 text. Open it with Quick Look instead."];
        self.loadFailed = YES;
        self.textView.editable = NO;
        return;
    }
    self.textView.text = content;
    self.dirty = NO;
    self.navigationItem.rightBarButtonItem.enabled = NO;
}

- (void)textViewDidChange:(UITextView *)textView {
    self.dirty = YES;
    self.navigationItem.rightBarButtonItem.enabled = YES;
    self.title = [self.filePath.lastPathComponent stringByAppendingString:@" •"];
}

- (BOOL)persistDocument {
    if (self.loadFailed) return NO;
    if (![ZLauncherGameDataUtils isPath:self.filePath insideDirectory:self.rootDirectory]) {
        [self showMessage:@"Save blocked" message:@"The file path is no longer inside the selected installation."];
        return NO;
    }
    BOOL isDirectory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:self.filePath isDirectory:&isDirectory] || isDirectory) {
        [self showMessage:@"Save failed" message:@"The original file no longer exists or is not a regular file."];
        return NO;
    }

    NSData *data = [self.textView.text dataUsingEncoding:NSUTF8StringEncoding];
    NSError *error = nil;
    if (data == nil || ![data writeToFile:self.filePath options:NSDataWritingAtomic error:&error]) {
        [self showMessage:@"Save failed" message:error.localizedDescription ?: @"Unable to save this file."];
        return NO;
    }

    self.dirty = NO;
    self.title = self.filePath.lastPathComponent;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    return YES;
}

- (void)saveDocument {
    if ([self persistDocument]) {
        [self showMessage:@"Saved" message:@"The file was saved successfully."];
    }
}

- (void)closeEditor {
    [self.view endEditing:YES];
    if (!self.dirty) {
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Unsaved changes"
                                                                   message:@"Save your changes before closing this file?"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        if ([self persistDocument]) {
            [self.navigationController popViewControllerAnimated:YES];
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Discard changes" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.barButtonItem = self.navigationItem.leftBarButtonItem;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
