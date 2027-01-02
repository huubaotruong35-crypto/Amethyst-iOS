#import "LauncherDiagnosticsViewController.h"
#import "LauncherLogViewerViewController.h"
#import "LauncherFileManagerViewController.h"
#import "LauncherPrefManageJREViewController.h"
#import "LauncherRendererSettingsViewController.h"
#import "PLProfiles.h"
#import "ZLauncherGameDataUtils.h"
#import "utils.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

extern NSNotificationName const ZLauncherGameDidExitWithErrorNotification;

@interface LauncherDiagnosticsViewController ()
@property(nonatomic, copy) NSArray<NSDictionary *> *logEntries;
@property(nonatomic, copy) NSArray<NSDictionary *> *crashEntries;
@property(nonatomic, copy) NSString *gameDirectory;
@property(nonatomic, strong) UIBarButtonItem *analyzeItem;
@property(nonatomic, copy) NSDictionary *pendingExitInfo;
@property(nonatomic, assign) BOOL shouldAnalyzeOnAppear;
@property(nonatomic, assign) NSInteger lastExitCode;
@property(nonatomic, assign) BOOL hasRecentExitCode;
@end

@implementation LauncherDiagnosticsViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"Chẩn đoán";
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(handleGameDidExitWithError:)
            name:ZLauncherGameDidExitWithErrorNotification
            object:nil];
    }
    return self;
}

- (NSString *)imageName {
    return @"stethoscope";
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.analyzeItem = [[UIBarButtonItem alloc]
        initWithTitle:@"Phân tích"
                style:UIBarButtonItemStylePlain
               target:self
               action:@selector(analyzeLatestLog)];
    self.analyzeItem.accessibilityLabel = @"Phân tích nhật ký Minecraft gần nhất";
    UIBarButtonItem *shareItem = [[UIBarButtonItem alloc]
        initWithTitle:@"Chia sẻ"
                style:UIBarButtonItemStyleDone
               target:self
               action:@selector(shareDiagnosticReport)];
    self.navigationItem.rightBarButtonItems = @[shareItem, self.analyzeItem];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 64.0;
    self.tableView.tableFooterView = [UIView new];
    [self reloadDiagnostics];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadDiagnostics];
    if (self.shouldAnalyzeOnAppear) {
        self.shouldAnalyzeOnAppear = NO;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self analyzeLatestLog];
        });
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self
        name:ZLauncherGameDidExitWithErrorNotification object:nil];
}

- (void)handleGameDidExitWithError:(NSNotification *)notification {
    self.pendingExitInfo = [notification.userInfo copy] ?: @{};
    self.shouldAnalyzeOnAppear = YES;
    if (self.isViewLoaded && self.view.window != nil) {
        self.shouldAnalyzeOnAppear = NO;
        [self reloadDiagnostics];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self analyzeLatestLog];
        });
    }
}

- (NSArray<NSDictionary *> *)recentFilesInDirectory:(NSString *)directory
                                         gameRoot:(NSString *)gameRoot
                                      allowGzipLog:(BOOL)allowGzipLog
                                             limit:(NSUInteger)limit {
    NSFileManager *manager = NSFileManager.defaultManager;
    BOOL isDirectory = NO;
    if (directory.length == 0 ||
        ![ZLauncherGameDataUtils isPath:directory insideDirectory:gameRoot] ||
        ![manager fileExistsAtPath:directory isDirectory:&isDirectory] || !isDirectory) {
        return @[];
    }

    NSError *listingError = nil;
    NSArray<NSString *> *names = [manager contentsOfDirectoryAtPath:directory error:&listingError];
    if (![names isKindOfClass:NSArray.class]) {
        NSLog(@"[ZLauncherDiagnostics] Could not list %@: %@", directory.lastPathComponent, listingError.localizedDescription);
        return @[];
    }

    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    for (NSString *name in names) {
        NSString *path = [directory stringByAppendingPathComponent:name];
        if (![ZLauncherGameDataUtils isPath:path insideDirectory:gameRoot]) continue;

        NSDictionary *attributes = [manager attributesOfItemAtPath:path error:nil];
        if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) continue;

        NSString *extension = name.pathExtension.lowercaseString;
        BOOL accepted = [extension isEqualToString:@"txt"] ||
                        [extension isEqualToString:@"log"] ||
                        (allowGzipLog && [extension isEqualToString:@"gz"]);
        if (!accepted) continue;

        unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
        if (size > 25ULL * 1024ULL * 1024ULL) continue;

        [entries addObject:@{
            @"name": name,
            @"path": path,
            @"size": @(size),
            @"modified": attributes[NSFileModificationDate] ?: NSDate.distantPast
        }];
    }

    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        return [right[@"modified"] compare:left[@"modified"]];
    }];
    if (entries.count > limit) {
        [entries removeObjectsInRange:NSMakeRange(limit, entries.count - limit)];
    }
    return entries.copy;
}

