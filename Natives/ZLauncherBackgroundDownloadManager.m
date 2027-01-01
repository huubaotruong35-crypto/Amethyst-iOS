#import "ZLauncherBackgroundDownloadManager.h"
#include <errno.h>
#include <sys/stat.h>

static NSString * const ZLBackgroundDownloadRecordPrefix = @"zlauncher.background-download.record.";
static NSString * const ZLBackgroundDownloadDirectoryName = @"ZLauncherBackgroundDownloads";
static NSString * const ZLBackgroundDownloadErrorDomain = @"ZLauncherBackgroundDownloadError";

@interface ZLauncherBackgroundDownloadManager ()
@property(nonatomic, strong) NSURLSession *session;
@property(nonatomic, strong) NSOperationQueue *delegateQueue;
@property(nonatomic, strong) NSMutableDictionary<NSString *, ZLauncherBackgroundDownloadCompletion> *completionHandlers;
@property(nonatomic, copy) void (^backgroundEventsCompletionHandler)(void);
@property(nonatomic, strong) NSLock *stateLock;
@end

@implementation ZLauncherBackgroundDownloadManager

+ (instancetype)sharedManager {
    static ZLauncherBackgroundDownloadManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[ZLauncherBackgroundDownloadManager alloc] init];
    });
    return manager;
}

+ (NSString *)sessionIdentifier {
    return @"org.zlauncher.background-content-downloads.v1";
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _completionHandlers = [NSMutableDictionary new];
        _stateLock = [NSLock new];
        _delegateQueue = [NSOperationQueue new];
        _delegateQueue.name = @"org.zlauncher.background-download-delegates";
        _delegateQueue.maxConcurrentOperationCount = 1;
        _delegateQueue.qualityOfService = NSQualityOfServiceUtility;
    }
    return self;
}

- (NSURLSession *)session {
    @synchronized (self) {
        if (_session == nil) {
            NSURLSessionConfiguration *configuration =
                [NSURLSessionConfiguration backgroundSessionConfigurationWithIdentifier:[[self class] sessionIdentifier]];
            configuration.sessionSendsLaunchEvents = YES;
            configuration.discretionary = NO;
            configuration.waitsForConnectivity = YES;
            configuration.allowsCellularAccess = YES;
            configuration.timeoutIntervalForRequest = 86400;
            configuration.timeoutIntervalForResource = 7 * 24 * 60 * 60;
            _session = [NSURLSession sessionWithConfiguration:configuration
                                                     delegate:self
                                                delegateQueue:self.delegateQueue];
        }
        return _session;
    }
}

