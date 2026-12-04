#import <Foundation/Foundation.h>
#import "../Utils/YTLFeedAds.h"

@interface TestAdOptions : NSObject
@property (nonatomic) BOOL hasAdLoggingData;
@end
@implementation TestAdOptions
@end

@interface YTIElementRenderer : NSObject
@property (nonatomic, copy) NSString *elementDescription;
@property (nonatomic, strong) TestAdOptions *compatibilityOptions;
@end
@implementation YTIElementRenderer
- (BOOL)hasCompatibilityOptions { return self.compatibilityOptions != nil; }
- (NSString *)description { return self.elementDescription; }
@end

@interface TestFeedEntry : NSObject
@property (nonatomic, strong) YTIElementRenderer *elementRenderer;
@property (nonatomic) BOOL hasAdSlotRenderer;
@end
@implementation TestFeedEntry
@end

int main(void) {
    @autoreleasepool {
        YTIElementRenderer *video = [YTIElementRenderer new];
        video.elementDescription = @"<renderer template=video_card.eml title=\"スポンサーについて\">";
        YTIElementRenderer *similarName = [YTIElementRenderer new];
        similarName.elementDescription = @"<renderer template=unrelated_feed_ad_metadata_preview.eml>";
        YTIElementRenderer *layout = [YTIElementRenderer new];
        layout.elementDescription = @"<renderer template=feed_ad_metadata.eml>";
        YTIElementRenderer *shopping = [YTIElementRenderer new];
        shopping.elementDescription = @"<renderer template=shopping_carousel.eml>";
        TestFeedEntry *wrappedAd = [TestFeedEntry new];
        wrappedAd.elementRenderer = shopping;
        TestFeedEntry *slot = [TestFeedEntry new];
        slot.hasAdSlotRenderer = YES;
        YTIElementRenderer *loggedAd = [YTIElementRenderer new];
        loggedAd.compatibilityOptions = [TestAdOptions new];
        loggedAd.compatibilityOptions.hasAdLoggingData = YES;

        NSObject *continuation = [NSObject new];
        NSArray *mixed = @[layout, video, wrappedAd, slot, similarName, loggedAd, continuation];
        NSArray *expected = @[video, similarName, continuation];
        NSCAssert([YTLFeedEntriesByRemovingAds(mixed, YES) isEqualToArray:expected], @"Keep ordinary feed entries in order");
        NSCAssert(mixed.count == 7, @"Filtering must leave the source array intact");
        NSCAssert(YTLFeedEntriesByRemovingAds(mixed, NO) == mixed, @"Honor the ad-blocking preference");
        NSCAssert(YTLFeedEntriesByRemovingAds(expected, YES) == expected, @"Keep unchanged batches intact");
        NSCAssert(YTLFeedEntriesByRemovingAds(@[layout, wrappedAd, slot, loggedAd], YES).count == 0,
                  @"Drop batches that are entirely ads");
        NSCAssert(YTLIsAdEntry(wrappedAd) && !YTLIsAdEntry(video), @"Recognize ad replacements");
    }
    return 0;
}
