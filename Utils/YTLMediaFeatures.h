#import <Foundation/Foundation.h>

id YTLMediaObjectProperty(id object, SEL getter);
NSArray *YTLPlaybackSourcesForVideo(NSArray *responses, NSString *videoID);
NSDictionary<NSString *, NSArray<NSURL *> *> *YTLDownloadStreamURLs(NSArray *sources);
void YTLSkipSponsorSegment(id player, NSString *videoID, NSTimeInterval time,
                           NSTimeInterval duration, void (^seek)(NSTimeInterval));

typedef NS_ENUM(NSInteger, YTLVideoDownloadStatus) {
    YTLVideoDownloadSuccess,
    YTLVideoDownloadNoPlaybackData,
    YTLVideoDownloadNoStreams,
    YTLVideoDownloadFailed
};

void YTLDownloadVideo(NSArray *sources, NSString *videoID,
                      void (^completion)(NSURL *file, YTLVideoDownloadStatus status));

@class AVAsset;
void YTLDownloadWatchAsset(AVAsset *asset, NSTimeInterval duration, NSArray *sources, NSString *videoID,
                           void (^completion)(NSURL *file, YTLVideoDownloadStatus status));
