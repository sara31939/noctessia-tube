#import "YTLMediaFeatures.h"
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <math.h>
#import <stdio.h>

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
            YTLMediaObjectProperty(response, @selector(videoID));
        if (![videoID isEqual:candidateID]) continue;
        if ([sources indexOfObjectIdenticalTo:data] == NSNotFound) [sources addObject:data];
        if (response != data && [sources indexOfObjectIdenticalTo:response] == NSNotFound &&
            YTLMediaObjectProperty(response, @selector(streamingData))) [sources addObject:response];
    }
    return sources;
}

static NSURL *YTLMediaURL(id value) {
    NSURL *url = [value isKindOfClass:NSString.class] ? [NSURL URLWithString:value] : value;
    if (![url isKindOfClass:NSURL.class]) return nil;
    NSString *host = url.host.lowercaseString;
    if (url.user || url.password || ![url.scheme.lowercaseString isEqualToString:@"https"] ||
        !([host isEqualToString:@"googlevideo.com"] || [host hasSuffix:@".googlevideo.com"])) return nil;
    return url;
}

static os_log_t YTLDownloadLog(void);

static void YTLCollectStreams(id formats, BOOL adaptive, NSMutableDictionary *URLs, NSMutableDictionary *diagnostics) {
    if (![formats isKindOfClass:NSArray.class]) return;
    for (id format in formats) {
        diagnostics[@"formats"] = @([diagnostics[@"formats"] unsignedIntegerValue] + 1);
        id raw = YTLMediaObjectProperty(format, @selector(formatStream));
        id mime = YTLMediaObjectProperty(raw, @selector(mimeType)) ?: YTLMediaObjectProperty(format, @selector(mimeType));
        id quality = YTLMediaObjectProperty(format, @selector(qualityLabel)) ?: YTLMediaObjectProperty(raw, @selector(qualityLabel));
        NSArray *objects = raw && raw != format ? @[format, raw] : @[format];
        for (id object in objects) {
            id directURL = YTLMediaObjectProperty(object, @selector(URL)) ?: YTLMediaObjectProperty(object, @selector(url));
            if (directURL) diagnostics[@"url"] = @([diagnostics[@"url"] unsignedIntegerValue] + 1);
            if (YTLMediaObjectProperty(object, @selector(signatureCipher)) || YTLMediaObjectProperty(object, @selector(cipher))) {
                diagnostics[@"cipher"] = @([diagnostics[@"cipher"] unsignedIntegerValue] + 1);
            }
            NSURL *url = YTLMediaURL(YTLMediaObjectProperty(object, @selector(URL))) ?:
                YTLMediaURL(YTLMediaObjectProperty(object, @selector(url)));
            if (!url) continue;
            diagnostics[@"validURL"] = @([diagnostics[@"validURL"] unsignedIntegerValue] + 1);
            NSString *mimeType = [mime isKindOfClass:NSString.class] ? mime : nil;
            if (!mimeType.length) {
                for (NSURLQueryItem *parameter in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
                    if ([parameter.name isEqualToString:@"mime"]) {
                        mimeType = parameter.value;
                        break;
                    }
                }
            }
            NSString *container = [mimeType componentsSeparatedByString:@";"].firstObject.lowercaseString;
            NSString *key = nil;
            if ([container isEqualToString:@"video/mp4"]) key = adaptive ? @"video" : @"muxed";
            if (adaptive && [container isEqualToString:@"audio/mp4"]) key = @"audio";
            if (!key) continue;
            diagnostics[@"supported"] = @([diagnostics[@"supported"] unsignedIntegerValue] + 1);
            if (!URLs[key]) URLs[key] = [NSMutableDictionary dictionary];
            NSMutableDictionary *qualities = URLs[key];
            NSInteger height = [quality isKindOfClass:NSString.class] ? [quality integerValue] : 0;
            if (!qualities[url]) qualities[url] = @(MIN(MAX(height, 0), 10000) * 10000 - (NSInteger)qualities.count);
        }
    }
}