- (void)reloadDiagnostics {
    NSError *pathError = nil;
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *gameDirectory = [ZLauncherGameDataUtils gameDataDirectoryForProfile:profile error:&pathError];
    self.gameDirectory = gameDirectory;

    if (gameDirectory.length == 0) {
        NSLog(@"[ZLauncherDiagnostics] Profile path unavailable: %@", pathError.localizedDescription);
        self.logEntries = @[];
        self.crashEntries = @[];
        [self.tableView reloadData];
        return;
    }

    NSMutableArray<NSDictionary *> *logs = [NSMutableArray array];
    for (NSString *name in @[@"latestlog.txt", @"latestlog.old.txt"]) {
        NSString *path = [gameDirectory stringByAppendingPathComponent:name];
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
        if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
            ![ZLauncherGameDataUtils isPath:path insideDirectory:gameDirectory]) continue;
        unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
        if (size > 25ULL * 1024ULL * 1024ULL) continue;
        [logs addObject:@{
            @"name": name,
            @"path": path,
            @"size": @(size),
            @"modified": attributes[NSFileModificationDate] ?: NSDate.distantPast
        }];
    }

    NSArray *directoryLogs = [self recentFilesInDirectory:[gameDirectory stringByAppendingPathComponent:@"logs"]
                                                 gameRoot:gameDirectory
                                              allowGzipLog:YES
                                                     limit:12];
    [logs addObjectsFromArray:directoryLogs];
    [logs sortUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        return [right[@"modified"] compare:left[@"modified"]];
    }];
    if (logs.count > 12) [logs removeObjectsInRange:NSMakeRange(12, logs.count - 12)];
    self.logEntries = logs.copy;

    self.crashEntries = [self recentFilesInDirectory:[gameDirectory stringByAppendingPathComponent:@"crash-reports"]
                                            gameRoot:gameDirectory
                                         allowGzipLog:NO
                                                limit:12];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 2) return 1;
    NSArray *entries = section == 0 ? self.logEntries : self.crashEntries;
    return MAX((NSInteger)1, (NSInteger)entries.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 2) return @"Kiểm tra mod đã cài";
    return section == 0 ? @"Nhật ký game gần đây" : @"Báo cáo crash";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) return @"Quét file JAR để tìm file rỗng, sai header ZIP hoặc file trùng tên. Không tự xóa hay sửa mod.";
    return section == 0
        ? @"Chọn file để xem hoặc chia sẻ. Chỉ hiển thị file trong installation đang chọn."
        : @"Báo cáo crash chỉ được đọc. Chia sẻ không tự động tải dữ liệu lên mạng.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"ZLauncherDiagnosticFile";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];

    if (indexPath.section == 2) {
        cell.textLabel.text = @"Quét thư mục Mods";
        cell.detailTextLabel.text = @"Kiểm tra nhanh các file JAR trong installation đang chọn";
        cell.imageView.image = [UIImage systemImageNamed:@"checkmark.shield"];
        cell.imageView.tintColor = UIColor.systemTealColor;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }

    NSArray *entries = indexPath.section == 0 ? self.logEntries : self.crashEntries;
    if (indexPath.row >= entries.count) {
        cell.textLabel.text = indexPath.section == 0 ? @"No log files found" : @"No crash reports found";
        cell.detailTextLabel.text = @"Files will appear here after the game creates them.";
        cell.imageView.image = [UIImage systemImageNamed:@"doc"];
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSDictionary *entry = entries[indexPath.row];
    NSDate *modified = entry[@"modified"];
    NSString *date = [modified isKindOfClass:NSDate.class]
        ? [NSDateFormatter localizedStringFromDate:modified dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]
        : @"Unknown date";
    NSString *size = [NSByteCountFormatter stringFromByteCount:[entry[@"size"] longLongValue]
                                                   countStyle:NSByteCountFormatterCountStyleFile];
    cell.textLabel.text = entry[@"name"];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %@", date, size];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.imageView.image = [UIImage systemImageNamed:indexPath.section == 0 ? @"doc.text" : @"exclamationmark.triangle"];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)shareFileAtPath:(NSString *)path sourceView:(UIView *)sourceView {
    if (path.length == 0 || ![ZLauncherGameDataUtils isPath:path insideDirectory:self.gameDirectory]) {
        [self showDiagnosticsError:@"The selected file is no longer inside this installation."];
        return;
    }

    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
        [attributes[NSFileSize] unsignedLongLongValue] > 25ULL * 1024ULL * 1024ULL) {
        [self showDiagnosticsError:@"This file is unavailable or exceeds the 25 MB sharing limit."];
        return;
    }

    UIActivityViewController *activity = [[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:path]]
        applicationActivities:nil];
    activity.popoverPresentationController.sourceView = sourceView ?: self.view;
    activity.popoverPresentationController.sourceRect = sourceView ? sourceView.bounds : self.view.bounds;
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 2) {
        [self auditInstalledMods];
        return;
    }

    NSArray *entries = indexPath.section == 0 ? self.logEntries : self.crashEntries;
    if (indexPath.row >= entries.count) return;

    NSDictionary *entry = entries[indexPath.row];
    NSString *path = [entry[@"path"] isKindOfClass:NSString.class] ? entry[@"path"] : nil;
    if (path.pathExtension.length > 0 && [path.pathExtension.lowercaseString isEqualToString:@"gz"]) {
        // Keep compressed logs exportable without attempting an unbounded decompression in memory.
        [self shareFileAtPath:path sourceView:[tableView cellForRowAtIndexPath:indexPath]];
        return;
    }

    LauncherLogViewerViewController *viewer = [[LauncherLogViewerViewController alloc]
        initWithFilePath:path
                gameRoot:self.gameDirectory
           isCrashReport:(indexPath.section == 1)];
    [self.navigationController pushViewController:viewer animated:YES];
}