- (BOOL)isValidIdentifier:(NSString *)identifier {
    if (identifier.length == 0 || identifier.length > 160) return NO;
    NSCharacterSet *allowed =
        [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
    return [identifier rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
}

- (NSString *)recordKeyForIdentifier:(NSString *)identifier {
    return [ZLBackgroundDownloadRecordPrefix stringByAppendingString:identifier];
}

- (NSDictionary *)taskDescriptionForTask:(NSURLSessionTask *)task {
    if (task.taskDescription.length == 0) return nil;
    NSData *data = [task.taskDescription dataUsingEncoding:NSUTF8StringEncoding];
    id object = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![object isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *description = object;
    if (![self isValidIdentifier:description[@"identifier"]]) return nil;
    if (![description[@"metadata"] isKindOfClass:NSDictionary.class]) return nil;
    return description;
}

- (NSString *)persistentDownloadDirectoryWithError:(NSError **)error {
    NSFileManager *fileManager = NSFileManager.defaultManager;
    NSURL *supportURL = [fileManager URLForDirectory:NSApplicationSupportDirectory
                                            inDomain:NSUserDomainMask
                                   appropriateForURL:nil
                                              create:YES
                                               error:error];
    if (!supportURL) return nil;
    NSString *directory = [supportURL.path stringByAppendingPathComponent:ZLBackgroundDownloadDirectoryName];
    if (![fileManager createDirectoryAtPath:directory
                withIntermediateDirectories:YES
                                 attributes:nil
                                      error:error]) return nil;
    struct stat directoryInfo;
    if (lstat(directory.fileSystemRepresentation, &directoryInfo) != 0 ||
        S_ISLNK(directoryInfo.st_mode) || !S_ISDIR(directoryInfo.st_mode)) {
        if (error) *error = [NSError errorWithDomain:ZLBackgroundDownloadErrorDomain
                                                 code:EINVAL
                                             userInfo:@{NSFilePathErrorKey:directory,
                                                        NSLocalizedDescriptionKey:@"The persistent download directory is not a regular app-owned folder."}];
        return nil;
    }
    return directory;
}

- (BOOL)isManagedStagedFilePath:(NSString *)path {
    if (![path isKindOfClass:NSString.class] || path.length == 0) return NO;
    NSString *directory = [self persistentDownloadDirectoryWithError:nil];
    if (directory.length == 0) return NO;
    NSString *normalizedDirectory = directory.stringByStandardizingPath;
    NSString *normalizedPath = path.stringByStandardizingPath;
    NSString *prefix = [normalizedDirectory stringByAppendingString:@"/"];
    if (![normalizedPath hasPrefix:prefix]) return NO;

    struct stat fileInfo;
    if (lstat(normalizedPath.fileSystemRepresentation, &fileInfo) != 0 ||
        S_ISLNK(fileInfo.st_mode) || !S_ISREG(fileInfo.st_mode)) return NO;
    return YES;
}

- (void)saveRecord:(NSDictionary *)record forIdentifier:(NSString *)identifier {
    if (![self isValidIdentifier:identifier]) return;
    NSData *encoded = [NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
    if (!encoded) return;
    [[NSUserDefaults standardUserDefaults] setObject:encoded forKey:[self recordKeyForIdentifier:identifier]];
}

- (NSDictionary *)downloadRecordForIdentifier:(NSString *)identifier {
    if (![self isValidIdentifier:identifier]) return nil;
    NSData *encoded = [[NSUserDefaults standardUserDefaults] dataForKey:[self recordKeyForIdentifier:identifier]];
    id object = encoded ? [NSJSONSerialization JSONObjectWithData:encoded options:0 error:nil] : nil;
    if (![object isKindOfClass:NSDictionary.class]) return nil;
    return object;
}

- (void)removeDownloadRecordForIdentifier:(NSString *)identifier {
    if (![self isValidIdentifier:identifier]) return;
    NSDictionary *record = [self downloadRecordForIdentifier:identifier];
    NSString *path = [record[@"filePath"] isKindOfClass:NSString.class] ? record[@"filePath"] : nil;
    if (path.length > 0 && [self isManagedStagedFilePath:path]) {
        NSError *removeError = nil;
        [NSFileManager.defaultManager removeItemAtPath:path error:&removeError];
        if (removeError) {
            NSLog(@"[ZLBackgroundDownload] Could not remove staged file %@: %@", path, removeError.localizedDescription);
        }
    } else if (path.length > 0) {
        NSLog(@"[ZLBackgroundDownload] Refused to remove a staged path outside the managed download folder.");
    }
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:[self recordKeyForIdentifier:identifier]];
}

- (void)invokeCompletionForIdentifier:(NSString *)identifier
                               record:(NSDictionary *)record
                                error:(NSError *)transportError {
    [self.stateLock lock];
    ZLauncherBackgroundDownloadCompletion completion = self.completionHandlers[identifier];
    [self.completionHandlers removeObjectForKey:identifier];
    [self.stateLock unlock];
    if (!completion) return;

    NSString *status = record[@"status"];
    if (transportError || ![status isEqualToString:@"completed"]) {
        NSString *message = transportError.localizedDescription ?: record[@"error"] ?: @"The background download did not complete.";
        NSInteger code = transportError.code ?: [record[@"statusCode"] integerValue];
        NSError *error = transportError ?: [NSError errorWithDomain:ZLBackgroundDownloadErrorDomain
                                                                 code:code
                                                             userInfo:@{NSLocalizedDescriptionKey:message}];
        completion(nil, nil, error);
        return;
    }

    NSString *filePath = record[@"filePath"];
    NSString *responseURL = record[@"responseURL"];
    NSInteger statusCode = [record[@"statusCode"] integerValue];
    NSURL *fileURL = [filePath isKindOfClass:NSString.class] ? [NSURL fileURLWithPath:filePath] : nil;
    NSURL *url = [responseURL isKindOfClass:NSString.class] ? [NSURL URLWithString:responseURL] : nil;
    NSDictionary *attributes = fileURL && [self isManagedStagedFilePath:fileURL.path]
        ? [NSFileManager.defaultManager attributesOfItemAtPath:fileURL.path error:nil] : nil;
    if (!fileURL || !url || attributes == nil ||
        statusCode < 200 || statusCode >= 300 ||
        ![url.scheme.lowercaseString isEqualToString:@"https"] ||
        [attributes[NSFileSize] unsignedLongLongValue] == 0) {
        NSError *error = [NSError errorWithDomain:ZLBackgroundDownloadErrorDomain
                                             code:statusCode
                                         userInfo:@{NSLocalizedDescriptionKey:@"The saved background download is missing or failed response validation."}];
        completion(nil, nil, error);
        return;
    }

    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:url
                                                              statusCode:statusCode
                                                             HTTPVersion:@"HTTP/1.1"
                                                            headerFields:nil];
    completion(fileURL, response, nil);
}

- (void)downloadURL:(NSURL *)url
        identifier:(NSString *)identifier
          metadata:(NSDictionary<NSString *,id> *)metadata
        completion:(ZLauncherBackgroundDownloadCompletion)completion {
    [self downloadURL:url headers:@{} identifier:identifier metadata:metadata completion:completion];
}

- (void)downloadURL:(NSURL *)url
            headers:(NSDictionary<NSString *,NSString *> *)headers
        identifier:(NSString *)identifier
          metadata:(NSDictionary<NSString *,id> *)metadata
        completion:(ZLauncherBackgroundDownloadCompletion)completion {
    NSDictionary *safeHeaders = [headers isKindOfClass:NSDictionary.class] ? headers : @{};
    for (id rawName in safeHeaders) {
        NSString *name = [rawName isKindOfClass:NSString.class] ? rawName : @"";
        NSString *value = [safeHeaders[rawName] isKindOfClass:NSString.class] ? safeHeaders[rawName] : @"";
        if (![name.lowercaseString isEqualToString:@"x-api-key"] || value.length == 0 || value.length > 512) {
            NSError *error = [NSError errorWithDomain:ZLBackgroundDownloadErrorDomain
                                                 code:EINVAL
                                             userInfo:@{NSLocalizedDescriptionKey:@"The background download contains an unsupported or invalid request header."}];
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, nil, error); });
            return;
        }
    }
    if (![self isValidIdentifier:identifier] ||
        ![url.scheme.lowercaseString isEqualToString:@"https"] ||
        ![metadata isKindOfClass:NSDictionary.class] ||
        ![NSJSONSerialization isValidJSONObject:metadata]) {
        NSError *error = [NSError errorWithDomain:ZLBackgroundDownloadErrorDomain
                                             code:EINVAL
                                         userInfo:@{NSLocalizedDescriptionKey:@"The background download request is invalid. HTTPS and JSON-safe task metadata are required."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, nil, error); });
        return;
    }

    [self.stateLock lock];
    if (completion) self.completionHandlers[identifier] = [completion copy];
    [self.stateLock unlock];

    NSDictionary *existingRecord = [self downloadRecordForIdentifier:identifier];
    if ([existingRecord[@"status"] isEqualToString:@"completed"]) {
        NSString *savedPath = [existingRecord[@"filePath"] isKindOfClass:NSString.class] ? existingRecord[@"filePath"] : nil;
        if (savedPath.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:savedPath]) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                [self invokeCompletionForIdentifier:identifier record:existingRecord error:nil];
            });
            return;
        }
        [self removeDownloadRecordForIdentifier:identifier];
    } else if ([existingRecord[@"status"] isEqualToString:@"failed"]) {
        [self removeDownloadRecordForIdentifier:identifier];
    }

    NSURLSession *session = self.session;
    [session getAllTasksWithCompletionHandler:^(NSArray<__kindof NSURLSessionTask *> *tasks) {
        for (NSURLSessionTask *existingTask in tasks) {
            NSDictionary *description = [self taskDescriptionForTask:existingTask];
            if ([description[@"identifier"] isEqualToString:identifier]) {
                if (existingTask.state == NSURLSessionTaskStateSuspended) [existingTask resume];
                return;
            }
        }

        NSDictionary *taskDescription = @{@"identifier":identifier, @"metadata":metadata};
        NSData *descriptionData = [NSJSONSerialization dataWithJSONObject:taskDescription options:0 error:nil];
        NSString *descriptionString = descriptionData
            ? [[NSString alloc] initWithData:descriptionData encoding:NSUTF8StringEncoding] : nil;
        if (descriptionString.length == 0) {
            NSError *error = [NSError errorWithDomain:ZLBackgroundDownloadErrorDomain
                                                 code:EINVAL
                                             userInfo:@{NSLocalizedDescriptionKey:@"Could not encode the background download metadata."}];
            [self invokeCompletionForIdentifier:identifier record:@{} error:error];
            return;
        }

        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                               cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                           timeoutInterval:86400.0];
        for (NSString *name in safeHeaders) [request setValue:safeHeaders[name] forHTTPHeaderField:name];
        NSURLSessionDownloadTask *task = [session downloadTaskWithRequest:request];
        task.taskDescription = descriptionString;
        [task resume];
    }];
}

