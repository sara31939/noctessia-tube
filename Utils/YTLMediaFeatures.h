#import <Foundation/Foundation.h>

id YTLMediaObjectProperty(id object, SEL getter);
NSArray *YTLPlaybackSourcesForVideo(NSArray *responses, NSString *videoID);
void YTLSkipSponsorSegment(id player, NSString *videoID, NSTimeInterval time,
                           NSTimeInterval duration, void (^seek)(NSTimeInterval));

// Each plan contains an MP4 with its own audio, or a video URL followed by an audio URL.
NSArray<NSArray<NSURL *> *> *YTLVideoDownloadPlans(NSArray *sources);

// Completion runs on the main queue. A successful result owns one temporary folder.
// The returned block cancels an active transfer or export.
dispatch_block_t YTLStartVideoDownload(NSArray<NSArray<NSURL *> *> *plans, NSString *videoID,
                                       void (^completion)(NSURL *file));
void YTLRemoveVideoDownload(NSURL *file);
