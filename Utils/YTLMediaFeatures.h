#import <Foundation/Foundation.h>

id YTLMediaObjectProperty(id object, SEL getter);
NSString *YTLPlaybackVideoID(id response);
NSArray *YTLPlaybackSourcesForVideo(NSArray *responses, NSString *videoID);
void YTLSkipSponsorSegment(id player, NSString *videoID, NSTimeInterval time,
                           NSTimeInterval duration, void (^seek)(NSTimeInterval));

// Each plan pairs a temporary video track with a separate audio track, in that order.
NSArray<NSArray<NSURL *> *> *YTLVideoDownloadPlans(NSArray *sources, NSArray *formatProviders,
                                                  NSUInteger *videoCount, NSUInteger *audioCount);

// Completion runs on the main queue. A successful result owns one temporary folder.
// The returned block cancels an active transfer or export.
dispatch_block_t YTLStartVideoDownload(NSArray<NSArray<NSURL *> *> *plans, NSString *videoID,
                                       void (^completion)(NSURL *file));
void YTLRemoveVideoDownload(NSURL *file);