- (NSString *)firstUsefulErrorLineFromLog:(NSString *)logText {
    NSString *fallback = nil;
    for (NSString *rawLine in [logText componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (line.length == 0 || [line hasPrefix:@"at "] || [line hasPrefix:@"... "]) continue;
        NSString *lower = line.lowercaseString;
        if ([lower containsString:@"caused by:"]) {
            fallback = line;
            break;
        }
        if (fallback == nil &&
            ([lower containsString:@"exception"] || [lower containsString:@"error"] ||
             [lower containsString:@"failed to"] || [lower containsString:@"fatal"])) {
            fallback = line;
        }
    }
    if (fallback.length > 220) fallback = [[fallback substringToIndex:217] stringByAppendingString:@"…"];
    return fallback ?: @"Không tìm thấy dòng lỗi rõ ràng trong phần nhật ký đã đọc.";
}

- (NSDictionary *)diagnosisForLogText:(NSString *)logText {
    NSString *lower = logText.lowercaseString;
    NSString *category = @"unknown";
    NSString *title = @"Chưa xác định được nguyên nhân";
    NSString *detail = @"Không nhận diện được mẫu lỗi phổ biến. Hãy mở nhật ký và xem các dòng đầu tiên xuất hiện trước khi game thoát.";
    NSString *action = @"";
    NSString *confidence = @"Thấp";

    if ([lower containsString:@"outofmemoryerror"] ||
        [lower containsString:@"java heap space"] ||
        [lower containsString:@"could not reserve enough space for object heap"] ||
        [lower containsString:@"jetsam"] ||
        [lower containsString:@"memorystatus"]) {
        category = @"memory";
        title = @"Thiếu bộ nhớ hoặc iOS đã giới hạn tiến trình";
        detail = @"Nhật ký có dấu hiệu thiếu bộ nhớ. Trên iPhone, tăng RAM JVM quá cao có thể khiến iOS đóng game sớm hơn. Thử hạ Render Scale, giảm số mod nặng và đóng ứng dụng nền; đừng tăng heap một cách mù quáng.";
        action = @"mods";
        confidence = @"Cao";
    } else if ([lower containsString:@"unsupportedclassversionerror"] ||
               [lower containsString:@"class file version"]) {
        category = @"java";
        title = @"Phiên bản Java không tương thích";
        detail = @"Một class được biên dịch cho Java mới hơn hoặc khác phiên bản runtime hiện tại. Kiểm tra Java tối thiểu mà Minecraft/loader yêu cầu và chọn runtime tương ứng.";
        action = @"java";
        confidence = @"Cao";
    } else if ([lower containsString:@"noclassdeffounderror"] ||
               [lower containsString:@"classnotfoundexception"] ||
               [lower containsString:@"nosuchmethoderror"] ||
               [lower containsString:@"nosuchfielderror"]) {
        category = @"dependency";
        title = @"Thiếu thư viện hoặc dependency không khớp";
        detail = @"Minecraft không nạp được class, method hoặc field cần thiết. Kiểm tra loader, phiên bản Minecraft và dependency của mod; không nên xóa hàng loạt mod khi chưa xác định file gây lỗi.";
        action = @"mods";
        confidence = @"Trung bình";
    } else if ([lower containsString:@"mixinapplyerror"] ||
               [lower containsString:@"mixin apply failed"] ||
               [lower containsString:@"modloadingexception"] ||
               [lower containsString:@"failed to load mod"] ||
               [lower containsString:@"incompatible mod set"]) {
        category = @"mods";
        title = @"Mod hoặc mod loader khởi tạo thất bại";
        detail = @"Phát hiện lỗi Mixin hoặc quá trình nạp mod. Đối chiếu mod vừa cài gần nhất, loader và phiên bản game. Z Launcher chỉ mở thư mục để kiểm tra, không tự gỡ hoặc thay đổi file.";
        action = @"mods";
        confidence = @"Trung bình";
    } else if ([lower containsString:@"glfwerror"] ||
               [lower containsString:@"failed to create window"] ||
               [lower containsString:@"sdl_init"] ||
               [lower containsString:@"vk_error"] ||
               [lower containsString:@"opengl error"] ||
               [lower containsString:@"egl_"]) {
        category = @"graphics";
        title = @"Renderer hoặc khởi tạo cửa sổ gặp lỗi";
        detail = @"Nhật ký có dấu hiệu lỗi GLFW, SDL, EGL, OpenGL hoặc Vulkan. Thử quay về Renderer = Auto, sau đó thay đổi từng thiết lập một để dễ tìm nguyên nhân.";
        action = @"renderer";
        confidence = @"Trung bình";
    } else if ([lower containsString:@"exc_bad_access"] ||
               [lower containsString:@"sigsegv"] ||
               [lower containsString:@"sigabrt"] ||
               [lower containsString:@"segmentation fault"] ||
               [lower containsString:@"problematic frame"]) {
        category = @"native";
        title = @"Lỗi native hoặc thư viện đồ họa";
        detail = @"Có dấu hiệu tiến trình native bị lỗi. Chỉ một marker chưa đủ kết luận thư viện nào gây ra; giữ nguyên log, thử cấu hình renderer mặc định và gửi báo cáo để đối chiếu.";
        action = @"renderer";
        confidence = @"Trung bình";
    } else if ([lower containsString:@"jit is not enabled"] ||
               [lower containsString:@"jit is required"] ||
               [lower containsString:@"jit_required"]) {
        category = @"jit";
        title = @"JIT chưa được cấp cho phiên chạy";
        detail = @"Minecraft Java cần JIT để chạy ổn định trên iOS. Quay lại màn hình chính và dùng nút Bật JIT để mở công cụ phù hợp với cách cài đặt ứng dụng.";
        action = @"jit";
        confidence = @"Cao";
    } else if ([lower containsString:@"checksum mismatch"] ||
               [lower containsString:@"integrity verification failed"] ||
               [lower containsString:@"failed to download"] ||
               [lower containsString:@"http 403"] ||
               [lower containsString:@"http 404"]) {
        category = @"download";
        title = @"Tải file hoặc xác minh dữ liệu thất bại";
        detail = @"Một file tải xuống không hoàn tất hoặc không vượt qua kiểm tra toàn vẹn. Thử tải lại từ kho chính thức; bản đang cài được giữ nguyên nếu file thay thế không xác minh thành công.";
        action = @"log";
        confidence = @"Cao";
    }

    // Findings are possible causes inferred from log text, not guaranteed diagnoses.
    return @{
        @"category": category,
        @"title": title,
        @"detail": detail,
        @"action": action,
        @"confidence": confidence,
        @"rootCause": [self firstUsefulErrorLineFromLog:logText]
    };
}

- (void)openSuggestedDiagnosticAction:(NSString *)action {
    if ([action isEqualToString:@"renderer"]) {
        [self.navigationController pushViewController:[LauncherRendererSettingsViewController new] animated:YES];
        return;
    }
    if ([action isEqualToString:@"java"]) {
        [self.navigationController pushViewController:[LauncherPrefManageJREViewController new] animated:YES];
        return;
    }
    if ([action isEqualToString:@"mods"]) {
        [self openModsFolder];
    }
}

- (void)openModsFolder {
    if (self.gameDirectory.length == 0) {
        [self showDiagnosticsError:@"Chưa xác định được installation đang chọn."];
        return;
    }
    NSString *modsDirectory = [self.gameDirectory stringByAppendingPathComponent:@"mods"];
    if (![ZLauncherGameDataUtils isPath:modsDirectory insideDirectory:self.gameDirectory]) {
        [self showDiagnosticsError:@"Đường dẫn thư mục Mods không an toàn."];
        return;
    }
    NSError *directoryError = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:modsDirectory
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:&directoryError]) {
        [self showDiagnosticsError:directoryError.localizedDescription ?: @"Không thể mở thư mục Mods."];
        return;
    }
    struct stat directoryInfo;
    if (lstat(modsDirectory.fileSystemRepresentation, &directoryInfo) != 0 ||
        !S_ISDIR(directoryInfo.st_mode) || S_ISLNK(directoryInfo.st_mode) ||
        ![ZLauncherGameDataUtils isPath:modsDirectory insideDirectory:self.gameDirectory]) {
        [self showDiagnosticsError:@"Thư mục Mods không phải thư mục hợp lệ trong installation hiện tại."];
        return;
    }
    LauncherFileManagerViewController *fileManager =
        [[LauncherFileManagerViewController alloc] initWithRootDirectory:modsDirectory
                                                       currentDirectory:modsDirectory];
    [self.navigationController pushViewController:fileManager animated:YES];
}

