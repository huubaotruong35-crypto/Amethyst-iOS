#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^ZLauncherBackgroundDownloadCompletion)(
    NSURL * _Nullable downloadedFileURL,
    NSHTTPURLResponse * _Nullable response,
    NSError * _Nullable error
);

@interface ZLauncherBackgroundDownloadManager : NSObject <NSURLSessionDownloadDelegate, NSURLSessionTaskDelegate>

+ (instancetype)sharedManager;

+ (NSString *)sessionIdentifier;

- (void)downloadURL:(NSURL *)url
        identifier:(NSString *)identifier
          metadata:(NSDictionary<NSString *, id> *)metadata
        completion:(ZLauncherBackgroundDownloadCompletion)completion;

- (void)downloadURL:(NSURL *)url
            headers:(NSDictionary<NSString *, NSString *> *)headers
        identifier:(NSString *)identifier
          metadata:(NSDictionary<NSString *, id> *)metadata
        completion:(ZLauncherBackgroundDownloadCompletion)completion;

- (void)cancelDownloadWithIdentifier:(NSString *)identifier;

- (void)removeDownloadRecordForIdentifier:(NSString *)identifier;

- (nullable NSDictionary<NSString *, id> *)downloadRecordForIdentifier:(NSString *)identifier;

- (void)handleEventsForBackgroundURLSession:(NSString *)identifier
                          completionHandler:(void (^)(void))completionHandler;

@end

NS_ASSUME_NONNULL_END
