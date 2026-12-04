#import "YTLMediaFeatures.h"
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

@interface YTLSponsorState : NSObject
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic, strong) NSURLSessionDataTask *request;
@property (nonatomic, copy) NSArray<NSArray<NSNumber *> *> *segments;
@property (nonatomic) NSTimeInterval nextRequest;
@property (nonatomic) NSTimeInterval nextSeek;
@end

@implementation YTLSponsorState
@end

static BOOL YTLValidVideoID(NSString *videoID) {
    if (videoID.length != 11) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    return [videoID rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
}

static NSArray<NSArray<NSNumber *> *> *YTLSponsorSegments(NSData *data, NSString *videoID) {
    id payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![payload isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *ranges = [NSMutableArray array];
    for (id result in payload) {
        if (![result isKindOfClass:NSDictionary.class] || ![videoID isEqual:result[@"videoID"]]) continue;
        id segments = result[@"segments"];
        if (![segments isKindOfClass:NSArray.class]) continue;
        for (id entry in segments) {
            if (![entry isKindOfClass:NSDictionary.class] || ![@"sponsor" isEqual:entry[@"category"]] ||
                ![@"skip" isEqual:entry[@"actionType"]]) continue;
            id range = entry[@"segment"];
            if (![range isKindOfClass:NSArray.class] || [range count] != 2) continue;
            if (![range[0] isKindOfClass:NSNumber.class] || ![range[1] isKindOfClass:NSNumber.class]) continue;
            double start = [range[0] doubleValue];
            double end = [range[1] doubleValue];
            if (isfinite(start) && isfinite(end) && start >= 0 && end > start) [ranges addObject:range];
        }
    }
    return ranges;
}

static void YTLFetchSponsorSegments(YTLSponsorState *state, NSTimeInterval now) {
    NSString *videoID = state.videoID;
    NSData *bytes = [videoID dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, hash);
    NSURLComponents *endpoint = [NSURLComponents componentsWithString:@"https://sponsor.ajay.app"];
    endpoint.path = [NSString stringWithFormat:@"/api/skipSegments/%02x%02x", hash[0], hash[1]];
    endpoint.queryItems = @[[NSURLQueryItem queryItemWithName:@"categories" value:@"[\"sponsor\"]"]];
    state.nextRequest = now + 60;
    __weak YTLSponsorState *weakState = state;
    state.request = [NSURLSession.sharedSession dataTaskWithURL:endpoint.URL completionHandler:
        ^(NSData *data, NSURLResponse *response, NSError *error) {
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            NSArray *segments = nil;
            if (status == 404) segments = @[];
            if (!error && status == 200 && data.length) segments = YTLSponsorSegments(data, videoID);
            dispatch_async(dispatch_get_main_queue(), ^{
                YTLSponsorState *target = weakState;
                target.request = nil;
                target.segments = segments;
            });
        }];
    [state.request resume];
}

void YTLSkipSponsorSegment(id player, NSString *videoID, NSTimeInterval time,
                           NSTimeInterval duration, void (^seek)(NSTimeInterval)) {
    if (!YTLValidVideoID(videoID) || !isfinite(time) || !isfinite(duration) || duration <= 0) return;
    static char stateKey;
    YTLSponsorState *state = objc_getAssociatedObject(player, &stateKey);
    if (![state.videoID isEqualToString:videoID]) {
        [state.request cancel];
        state = [YTLSponsorState new];
        state.videoID = videoID;
        objc_setAssociatedObject(player, &stateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!state.segments && !state.request && now >= state.nextRequest) YTLFetchSponsorSegments(state, now);
    if (now < state.nextSeek) return;

    NSTimeInterval destination = time;
    for (NSArray<NSNumber *> *range in state.segments) {
        double end = range[1].doubleValue;
        if (time >= range[0].doubleValue && end <= duration + 0.5) destination = MAX(destination, end);
    }
    if (destination - time > 0.15) {
        state.nextSeek = now + 1;
        seek(MIN(destination + 0.05, duration));
    }
}

id YTLMediaObjectProperty(id object, SEL getter) {
    @try {
        if (![object respondsToSelector:getter]) return nil;
        Method method = class_getInstanceMethod(object_getClass(object), getter);
        if (!method || method_getNumberOfArguments(method) != 2) return nil;
        char returnType[8] = {0};
        method_getReturnType(method, returnType, sizeof(returnType));
        if (returnType[0] != '@') return nil;
        return ((id (*)(id, SEL))objc_msgSend)(object, getter);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

NSArray *YTLPlaybackSourcesForVideo(NSArray *responses, NSString *videoID) {
    if (!YTLValidVideoID(videoID)) return @[];
    NSMutableArray *sources = [NSMutableArray array];
    for (id response in responses) {
        id data = YTLMediaObjectProperty(response, @selector(playerData)) ?: response;
        id details = YTLMediaObjectProperty(data, @selector(videoDetails));
        id candidateID = YTLMediaObjectProperty(details, @selector(videoId)) ?:
            YTLMediaObjectProperty(details, @selector(videoID)) ?:
            YTLMediaObjectProperty(data, @selector(videoId)) ?:
            YTLMediaObjectProperty(data, @selector(videoID)) ?:
            YTLMediaObjectProperty(response, @selector(videoId)) ?:
            YTLMediaObjectProperty(response, @selector(videoID));
        if (![videoID isEqual:candidateID]) continue;
        if ([sources indexOfObjectIdenticalTo:data] == NSNotFound) [sources addObject:data];
        if (response != data && [sources indexOfObjectIdenticalTo:response] == NSNotFound &&
            YTLMediaObjectProperty(response, @selector(streamingData))) [sources addObject:response];
    }
    return sources;
}

static NSURL *YTLDirectMediaURL(id value) {
    NSURL *url = [value isKindOfClass:NSString.class] ? [NSURL URLWithString:value] : value;
    if (![url isKindOfClass:NSURL.class]) return nil;
    NSString *host = url.host.lowercaseString;
    if (![url.scheme.lowercaseString isEqualToString:@"https"] || url.user || url.password ||
        (url.port && url.port.integerValue != 443) ||
        !([host isEqualToString:@"googlevideo.com"] || [host hasSuffix:@".googlevideo.com"])) return nil;
    return url;
}

@interface YTLDownloadStream : NSObject
@property (nonatomic, strong) NSURL *url;
@property (nonatomic) NSInteger height;
@property (nonatomic) BOOL defaultAudio;
@property (nonatomic) BOOL needsAudio;
@end

@implementation YTLDownloadStream
@end

static BOOL YTLHasDefaultAudioTrack(id format) {
    id track = YTLMediaObjectProperty(format, @selector(audioTrack));
    SEL getter = @selector(audioIsDefault);
    if (![track respondsToSelector:getter]) return NO;
    const char *returnType = [track methodSignatureForSelector:getter].methodReturnType;
    return returnType && strcmp(returnType, @encode(BOOL)) == 0 && ((BOOL (*)(id, SEL))objc_msgSend)(track, getter);
}

static void YTLCollectDownloadStreams(id formats, BOOL adaptive, NSMutableArray<YTLDownloadStream *> *muxed,
                                       NSMutableArray<YTLDownloadStream *> *video, NSMutableArray<YTLDownloadStream *> *audio) {
    if (![formats isKindOfClass:NSArray.class]) return;
    for (id format in formats) {
        id raw = YTLMediaObjectProperty(format, @selector(formatStream)) ?: format;
        NSURL *url = YTLDirectMediaURL(YTLMediaObjectProperty(format, @selector(URL))) ?:
            YTLDirectMediaURL(YTLMediaObjectProperty(raw, @selector(URL))) ?:
            YTLDirectMediaURL(YTLMediaObjectProperty(raw, @selector(url)));
        if (!url) continue;

        id rawMime = YTLMediaObjectProperty(raw, @selector(mimeType));
        NSString *mime = [rawMime isKindOfClass:NSString.class] ? [rawMime lowercaseString] : nil;
        if (!mime.length) {
            for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
                if ([item.name isEqualToString:@"mime"]) {
                    mime = item.value.lowercaseString;
                    break;
                }
            }
        }
        NSString *container = [[mime componentsSeparatedByString:@";"].firstObject
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSMutableArray<YTLDownloadStream *> *streams = nil;
        if ([container isEqualToString:@"video/mp4"]) streams = adaptive ? video : muxed;
        if (adaptive && [container isEqualToString:@"audio/mp4"]) streams = audio;
        if (!streams) continue;

        id label = YTLMediaObjectProperty(raw, @selector(qualityLabel)) ?: YTLMediaObjectProperty(format, @selector(qualityLabel));
        YTLDownloadStream *stream = [YTLDownloadStream new];
        stream.url = url;
        stream.height = [label isKindOfClass:NSString.class] ? [label integerValue] : 0;
        stream.defaultAudio = streams == audio && (YTLHasDefaultAudioTrack(format) || YTLHasDefaultAudioTrack(raw));
        stream.needsAudio = streams == video;
        [streams addObject:stream];
    }
}

NSArray<NSArray<NSURL *> *> *YTLVideoDownloadPlans(NSArray *sources) {
    NSMutableArray<YTLDownloadStream *> *muxed = [NSMutableArray array];
    NSMutableArray<YTLDownloadStream *> *video = [NSMutableArray array];
    NSMutableArray<YTLDownloadStream *> *audio = [NSMutableArray array];
    for (id source in sources) {
        id streaming = YTLMediaObjectProperty(source, @selector(streamingData));
        id raw = YTLMediaObjectProperty(streaming, @selector(streamingData)) ?: streaming;
        YTLCollectDownloadStreams(YTLMediaObjectProperty(streaming, @selector(adaptiveStreams)), YES, muxed, video, audio);
        YTLCollectDownloadStreams(YTLMediaObjectProperty(raw, @selector(formatsArray)), NO, muxed, video, audio);
        YTLCollectDownloadStreams(YTLMediaObjectProperty(raw, @selector(adaptiveFormatsArray)), YES, muxed, video, audio);
    }

    NSURL *audioURL = audio.firstObject.url;
    for (YTLDownloadStream *stream in audio) {
        if (!stream.defaultAudio) continue;
        audioURL = stream.url;
        break;
    }
    // Keep native URL order and prefer a single file at equal quality.
    NSArray *candidates = audioURL ? [muxed arrayByAddingObjectsFromArray:video] : muxed;
    candidates = [candidates sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(YTLDownloadStream *left, YTLDownloadStream *right) {
        return [@(right.height) compare:@(left.height)];
    }];
    NSMutableOrderedSet<NSArray<NSURL *> *> *plans = [NSMutableOrderedSet orderedSet];
    for (YTLDownloadStream *stream in candidates) {
        [plans addObject:stream.needsAudio ? @[stream.url, audioURL] : @[stream.url]];
    }
    return plans.array;
}

static AVAssetTrack *YTLLocalTrack(AVURLAsset *asset, AVMediaType type) {
    if (asset.hasProtectedContent) return nil;
    for (AVAssetTrack *track in [asset tracksWithMediaType:type]) {
        CMTime duration = track.timeRange.duration;
        if (track.playable && CMTIME_IS_NUMERIC(duration) && CMTimeCompare(duration, kCMTimeZero) > 0) return track;
    }
    return nil;
}

static AVAssetExportSession *YTLVideoExport(NSURL *video, NSURL *audio, NSURL *output) {
    __attribute__((objc_precise_lifetime)) AVURLAsset *videoAsset = [AVURLAsset URLAssetWithURL:video options:nil];
    __attribute__((objc_precise_lifetime)) AVURLAsset *audioAsset = [AVURLAsset URLAssetWithURL:audio options:nil];
    AVAssetTrack *videoTrack = YTLLocalTrack(videoAsset, AVMediaTypeVideo);
    AVAssetTrack *audioTrack = YTLLocalTrack(audioAsset, AVMediaTypeAudio);
    if (!videoTrack || !audioTrack) return nil;
    AVMutableComposition *composition = [AVMutableComposition composition];
    AVMutableCompositionTrack *videoOutput = [composition addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
    AVMutableCompositionTrack *audioOutput = [composition addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    CMTimeRange audioRange = audioTrack.timeRange;
    audioRange.duration = CMTimeMinimum(audioRange.duration, videoTrack.timeRange.duration);
    if (![videoOutput insertTimeRange:videoTrack.timeRange ofTrack:videoTrack atTime:kCMTimeZero error:NULL] ||
        ![audioOutput insertTimeRange:audioRange ofTrack:audioTrack atTime:kCMTimeZero error:NULL]) return nil;
    videoOutput.preferredTransform = videoTrack.preferredTransform;
    AVAssetExportSession *export = [[AVAssetExportSession alloc] initWithAsset:composition presetName:AVAssetExportPresetPassthrough];
    if (![export.supportedFileTypes containsObject:AVFileTypeMPEG4]) return nil;
    export.outputURL = output;
    export.outputFileType = AVFileTypeMPEG4;
    return export;
}

@interface YTLVideoTransfer : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) NSOperationQueue *queue;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDownloadTask *task;
@property (nonatomic, strong) AVAssetExportSession *export;
@property (nonatomic, strong) NSURL *folder;
@property (nonatomic, strong) NSURL *output;
@property (nonatomic, strong) NSURL *video;
@property (nonatomic, strong) NSURL *audio;
@property (nonatomic, copy) NSArray<NSArray<NSURL *> *> *plans;
@property (nonatomic, copy) void (^completion)(NSURL *file);
@property (nonatomic) NSUInteger nextPlan;
@property (nonatomic) BOOL fetchingAudio;
@property (nonatomic) BOOL movedDownload;
@property (nonatomic) BOOL cancelled;
@property (nonatomic) BOOL audioUnavailable;
- (void)start:(NSString *)videoID;
- (void)cancel;
@end

@implementation YTLVideoTransfer

- (void)start:(NSString *)videoID {
    if (!YTLValidVideoID(videoID)) {
        [self finish:nil];
        return;
    }
    NSFileManager *files = NSFileManager.defaultManager;
    self.folder = [files.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (![files createDirectoryAtURL:self.folder withIntermediateDirectories:NO attributes:nil error:NULL]) {
        self.folder = nil;
        [self finish:nil];
        return;
    }
    self.output = [self.folder URLByAppendingPathComponent:[NSString stringWithFormat:@"YouTube-%@.mp4", videoID]];
    self.video = [self.folder URLByAppendingPathComponent:@"video.mp4"];
    self.audio = [self.folder URLByAppendingPathComponent:@"audio.m4a"];
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.HTTPCookieStorage = nil;
    configuration.URLCredentialStorage = nil;
    self.session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:self.queue];
    [self tryNextPlan];
}

- (void)finish:(NSURL *)file {
    NSFileManager *files = NSFileManager.defaultManager;
    if (file) {
        [files removeItemAtURL:self.video error:NULL];
        [files removeItemAtURL:self.audio error:NULL];
    } else if (self.folder) {
        [files removeItemAtURL:self.folder error:NULL];
    }
    [self.session finishTasksAndInvalidate];
    self.session = nil;
    void (^completion)(NSURL *) = self.completion;
    self.completion = nil;
    if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(file); });
}

- (void)cancel {
    self.cancelled = YES;
    [self.task cancel];
    [self.export cancelExport];
}

- (void)tryNextPlan {
    while (self.audioUnavailable && self.nextPlan < self.plans.count && self.plans[self.nextPlan].count > 1) self.nextPlan++;
    if (self.cancelled || self.nextPlan == self.plans.count) {
        [self finish:nil];
        return;
    }
    for (NSURL *file in @[self.video, self.output]) [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
    self.fetchingAudio = NO;
    [self download:self.plans[self.nextPlan++].firstObject];
}

- (void)download:(NSURL *)url {
    self.movedDownload = NO;
    self.task = [self.session downloadTaskWithURL:url];
    [self.task resume];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(YTLDirectMediaURL(request.URL) ? request : nil);
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)task.response;
    if (self.cancelled || ![response isKindOfClass:NSHTTPURLResponse.class] || response.statusCode != 200 ||
        !YTLDirectMediaURL(response.URL)) return;
    NSURL *destination = self.fetchingAudio ? self.audio : self.video;
    self.movedDownload = [NSFileManager.defaultManager moveItemAtURL:location toURL:destination error:NULL];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    self.task = nil;
    if (self.cancelled) {
        [self finish:nil];
        return;
    }
    NSArray<NSURL *> *plan = self.plans[self.nextPlan - 1];
    if (error || !self.movedDownload) {
        // All adaptive plans share the chosen audio track. Try the independent MP4s if it fails.
        if (self.fetchingAudio) self.audioUnavailable = YES;
        [self tryNextPlan];
        return;
    }
    if (plan.count == 1) {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:self.video options:nil];
        if (YTLLocalTrack(asset, AVMediaTypeVideo) && YTLLocalTrack(asset, AVMediaTypeAudio) &&
            [NSFileManager.defaultManager moveItemAtURL:self.video toURL:self.output error:NULL]) {
            [self finish:self.output];
        } else {
            [self tryNextPlan];
        }
        return;
    }
    if (!self.fetchingAudio && ![NSFileManager.defaultManager fileExistsAtPath:self.audio.path]) {
        self.fetchingAudio = YES;
        [self download:plan.lastObject];
        return;
    }
    self.export = YTLVideoExport(self.video, self.audio, self.output);
    if (!self.export) {
        [self tryNextPlan];
        return;
    }
    [self.export exportAsynchronouslyWithCompletionHandler:^{
        [self.queue addOperationWithBlock:^{
            BOOL finished = self.export.status == AVAssetExportSessionStatusCompleted;
            self.export = nil;
            if (self.cancelled || !finished) {
                [self tryNextPlan];
            } else {
                [self finish:self.output];
            }
        }];
    }];
}
@end

dispatch_block_t YTLStartVideoDownload(NSArray<NSArray<NSURL *> *> *plans, NSString *videoID,
                                       void (^completion)(NSURL *file)) {
    YTLVideoTransfer *transfer = [YTLVideoTransfer new];
    transfer.plans = plans;
    transfer.completion = completion;
    transfer.queue = [NSOperationQueue new];
    transfer.queue.maxConcurrentOperationCount = 1;
    [transfer.queue addOperationWithBlock:^{ [transfer start:videoID]; }];
    __weak YTLVideoTransfer *activeTransfer = transfer;
    return ^{
        YTLVideoTransfer *job = activeTransfer;
        [job.queue addOperationWithBlock:^{ [job cancel]; }];
    };
}

void YTLRemoveVideoDownload(NSURL *file) {
    if (file) [NSFileManager.defaultManager removeItemAtURL:file.URLByDeletingLastPathComponent error:NULL];
}