NSDictionary<NSString *, NSArray<NSURL *> *> *YTLDownloadStreamURLs(NSArray *sources) {
    NSMutableDictionary *URLs = [NSMutableDictionary dictionary];
    NSMutableDictionary *diagnostics = [NSMutableDictionary dictionary];
    for (id source in sources) {
        id streaming = YTLMediaObjectProperty(source, @selector(streamingData));
        id raw = YTLMediaObjectProperty(streaming, @selector(streamingData)) ?: streaming;
        id adaptiveStreams = YTLMediaObjectProperty(streaming, @selector(adaptiveStreams));
        id formats = YTLMediaObjectProperty(raw, @selector(formatsArray));
        id adaptiveFormats = YTLMediaObjectProperty(raw, @selector(adaptiveFormatsArray));
        os_log(YTLDownloadLog(), "Download diagnostics source streaming=%{public}d raw=%{public}d arrays=%{public}d/%{public}d/%{public}d counts=%{public}lu/%{public}lu/%{public}lu",
               streaming != nil, raw != nil, [adaptiveStreams isKindOfClass:NSArray.class],
               [formats isKindOfClass:NSArray.class], [adaptiveFormats isKindOfClass:NSArray.class],
               (unsigned long)([adaptiveStreams isKindOfClass:NSArray.class] ? [adaptiveStreams count] : 0),
               (unsigned long)([formats isKindOfClass:NSArray.class] ? [formats count] : 0),
               (unsigned long)([adaptiveFormats isKindOfClass:NSArray.class] ? [adaptiveFormats count] : 0));
        YTLCollectStreams(adaptiveStreams, YES, URLs, diagnostics);
        YTLCollectStreams(formats, NO, URLs, diagnostics);
        YTLCollectStreams(adaptiveFormats, YES, URLs, diagnostics);
    }
    os_log(YTLDownloadLog(), "Download diagnostics formats=%{public}lu directURL=%{public}lu cipher=%{public}lu validURL=%{public}lu supported=%{public}lu",
           (unsigned long)[diagnostics[@"formats"] unsignedIntegerValue],
           (unsigned long)[diagnostics[@"url"] unsignedIntegerValue],
           (unsigned long)[diagnostics[@"cipher"] unsignedIntegerValue],
           (unsigned long)[diagnostics[@"validURL"] unsignedIntegerValue],
           (unsigned long)[diagnostics[@"supported"] unsignedIntegerValue]);
    NSMutableDictionary *ranked = [NSMutableDictionary dictionary];
    [URLs enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSDictionary *qualities, BOOL *stop) {
        ranked[key] = [qualities keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *left, NSNumber *right) {
            return [right compare:left];
        }];
    }];
    return ranked;
}

static BOOL YTLAppendDownloadChunk(NSURL *chunk, NSURL *destination, unsigned long long length) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSNumber *chunkSize = [manager attributesOfItemAtPath:chunk.path error:NULL][NSFileSize];
    if (!chunkSize || chunkSize.unsignedLongLongValue != length) return NO;
    if (![manager fileExistsAtPath:destination.path]) return [manager moveItemAtURL:chunk toURL:destination error:NULL];
    NSFileHandle *reader = [NSFileHandle fileHandleForReadingFromURL:chunk error:NULL];
    NSFileHandle *writer = [NSFileHandle fileHandleForWritingToURL:destination error:NULL];
    if (!reader || !writer || ![writer seekToEndReturningOffset:NULL error:NULL]) return NO;
    while (length > 0) {
        NSData *bytes = [reader readDataUpToLength:(NSUInteger)MIN(length, 1024 * 1024) error:NULL];
        if (!bytes.length || ![writer writeData:bytes error:NULL]) return NO;
        length -= bytes.length;
    }
    return YES;
}

static os_log_t YTLDownloadLog(void) {
    static os_log_t log;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ log = os_log_create("space.noctessia.tube", "download"); });
    return log;
}

@interface YTLDownloadRedirects : NSObject <NSURLSessionTaskDelegate>
@end

