#import "YTLMediaFeatures.h"
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <limits.h>
#import <math.h>
#import <string.h>

@interface YTLSponsorState : NSObject
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic, strong) NSURLSessionDataTask *request;
@property (nonatomic, copy) NSArray<NSString *> *categories;
@property (nonatomic, copy) NSArray<NSDictionary *> *segments;
@property (nonatomic) NSTimeInterval nextRequest;
@property (nonatomic) NSTimeInterval nextSeek;
@end

@implementation YTLSponsorState
@end

static BOOL YTLValidVideoID(NSString *videoID) {
    if (![videoID isKindOfClass:NSString.class] || videoID.length != 11) return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    return [videoID rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
}

NSArray<NSString *> *YTLSponsorCategories(void) {
    return @[@"sponsor", @"selfpromo", @"interaction", @"intro", @"outro", @"preview", @"music_offtopic", @"filler"];
}

NSArray<NSDictionary *> *YTLSponsorSegments(NSData *data, NSString *videoID, NSArray<NSString *> *categories) {
    if (!data.length) return nil;
    id payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![payload isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *segments = [NSMutableArray array];
    for (id result in payload) {
        if (![result isKindOfClass:NSDictionary.class] || ![videoID isEqual:result[@"videoID"]]) continue;
        id entries = result[@"segments"];
        if (![entries isKindOfClass:NSArray.class]) continue;
        for (NSDictionary *entry in entries) {
            if (![entry isKindOfClass:NSDictionary.class] || ![entry[@"category"] isKindOfClass:NSString.class] ||
                ![categories containsObject:entry[@"category"]] || ![@"skip" isEqual:entry[@"actionType"]]) continue;
            id range = entry[@"segment"];
            if (![range isKindOfClass:NSArray.class] || [range count] != 2) continue;
            if (![range[0] isKindOfClass:NSNumber.class] || ![range[1] isKindOfClass:NSNumber.class]) continue;
            double start = [range[0] doubleValue];
            double end = [range[1] doubleValue];
            if (isfinite(start) && isfinite(end) && start >= 0 && end > start) {
                [segments addObject:entry];
            }
        }
    }
    return segments.copy;
}

NSTimeInterval YTLSponsorSkipPosition(NSArray<NSDictionary *> *segments, NSTimeInterval time, NSTimeInterval duration) {
    if (!isfinite(time) || !isfinite(duration) || time < 0 || duration <= time) return time;
    double destination = time;
    // Merge overlapping ranges so a single seek clears all adjacent enabled segments.
    for (NSUInteger pass = 0; pass < segments.count; pass++) {
        double previous = destination;
        for (NSDictionary *segment in segments) {
            NSArray<NSNumber *> *range = segment[@"segment"];
            double end = range[1].doubleValue;
            id reportedDuration = segment[@"videoDuration"];
            if ([reportedDuration isKindOfClass:NSNumber.class] && [reportedDuration doubleValue] > 0 &&
                fabs([reportedDuration doubleValue] - duration) > MAX(3.0, duration * 0.01)) continue;
            if (range[0].doubleValue <= destination && end <= duration + 0.5) {
                destination = MAX(destination, end);
            }
        }
        if (destination == previous) break;
    }
    return destination - time > 0.15 ? MIN(destination + 0.05, duration) : time;
}

static void YTLFetchSponsorSegments(YTLSponsorState *state, NSTimeInterval now) {
    NSString *videoID = state.videoID;
    NSArray<NSString *> *categories = state.categories;
    NSData *bytes = [videoID dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, hash);
    NSData *categoryData = [NSJSONSerialization dataWithJSONObject:categories options:0 error:NULL];
    NSString *categoryJSON = [[NSString alloc] initWithData:categoryData encoding:NSUTF8StringEncoding];
    NSURLComponents *endpoint = [NSURLComponents componentsWithString:@"https://sponsor.ajay.app"];
    endpoint.path = [NSString stringWithFormat:@"/api/skipSegments/%02x%02x", hash[0], hash[1]];
    endpoint.queryItems = @[[NSURLQueryItem queryItemWithName:@"categories" value:categoryJSON]];
    state.nextRequest = now + 30;
    __weak YTLSponsorState *weakState = state;
    state.request = [NSURLSession.sharedSession dataTaskWithURL:endpoint.URL completionHandler:
        ^(NSData *data, NSURLResponse *response, NSError *error) {
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            NSArray *segments = nil;
            if (!error && status == 404) segments = @[];
            if (!error && status == 200) segments = YTLSponsorSegments(data, videoID, categories);
            dispatch_async(dispatch_get_main_queue(), ^{
                YTLSponsorState *target = weakState;
                target.request = nil;
                target.segments = segments;
            });
        }];
    [state.request resume];
}

void YTLSkipSponsorSegment(id player, NSString *videoID, NSTimeInterval time, NSTimeInterval duration,
                           NSArray<NSString *> *categories, void (^seek)(NSTimeInterval)) {
    static char stateKey;
    YTLSponsorState *state = objc_getAssociatedObject(player, &stateKey);
    if (!categories.count || !YTLValidVideoID(videoID)) {
        [state.request cancel];
        if (state) objc_setAssociatedObject(player, &stateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (![state.videoID isEqualToString:videoID] || ![state.categories isEqualToArray:categories]) {
        [state.request cancel];
        state = [YTLSponsorState new];
        state.videoID = videoID;
        state.categories = categories;
        objc_setAssociatedObject(player, &stateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!state.segments && !state.request && now >= state.nextRequest) YTLFetchSponsorSegments(state, now);
    if (now < state.nextSeek) return;

    NSTimeInterval destination = YTLSponsorSkipPosition(state.segments, time, duration);
    if (destination > time) {
        state.nextSeek = now + 1;
        seek(destination);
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

static NSString *YTLPlaybackVideoIDFromData(id response, id data) {
    id details = YTLMediaObjectProperty(data, @selector(videoDetails));
    id identifiers[] = {
        YTLMediaObjectProperty(details, @selector(videoId)), YTLMediaObjectProperty(details, @selector(videoID)),
        YTLMediaObjectProperty(data, @selector(videoId)), YTLMediaObjectProperty(data, @selector(videoID)),
        YTLMediaObjectProperty(response, @selector(videoId)), YTLMediaObjectProperty(response, @selector(videoID)),
        YTLMediaObjectProperty(response, @selector(ID))
    };
    for (NSUInteger index = 0; index < sizeof(identifiers) / sizeof(identifiers[0]); index++) {
        if (YTLValidVideoID(identifiers[index])) return identifiers[index];
    }
    return nil;
}

NSString *YTLPlaybackVideoID(id response) {
    return YTLPlaybackVideoIDFromData(response, YTLMediaObjectProperty(response, @selector(playerData)) ?: response);
}

NSArray *YTLPlaybackSourcesForVideo(NSArray *responses, NSString *videoID) {
    if (!YTLValidVideoID(videoID)) return @[];
    NSMutableArray *sources = [NSMutableArray array];
    for (id response in responses) {
        id data = YTLMediaObjectProperty(response, @selector(playerData)) ?: response;
        if (![videoID isEqual:YTLPlaybackVideoIDFromData(response, data)]) continue;
        if ([sources indexOfObjectIdenticalTo:data] == NSNotFound) [sources addObject:data];
        if (response != data && [sources indexOfObjectIdenticalTo:response] == NSNotFound &&
            YTLMediaObjectProperty(response, @selector(streamingData))) [sources addObject:response];
    }
    return sources;
}

NSString *YTLPlaybackTitleFromSources(NSArray *sources) {
    for (id source in sources) {
        id details = YTLMediaObjectProperty(source, @selector(videoDetails));
        id value = YTLMediaObjectProperty(details, @selector(title));
        if (![value isKindOfClass:NSString.class]) continue;
        NSString *title = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (title.length) return title;
    }
    return nil;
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
@end

@implementation YTLDownloadStream
@end

static BOOL YTLMediaBoolProperty(id object, SEL getter) {
    NSMethodSignature *signature = [object methodSignatureForSelector:getter];
    return signature.numberOfArguments == 2 && strcmp(signature.methodReturnType, @encode(BOOL)) == 0 &&
        ((BOOL (*)(id, SEL))objc_msgSend)(object, getter);
}

typedef NS_ENUM(NSUInteger, YTLTrackKind) { YTLTrackUnknown, YTLTrackVideo, YTLTrackAudio };

static void YTLCollectDownloadStreams(id formats, YTLTrackKind kind, NSMutableArray<YTLDownloadStream *> *video,
                                      NSMutableArray<YTLDownloadStream *> *audio) {
    if (![formats isKindOfClass:NSArray.class]) return;
    for (id format in formats) {
        id raw = YTLMediaObjectProperty(format, @selector(formatStream)) ?: format;
        NSURL *url = YTLDirectMediaURL(YTLMediaObjectProperty(raw, @selector(URL))) ?:
            YTLDirectMediaURL(YTLMediaObjectProperty(format, @selector(URL))) ?:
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
        if (kind != YTLTrackAudio && ([container isEqualToString:@"video/mp4"] ||
            (!container.length && (kind == YTLTrackVideo || YTLMediaBoolProperty(format, @selector(videoOnly)))))) streams = video;
        if (kind != YTLTrackVideo && ([container isEqualToString:@"audio/mp4"] ||
            (!container.length && (kind == YTLTrackAudio || YTLMediaBoolProperty(format, @selector(audioOnly)))))) streams = audio;
        if (!streams) continue;

        id label = YTLMediaObjectProperty(raw, @selector(qualityLabel)) ?: YTLMediaObjectProperty(format, @selector(qualityLabel));
        YTLDownloadStream *stream = [YTLDownloadStream new];
        stream.url = url;
        stream.height = [label isKindOfClass:NSString.class] ? [label integerValue] : 0;
        id track = YTLMediaObjectProperty(format, @selector(audioTrack)) ?: YTLMediaObjectProperty(raw, @selector(audioTrack));
        stream.defaultAudio = streams == audio && YTLMediaBoolProperty(track, @selector(audioIsDefault));
        [streams addObject:stream];
    }
}

static void YTLCollectPlayerFormats(id provider, SEL selected, SEL available, YTLTrackKind kind,
                                    NSMutableArray<YTLDownloadStream *> *video, NSMutableArray<YTLDownloadStream *> *audio) {
    id format = YTLMediaObjectProperty(provider, selected);
    if (format) YTLCollectDownloadStreams(@[format], kind, video, audio);
    YTLCollectDownloadStreams(YTLMediaObjectProperty(provider, available), kind, video, audio);
}

NSDictionary<NSNumber *, NSArray<NSArray<NSURL *> *> *> *YTLVideoDownloadPlansByHeight(NSArray *sources, NSArray *formatProviders) {
    NSMutableArray<YTLDownloadStream *> *video = [NSMutableArray array];
    NSMutableArray<YTLDownloadStream *> *audio = [NSMutableArray array];
    for (id source in sources) {
        id streaming = YTLMediaObjectProperty(source, @selector(streamingData));
        id raw = YTLMediaObjectProperty(streaming, @selector(streamingData)) ?: streaming;
        YTLCollectDownloadStreams(YTLMediaObjectProperty(raw, @selector(adaptiveFormatsArray)), YTLTrackUnknown, video, audio);
        YTLCollectDownloadStreams(YTLMediaObjectProperty(streaming, @selector(adaptiveStreams)), YTLTrackUnknown, video, audio);
    }
    for (id provider in formatProviders) {
        YTLCollectPlayerFormats(provider, @selector(selectedVideoFormat), @selector(selectableVideoFormats), YTLTrackVideo, video, audio);
        YTLCollectPlayerFormats(provider, @selector(selectedAudioFormat), @selector(selectableAudioFormats), YTLTrackAudio, video, audio);
    }

    [video sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(YTLDownloadStream *left, YTLDownloadStream *right) {
        return [@(right.height) compare:@(left.height)];
    }];
    [audio sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(YTLDownloadStream *left, YTLDownloadStream *right) {
        if (left.defaultAudio == right.defaultAudio) return NSOrderedSame;
        return left.defaultAudio ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableOrderedSet<NSArray<NSURL *> *> *plans = [NSMutableOrderedSet orderedSet];
    NSMutableDictionary<NSNumber *, NSMutableOrderedSet<NSArray<NSURL *> *> *> *byHeight = [NSMutableDictionary dictionary];
    for (YTLDownloadStream *audioStream in audio) {
        for (YTLDownloadStream *videoStream in video) {
            if ([audioStream.url isEqual:videoStream.url]) continue;
            NSArray<NSURL *> *plan = @[videoStream.url, audioStream.url];
            [plans addObject:plan];
            if (videoStream.height <= 0) continue;
            NSNumber *height = @(videoStream.height);
            if (!byHeight[height]) byHeight[height] = [NSMutableOrderedSet orderedSet];
            [byHeight[height] addObject:plan];
        }
    }
    NSMutableDictionary<NSNumber *, NSArray<NSArray<NSURL *> *> *> *groups = [NSMutableDictionary dictionary];
    if (plans.count) groups[@0] = plans.array;
    for (NSNumber *height in byHeight) groups[height] = byHeight[height].array;
    return groups;
}

NSArray<NSArray<NSURL *> *> *YTLVideoDownloadPlans(NSArray *sources, NSArray *formatProviders) {
    return YTLVideoDownloadPlansByHeight(sources, formatProviders)[@0] ?: @[];
}

static AVAssetTrack *YTLLocalTrack(AVURLAsset *asset, AVMediaType type) {
    if (asset.hasProtectedContent) return nil;
    for (AVAssetTrack *track in [asset tracksWithMediaType:type]) {
        CMTime duration = track.timeRange.duration;
        if (track.playable && CMTIME_IS_NUMERIC(duration) && CMTimeCompare(duration, kCMTimeZero) > 0) return track;
    }
    return nil;
}

AVAssetExportSession *YTLCreateMP4Export(NSURL *video, NSURL *audio, NSURL *output, CMTime maximumDuration) {
    __attribute__((objc_precise_lifetime)) AVURLAsset *videoAsset = [AVURLAsset URLAssetWithURL:video options:nil];
    __attribute__((objc_precise_lifetime)) AVURLAsset *audioAsset = [AVURLAsset URLAssetWithURL:audio options:nil];
    AVAssetTrack *videoTrack = YTLLocalTrack(videoAsset, AVMediaTypeVideo);
    AVAssetTrack *audioTrack = YTLLocalTrack(audioAsset, AVMediaTypeAudio);
    if (!videoTrack || !audioTrack) return nil;
    AVMutableComposition *composition = [AVMutableComposition composition];
    AVMutableCompositionTrack *videoOutput = [composition addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
    AVMutableCompositionTrack *audioOutput = [composition addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    CMTimeRange videoRange = videoTrack.timeRange;
    if (CMTIME_IS_NUMERIC(maximumDuration) && CMTimeCompare(maximumDuration, kCMTimeZero) > 0) {
        videoRange.duration = CMTimeMinimum(videoRange.duration, maximumDuration);
    }
    CMTimeRange audioRange = audioTrack.timeRange;
    audioRange.duration = CMTimeMinimum(audioRange.duration, videoRange.duration);
    if (![videoOutput insertTimeRange:videoRange ofTrack:videoTrack atTime:kCMTimeZero error:NULL] ||
        ![audioOutput insertTimeRange:audioRange ofTrack:audioTrack atTime:kCMTimeZero error:NULL]) return nil;
    videoOutput.preferredTransform = videoTrack.preferredTransform;
    AVAssetExportSession *export = [[AVAssetExportSession alloc] initWithAsset:composition presetName:AVAssetExportPresetPassthrough];
    if (![export.supportedFileTypes containsObject:AVFileTypeMPEG4]) return nil;
    export.outputURL = output;
    export.outputFileType = AVFileTypeMPEG4;
    return export;
}

static BOOL YTLMediaRange(NSHTTPURLResponse *response, long long size, long long offset, long long *trackLength) {
    NSString *header = [response valueForHTTPHeaderField:@"Content-Range"];
    if (![header hasPrefix:@"bytes "]) return NO;
    NSScanner *scanner = [NSScanner scannerWithString:[header substringFromIndex:6]];
    scanner.charactersToBeSkipped = nil;
    long long first, last, total;
    if (![scanner scanLongLong:&first] || ![scanner scanString:@"-" intoString:NULL] ||
        ![scanner scanLongLong:&last] || ![scanner scanString:@"/" intoString:NULL] ||
        ![scanner scanLongLong:&total] || !scanner.isAtEnd) return NO;
    if (first != offset || first < 0 || last < first || last >= total ||
        last - first + 1 != size || (*trackLength && *trackLength != total)) return NO;
    *trackLength = total;
    return YES;
}

static BOOL YTLAppendMediaChunk(NSURL *chunk, NSURL *destination, long long offset) {
    if (offset == 0) return [NSFileManager.defaultManager moveItemAtURL:chunk toURL:destination error:NULL];
    NSInputStream *input = [NSInputStream inputStreamWithURL:chunk];
    NSOutputStream *output = [NSOutputStream outputStreamWithURL:destination append:YES];
    [input open];
    [output open];
    BOOL success = input && output;
    uint8_t buffer[64 * 1024];
    while (success) {
        NSInteger read = [input read:buffer maxLength:sizeof(buffer)];
        if (read <= 0) {
            success = read == 0;
            break;
        }
        NSInteger written = 0;
        while (written < read) {
            NSInteger count = [output write:buffer + written maxLength:(NSUInteger)(read - written)];
            if (count <= 0) {
                success = NO;
                break;
            }
            written += count;
        }
    }
    [input close];
    [output close];
    return success;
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
@property (nonatomic, strong) NSURL *trackURL;
@property (nonatomic, strong) NSURL *downloadedAudioURL;
@property (nonatomic, strong) NSMutableSet<NSURL *> *unavailableTracks;
@property (nonatomic, copy) NSArray<NSArray<NSURL *> *> *plans;
@property (nonatomic, copy) YTLVideoDownloadProgress progress;
@property (nonatomic, copy) void (^completion)(NSURL *file);
@property (nonatomic) NSUInteger nextPlan;
@property (nonatomic) BOOL fetchingAudio;
@property (nonatomic) BOOL movedDownload;
@property (nonatomic) BOOL cancelled;
@property (nonatomic) long long trackOffset;
@property (nonatomic) long long trackLength;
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
    self.unavailableTracks = [NSMutableSet set];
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
    while (!self.cancelled && self.nextPlan < self.plans.count) {
        NSArray<NSURL *> *plan = self.plans[self.nextPlan++];
        if (plan.count != 2 || !YTLDirectMediaURL(plan.firstObject) || !YTLDirectMediaURL(plan.lastObject) ||
            [self.unavailableTracks containsObject:plan.firstObject] || [self.unavailableTracks containsObject:plan.lastObject]) continue;
        for (NSURL *file in @[self.video, self.output]) [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
        self.fetchingAudio = ![self.downloadedAudioURL isEqual:plan.lastObject];
        if (self.fetchingAudio) {
            self.downloadedAudioURL = nil;
            [NSFileManager.defaultManager removeItemAtURL:self.audio error:NULL];
        }
        [self downloadTrack:self.fetchingAudio ? plan.lastObject : plan.firstObject];
        return;
    }
    [self finish:nil];
}

- (void)downloadTrack:(NSURL *)url {
    self.trackURL = url;
    self.trackOffset = 0;
    self.trackLength = 0;
    [self downloadNextChunk];
}

- (void)downloadNextChunk {
    const long long chunkSize = 8 * 1024 * 1024;
    long long end = self.trackOffset + MIN(chunkSize - 1, LLONG_MAX - self.trackOffset);
    if (self.trackLength) end = MIN(end, self.trackLength - 1);
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:self.trackURL];
    [request setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", self.trackOffset, end] forHTTPHeaderField:@"Range"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    self.movedDownload = NO;
    self.task = [self.session downloadTaskWithRequest:request];
    [self.task resume];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(YTLDirectMediaURL(request.URL) ? request : nil);
}

- (void)reportTrackOffset:(double)offset length:(long long)length {
    YTLVideoDownloadProgress progress = self.progress;
    if (!progress || length <= 0) return;
    // The audio and video tracks each account for half of the transfer.
    double fraction = (MIN(offset / length, 1.0) + (self.fetchingAudio ? 0.0 : 1.0)) / 2.0;
    dispatch_async(dispatch_get_main_queue(), ^{ progress(fraction); });
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)bytesWritten
    totalBytesWritten:(int64_t)totalBytesWritten totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    if (self.cancelled || task != self.task) return;
    [self reportTrackOffset:(double)self.trackOffset + totalBytesWritten length:self.trackLength];
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)task.response;
    if (self.cancelled || ![response isKindOfClass:NSHTTPURLResponse.class] || !YTLDirectMediaURL(response.URL)) return;
    long long size = [[NSFileManager.defaultManager attributesOfItemAtPath:location.path error:NULL][NSFileSize] longLongValue];
    if (size <= 0) return;
    long long trackLength = self.trackLength;
    if (response.statusCode == 206) {
        if (!YTLMediaRange(response, size, self.trackOffset, &trackLength)) return;
    } else if (response.statusCode == 200 && self.trackOffset == 0) {
        if (response.expectedContentLength > 0 && response.expectedContentLength != size) return;
        trackLength = size;
    } else {
        return;
    }
    NSURL *destination = self.fetchingAudio ? self.audio : self.video;
    if (!YTLAppendMediaChunk(location, destination, self.trackOffset)) return;
    self.trackOffset += size;
    self.trackLength = trackLength;
    self.movedDownload = YES;
    [self reportTrackOffset:(double)self.trackOffset length:self.trackLength];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    self.task = nil;
    if (self.cancelled) {
        [self finish:nil];
        return;
    }
    NSArray<NSURL *> *plan = self.plans[self.nextPlan - 1];
    if (error || !self.movedDownload) {
        [self.unavailableTracks addObject:self.trackURL];
        [self tryNextPlan];
        return;
    }
    if (self.trackOffset < self.trackLength) {
        [self downloadNextChunk];
        return;
    }
    NSURL *file = self.fetchingAudio ? self.audio : self.video;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:file options:nil];
    if (!YTLLocalTrack(asset, self.fetchingAudio ? AVMediaTypeAudio : AVMediaTypeVideo)) {
        [self.unavailableTracks addObject:self.trackURL];
        [self tryNextPlan];
        return;
    }
    if (self.fetchingAudio) {
        self.downloadedAudioURL = self.trackURL;
        self.fetchingAudio = NO;
        [self downloadTrack:plan.firstObject];
        return;
    }
    self.export = YTLCreateMP4Export(self.video, self.audio, self.output, kCMTimeInvalid);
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
                                       YTLVideoDownloadProgress progress, void (^completion)(NSURL *file)) {
    YTLVideoTransfer *transfer = [YTLVideoTransfer new];
    transfer.plans = plans;
    transfer.progress = progress;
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
