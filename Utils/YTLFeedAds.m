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

YTLFeedKind YTLFeedKindsForTemplate(NSString *templateName) {
    if (!templateName.length) return 0;
    NSString *name = templateName.lowercaseString;
    YTLFeedKind kinds = 0;
    if ([name containsString:@"shorts_shelf"] || [name containsString:@"shorts-shelf"] ||
        [name containsString:@"shorts-grid"] || [name containsString:@"shorts_grid"] ||
        [name containsString:@"shorts_video_cell"] || [name containsString:@"shorts_lockup"] ||
        [name containsString:@"shorts-lockup"] || [name containsString:@"6shorts"] ||
        [name containsString:@"reel_shelf"] || [name containsString:@"reel_item"]) kinds |= YTLFeedShorts;
    if ([name containsString:@"post_shelf"] || [name containsString:@"id.ui.backstage.original_post"] ||
        [name containsString:@"text_post_root.eml"] || [name containsString:@"post_base_wrapper_slim.eml"] ||
        [name containsString:@"community_post.eml"] || [name containsString:@"community_post_shelf"]) kinds |= YTLFeedCommunity;
    if ([name containsString:@"mix-watch"]) kinds |= YTLFeedMix;
    if ([name containsString:@"yt_outline_radar_live_24pt"] || [name containsString:@"_live.jpg?"] ||
        [name containsString:@"live_frame.jpg?"] || [name containsString:@"immersive_live_header.eml"]) kinds |= YTLFeedLive;
    if ([name containsString:@"horizontal_shelf.eml"] || [name containsString:@"news_shelf_inline_playback"] ||
        [name containsString:@"eml.horizontal-shelf"]) kinds |= YTLFeedHorizontal;
    if ([name containsString:@"chips_shelf.eml"] && ![name containsString:@"video_lockup"] &&
        ![name containsString:@"shorts_video"]) kinds |= YTLFeedMoreTopics;
    if ([name containsString:@"horizontal_gaming_shelf.eml"] || [name containsString:@".com/playables/"] ||
        [name containsString:@"playables_shelf"]) kinds |= YTLFeedPlayables;
    return kinds;
}

YTLFeedKind YTLFeedKindsForEntry(id entry) {
    YTLFeedKind kinds = 0;
    if (YTLAdFlagIsSet(entry, @selector(hasReelShelfRenderer)) || YTLAdFlagIsSet(entry, @selector(hasReelItemRenderer))) {
        kinds |= YTLFeedShorts;
    }
    if (YTLAdFlagIsSet(entry, @selector(hasCommunityPostSectionRenderer)) || YTLAdFlagIsSet(entry, @selector(hasBackstagePostRenderer))) {
        kinds |= YTLFeedCommunity;
    }
    if (YTLAdFlagIsSet(entry, @selector(hasAutomixPreviewVideoRenderer))) kinds |= YTLFeedMix;
    if (YTLAdFlagIsSet(entry, @selector(hasHorizontalCardListRenderer))) kinds |= YTLFeedHorizontal;
    id element = [entry respondsToSelector:@selector(elementRenderer)] ? [entry elementRenderer] : entry;
    Class elementClass = objc_lookUpClass("YTIElementRenderer");
    if ([element isKindOfClass:elementClass]) kinds |= YTLFeedKindsForTemplate([element description]);
    return kinds;
}

BOOL YTLIsShortsURL(NSURL *url) {
    NSString *scheme = url.scheme.lowercaseString;
    NSString *host = url.host.lowercaseString;
    BOOL appScheme = [scheme isEqualToString:@"youtube"] || [scheme isEqualToString:@"vnd.youtube"];
    NSArray<NSString *> *components = url.pathComponents;
    if (appScheme && !components.count) {
        components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].path.pathComponents;
    }
    NSString *first = components.firstObject;
    if ([first isEqualToString:@"/"] && components.count > 1) first = components[1];
    first = first.lowercaseString;
    if (appScheme) {
        if ([host isEqualToString:@"shorts"]) return YES;
        if (!host.length) return [first isEqualToString:@"shorts"];
    }
    BOOL youtube = [host isEqualToString:@"youtube.com"] || [host hasSuffix:@".youtube.com"];
    return youtube && [first isEqualToString:@"shorts"];
}
