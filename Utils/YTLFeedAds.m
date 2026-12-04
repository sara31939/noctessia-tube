#import "YTLFeedAds.h"
#import <objc/message.h>
#import <objc/runtime.h>

@protocol YTLFeedElementAccess
- (id)elementRenderer;
- (id)compatibilityOptions;
@end

static BOOL YTLAdFlagIsSet(id object, SEL flag) {
    return [object respondsToSelector:flag] && ((BOOL (*)(id, SEL))objc_msgSend)(object, flag);
}

static BOOL YTLIsAdElement(id<YTLFeedElementAccess> renderer) {
    if (YTLAdFlagIsSet(renderer, @selector(hasCompatibilityOptions)) &&
        [(id)renderer respondsToSelector:@selector(compatibilityOptions)] &&
        YTLAdFlagIsSet(renderer.compatibilityOptions, @selector(hasAdLoggingData))) return YES;

    // On some YouTube versions the template name is embedded in the renderer description.
    static NSRegularExpression *adLayouts;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        adLayouts = [NSRegularExpression regularExpressionWithPattern:
            @"(?<![A-Za-z0-9_])(?:brand_promo|brand_video_shelf|eml\\.expandable_metadata\\.vpp|"
             "feed_ad_metadata|full_width_portrait_image_layout|full_width_square_image_layout|"
             "grid_ads_image_layout|landscape_image_wide_button_layout|text_search_ad|"
             "product_carousel|product_engagement_panel|product_item|shopping_carousel|"
             "shopping_item_card_list|video_display_full_layout|video_display_full_buttoned_layout)"
             "(?![A-Za-z0-9_])" options:0 error:NULL];
    });
    NSString *description = [(id)renderer description];
    return description.length && [adLayouts firstMatchInString:description options:0
                                                         range:NSMakeRange(0, description.length)] != nil;
}

BOOL YTLIsAdEntry(id entry) {
    Class elementClass = objc_lookUpClass("YTIElementRenderer");
    if ([entry isKindOfClass:elementClass]) return YTLIsAdElement(entry);

    const SEL adFlags[] = {
        @selector(hasPromotedVideoRenderer), @selector(hasCompactPromotedVideoRenderer),
        @selector(hasPromotedVideoInlineMutedRenderer), @selector(hasAdSlotRenderer),
        @selector(hasDisplayAdRenderer), @selector(hasPromotedSparklesWebRenderer),
        @selector(hasPromotedSparklesTextSearchRenderer)
    };
    for (NSUInteger index = 0; index < sizeof(adFlags) / sizeof(adFlags[0]); index++) {
        if (YTLAdFlagIsSet(entry, adFlags[index])) return YES;
    }
    id renderer = [entry respondsToSelector:@selector(elementRenderer)] ? [entry elementRenderer] : nil;
    return [renderer isKindOfClass:elementClass] && YTLIsAdElement(renderer);
}

NSArray *YTLFeedEntriesByRemovingAds(NSArray *entries, BOOL removeAds) {
    if (!removeAds) return entries;
    NSIndexSet *adIndexes = [entries indexesOfObjectsPassingTest:^BOOL(id entry, NSUInteger index, BOOL *stop) {
        return YTLIsAdEntry(entry);
    }];
    if (adIndexes.count == 0) return entries;
    NSMutableArray *filteredEntries = [entries mutableCopy];
    [filteredEntries removeObjectsAtIndexes:adIndexes];
    return filteredEntries;
}
