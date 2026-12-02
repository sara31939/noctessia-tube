#import "YTLMediaFeatures.h"
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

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

static NSURL *YTLSelectStream(id formats, NSString *mediaType) {
    if (![formats isKindOfClass:NSArray.class]) return nil;
    NSURL *bestURL = nil;
    NSInteger bestHeight = -1;
    for (id format in formats) {
        NSString *mimeType = YTLMediaObjectProperty(format, @selector(mimeType));
        if (![mimeType isKindOfClass:NSString.class] || ![mimeType hasPrefix:mediaType]) continue;
        if ([mediaType isEqualToString:@"video/mp4"] && ![mimeType containsString:@"avc1"]) continue;
        if ([mediaType isEqualToString:@"audio/mp4"] && ![mimeType containsString:@"mp4a"]) continue;
        NSURL *url = YTLDirectStreamURL(format);
        if (!url) continue;
        NSString *quality = YTLMediaObjectProperty(format, @selector(qualityLabel));
        NSInteger height = [quality isKindOfClass:NSString.class] ? quality.integerValue : 0;
        if (height > bestHeight) {
            bestURL = url;
            bestHeight = height;
        }
    }
    return bestURL;
}

static void YTLFetchStream(NSURL *url, NSURL *destination, dispatch_group_t group) {
    dispatch_group_enter(group);
    [[NSURLSession.sharedSession downloadTaskWithURL:url completionHandler:
        ^(NSURL *location, NSURLResponse *response, NSError *error) {
            if (!error && location && [response isKindOfClass:NSHTTPURLResponse.class] &&
                [(NSHTTPURLResponse *)response statusCode] == 200) {
                [NSFileManager.defaultManager moveItemAtURL:location toURL:destination error:NULL];
            }
            dispatch_group_leave(group);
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

void YTLDownloadVideo(id playerData, NSString *videoID, void (^completion)(NSURL *file)) {
    id streaming = YTLMediaObjectProperty(playerData, @selector(streamingData));
    NSURL *muxed = YTLSelectStream(YTLMediaObjectProperty(streaming, @selector(formatsArray)), @"video/mp4");
    id adaptive = YTLMediaObjectProperty(streaming, @selector(adaptiveFormatsArray));
    NSURL *video = muxed ?: YTLSelectStream(adaptive, @"video/mp4");
    NSURL *audio = muxed ? nil : YTLSelectStream(adaptive, @"audio/mp4");
    if (!video || (!muxed && !audio)) {
        completion(nil);
        return;
    }

    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *directory = [manager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (![manager createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:NULL]) {
        completion(nil);
        return;
    }
    NSString *name = YTLValidVideoID(videoID) ? videoID : @"YouTube";
    NSURL *output = [directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"mp4"]];
    NSURL *videoFile = muxed ? output : [directory URLByAppendingPathComponent:@"video.mp4"];
    NSURL *audioFile = [directory URLByAppendingPathComponent:@"audio.m4a"];

    void (^finish)(BOOL) = ^(BOOL success) {
        if (!success) [manager removeItemAtURL:directory error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(success ? output : nil); });
    };
    dispatch_group_t downloads = dispatch_group_create();
    YTLFetchStream(video, videoFile, downloads);
    if (audio) YTLFetchStream(audio, audioFile, downloads);
    dispatch_group_notify(downloads, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (![manager fileExistsAtPath:videoFile.path] || (audio && ![manager fileExistsAtPath:audioFile.path])) {
            finish(NO);
            return;
        }
        if (muxed) {
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:output options:nil];
            finish(!asset.hasProtectedContent && [asset tracksWithMediaType:AVMediaTypeVideo].count > 0 &&
                   [asset tracksWithMediaType:AVMediaTypeAudio].count > 0);
            return;
        }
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
            [manager removeItemAtURL:videoFile error:NULL];
            [manager removeItemAtURL:audioFile error:NULL];
            finish(export.status == AVAssetExportSessionStatusCompleted);
        }];
    });
}