- (void)cancelDownloadWithIdentifier:(NSString *)identifier {
    if (![self isValidIdentifier:identifier]) return;
    [self.session getAllTasksWithCompletionHandler:^(NSArray<__kindof NSURLSessionTask *> *tasks) {
        BOOL found = NO;
        for (NSURLSessionTask *task in tasks) {
            NSDictionary *description = [self taskDescriptionForTask:task];
            if ([description[@"identifier"] isEqualToString:identifier]) {
                found = YES;
                [task cancel];
            }
        }
        if (!found) [self removeDownloadRecordForIdentifier:identifier];
    }];
}

- (void)handleEventsForBackgroundURLSession:(NSString *)identifier
                          completionHandler:(void (^)(void))completionHandler {
    if (![identifier isEqualToString:[[self class] sessionIdentifier]]) {
        if (completionHandler) dispatch_async(dispatch_get_main_queue(), completionHandler);
        return;
    }
    self.backgroundEventsCompletionHandler = [completionHandler copy];
    // Accessing the session reattaches its delegate to the system-managed transfer.
    (void)self.session;
}

#pragma mark - NSURLSessionDownloadDelegate

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
 didFinishDownloadingToURL:(NSURL *)location {
    NSDictionary *description = [self taskDescriptionForTask:downloadTask];
    NSString *identifier = description[@"identifier"];
    if (![self isValidIdentifier:identifier]) return;

    NSHTTPURLResponse *response = [downloadTask.response isKindOfClass:NSHTTPURLResponse.class]
        ? (NSHTTPURLResponse *)downloadTask.response : nil;
    BOOL validResponse = response != nil &&
        response.statusCode >= 200 && response.statusCode < 300 &&
        [response.URL.scheme.lowercaseString isEqualToString:@"https"];
    if (!validResponse) {
        [self saveRecord:@{@"status":@"failed",
                           @"error":@"The server returned an invalid HTTPS response.",
                           @"statusCode":@(response.statusCode),
                           @"metadata":description[@"metadata"] ?: @{}} forIdentifier:identifier];
        return;
    }

    NSError *directoryError = nil;
    NSString *directory = [self persistentDownloadDirectoryWithError:&directoryError];
    if (directory.length == 0) {
        [self saveRecord:@{@"status":@"failed",
                           @"error":directoryError.localizedDescription ?: @"Could not prepare persistent download storage.",
                           @"metadata":description[@"metadata"] ?: @{}} forIdentifier:identifier];
        return;
    }

    NSString *destination = [directory stringByAppendingPathComponent:
        [NSString stringWithFormat:@"%@.download", identifier]];
    NSFileManager *fileManager = NSFileManager.defaultManager;
    [fileManager removeItemAtPath:destination error:nil];
    NSError *copyError = nil;
    if (![fileManager copyItemAtURL:location toURL:[NSURL fileURLWithPath:destination] error:&copyError]) {
        [self saveRecord:@{@"status":@"failed",
                           @"error":copyError.localizedDescription ?: @"Could not save the completed download.",
                           @"metadata":description[@"metadata"] ?: @{}} forIdentifier:identifier];
        return;
    }

    NSDictionary *attributes = [fileManager attributesOfItemAtPath:destination error:nil];
    unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
    if (size == 0) {
        [fileManager removeItemAtPath:destination error:nil];
        [self saveRecord:@{@"status":@"failed",
                           @"error":@"The downloaded file is empty.",
                           @"metadata":description[@"metadata"] ?: @{}} forIdentifier:identifier];
        return;
    }

    [self saveRecord:@{@"status":@"completed",
                       @"filePath":destination,
                       @"responseURL":response.URL.absoluteString ?: @"",
                       @"statusCode":@(response.statusCode),
                       @"expectedContentLength":@(response.expectedContentLength),
                       @"metadata":description[@"metadata"] ?: @{}} forIdentifier:identifier];
}

