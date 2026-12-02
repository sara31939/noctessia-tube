#import "YTLMediaFeatures.h"
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/message.h>
#import <objc/runtime.h>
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
            YTLMediaObjectProperty(details, @selector(videoID));
        if (![videoID isEqual:candidateID]) continue;
        if ([sources indexOfObjectIdenticalTo:data] == NSNotFound) [sources addObject:data];
        if (response != data && [sources indexOfObjectIdenticalTo:response] == NSNotFound &&
            YTLMediaObjectProperty(response, @selector(streamingData))) [sources addObject:response];
    }
    return sources;
}

static NSURL *YTLDirectStreamURL(id format) {
    id value = YTLMediaObjectProperty(format, @selector(URL));
    if (!value) value = YTLMediaObjectProperty(format, @selector(url));
    NSURL *url = [value isKindOfClass:NSString.class] ? [NSURL URLWithString:value] : value;
    if (![url isKindOfClass:NSURL.class]) return nil;
    NSString *host = url.host.lowercaseString;
    if (![url.scheme.lowercaseString isEqualToString:@"https"] ||
        !([host isEqualToString:@"googlevideo.com"] || [host hasSuffix:@".googlevideo.com"])) return nil;
    return url;
}

static void YTLCollectStreams(id formats, BOOL adaptive, NSMutableDictionary *URLs, NSMutableDictionary *heights) {
    if (![formats isKindOfClass:NSArray.class]) return;
    for (id format in formats) {
        id raw = YTLMediaObjectProperty(format, @selector(formatStream));
        NSString *mimeType = YTLMediaObjectProperty(raw ?: format, @selector(mimeType));
        if (![mimeType isKindOfClass:NSString.class]) continue;
        NSString *container = [mimeType componentsSeparatedByString:@";"].firstObject.lowercaseString;
        NSString *key = nil;
        if ([container isEqualToString:@"video/mp4"]) key = adaptive ? @"video" : @"muxed";
        if (adaptive && [container isEqualToString:@"audio/mp4"]) key = @"audio";
        if (!key) continue;

        NSURL *url = YTLDirectStreamURL(format) ?: YTLDirectStreamURL(raw);
        if (!url) continue;
        NSString *quality = YTLMediaObjectProperty(format, @selector(qualityLabel));
        NSInteger height = [quality isKindOfClass:NSString.class] ? quality.integerValue : 0;
        if (!URLs[key] || height > [heights[key] integerValue]) {
            URLs[key] = url;
            heights[key] = @(height);
        }
    }
}

NSDictionary<NSString *, NSURL *> *YTLDownloadStreamURLs(NSArray *sources) {
    NSMutableDictionary *URLs = [NSMutableDictionary dictionary];
    NSMutableDictionary *heights = [NSMutableDictionary dictionary];
    for (id source in sources) {
        id streaming = YTLMediaObjectProperty(source, @selector(streamingData));
        id raw = YTLMediaObjectProperty(streaming, @selector(streamingData)) ?: streaming;
        YTLCollectStreams(YTLMediaObjectProperty(streaming, @selector(adaptiveStreams)), YES, URLs, heights);
        YTLCollectStreams(YTLMediaObjectProperty(raw, @selector(formatsArray)), NO, URLs, heights);
        YTLCollectStreams(YTLMediaObjectProperty(raw, @selector(adaptiveFormatsArray)), YES, URLs, heights);
    }
    return URLs;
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

static void YTLFetchStream(NSURL *url, NSURL *destination, unsigned long long offset,
                           unsigned long long previousTotal, void (^completion)(BOOL)) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    if (offset) {
        [request setValue:[NSString stringWithFormat:@"bytes=%llu-", offset] forHTTPHeaderField:@"Range"];
    }
    [[NSURLSession.sharedSession downloadTaskWithRequest:request completionHandler:
        ^(NSURL *location, NSURLResponse *response, NSError *error) {
            if (error || !location || ![response isKindOfClass:NSHTTPURLResponse.class]) {
                completion(NO);
                return;
            }
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            if (http.statusCode == 200 && offset == 0) {
                completion([NSFileManager.defaultManager moveItemAtURL:location toURL:destination error:NULL]);
                return;
            }
            NSString *range = [http valueForHTTPHeaderField:@"Content-Range"];
            unsigned long long start = 0, end = 0, total = 0;
            if (http.statusCode != 206 || !range.length ||
                sscanf(range.UTF8String, "bytes %llu-%llu/%llu", &start, &end, &total) != 3 ||
                start != offset || end < start || end >= total || (previousTotal && total != previousTotal) ||
                !YTLAppendDownloadChunk(location, destination, end - start + 1)) {
                completion(NO);
                return;
            }
            if (end + 1 == total) completion(YES);
            else YTLFetchStream(url, destination, end + 1, total, completion);
        }] resume];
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
        finish(NO);
        return;
    }
    AVAssetExportSession *export = [AVAssetExportSession exportSessionWithAsset:composition
                                                                    presetName:AVAssetExportPresetPassthrough];
    if (![export.supportedFileTypes containsObject:AVFileTypeMPEG4]) {
        finish(NO);
        return;
    }
    export.outputURL = output;
    export.outputFileType = AVFileTypeMPEG4;
    [export exportAsynchronouslyWithCompletionHandler:^{
        finish(export.status == AVAssetExportSessionStatusCompleted);
    }];
}

static void YTLDownloadTracks(NSURL *video, NSURL *audio, NSURL *output, void (^finish)(BOOL)) {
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
    YTLFetchStream(video, videoFile, 0, 0, ^(BOOL complete) {
        videoComplete = complete;
        dispatch_group_leave(transfers);
    });
    dispatch_group_enter(transfers);
    YTLFetchStream(audio, audioFile, 0, 0, ^(BOOL complete) {
        audioComplete = complete;
        dispatch_group_leave(transfers);
    });
    dispatch_group_notify(transfers, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (videoComplete && audioComplete) YTLMuxStreams(videoFile, audioFile, output, finishTracks);
        else finishTracks(NO);
    });
}

static void YTLDownloadCombinedFile(NSURL *url, NSURL *output, void (^finish)(BOOL)) {
    YTLFetchStream(url, output, 0, 0, ^(BOOL complete) {
        if (!complete) { finish(NO); return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:output options:nil];
            finish(!asset.hasProtectedContent && [asset tracksWithMediaType:AVMediaTypeVideo].count &&
                   [asset tracksWithMediaType:AVMediaTypeAudio].count);
        });
    });
}

void YTLDownloadVideo(NSArray *sources, NSString *videoID,
                      void (^completion)(NSURL *file, YTLVideoDownloadStatus status)) {
    if (!sources.count) {
        completion(nil, YTLVideoDownloadNoPlaybackData);
        return;
    }
    NSDictionary<NSString *, NSURL *> *streams = YTLDownloadStreamURLs(sources);
    NSURL *muxed = streams[@"muxed"], *video = streams[@"video"], *audio = streams[@"audio"];
    if (!muxed && (!video || !audio)) {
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
    if (!video || !audio) {
        YTLDownloadCombinedFile(muxed, output, finish);
        return;
    }

    YTLDownloadTracks(video, audio, output, ^(BOOL complete) {
        if (complete || !muxed) {
            finish(complete);
            return;
        }
        [manager removeItemAtURL:output error:NULL];
        YTLDownloadCombinedFile(muxed, output, finish);
    });
}