- (void)auditInstalledMods {
    if (self.gameDirectory.length == 0) {
        [self showDiagnosticsError:@"Chưa xác định được installation đang chọn."];
        return;
    }
    NSString *gameRoot = [self.gameDirectory copy];
    NSString *modsDirectory = [gameRoot stringByAppendingPathComponent:@"mods"];
    if (![ZLauncherGameDataUtils isPath:modsDirectory insideDirectory:gameRoot]) {
        [self showDiagnosticsError:@"Đường dẫn thư mục Mods không an toàn."];
        return;
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *manager = NSFileManager.defaultManager;
        struct stat directoryInfo;
        BOOL folderAvailable =
            lstat(modsDirectory.fileSystemRepresentation, &directoryInfo) == 0 &&
            S_ISDIR(directoryInfo.st_mode) && !S_ISLNK(directoryInfo.st_mode) &&
            [ZLauncherGameDataUtils isPath:modsDirectory insideDirectory:gameRoot];
        NSError *listingError = nil;
        NSArray<NSString *> *names = folderAvailable
            ? [manager contentsOfDirectoryAtPath:modsDirectory error:&listingError] : @[];
        NSMutableArray<NSString *> *invalidSamples = [NSMutableArray new];
        NSMutableArray<NSString *> *duplicateSamples = [NSMutableArray new];
        NSMutableSet<NSString *> *seenNames = [NSMutableSet new];
        NSUInteger jarCount = 0;
        NSUInteger invalidCount = 0;
        NSUInteger duplicateCount = 0;
        NSUInteger skippedLinks = 0;
        BOOL truncated = NO;

        for (NSString *name in names) {
            if (![name.pathExtension.lowercaseString isEqualToString:@"jar"]) continue;
            jarCount++;
            if (jarCount > 500) {
                truncated = YES;
                break;
            }

            NSString *path = [modsDirectory stringByAppendingPathComponent:name];
            if (![ZLauncherGameDataUtils isPath:path insideDirectory:modsDirectory]) {
                skippedLinks++;
                continue;
            }

            struct stat fileInfo;
            if (lstat(path.fileSystemRepresentation, &fileInfo) != 0) {
                skippedLinks++;
                continue;
            }
            if (S_ISLNK(fileInfo.st_mode)) {
                skippedLinks++;
                continue;
            }
            if (!S_ISREG(fileInfo.st_mode) || fileInfo.st_size < 4) {
                invalidCount++;
                if (invalidSamples.count < 8) [invalidSamples addObject:name];
                continue;
            }

            NSString *normalizedName = name.lowercaseString;
            if ([seenNames containsObject:normalizedName]) {
                duplicateCount++;
                if (duplicateSamples.count < 8) [duplicateSamples addObject:name];
            } else {
                [seenNames addObject:normalizedName];
            }

            int fileDescriptor = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW);
            if (fileDescriptor < 0) {
                skippedLinks++;
                continue;
            }
            unsigned char signature[4] = {0, 0, 0, 0};
            ssize_t bytesRead = read(fileDescriptor, signature, sizeof(signature));
            close(fileDescriptor);

            BOOL isZipHeader = bytesRead == 4 && signature[0] == 0x50 && signature[1] == 0x4b &&
                ((signature[2] == 0x03 && signature[3] == 0x04) ||
                 (signature[2] == 0x05 && signature[3] == 0x06) ||
                 (signature[2] == 0x07 && signature[3] == 0x08));
            if (!isZipHeader) {
                invalidCount++;
                if (invalidSamples.count < 8 && ![invalidSamples containsObject:name]) {
                    [invalidSamples addObject:name];
                }
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherDiagnosticsViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (listingError) {
                [strongSelf showDiagnosticsError:listingError.localizedDescription ?: @"Không thể đọc thư mục Mods."];
                return;
            }

            NSMutableString *message = [NSMutableString new];
            if (!folderAvailable || names.count == 0) {
                [message appendString:@"Chưa có thư mục Mods hoặc thư mục đang trống. Chưa có file JAR nào để kiểm tra."];
            } else {
                [message appendFormat:@"Đã quét %lu file JAR.\n", (unsigned long)MIN(jarCount, (NSUInteger)500)];
                [message appendFormat:@"File JAR rỗng hoặc có header ZIP lỗi: %lu\n", (unsigned long)invalidCount];
                [message appendFormat:@"Tên file trùng (không phân biệt hoa/thường): %lu\n", (unsigned long)duplicateCount];
                [message appendFormat:@"Liên kết/file không an toàn đã bỏ qua: %lu", (unsigned long)skippedLinks];
                if (truncated) [message appendString:@"\nĐã dừng ở giới hạn 500 file để tránh quét quá lâu."];
                if (invalidSamples.count > 0) {
                    [message appendFormat:@"\n\nFile cần kiểm tra:\n%@", [invalidSamples componentsJoinedByString:@"\n"]];
                }
                if (duplicateSamples.count > 0) {
                    [message appendFormat:@"\n\nTên trùng:\n%@", [duplicateSamples componentsJoinedByString:@"\n"]];
                }
            }
            [message appendString:@"\n\nĐây là kiểm tra chữ ký ZIP và tên file, không phải xác minh metadata hay tương thích mod. Không file nào bị sửa hoặc xóa."];
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"Kiểm tra Mods"
                message:message
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"Mở thư mục Mods"
                style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *action) {
                    [strongSelf openModsFolder];
                }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"Đóng"
                style:UIAlertActionStyleCancel handler:nil]];
            [strongSelf presentViewController:alert animated:YES completion:nil];
        });
    });
}