@implementation YTLDownloadRedirects
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
            completionHandler:(void (^)(NSURLRequest *))completionHandler {
    BOOL valid = YTLMediaURL(request.URL) != nil;
    if (!valid) os_log(YTLDownloadLog(), "Rejected download redirect to an unsupported address");
    completionHandler(valid ? request : nil);
}
@end

static NSURLSession *YTLDownloadSession(void) {
    static NSURLSession *session;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.timeoutIntervalForRequest = 30;
        configuration.URLCache = nil;
        configuration.HTTPCookieStorage = nil;
        session = [NSURLSession sessionWithConfiguration:configuration delegate:[YTLDownloadRedirects new] delegateQueue:nil];
    });
    return session;
}

static void YTLFetchStream(NSURL *url, NSURL *destination, unsigned long long offset,
                           unsigned long long previousTotal, void (^completion)(BOOL)) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    if (offset) {
        [request setValue:[NSString stringWithFormat:@"bytes=%llu-", offset] forHTTPHeaderField:@"Range"];
    }
    [[YTLDownloadSession() downloadTaskWithRequest:request completionHandler:
        ^(NSURL *location, NSURLResponse *response, NSError *error) {
            if (error || !location || ![response isKindOfClass:NSHTTPURLResponse.class]) {
                os_log(YTLDownloadLog(), "Stream transport failed (code %{public}ld)", (long)error.code);
                completion(NO);
                return;
            }
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            if (http.statusCode == 200 && offset == 0) {
                NSError *moveError;
                BOOL moved = [NSFileManager.defaultManager moveItemAtURL:location toURL:destination error:&moveError];
                if (!moved) os_log(YTLDownloadLog(), "Could not save downloaded stream (code %{public}ld)", (long)moveError.code);
                completion(moved);
                return;
            }
            NSString *range = [http valueForHTTPHeaderField:@"Content-Range"];
            unsigned long long start = 0, end = 0, total = 0;
            if (http.statusCode != 206 || !range.length ||
                sscanf(range.UTF8String, "bytes %llu-%llu/%llu", &start, &end, &total) != 3 ||
                start != offset || end < start || end >= total || (previousTotal && total != previousTotal) ||
                !YTLAppendDownloadChunk(location, destination, end - start + 1)) {
                os_log(YTLDownloadLog(), "Stream response or range rejected (HTTP %{public}ld)", (long)http.statusCode);
                completion(NO);
                return;
            }
            if (end + 1 == total) completion(YES);
            else YTLFetchStream(YTLMediaURL(http.URL) ?: url, destination, end + 1, total, completion);
        }] resume];
}

static void YTLFetchCandidates(NSArray<NSURL *> *URLs, NSURL *destination, AVMediaType mediaType,
                               NSUInteger index, void (^finish)(BOOL)) {
    if (index >= MIN(URLs.count, 3)) {
        finish(NO);
        return;
    }
    YTLFetchStream(URLs[index], destination, 0, 0, ^(BOOL complete) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            if (complete) {
                AVURLAsset *asset = [AVURLAsset URLAssetWithURL:destination options:nil];
                BOOL hasTracks = mediaType ? [asset tracksWithMediaType:mediaType].count > 0 :
                    [asset tracksWithMediaType:AVMediaTypeVideo].count && [asset tracksWithMediaType:AVMediaTypeAudio].count;
                if (!asset.hasProtectedContent && hasTracks) {
                    finish(YES);
                    return;
                }
                os_log(YTLDownloadLog(), "Downloaded candidate did not contain the required tracks");
            }
            [NSFileManager.defaultManager removeItemAtURL:destination error:NULL];
            YTLFetchCandidates(URLs, destination, mediaType, index + 1, finish);
        });
    });
}

static BOOL YTLInsertTrack(AVMutableComposition *composition, NSURL *file, AVMediaType mediaType) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:file options:nil];
    if (asset.hasProtectedContent) return NO;
    AVAssetTrack *track = [asset tracksWithMediaType:mediaType].firstObject;
    if (!track || !CMTIME_IS_NUMERIC(track.timeRange.duration) || CMTimeCompare(track.timeRange.duration, kCMTimeZero) <= 0) return NO;
    AVMutableCompositionTrack *destination = [composition addMutableTrackWithMediaType:mediaType
                                                                      preferredTrackID:kCMPersistentTrackID_Invalid];
    destination.preferredTransform = track.preferredTransform;
    return [destination insertTimeRange:track.timeRange ofTrack:track atTime:kCMTimeZero error:NULL];
}

