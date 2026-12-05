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
@property (nonatomic, copy) NSString *title;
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
    stale.title = @"Previous video";
    matching.title = @"  選択した動画  \n";

    NSArray *sources = YTLPlaybackSourcesForVideo(@[stale, wrapper, wrapper], videoID);
    NSCAssert(([sources isEqual:@[matching, wrapper]]), @"Keep the matching native wrapper and data only once");
    NSCAssert([YTLPlaybackTitleFromSources(sources) isEqual:@"選択した動画"], @"Read the title from the matching player data");
    matching.title = @" \n";
    wrapper.title = @"Fallback title";
    NSCAssert([YTLPlaybackTitleFromSources(sources) isEqual:@"Fallback title"], @"Skip empty titles");
    matching.videoId = @"bbbbbbbbbbb";
    NSArray *mismatched = YTLPlaybackSourcesForVideo(@[stale, wrapper], videoID);
    NSCAssert(mismatched.count == 0 && !YTLPlaybackTitleFromSources(mismatched), @"Reject titles and streams for a different video");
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

    NSArray *plans = YTLVideoDownloadPlans(YTLPlaybackSourcesForVideo(@[response], videoID), @[]);
    NSURL *bestVideoURL = [NSURL URLWithString:wrapped.URL];
    NSURL *videoURL = [NSURL URLWithString:video.URL];
    NSURL *defaultAudioURL = [NSURL URLWithString:audio.URL];
    NSURL *alternateAudioURL = [NSURL URLWithString:alternateAudio.URL];
    NSArray *expected = @[@[bestVideoURL, defaultAudioURL], @[videoURL, defaultAudioURL],
                          @[bestVideoURL, alternateAudioURL], @[videoURL, alternateAudioURL]];
    NSCAssert([plans isEqualToArray:expected], @"Pair each video-only track with audio, preferring default audio and higher quality");
    NSDictionary *byHeight = YTLVideoDownloadPlansByHeight(YTLPlaybackSourcesForVideo(@[response], videoID), @[]);
    NSCAssert([byHeight[@0] isEqual:expected], @"Keep automatic selection in the original order");
    NSCAssert(([byHeight[@1080] isEqual:@[@[videoURL, defaultAudioURL], @[videoURL, alternateAudioURL]]]),
              @"Select only the requested video height, retaining the available audio tracks");
    NSCAssert(!byHeight[@2160], @"Do not offer the height of streams rejected by the URL checks");
    NSCAssert(YTLVideoDownloadPlans(YTLPlaybackSourcesForVideo(@[response], @"aaaaaaaaaaa"), @[]).count == 0,
              @"Media for a different video must never be selected");

    streaming.adaptiveStreams = nil;
    NSCAssert(YTLVideoDownloadPlans(@[response], @[]).count == 0, @"A progressive file cannot replace a missing audio track");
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
    NSCAssert([YTLVideoDownloadPlans(@[], @[provider]) isEqualToArray:expected],
              @"Use the raw format URL and the selected native audio even when the response has no adaptive array");
}

static void testSABRPlaybackBinding(void) {
    // Fields 1 and 5 identify the native playback request. Never inspect stream credentials in the test.
    const uint8_t data[] = {0x0a, 0x02, 0x08, 0x01, 0x2a, 0x01, 0x01};
    NSData *body = [NSData dataWithBytes:data length:sizeof(data)];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:
        @"https://r1.googlevideo.com/videoplayback?id=test-resource&cpn=test-nonce"]];
    request.HTTPMethod = @"POST";
    [request setValue:@"test-secret" forHTTPHeaderField:@"Authorization"];
    YTLRememberSABRRequest(request, body);

    NSURLRequest *matched = YTLSABRRequestForVideo(@[@"test-nonce"], @[]);
    NSCAssert([matched.HTTPBody isEqual:body], @"Use the native SABR body for the active playback nonce");
    NSCAssert(![matched valueForHTTPHeaderField:@"Authorization"], @"Do not copy unrelated authorization headers");
    NSCAssert(YTLSABRRequestForVideo(@[], @[request.URL]), @"Match a known streaming resource when there is no nonce");
    NSCAssert(!YTLSABRRequestForVideo(@[@"other-nonce"], @[request.URL]), @"Do not match a different playback session");
    NSURL *uncaptured = [NSURL URLWithString:@"https://r1.googlevideo.com/videoplayback?id=uncaptured-resource"];
    NSCAssert(!YTLSABRRequestForVideo(@[], @[uncaptured]), @"The streaming URL can arrive before its native request");
    NSCAssert(YTLSABRRequestForVideo(@[], @[uncaptured, request.URL]), @"An uncaptured stream must not stop the lookup");

    request.URL = [NSURL URLWithString:@"https://r1.googlevideo.com.example.org/videoplayback?cpn=wrong-host"];
    YTLRememberSABRRequest(request, body);
    NSCAssert(!YTLSABRRequestForVideo(@[@"wrong-host"], @[]), @"Only accept native Googlevideo media requests");
}