- (void)analyzeLatestLog {
    if (self.analyzeItem.enabled == NO) return;
    NSDictionary *entry = nil;
    for (NSDictionary *candidate in self.logEntries) {
        NSString *candidatePath = [candidate[@"path"] isKindOfClass:NSString.class] ? candidate[@"path"] : nil;
        if (![candidatePath.pathExtension.lowercaseString isEqualToString:@"gz"]) {
            entry = candidate;
            break;
        }
    }
    BOOL isCrashReport = NO;
    if (!entry) {
        entry = self.crashEntries.firstObject;
        isCrashReport = entry != nil;
    }

    NSString *path = [entry[@"path"] isKindOfClass:NSString.class] ? [entry[@"path"] copy] : nil;
    NSString *gameRoot = [self.gameDirectory copy];
    if (path.length == 0 || ![ZLauncherGameDataUtils isPath:path insideDirectory:gameRoot]) {
        [self showDiagnosticsError:@"Không tìm thấy nhật ký hoặc crash report hợp lệ trong installation đang chọn."];
        return;
    }

    if (self.pendingExitInfo) {
        self.lastExitCode = [self.pendingExitInfo[@"exitCode"] integerValue];
        self.hasRecentExitCode = YES;
        self.pendingExitInfo = nil;
    }

    self.analyzeItem.enabled = NO;
    self.analyzeItem.title = @"Đang đọc…";
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *readError = nil;
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:&readError];
        unsigned long long fileSize = [attributes[NSFileSize] unsignedLongLongValue];
        NSData *data = nil;
        if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
            fileSize == 0 || fileSize > 25ULL * 1024ULL * 1024ULL) {
            readError = [NSError errorWithDomain:@"ZLauncherCrashAnalyzer" code:1
                userInfo:@{NSLocalizedDescriptionKey:@"Nhật ký rỗng, không khả dụng hoặc vượt giới hạn 25 MB."}];
        } else {
            NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
            if (!handle) {
                readError = [NSError errorWithDomain:@"ZLauncherCrashAnalyzer" code:2
                    userInfo:@{NSLocalizedDescriptionKey:@"Không thể mở file nhật ký."}];
            } else {
                @try {
                    const unsigned long long maximumReadBytes = 5ULL * 1024ULL * 1024ULL;
                    if (fileSize > maximumReadBytes) [handle seekToFileOffset:fileSize - maximumReadBytes];
                    data = [handle readDataToEndOfFile];
                } @catch (NSException *exception) {
                    readError = [NSError errorWithDomain:@"ZLauncherCrashAnalyzer" code:3
                        userInfo:@{NSLocalizedDescriptionKey:exception.reason ?: @"Lỗi khi đọc nhật ký."}];
                } @finally {
                    [handle closeFile];
                }
            }
        }

        NSString *logText = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        if (logText.length == 0 && data.length > 0) {
            logText = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        }
        if (logText.length == 0 && readError == nil) {
            readError = [NSError errorWithDomain:@"ZLauncherCrashAnalyzer" code:4
                userInfo:@{NSLocalizedDescriptionKey:@"File nhật ký không phải văn bản đọc được."}];
        }

        LauncherDiagnosticsViewController *strongSelf = weakSelf;
        NSDictionary *diagnosis = (logText.length > 0 && strongSelf)
            ? [strongSelf diagnosisForLogText:logText] : nil;

        dispatch_async(dispatch_get_main_queue(), ^{
            LauncherDiagnosticsViewController *owner = weakSelf;
            if (!owner) return;
            owner.analyzeItem.enabled = YES;
            owner.analyzeItem.title = @"Phân tích";
            if (readError || diagnosis == nil) {
                [owner showDiagnosticsError:readError.localizedDescription ?: @"Không thể phân tích nhật ký."];
                return;
            }
            [owner presentDiagnosis:diagnosis logPath:path crashReport:isCrashReport];
        });
    });
}