static void YTLMuxStreams(NSURL *videoFile, NSURL *audioFile, NSURL *output, void (^finish)(BOOL)) {
    AVMutableComposition *composition = [AVMutableComposition composition];
    if (!YTLInsertTrack(composition, videoFile, AVMediaTypeVideo) ||
        !YTLInsertTrack(composition, audioFile, AVMediaTypeAudio)) {
        os_log(YTLDownloadLog(), "Downloaded media did not provide usable video and audio tracks");
        finish(NO);
        return;
    }
    AVAssetExportSession *export = [AVAssetExportSession exportSessionWithAsset:composition
                                                                    presetName:AVAssetExportPresetPassthrough];
    if (![export.supportedFileTypes containsObject:AVFileTypeMPEG4]) {
        os_log(YTLDownloadLog(), "The downloaded tracks do not support MP4 export");
        finish(NO);
        return;
    }
    export.outputURL = output;
    export.outputFileType = AVFileTypeMPEG4;
    [export exportAsynchronouslyWithCompletionHandler:^{
        if (export.status != AVAssetExportSessionStatusCompleted) {
            os_log(YTLDownloadLog(), "MP4 export failed (code %{public}ld)", (long)export.error.code);
        }
        finish(export.status == AVAssetExportSessionStatusCompleted);
    }];
}

static void YTLDownloadTracks(NSArray<NSURL *> *video, NSArray<NSURL *> *audio, NSURL *output, void (^finish)(BOOL)) {
    NSURL *directory = output.URLByDeletingLastPathComponent;
    NSURL *videoFile = [directory URLByAppendingPathComponent:@"video.mp4"];
    NSURL *audioFile = [directory URLByAppendingPathComponent:@"audio.m4a"];
    void (^finishTracks)(BOOL) = ^(BOOL success) {
        [NSFileManager.defaultManager removeItemAtURL:videoFile error:NULL];
        [NSFileManager.defaultManager removeItemAtURL:audioFile error:NULL];
        finish(success);
    };
    dispatch_group_t transfers = dispatch_group_create();
    __block BOOL videoComplete = NO;
    __block BOOL audioComplete = NO;
    dispatch_group_enter(transfers);
    YTLFetchCandidates(video, videoFile, AVMediaTypeVideo, 0, ^(BOOL complete) {
        videoComplete = complete;
        dispatch_group_leave(transfers);
    });
    dispatch_group_enter(transfers);
    YTLFetchCandidates(audio, audioFile, AVMediaTypeAudio, 0, ^(BOOL complete) {
        audioComplete = complete;
        dispatch_group_leave(transfers);
    });
    dispatch_group_notify(transfers, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (videoComplete && audioComplete) YTLMuxStreams(videoFile, audioFile, output, finishTracks);
        else finishTracks(NO);
    });
}