#pragma mark - NSURLSessionTaskDelegate

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
 didCompleteWithError:(NSError *)error {
    NSDictionary *description = [self taskDescriptionForTask:task];
    NSString *identifier = description[@"identifier"];
    if (![self isValidIdentifier:identifier]) return;

    NSDictionary *record = [self downloadRecordForIdentifier:identifier];
    if (error != nil) {
        NSHTTPURLResponse *httpResponse = [task.response isKindOfClass:NSHTTPURLResponse.class]
            ? (NSHTTPURLResponse *)task.response : nil;
        [self saveRecord:@{@"status":@"failed",
                           @"error":error.localizedDescription ?: @"The background transfer failed.",
                           @"statusCode":@(httpResponse.statusCode),
                           @"metadata":description[@"metadata"] ?: @{}} forIdentifier:identifier];
        record = [self downloadRecordForIdentifier:identifier];
    } else if (![record[@"status"] isEqualToString:@"completed"]) {
        [self saveRecord:@{@"status":@"failed",
                           @"error":@"The background transfer ended without a completed download file.",
                           @"metadata":description[@"metadata"] ?: @{}} forIdentifier:identifier];
        record = [self downloadRecordForIdentifier:identifier];
    }

    [self invokeCompletionForIdentifier:identifier record:record ?: @{} error:nil];
}

- (void)URLSessionDidFinishEventsForBackgroundURLSession:(NSURLSession *)session {
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^completionHandler)(void) = self.backgroundEventsCompletionHandler;
        self.backgroundEventsCompletionHandler = nil;
        if (completionHandler) completionHandler();
    });
}

@end
