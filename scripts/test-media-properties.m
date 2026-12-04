#import "../Utils/YTLMediaFeatures.h"

@interface LegacyPlayer : NSObject
- (id)playerResponse;
@end

@implementation LegacyPlayer
- (id)playerResponse { return @"legacy response"; }
@end

@interface IncompatiblePlayer : NSObject
- (NSInteger)playerResponse;
@end

@implementation IncompatiblePlayer
- (NSInteger)playerResponse {
    [NSException raise:NSInternalInconsistencyException format:@"Scalar getter should not be called"];
    return 1;
}
@end

@interface TestPlaybackSource : NSObject
@property (nonatomic, copy) NSString *videoId;
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic, strong) id playerData;
@property (nonatomic, strong) id streamingData;
@property (nonatomic, strong) NSArray *formatsArray;
@property (nonatomic, strong) NSArray *adaptiveFormatsArray;
@property (nonatomic, strong) NSArray *adaptiveStreams;
@property (nonatomic, strong) NSArray *selectableVideoFormats;
@property (nonatomic, strong) NSArray *selectableAudioFormats;
@property (nonatomic, strong) id selectedVideoFormat;
@property (nonatomic, strong) id selectedAudioFormat;
@property (nonatomic, strong) id formatStream;
@property (nonatomic, strong) id audioTrack;
@property (nonatomic) BOOL audioIsDefault;
@property (nonatomic) BOOL videoOnly;
@property (nonatomic) BOOL audioOnly;
@property (nonatomic, copy) NSString *mimeType;
@property (nonatomic, copy) NSString *qualityLabel;
@property (nonatomic, copy) NSString *URL;
@end

@implementation TestPlaybackSource
- (id)videoDetails { return self; }
@end

static void testPlaybackStreams(void) {
    NSString *videoID = @"dQw4w9WgXcQ";
    TestPlaybackSource *streaming = [TestPlaybackSource new];
    TestPlaybackSource *matching = [TestPlaybackSource new];
    matching.videoId = @"";
    TestPlaybackSource *wrapper = [TestPlaybackSource new];
    wrapper.videoID = videoID;
    wrapper.playerData = matching;
    wrapper.streamingData = streaming;
    TestPlaybackSource *stale = [TestPlaybackSource new];
    stale.videoId = @"aaaaaaaaaaa";

    NSArray *sources = YTLPlaybackSourcesForVideo(@[stale, wrapper, wrapper], videoID);
    NSCAssert(([sources isEqual:@[matching, wrapper]]), @"Keep the matching native wrapper and data only once");
    matching.videoId = @"bbbbbbbbbbb";
    NSCAssert(YTLPlaybackSourcesForVideo(@[wrapper], videoID).count == 0, @"Reject a response for a different video");
}

static TestPlaybackSource *stream(NSString *url, NSString *mime, NSString *quality) {
    TestPlaybackSource *format = [TestPlaybackSource new];
    format.URL = url;
    format.mimeType = mime;
    format.qualityLabel = quality;
    return format;
}