static void testSABRDownloadHeights(void) {
    const uint8_t data[] = {
        0x0a, 0x02, 0x08, 0x01,
        0x2a, 0x0c, 0x0a, 0x0a, 0x32, 0x03, 0x08, 0x88, 0x01, 0x32, 0x03, 0x08, 0x8c, 0x01,
        0x8a, 0x01, 0x03, 0x08, 0x89, 0x01,
        0x8a, 0x01, 0x03, 0x08, 0xab, 0x02,
        0x8a, 0x01, 0x03, 0x08, 0xf8, 0x01,
    };
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:
        @"https://r1.googlevideo.com/videoplayback?id=resolution-test"]];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSData dataWithBytes:data length:sizeof(data)];
    NSCAssert(([YTLSABRDownloadHeights(request) isEqual:@[@720, @1080]]),
              @"Offer unique MP4 heights from the current preferred and configured formats");
    request.URL = [NSURL URLWithString:@"https://r1.googlevideo.com/videoplayback?expire=1"];
    NSCAssert(!YTLSABRDownloadHeights(request).count, @"Expired playback sessions do not advertise heights");
}

static void testSponsorBlock(void) {
    NSArray *fixture = @[
        @{@"videoID": @"abcdefghijk", @"segments": @[
            @{@"category": @"intro", @"actionType": @"skip", @"segment": @[@6, @12], @"videoDuration": @30},
            @{@"category": @"sponsor", @"actionType": @"skip", @"segment": @[@2, @8], @"videoDuration": @30},
            @{@"category": @"sponsor", @"actionType": @"skip", @"segment": @[@18, @22], @"videoDuration": @60},
            @{@"category": @"sponsor", @"actionType": @"mute", @"segment": @[@22, @29]},
            @{@"category": @"sponsor", @"actionType": @"skip", @"segment": @[@25, @24]},
            @{@"category": @"filler", @"actionType": @"skip", @"segment": @[@12, @18]},
        ]},
        @{@"videoID": @"otherVideo1", @"segments": @[
            @{@"category": @"sponsor", @"actionType": @"skip", @"segment": @[@0, @30]},
        ]},
    ];
    NSData *payload = [NSJSONSerialization dataWithJSONObject:fixture options:0 error:NULL];
    NSArray *segments = YTLSponsorSegments(payload, @"abcdefghijk", @[@"sponsor", @"intro"]);
    NSCAssert(segments.count == 3, @"Only use valid selected skip categories for the current exact video");
    NSCAssert(YTLSponsorSkipPosition(segments, 3, 30) > 12, @"Seek past overlapping segments");
    NSCAssert(YTLSponsorSkipPosition(segments, 14, 30) == 14, @"Do not skip unselected categories");
    NSCAssert(YTLSponsorSkipPosition(segments, 20, 30) == 20, @"Ignore a segment from a different revision");
    NSCAssert(YTLSponsorSkipPosition(segments, 3, 0) == 3, @"Wait until the player's duration is available");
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
        testSABRPlaybackBinding();
        testSABRDownloadHeights();
        testSponsorBlock();
    }
    return 0;
}
