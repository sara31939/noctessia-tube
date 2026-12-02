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
@property (nonatomic, strong) id playerData;
@property (nonatomic, strong) id streamingData;
@property (nonatomic, strong) NSArray *formatsArray;
@property (nonatomic, strong) NSArray *adaptiveStreams;
@property (nonatomic, strong) id formatStream;
@property (nonatomic, copy) NSString *mimeType;
@property (nonatomic, copy) NSString *qualityLabel;
@property (nonatomic, copy) NSString *URL;
@end

@implementation TestPlaybackSource
- (id)videoDetails { return self; }
@end

static void testPlaybackStreams(void) {
    NSString *videoID = @"dQw4w9WgXcQ";
    TestPlaybackSource *videoFormat = [TestPlaybackSource new];
    videoFormat.mimeType = @"video/mp4; codecs=\"hvc1\"";
    videoFormat.URL = @"https://r2.googlevideo.com/videoplayback?itag=137";
    TestPlaybackSource *resolvedVideo = [TestPlaybackSource new];
    resolvedVideo.formatStream = videoFormat;
    resolvedVideo.URL = @"https://r1.googlevideo.com/videoplayback?itag=137";
    TestPlaybackSource *audioFormat = [TestPlaybackSource new];
    audioFormat.URL = @"https://r1.googlevideo.com/videoplayback?itag=140&mime=audio%2Fmp4";
    TestPlaybackSource *untrustedMuxed = [TestPlaybackSource new];
    untrustedMuxed.mimeType = @"video/mp4";
    untrustedMuxed.URL = @"https://googlevideo.com.example.com/video.mp4";
    TestPlaybackSource *rawData = [TestPlaybackSource new];
    rawData.formatsArray = @[untrustedMuxed];
    TestPlaybackSource *streaming = [TestPlaybackSource new];
    streaming.streamingData = rawData;
    streaming.adaptiveStreams = @[resolvedVideo, audioFormat];
    TestPlaybackSource *matching = [TestPlaybackSource new];
    matching.videoId = videoID;
    TestPlaybackSource *wrapper = [TestPlaybackSource new];
    wrapper.playerData = matching;
    wrapper.streamingData = streaming;
    TestPlaybackSource *stale = [TestPlaybackSource new];
    stale.videoId = @"aaaaaaaaaaa";

    NSArray *sources = YTLPlaybackSourcesForVideo(@[stale, wrapper, wrapper], videoID);
    NSCAssert(([sources isEqual:@[matching, wrapper]]), @"Keep the matching native wrapper and data only once");
    NSDictionary<NSString *, NSArray<NSURL *> *> *streams = YTLDownloadStreamURLs(sources);
    NSArray *expectedVideo = @[[NSURL URLWithString:resolvedVideo.URL], [NSURL URLWithString:videoFormat.URL]];
    NSCAssert([streams[@"video"] isEqual:expectedVideo], @"Keep the resolved video and its direct fallback in order");
    NSCAssert([streams[@"audio"].firstObject isEqual:[NSURL URLWithString:audioFormat.URL]], @"Accept MP4 audio identified in the URL");
    NSCAssert(!streams[@"muxed"], @"Ignore URLs outside the media host");
    YTLDownloadVideo(@[matching], videoID, ^(NSURL *file, YTLVideoDownloadStatus status) {
        NSCAssert(!file && status == YTLVideoDownloadNoStreams, @"Report missing MP4 streams separately");
    });
}

int main(void) {
    @autoreleasepool {
        SEL getter = @selector(playerResponse);
        NSCAssert(YTLMediaObjectProperty([NSObject new], getter) == nil, @"Missing getter must be safe");
        NSCAssert(YTLMediaObjectProperty([IncompatiblePlayer new], getter) == nil, @"Scalar getter must be ignored");
        NSCAssert([YTLMediaObjectProperty([LegacyPlayer new], getter) isEqual:@"legacy response"],
                  @"Compatible getter must still return its value");

        __block NSUInteger callbacks = 0;
        YTLDownloadVideo(@[], @"dQw4w9WgXcQ", ^(NSURL *file, YTLVideoDownloadStatus status) {
            NSCAssert(file == nil && status == YTLVideoDownloadNoPlaybackData,
                      @"Missing playback data must report an unavailable file");
            callbacks++;
        });
        NSCAssert(callbacks == 1, @"An unavailable download must complete once");
        testPlaybackStreams();
    }
    return 0;
}