static void testDownloadPlans(void) {
    NSString *videoID = @"dQw4w9WgXcQ";
    TestPlaybackSource *response = [TestPlaybackSource new];
    response.videoId = videoID;
    TestPlaybackSource *streaming = [TestPlaybackSource new];
    response.streamingData = streaming;
    TestPlaybackSource *mp4 = stream(@"https://r1.googlevideo.com/muxed?mime=video%2Fmp4", nil, @"720p");
    TestPlaybackSource *invalidHost = stream(@"https://r1.googlevideo.com.example.org/muxed", @"video/mp4", @"2160p");
    TestPlaybackSource *insecure = stream(@"http://r1.googlevideo.com/muxed", @"video/mp4", @"2160p");
    TestPlaybackSource *credentials = stream(@"https://user@r1.googlevideo.com/muxed", @"video/mp4", @"2160p");
    streaming.formatsArray = @[mp4, invalidHost, insecure, credentials];

    TestPlaybackSource *video = stream(@"https://r1.googlevideo.com/video", @"video/mp4; codecs=\"avc1.640028\"", @"1080p");
    TestPlaybackSource *wrapped = stream(@"https://r1.googlevideo.com/native-video", nil, @"1440p");
    wrapped.videoOnly = YES;
    TestPlaybackSource *resolved = stream(video.URL, nil, nil);
    resolved.formatStream = video;
    TestPlaybackSource *alternateAudio = stream(@"https://r1.googlevideo.com/alternate", @"audio/mp4", nil);
    TestPlaybackSource *audio = stream(@"https://r1.googlevideo.com/audio", @"audio/mp4", nil);
    TestPlaybackSource *defaultTrack = [TestPlaybackSource new];
    defaultTrack.audioIsDefault = YES;
    audio.audioTrack = defaultTrack;
    TestPlaybackSource *webm = stream(@"https://r1.googlevideo.com/webm", @"video/webm", @"2160p");
    streaming.adaptiveStreams = @[wrapped, resolved, alternateAudio, audio];
    streaming.adaptiveFormatsArray = @[webm, video, invalidHost, insecure, credentials];

    NSUInteger videoCount = 0, audioCount = 0;
    NSArray *plans = YTLVideoDownloadPlans(YTLPlaybackSourcesForVideo(@[response], videoID), @[], &videoCount, &audioCount);
    NSURL *bestVideoURL = [NSURL URLWithString:wrapped.URL];
    NSURL *videoURL = [NSURL URLWithString:video.URL];
    NSURL *defaultAudioURL = [NSURL URLWithString:audio.URL];
    NSURL *alternateAudioURL = [NSURL URLWithString:alternateAudio.URL];
    NSArray *expected = @[@[bestVideoURL, defaultAudioURL], @[videoURL, defaultAudioURL],
                          @[bestVideoURL, alternateAudioURL], @[videoURL, alternateAudioURL]];
    NSCAssert([plans isEqualToArray:expected], @"Pair each video-only track with audio, preferring default audio and higher quality");
    NSCAssert(videoCount == 2 && audioCount == 2, @"Count unique compatible URLs without exposing them");
    NSCAssert(YTLVideoDownloadPlans(YTLPlaybackSourcesForVideo(@[response], @"aaaaaaaaaaa"), @[], NULL, NULL).count == 0,
              @"Media for a different video must never be selected");

    streaming.adaptiveStreams = nil;
    NSCAssert(YTLVideoDownloadPlans(@[response], @[], NULL, NULL).count == 0, @"A progressive file cannot replace a missing audio track");
}

static void testNativeFormatsWithoutRawResponse(void) {
    TestPlaybackSource *provider = [TestPlaybackSource new];
    TestPlaybackSource *wrappedVideo = stream(@"https://r1.googlevideo.com/wrapper", nil, @"720p");
    TestPlaybackSource *rawVideo = stream(@"https://r1.googlevideo.com/raw-video", nil, @"720p");
    TestPlaybackSource *wrappedAudio = stream(@"https://r1.googlevideo.com/native-audio", nil, nil);
    wrappedVideo.formatStream = rawVideo;
    provider.selectableVideoFormats = @[wrappedVideo];
    provider.selectedAudioFormat = wrappedAudio;
    NSArray *expected = @[@[[NSURL URLWithString:rawVideo.URL], [NSURL URLWithString:wrappedAudio.URL]]];
    NSCAssert([YTLVideoDownloadPlans(@[], @[provider], NULL, NULL) isEqualToArray:expected],
              @"Use the raw format URL and the selected native audio even when the response has no adaptive array");
}

int main(void) {
    @autoreleasepool {
        SEL getter = @selector(playerResponse);
        NSCAssert(YTLMediaObjectProperty([NSObject new], getter) == nil, @"Missing getter must be safe");
        NSCAssert(YTLMediaObjectProperty([IncompatiblePlayer new], getter) == nil, @"Scalar getter must be ignored");
        NSCAssert([YTLMediaObjectProperty([LegacyPlayer new], getter) isEqual:@"legacy response"],
                  @"Compatible getter must still return its value");

        testPlaybackStreams();
        testDownloadPlans();
        testNativeFormatsWithoutRawResponse();
    }
    return 0;
}