- (void)presentDiagnosis:(NSDictionary *)diagnosis
                 logPath:(NSString *)path
            crashReport:(BOOL)isCrashReport {
    NSMutableString *message = [NSMutableString stringWithFormat:@"%@\n\n%@\n\nĐộ tin cậy của dấu hiệu: %@.",
        diagnosis[@"title"] ?: @"Chưa xác định",
        diagnosis[@"detail"] ?: @"",
        diagnosis[@"confidence"] ?: @"Thấp"];
    if (self.hasRecentExitCode) {
        [message appendFormat:@"\n\nMã thoát của lần chạy vừa rồi: %ld.", (long)self.lastExitCode];
        self.hasRecentExitCode = NO;
    }
    NSString *rootCause = [diagnosis[@"rootCause"] isKindOfClass:NSString.class] ? diagnosis[@"rootCause"] : nil;
    if (rootCause.length > 0) [message appendFormat:@"\n\nDòng đáng chú ý:\n%@", rootCause];
    [message appendString:@"\n\nĐây là phân tích heuristic từ log, không phải kết luận tuyệt đối. Hãy giữ file log gốc trước khi thay đổi mod hoặc renderer."];

    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Z Launcher · Phân tích crash"
        message:message
        preferredStyle:UIAlertControllerStyleAlert];

    NSString *action = [diagnosis[@"action"] isKindOfClass:NSString.class] ? diagnosis[@"action"] : @"";
    NSString *actionTitle = nil;
    if ([action isEqualToString:@"mods"]) actionTitle = @"Mở thư mục Mods";
    else if ([action isEqualToString:@"renderer"]) actionTitle = @"Mở cài đặt Renderer";
    else if ([action isEqualToString:@"java"]) actionTitle = @"Quản lý Java";
    if (actionTitle.length > 0) {
        [alert addAction:[UIAlertAction actionWithTitle:actionTitle
            style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *selectedAction) {
                [self openSuggestedDiagnosticAction:action];
            }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Mở nhật ký"
        style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *selectedAction) {
            LauncherLogViewerViewController *viewer = [[LauncherLogViewerViewController alloc]
                initWithFilePath:path
                        gameRoot:self.gameDirectory
                   isCrashReport:isCrashReport];
            [self.navigationController pushViewController:viewer animated:YES];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Đóng"
        style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}


    NSDictionary *entry = nil;
    for (NSDictionary *candidate in self.logEntries) {
        NSString *path = [candidate[@"path"] isKindOfClass:NSString.class] ? candidate[@"path"] : nil;
        if (![path.pathExtension.lowercaseString isEqualToString:@"gz"]) {
            entry = candidate;
            break;
        }
    }
    if (!entry) entry = self.crashEntries.firstObject;
    NSString *path = [entry[@"path"] isKindOfClass:NSString.class] ? entry[@"path"] : nil;
    if (path.length == 0 || ![ZLauncherGameDataUtils isPath:path insideDirectory:self.gameDirectory]) {
        [self showDiagnosticsError:@"No readable game log or crash report was found for this installation."];
        return;
    }

    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    unsigned long long fileSize = [attributes[NSFileSize] unsignedLongLongValue];
    if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular] ||
        fileSize == 0 || fileSize > 25ULL * 1024ULL * 1024ULL) {
        [self showDiagnosticsError:@"The latest log is empty, unavailable, or exceeds the 25 MB analysis limit."];
        return;
    }

    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) {
        [self showDiagnosticsError:@"Z Launcher could not open the latest log for analysis."];
        return;
    }
    const unsigned long long maximumReadBytes = 5ULL * 1024ULL * 1024ULL;
    if (fileSize > maximumReadBytes) [handle seekToFileOffset:fileSize - maximumReadBytes];
    NSData *data = [handle readDataToEndOfFile];
    [handle closeFile];
    NSString *logText = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (logText.length == 0) {
        [self showDiagnosticsError:@"The latest log is not readable UTF-8 text. Share the original file for manual review."];
        return;
    }
    NSString *lower = logText.lowercaseString;
    NSMutableArray<NSString *> *findings = [NSMutableArray array];

    if ([lower containsString:@"outofmemoryerror"] ||
        [lower containsString:@"java heap space"] ||
        [lower containsString:@"could not reserve enough space for object heap"]) {
        [findings addObject:@"Memory allocation: the log contains an out-of-memory marker. A smaller heap, fewer loaded mods, or more available device memory may help. Increasing the heap is not always safer on iOS."];
    }
    if ([lower containsString:@"unsupportedclassversionerror"] ||
        [lower containsString:@"class file version"]) {
        [findings addObject:@"Java compatibility: a class-version marker was found. Check that the selected Java runtime meets the Minecraft or mod loader requirement."];
    }
    if ([lower containsString:@"noclassdeffounderror"] ||
        [lower containsString:@"classnotfoundexception"]) {
        [findings addObject:@"Missing class or dependency: a required Java class could not be loaded. Check the mod loader, required libraries, and whether the mod matches this Minecraft version."];
    }
    if ([lower containsString:@"mixinapplyerror"] ||
        [lower containsString:@"mixin apply failed"] ||
        [lower containsString:@"modloadingexception"] ||
        [lower containsString:@"failed to load mod"]) {
        [findings addObject:@"Mod or loader initialization: the log contains a mod-loading or Mixin failure. Review the first reported mod and its required dependencies before removing anything."];
    }
    if ([lower containsString:@"glfwerror"] ||
        [lower containsString:@"failed to create window"] ||
        [lower containsString:@"sdl_init"] ||
        [lower containsString:@"vk_error"]) {
        [findings addObject:@"Graphics or window initialization: the log contains a GLFW, SDL, or Vulkan marker. Check the selected renderer/backend against this Minecraft version before changing multiple graphics settings."];
    }
    if ([lower containsString:@"exc_bad_access"] ||
        [lower containsString:@"sigsegv"] ||
        [lower containsString:@"segmentation fault"]) {
        [findings addObject:@"Native crash: the log contains a low-level process failure. The marker alone cannot identify the faulty renderer, library, or mod. Keep the full log and compare against a known-good configuration."];
    }
    if ([lower containsString:@"checksum mismatch"] ||
        [lower containsString:@"integrity verification failed"] ||
        [lower containsString:@"failed to download"]) {
        [findings addObject:@"Download or file integrity: a download/checksum failure was recorded. Retry the affected download and keep the existing installed file until the replacement verifies."];
    }

    NSMutableString *message = [NSMutableString string];
    if (findings.count == 0) {
        [message appendString:@"No common failure marker was recognized in the latest part of this log. That does not prove the log is clean. Open the log viewer and inspect the first error above the final crash summary."];
    } else {
        for (NSUInteger index = 0; index < MIN(findings.count, 4); index++) {
            [message appendFormat:@"• %@%@", findings[index], index + 1 < MIN(findings.count, 4) ? @"\n\n" : @""];
        }
        [message appendString:@"\n\nThese are possible causes inferred from log text, not a guaranteed diagnosis. Check the surrounding lines before changing your installation."];
    }

    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Crash Detective"
        message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Open log" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        LauncherLogViewerViewController *viewer = [[LauncherLogViewerViewController alloc]
            initWithFilePath:path
                    gameRoot:self.gameDirectory
               isCrashReport:[self.crashEntries containsObject:entry]];
        [self.navigationController pushViewController:viewer animated:YES];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)shareDiagnosticReport {
    NSDictionary *profile = [PLProfiles.current selectedProfile] ?: @{};
    NSString *profileName = [PLProfiles.current.selectedProfileName isKindOfClass:NSString.class]
        ? PLProfiles.current.selectedProfileName : @"Unknown";
    NSString *version = [profile[@"lastVersionId"] isKindOfClass:NSString.class]
        ? profile[@"lastVersionId"] : @"Unknown";
    id rendererValue = [PLProfiles resolveKeyForCurrentProfile:@"renderer"];
    NSString *renderer = [rendererValue isKindOfClass:NSString.class] ? rendererValue : @"Default";
    id javaValue = [PLProfiles resolveKeyForCurrentProfile:@"javaVersion"];
    NSString *javaVersion = [javaValue isKindOfClass:NSString.class] ? javaValue :
        ([javaValue respondsToSelector:@selector(stringValue)] ? [javaValue stringValue] : [javaValue description]);
    if (javaVersion.length == 0 || [javaVersion isEqualToString:@"0"]) javaVersion = @"Auto";

    NSDictionary *info = NSBundle.mainBundle.infoDictionary ?: @{};
    NSString *shortVersion = info[@"CFBundleShortVersionString"] ?: @"Unknown";
    NSString *buildVersion = info[@"CFBundleVersion"] ?: @"Unknown";
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *osVersion = [NSString stringWithFormat:@"%@ %ld.%ld.%ld",
        UIDevice.currentDevice.systemName, (long)os.majorVersion, (long)os.minorVersion, (long)os.patchVersion];

    NSArray<NSString *> *lines = @[
        @"Z Launcher Diagnostic Report",
        [NSString stringWithFormat:@"Created: %@", [[NSISO8601DateFormatter new] stringFromDate:NSDate.date]],
        [NSString stringWithFormat:@"Device model: %@", UIDevice.currentDevice.model ?: @"Unknown"],
        [NSString stringWithFormat:@"OS: %@", osVersion],
        [NSString stringWithFormat:@"App version: %@ (%@)", shortVersion, buildVersion],
        [NSString stringWithFormat:@"Installation: %@", profileName],
        [NSString stringWithFormat:@"Minecraft version: %@", version],
        [NSString stringWithFormat:@"Renderer: %@", renderer],
        [NSString stringWithFormat:@"Java selection: %@", javaVersion ?: @"Auto"],
        [NSString stringWithFormat:@"JIT enabled: %@", isJITEnabled(false) ? @"Yes" : @"No"],
        [NSString stringWithFormat:@"Physical memory: %@", [NSByteCountFormatter stringFromByteCount:(long long)NSProcessInfo.processInfo.physicalMemory countStyle:NSByteCountFormatterCountStyleMemory]],
        [NSString stringWithFormat:@"Game data available: %@", self.gameDirectory.length > 0 ? @"Yes" : @"No"],
        @"",
        @"Privacy: This report intentionally excludes account names, Microsoft/Xbox tokens, passwords, and full filesystem paths."
    ];
    NSString *report = [lines componentsJoinedByString:@"\n"];

    NSString *fileName = [NSString stringWithFormat:@"ZLauncher-Diagnostics-%@.txt",
        [[NSUUID UUID].UUIDString substringToIndex:8]];
    NSString *reportPath = [NSTemporaryDirectory() stringByAppendingPathComponent:fileName];
    NSError *writeError = nil;
    if (![report writeToFile:reportPath atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        [self showDiagnosticsError:writeError.localizedDescription ?: @"Unable to create the diagnostic report."];
        return;
    }

    UIActivityViewController *activity = [[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:reportPath]]
        applicationActivities:nil];
    activity.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)showDiagnosticsError:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Diagnostics"
                                                                   message:message ?: @"The requested file is unavailable."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