void YTLDownloadVideo(NSArray *sources, NSString *videoID,
                      void (^completion)(NSURL *file, YTLVideoDownloadStatus status)) {
    if (!sources.count) {
        os_log(YTLDownloadLog(), "No matching playback data for download");
        completion(nil, YTLVideoDownloadNoPlaybackData);
        return;
    }
    NSDictionary<NSString *, NSArray<NSURL *> *> *streams = YTLDownloadStreamURLs(sources);
    NSArray<NSURL *> *muxed = streams[@"muxed"], *video = streams[@"video"], *audio = streams[@"audio"];
    os_log(YTLDownloadLog(), "Download candidates (video %{public}lu, audio %{public}lu, combined %{public}lu)",
           (unsigned long)video.count, (unsigned long)audio.count, (unsigned long)muxed.count);
    if (!muxed.count && (!video.count || !audio.count)) {
        completion(nil, YTLVideoDownloadNoStreams);
        return;
    }

    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *directory = [manager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (![manager createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:NULL]) {
        completion(nil, YTLVideoDownloadFailed);
        return;
    }
    NSString *name = YTLValidVideoID(videoID) ? videoID : @"YouTube";
    NSURL *output = [directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"mp4"]];
    void (^finish)(BOOL) = ^(BOOL success) {
        if (!success) [manager removeItemAtURL:directory error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(success ? output : nil, success ? YTLVideoDownloadSuccess : YTLVideoDownloadFailed);
        });
    };
    if (!video.count || !audio.count) {
        YTLFetchCandidates(muxed, output, nil, 0, finish);
        return;
    }

    YTLDownloadTracks(video, audio, output, ^(BOOL complete) {
        if (complete || !muxed.count) {
            finish(complete);
            return;
        }
        [manager removeItemAtURL:output error:NULL];
        YTLFetchCandidates(muxed, output, nil, 0, finish);
    });
}

void YTLDownloadWatchAsset(AVAsset *asset, NSTimeInterval duration, NSArray *sources, NSString *videoID,
                           void (^completion)(NSURL *file, YTLVideoDownloadStatus status)) {
    if (!asset) {
        os_log(YTLDownloadLog(), "Native download: no playback asset");
        YTLDownloadVideo(sources, videoID, completion);
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        double expectedDuration = duration;
        if (!isfinite(expectedDuration) || expectedDuration <= 0) expectedDuration = CMTimeGetSeconds(asset.duration);
        if (!isfinite(expectedDuration) || expectedDuration <= 0) {
            os_log(YTLDownloadLog(), "Native download: duration unavailable");
            dispatch_async(dispatch_get_main_queue(), ^{ YTLDownloadVideo(sources, videoID, completion); });
            return;
        }
        NSFileManager *manager = NSFileManager.defaultManager;
        NSURL *directory = [manager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        NSURL *file = [directory URLByAppendingPathComponent:[videoID stringByAppendingPathExtension:@"mp4"]];
        void (^finish)(BOOL) = ^(BOOL success) {
            if (!success) [manager removeItemAtURL:directory error:NULL];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (success) completion(file, YTLVideoDownloadSuccess);
                else YTLDownloadVideo(sources, videoID, completion);
            });
        };
        AVAssetExportSession *session = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetPassthrough];
        if (![session.supportedFileTypes containsObject:AVFileTypeMPEG4]) {
            session = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetHighestQuality];
        }
        if (![session.supportedFileTypes containsObject:AVFileTypeMPEG4]) {
            os_log(YTLDownloadLog(), "Native download: asset has no MP4 export preset");
            finish(NO);
            return;
        }
        if (![manager createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:NULL]) {
            finish(NO);
            return;
        }
        session.outputFileType = AVFileTypeMPEG4;
        session.outputURL = file;
        os_log(YTLDownloadLog(), "Native download: starting full export");
        // The default time range exports from the start through the end of the asset.
        [session exportAsynchronouslyWithCompletionHandler:^{
            BOOL complete = session.status == AVAssetExportSessionStatusCompleted;
            if (complete) {
                AVURLAsset *saved = [AVURLAsset URLAssetWithURL:file options:nil];
                for (AVMediaType type in @[AVMediaTypeVideo, AVMediaTypeAudio]) {
                    AVAssetTrack *track = [saved tracksWithMediaType:type].firstObject;
                    if (!track) { complete = NO; break; }
                    double start = CMTimeGetSeconds(track.timeRange.start);
                    double end = CMTimeGetSeconds(CMTimeRangeGetEnd(track.timeRange));
                    double tolerance = MIN(0.5, expectedDuration * 0.05);
                    if (!isfinite(start) || !isfinite(end) || fabs(start) > tolerance || fabs(expectedDuration - end) > tolerance)
                        complete = NO;
                }
            }
            os_log(YTLDownloadLog(), "Native full export status=%{public}ld complete=%{public}d", (long)session.status, complete);
            finish(complete);
        }];
    });
}
