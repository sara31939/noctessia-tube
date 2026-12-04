#import <Foundation/Foundation.h>
#import <CoreMedia/CMTime.h>

id YTLMediaObjectProperty(id object, SEL getter);
NSString *YTLPlaybackVideoID(id response);
NSArray *YTLPlaybackSourcesForVideo(NSArray *responses, NSString *videoID);
void YTLSkipSponsorSegment(id player, NSString *videoID, NSTimeInterval time,
                           NSTimeInterval duration, void (^seek)(NSTimeInterval));

// Each plan pairs a temporary video track with a separate audio track, in that order.
NSArray<NSArray<NSURL *> *> *YTLVideoDownloadPlans(NSArray *sources, NSArray *formatProviders);

// Completion runs on the main queue. A successful result owns one temporary folder.
// The returned block cancels an active transfer or export.
dispatch_block_t YTLStartVideoDownload(NSArray<NSArray<NSURL *> *> *plans, NSString *videoID,
                                       void (^completion)(NSURL *file));
void YTLRemoveVideoDownload(NSURL *file);

@class AVAssetExportSession;
AVAssetExportSession *YTLCreateMP4Export(NSURL *video, NSURL *audio, NSURL *output, CMTime maximumDuration);

void YTLRememberSABRRequest(NSURLRequest *request, NSData *plainBody);
NSURLRequest *YTLSABRRequestForVideo(NSArray<NSString *> *playbackNonces, NSArray<NSURL *> *streamURLs);
dispatch_block_t YTLStartSABRDownload(NSURLRequest *request, NSString *videoID,
                                      void (^completion)(NSURL *file, NSString *errorKey));
