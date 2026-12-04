#import <Foundation/Foundation.h>
#import <CoreMedia/CMTime.h>

id YTLMediaObjectProperty(id object, SEL getter);
NSString *YTLPlaybackVideoID(id response);
NSArray *YTLPlaybackSourcesForVideo(NSArray *responses, NSString *videoID);
NSString *YTLPlaybackTitleFromSources(NSArray *sources);
NSArray<NSString *> *YTLSponsorCategories(void);
NSArray<NSDictionary *> *YTLSponsorSegments(NSData *data, NSString *videoID, NSArray<NSString *> *categories);
NSTimeInterval YTLSponsorSkipPosition(NSArray<NSDictionary *> *segments, NSTimeInterval time, NSTimeInterval duration);
void YTLSkipSponsorSegment(id player, NSString *videoID, NSTimeInterval time, NSTimeInterval duration,
                           NSArray<NSString *> *categories, void (^seek)(NSTimeInterval));

// Each plan pairs a temporary video track with a separate audio track, in that order.
NSArray<NSArray<NSURL *> *> *YTLVideoDownloadPlans(NSArray *sources, NSArray *formatProviders);
// The zero key contains the automatic choices in their original order.
NSDictionary<NSNumber *, NSArray<NSArray<NSURL *> *> *> *YTLVideoDownloadPlansByHeight(NSArray *sources, NSArray *formatProviders);

// Progress and completion run on the main queue. A successful result owns one temporary folder.
// The returned block cancels an active transfer or export.
typedef void (^YTLVideoDownloadProgress)(double fraction);
dispatch_block_t YTLStartVideoDownload(NSArray<NSArray<NSURL *> *> *plans, NSString *videoID,
                                       YTLVideoDownloadProgress progress, void (^completion)(NSURL *file));
void YTLRemoveVideoDownload(NSURL *file);

@class AVAssetExportSession;
AVAssetExportSession *YTLCreateMP4Export(NSURL *video, NSURL *audio, NSURL *output, CMTime maximumDuration);

void YTLRememberSABRRequest(NSURLRequest *request, NSData *plainBody);
NSURLRequest *YTLSABRRequestForVideo(NSArray<NSString *> *playbackNonces, NSArray<NSURL *> *streamURLs);
NSArray<NSNumber *> *YTLSABRDownloadHeights(NSURLRequest *request);
dispatch_block_t YTLStartSABRDownload(NSURLRequest *request, NSString *videoID, NSInteger height,
                                      YTLVideoDownloadProgress progress, void (^completion)(NSURL *file, NSString *errorKey));
