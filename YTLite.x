#import "YTLite.h"
#import "Utils/YTLFeedAds.h"
#import "Utils/YTLMediaFeatures.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

static UIImage *YTImageNamed(NSString *imageName) {
    return [UIImage imageNamed:imageName inBundle:[NSBundle mainBundle] compatibleWithTraitCollection:nil];
}

static char watchPlaybackResponseKey;

static id YTLWatchPlayerItem(YTPlayerViewController *player) {
    id active = YTLMediaObjectProperty(player, @selector(activeVideo));
    return YTLMediaObjectProperty(active, @selector(playerItem));
}

static id YTLActiveVideoData(id controller) {
    return YTLMediaObjectProperty(controller, @selector(videoData)) ?: YTLMediaObjectProperty(controller, @selector(singleVideo));
}

static BOOL YTLCurrentFormatsMatchVideo(YTPlayerViewController *player, id controller, id item, NSString *videoID) {
    NSString *itemID = YTLPlaybackVideoID(YTLMediaObjectProperty(item, @selector(video)));
    NSString *controllerID = YTLPlaybackVideoID(YTLActiveVideoData(controller));
    if ((itemID && ![videoID isEqual:itemID]) || (controllerID && ![videoID isEqual:controllerID])) return NO;
    return itemID || controllerID || [videoID isEqual:YTLMediaObjectProperty(player, @selector(currentVideoID))];
}

static NSArray *watchResponseSourcesForVideo(YTPlayerViewController *player, NSString *videoID) {
    if (!player || videoID.length == 0) return @[];
    id overlay = player.activeVideoPlayerOverlay;
    id playback = YTLMediaObjectProperty(player, @selector(contentPlaybackData));
    id controller = YTLMediaObjectProperty(player, @selector(activeVideo));
    id active = YTLActiveVideoData(controller);
    id activePlayback = YTLMediaObjectProperty(active, @selector(playbackData));
    id responses[] = {
        YTLMediaObjectProperty(player, @selector(contentPlayerResponse)),
        YTLMediaObjectProperty(playback, @selector(playerResponse)),
        YTLMediaObjectProperty(playback, @selector(video)),
        overlay ? objc_getAssociatedObject(overlay, &watchPlaybackResponseKey) : nil,
        objc_getAssociatedObject(player, &watchPlaybackResponseKey),
        YTLMediaObjectProperty(activePlayback, @selector(playerResponse)),
        YTLMediaObjectProperty(activePlayback, @selector(video)),
        YTLMediaObjectProperty(player, @selector(playerResponse)),
        YTLMediaObjectProperty(active, @selector(video)),
        YTLMediaObjectProperty(YTLWatchPlayerItem(player), @selector(video))
    };
    NSMutableArray *availableResponses = [NSMutableArray array];
    for (NSUInteger index = 0; index < sizeof(responses) / sizeof(responses[0]); index++) {
        if (responses[index]) [availableResponses addObject:responses[index]];
    }
    return YTLPlaybackSourcesForVideo(availableResponses, videoID);
}

static NSDictionary<NSNumber *, NSArray<NSArray<NSURL *> *> *> *YTLWatchDownloadPlansByHeight(YTPlayerViewController *player, NSString *videoID) {
    if (![videoID isEqual:YTLMediaObjectProperty(player, @selector(contentVideoID))] ||
        ([player respondsToSelector:@selector(isPlayingAd)] && player.isPlayingAd)) return @{};

    id controller = YTLMediaObjectProperty(player, @selector(activeVideo));
    id item = YTLWatchPlayerItem(player);
    NSMutableArray *providers = [NSMutableArray array];
    if (YTLCurrentFormatsMatchVideo(player, controller, item, videoID)) {
        if (controller) [providers addObject:controller];
        if (item) [providers addObject:item];
    }
    return YTLVideoDownloadPlansByHeight(watchResponseSourcesForVideo(player, videoID), providers);
}

// YouTube-X (https://github.com/PoomSmart/YouTube-X/)
// Background Playback
%hook YTIPlayabilityStatus
- (BOOL)isPlayableInBackground { return ytlBool(@"backgroundPlayback") || %orig; }
%end

%hook MLVideo
- (BOOL)playableInBackground { return ytlBool(@"backgroundPlayback") || %orig; }
%end

// Disable Ads
%hook YTIPlayerResponse
- (BOOL)isMonetized { return ytlBool(@"noAds") ? NO : %orig; }
- (NSMutableArray *)playerAdsArray { return ytlBool(@"noAds") ? [NSMutableArray array] : %orig; }
- (NSMutableArray *)adSlotsArray { return ytlBool(@"noAds") ? [NSMutableArray array] : %orig; }
- (NSMutableArray *)adPlacementsArray { return ytlBool(@"noAds") ? [NSMutableArray array] : %orig; }
- (id)adBreakParams { return ytlBool(@"noAds") ? nil : %orig; }
- (id)adNextParams { return ytlBool(@"noAds") ? nil : %orig; }
%end

%hook YTDataUtils
+ (id)spamSignalsDictionary { return ytlBool(@"noAds") ? nil : %orig; }
+ (id)spamSignalsDictionaryWithoutIDFA { return ytlBool(@"noAds") ? nil : %orig; }
%end

%hook YTAdsInnerTubeContextDecorator
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
%end

%hook YTAccountScopedAdsInnerTubeContextDecorator
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
%end

%hook YTAccountScopedAdsInnerTubeContextDecoratorImpl
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
- (void)decorateContext:(id)context serviceType:(long long)type { if (!ytlBool(@"noAds")) %orig; }
%end

%hook YTAdsInnerTubeContextDecoratorImpl
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
- (void)decorateContext:(id)context serviceType:(long long)type { if (!ytlBool(@"noAds")) %orig; }
%end

static BOOL YTLIsPremiumOfferIdentifier(NSString *identifier) {
    NSString *name = identifier.lowercaseString;
    return [name containsString:@"premium_upsell"] || [name containsString:@"premium_promo"] ||
        [name containsString:@"get_youtube_premium"];
}

%hook YTIElementRenderer
// Companion ads can open a sponsor panel while the main video keeps playing.
- (id)companionAd { return ytlBool(@"noAds") ? nil : %orig; }
- (BOOL)hasCompanionAdRenderer { return ytlBool(@"noAds") ? NO : %orig; }
- (BOOL)hasAppPromoCompanionAdRenderer { return ytlBool(@"noAds") ? NO : %orig; }
- (BOOL)hasShoppingCompanionAdRenderer { return ytlBool(@"noAds") ? NO : %orig; }

- (NSData *)elementData {
    return (YTLFeedKindsForTemplate(self.description) & YTLFeedShorts) ? nil : %orig;
}
%end

static BOOL YTLIsPremiumOfferEntry(id entry) {
    id renderer = [entry isKindOfClass:%c(YTIElementRenderer)] ? entry :
        ([entry respondsToSelector:@selector(elementRenderer)] ? [entry elementRenderer] : nil);
    // Use the renderer's template name, rather than visible text from the whole feed item.
    NSString *name = [renderer description];
    return name.length <= 96 && YTLIsPremiumOfferIdentifier(name);
}

static BOOL YTLIsHomeFeed(UIResponder *responder) {
    for (; responder;) {
        if ([responder isKindOfClass:%c(YTBrowseViewController)]) {
            return [YTLMediaObjectProperty(responder, @selector(browseIdentifier)) isEqual:@"FEwhat_to_watch"];
        }
        UIViewController *controller = [responder isKindOfClass:UIViewController.class] ? (UIViewController *)responder : nil;
        responder = controller.parentViewController ?: responder.nextResponder;
    }
    return NO;
}

static YTLFeedKind YTLHiddenFeedKinds(BOOL home) {
    YTLFeedKind kinds = YTLFeedShorts;
    if (ytlBool(@"hideCommunityPosts")) kinds |= YTLFeedCommunity;
    if (ytlBool(@"hideMixPlaylists")) kinds |= YTLFeedMix;
    if (ytlBool(@"hideMoreTopicsChip")) kinds |= YTLFeedMoreTopics;
    if (ytlBool(@"hidePlayables")) kinds |= YTLFeedPlayables;
    if (home && ytlBool(@"hideHorizontalFeeds")) kinds |= YTLFeedHorizontal;
    if (home && ytlBool(@"hideLiveInFeed")) kinds |= YTLFeedLive;
    return kinds;
}

static BOOL YTLShouldRemoveFeedEntry(id entry, BOOL removeAds, YTLFeedKind hiddenKinds) {
    return YTLIsPremiumOfferEntry(entry) || (removeAds && YTLIsAdEntry(entry)) ||
        (YTLFeedKindsForEntry(entry) & hiddenKinds) != 0;
}

static NSIndexSet *YTLFilteredFeedIndexes(NSArray *entries, BOOL removeAds, YTLFeedKind hiddenKinds) {
    return [entries indexesOfObjectsPassingTest:^BOOL(id entry, NSUInteger index, BOOL *stop) {
        return YTLShouldRemoveFeedEntry(entry, removeAds, hiddenKinds);
    }];
}

static NSArray *YTLFilteredFeedEntries(NSArray *entries) {
    NSIndexSet *indexes = YTLFilteredFeedIndexes(entries, ytlBool(@"noAds"), YTLHiddenFeedKinds(NO));
    if (!indexes.count) return entries;
    NSMutableArray *filtered = [entries mutableCopy];
    [filtered removeObjectsAtIndexes:indexes];
    return filtered;
}

%hook YTSectionListViewController
- (void)loadWithModel:(YTISectionListRenderer *)model {
    if (![model respondsToSelector:@selector(contentsArray)]) {
        %orig;
        return;
    }

    NSArray<YTISectionListSupportedRenderers *> *sections = model.contentsArray;
    BOOL removeAds = ytlBool(@"noAds");
    YTLFeedKind hiddenKinds = YTLHiddenFeedKinds(YTLIsHomeFeed((UIResponder *)self));
    NSMutableIndexSet *hiddenSections = [NSMutableIndexSet indexSet];
    YTISectionListRenderer *filteredModel = nil;
    for (NSUInteger index = 0; index < sections.count; index++) {
        YTISectionListSupportedRenderers *section = sections[index];
        if (YTLShouldRemoveFeedEntry(section, removeAds, hiddenKinds)) {
            [hiddenSections addIndex:index];
            continue;
        }
        NSArray *items = section.itemSectionRenderer.contentsArray;
        NSIndexSet *hiddenItems = YTLFilteredFeedIndexes(items, removeAds, hiddenKinds);
        if (hiddenItems.count == 0) continue;
        if (hiddenItems.count == items.count) {
            [hiddenSections addIndex:index];
        } else {
            if (!filteredModel) filteredModel = [model copy];
            [filteredModel.contentsArray[index].itemSectionRenderer.contentsArray removeObjectsAtIndexes:hiddenItems];
        }
    }
    if (hiddenSections.count) {
        if (!filteredModel) filteredModel = [model copy];
        [filteredModel.contentsArray removeObjectsAtIndexes:hiddenSections];
    }
    %orig(filteredModel ?: model);
}
%end

// The feed can add entries after the section list has been loaded.
%hook YTArraySectionViewModel
- (instancetype)initWithEntries:(NSArray *)entries {
    return %orig(YTLFilteredFeedEntries(entries));
}

- (instancetype)initWithTransform:(id)transform entries:(NSArray *)entries {
    return %orig(transform, YTLFilteredFeedEntries(entries));
}

- (void)insertEntries:(NSArray *)entries atIndex:(NSUInteger)index {
    NSArray *filtered = YTLFilteredFeedEntries(entries);
    if (filtered == entries || filtered.count) %orig(filtered, index);
}

- (void)replaceEntry:(id)oldEntry withEntry:(id)newEntry {
    if (!YTLShouldRemoveFeedEntry(newEntry, ytlBool(@"noAds"), YTLHiddenFeedKinds(NO))) %orig;
}
%end

%hook YTAdElementsCellExternallyManagedSlotAdapterImpl
- (BOOL)isValidSlotType:(int)type { return ytlBool(@"noAds") ? NO : %orig; }
%end

static BOOL YTLIsAdPanelCommand(id command) {
    // The root show command includes the identifier of the panel it opens.
    static NSRegularExpression *adPanelIdentifiers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        adPanelIdentifiers = [NSRegularExpression regularExpressionWithPattern:
            @"(?<![A-Za-z0-9_-])(?:engagement-panel-ads|PAproduct_list|shopping_panel|product_engagement_panel)(?![A-Za-z0-9_-])"
            options:0 error:nil];
    });
    NSString *commandDescription = [command description];
    return commandDescription.length &&
        [adPanelIdentifiers firstMatchInString:commandDescription options:0
                                        range:NSMakeRange(0, commandDescription.length)] != nil;
}

%hook YTEngagementPanelViewControllerManager
- (id)createNavigationControllerWithRootShowCommand:(id)command parentResponder:(id)parent delegate:(id)delegate {
    if (ytlBool(@"noAds") && YTLIsAdPanelCommand(command)) return nil;
    return %orig;
}
%end

// NOYTPremium (https://github.com/PoomSmart/NoYTPremium)
// Alert
%hook YTCommerceEventGroupHandler
- (void)addEventHandlers {}
%end

// Full-screen
%hook YTInterstitialPromoEventGroupHandler
- (void)addEventHandlers {}
%end

%hook YTPromosheetEventGroupHandler
- (void)addEventHandlers {}
%end

%hook YTPromoThrottleController
- (BOOL)canShowThrottledPromo { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCap:(id)arg1 { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCaps:(id)arg1 { return NO; }
%end

%hook YTPromoThrottleControllerImpl
- (BOOL)canShowThrottledPromo { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCap:(id)cap { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCaps:(id)caps { return NO; }
%end

%hook YTIShowFullscreenInterstitialCommand
- (BOOL)shouldThrottleInterstitial { return YES; }
%end

// "Try new features" in settings
%hook YTSettingsSectionItemManager
- (void)updatePremiumEarlyAccessSectionWithEntry:(id)arg1 {}
%end

// Survey
%hook YTSurveyController
- (void)showSurveyWithRenderer:(id)arg1 surveyParentResponder:(id)arg2 {}
%end

// Navbar Stuff
// Disable Cast
%hook MDXPlaybackRouteButtonController
- (BOOL)isPersistentCastIconEnabled { return ytlBool(@"noCast") ? NO : YES; }
- (void)updateRouteButton:(id)arg1 { if (!ytlBool(@"noCast")) %orig; }
- (void)updateAllRouteButtons { if (!ytlBool(@"noCast")) %orig; }
%end

%hook YTSettings
- (void)setDisableMDXDeviceDiscovery:(BOOL)arg1 { %orig(ytlBool(@"noCast")); }
%end

// Hide Navigation Bar Buttons
%hook YTRightNavigationButtons
- (void)layoutSubviews {
    %orig;

    if (ytlBool(@"noNotifsButton")) self.notificationButton.hidden = YES;
    if (ytlBool(@"noSearchButton")) self.searchButton.hidden = YES;

    for (UIView *subview in self.subviews) {
        if (ytlBool(@"noVoiceSearchButton") && [subview.accessibilityLabel isEqualToString:NSLocalizedString(@"search.voice.access", nil)]) subview.hidden = YES;
        if (ytlBool(@"noCast") && [subview.accessibilityIdentifier isEqualToString:@"id.mdx.playbackroute.button"]) subview.hidden = YES;
    }
}
%end

%hook YTSearchViewController
- (void)viewDidLoad {
    %orig;

    if (ytlBool(@"noVoiceSearchButton")) [self setValue:@(NO) forKey:@"_isVoiceSearchAllowed"];
}

- (void)setSuggestions:(id)arg1 { if (!ytlBool(@"noSearchHistory")) %orig; }
%end

%hook YTPersonalizedSuggestionsCacheProvider
- (id)activeCache { return ytlBool(@"noSearchHistory") ? nil : %orig; }
%end

// Remove Videos Section Under Player
%hook YTWatchNextResultsViewController
- (void)setVisibleSections:(NSInteger)arg1 {
    arg1 = (ytlBool(@"noRelatedWatchNexts")) ? 1 : arg1;
    %orig(arg1);
}
%end

%hook YTHeaderView
// Stick Navigation bar
- (BOOL)stickyNavHeaderEnabled { return ytlBool(@"stickyNavbar") ? YES : %orig; }

// Hide YouTube Logo
- (void)setCustomTitleView:(UIView *)customTitleView { if (!ytlBool(@"noYTLogo")) %orig; }
- (void)setTitle:(NSString *)title { ytlBool(@"noYTLogo") ? %orig(@"") : %orig; }
%end

// Premium logo
%hook UIImageView
- (void)setImage:(UIImage *)image {
    if (!ytlBool(@"premiumYTLogo")) return %orig;

    NSString *resourcesPath = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"Frameworks/Module_Framework.framework/Innertube_Resources.bundle"];
    NSBundle *frameworkBundle = [NSBundle bundleWithPath:resourcesPath];

    if ([[image description] containsString:@"Resources: youtube_logo)"]) {
        image = [UIImage imageNamed:@"youtube_premium_logo" inBundle:frameworkBundle compatibleWithTraitCollection:nil];
    }

    else if ([[image description] containsString:@"Resources: youtube_logo_dark)"]) {
        image = [UIImage imageNamed:@"youtube_premium_logo_white" inBundle:frameworkBundle compatibleWithTraitCollection:nil];
    }

    %orig(image);
}
%end

// Remove Subbar
%hook YTMySubsFilterHeaderView
- (void)setChipFilterView:(id)arg1 { if (!ytlBool(@"noSubbar")) %orig; }
%end

%hook YTHeaderContentComboView
- (void)enableSubheaderBarWithView:(id)arg1 { if (!ytlBool(@"noSubbar")) %orig; }
- (void)setFeedHeaderScrollMode:(int)arg1 { ytlBool(@"noSubbar") ? %orig(0) : %orig; }
%end

%hook YTChipCloudCell
- (void)layoutSubviews {
    if (self.superview && ytlBool(@"noSubbar")) {
        [self removeFromSuperview];
    } %orig;
}
%end

@interface YTLVideoFileExport : NSObject <UIDocumentPickerDelegate>
@property(nonatomic, strong) NSURL *file;
@end

@implementation YTLVideoFileExport
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    YTLRemoveVideoDownload(self.file);
    self.file = nil;
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    YTLRemoveVideoDownload(self.file);
    self.file = nil;
}

- (void)dealloc { YTLRemoveVideoDownload(self.file); }
@end

static UIViewController *YTLDownloadPresenter(void) {
    return [%c(YTUIUtils) topViewControllerForPresenting];
}

static void YTLExportVideoToFiles(NSURL *file, UIViewController *presenter) {
    UIDocumentPickerViewController *picker;
    if (@available(iOS 14.0, *)) {
        picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[file] asCopy:YES];
    } else {
        picker = [[UIDocumentPickerViewController alloc] initWithURL:file inMode:UIDocumentPickerModeExportToService];
    }
    YTLVideoFileExport *export = [YTLVideoFileExport new];
    export.file = file;
    picker.delegate = export;
    objc_setAssociatedObject(picker, @selector(documentPickerWasCancelled:), export, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [presenter presentViewController:picker animated:YES completion:nil];
}

static void YTLVideoToast(NSString *message, UIResponder *responder) {
    [[%c(YTToastResponderEvent) eventWithMessage:LOC(message) firstResponder:responder] send];
}

static void YTLAddToPhotos(dispatch_block_t changes, void (^completion)(NSString *errorKey)) {
    NSString *usage = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSPhotoLibraryAddUsageDescription"];
    if (![usage isKindOfClass:NSString.class] || !usage.length) {
        completion(@"VideoPhotoPermission");
        return;
    }
    dispatch_block_t write = ^{
        [PHPhotoLibrary.sharedPhotoLibrary performChanges:changes completionHandler:^(BOOL success, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(success ? nil : @"VideoPhotoSaveFailed");
            });
        }];
    };
    if (@available(iOS 14.0, *)) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) write();
                else completion(@"VideoPhotoPermission");
            });
        }];
    } else {
        write();
    }
}

static NSString *const YTLDownloadToastCategory = @"com.dvntm.ytlite.video-download";

%group YTLDownloadProgressToast
%hook GOOHUDMessage
- (NSTimeInterval)duration {
    // The active transfer dismisses its toast when it finishes or is cancelled.
    return [self.category isEqualToString:YTLDownloadToastCategory] ? 60 * 60 : %orig;
}
%end
%end

static void YTLDrawDownloadProgress(CGContextRef context, CGRect bounds, CGFloat progress, CGFloat glowOpacity, BOOL rightToLeft) {
    const CGFloat height = 5.0;
    CGRect track = CGRectMake(CGRectGetMinX(bounds), CGRectGetMidY(bounds) - height / 2.0, CGRectGetWidth(bounds), height);
    CGPathRef trackPath = CGPathCreateWithRoundedRect(track, height / 2.0, height / 2.0, NULL);
    CGContextSetRGBFillColor(context, 1, 1, 1, 0.3);
    CGContextAddPath(context, trackPath);
    CGContextFillPath(context);
    CGPathRelease(trackPath);

    CGFloat filledWidth = progress * CGRectGetWidth(track);
    if (filledWidth <= 0) return;
    CGRect fill = track;
    if (rightToLeft) fill.origin.x = CGRectGetMaxX(track) - filledWidth;
    fill.size.width = filledWidth;
    CGFloat fillRadius = MIN(height, filledWidth) / 2.0;
    CGPathRef fillPath = CGPathCreateWithRoundedRect(fill, fillRadius, fillRadius, NULL);
    CGContextSetRGBFillColor(context, 0.64, 0.64, 0.64, 1);
    CGContextAddPath(context, fillPath);
    CGContextFillPath(context);

    if (glowOpacity <= 0) {
        CGPathRelease(fillPath);
        return;
    }
    static CGGradientRef glowGradient;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
        const CGFloat colors[] = {1, 1, 1, 0, 1, 1, 1, 0.72, 1, 1, 1, 1};
        const CGFloat stops[] = {0, 0.55, 1};
        glowGradient = CGGradientCreateWithColorComponents(colorSpace, colors, stops, 3);
        CGColorSpaceRelease(colorSpace);
    });

    CGFloat tipX = rightToLeft ? CGRectGetMinX(fill) : CGRectGetMaxX(fill);
    CGFloat trailingWidth = MIN(filledWidth, 22.0);
    CGFloat startX = tipX + (rightToLeft ? trailingWidth : -trailingWidth);
    CGPoint start = CGPointMake(startX, CGRectGetMidY(track));
    CGPoint finish = CGPointMake(tipX, CGRectGetMidY(track));

    CGContextSaveGState(context);
    CGContextAddPath(context, fillPath);
    CGContextClip(context);
    CGContextSetAlpha(context, glowOpacity);
    CGContextDrawLinearGradient(context, glowGradient, start, finish, 0);
    CGContextRestoreGState(context);
    CGPathRelease(fillPath);

}

@interface YTLDownloadProgressView : UIView
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic) CFTimeInterval animationStart;
@property (nonatomic) float startProgress;
@property (nonatomic) float targetProgress;
@property (nonatomic) float displayedProgress;
@property (nonatomic) CGFloat glowOpacity;
- (void)setProgress:(float)progress;
- (void)advanceToProgress:(float)progress;
@end

@implementation YTLDownloadProgressView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;
    }
    return self;
}

- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 20); }

- (NSString *)accessibilityValue {
    return [NSNumberFormatter localizedStringFromNumber:@(self.displayedProgress) numberStyle:NSNumberFormatterPercentStyle];
}

- (void)drawRect:(CGRect)rect {
    BOOL rightToLeft = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    YTLDrawDownloadProgress(UIGraphicsGetCurrentContext(), self.bounds, self.displayedProgress, self.glowOpacity, rightToLeft);
}

- (void)finishProgressAnimation {
    [self.displayLink invalidate];
    self.displayLink = nil;
    self.displayedProgress = self.targetProgress;
    self.glowOpacity = 0;
    [self setNeedsDisplay];
}

- (void)setProgress:(float)progress {
    self.targetProgress = progress;
    [self finishProgressAnimation];
}

- (void)advanceToProgress:(float)progress {
    if (progress <= self.targetProgress) return;
    if (!self.window || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self setProgress:progress];
        return;
    }

    self.targetProgress = progress;
    self.startProgress = UIAccessibilityIsReduceMotionEnabled() ? progress : self.displayedProgress;
    self.animationStart = CACurrentMediaTime();
    if (!self.displayLink) {
        self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(animateProgress:)];
        [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}

- (void)animateProgress:(CADisplayLink *)link {
    const CFTimeInterval moveDuration = 0.28;
    const CFTimeInterval fadeDuration = 0.20;
    CFTimeInterval elapsed = MAX(0.0, link.timestamp - self.animationStart);
    if (elapsed >= moveDuration + fadeDuration || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self finishProgressAnimation];
        return;
    }

    double remaining = MAX(0.0, 1.0 - elapsed / moveDuration);
    self.displayedProgress = self.targetProgress - (self.targetProgress - self.startProgress) * remaining * remaining;
    self.glowOpacity = MIN(1.0, (moveDuration + fadeDuration - elapsed) / fadeDuration);
    [self setNeedsDisplay];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window && self.displayLink) [self finishProgressAnimation];
}

@end

@interface YTLDownloadToastContent : UIStackView
@property (nonatomic, strong, readonly) YTLDownloadProgressView *progressBar;
@property (nonatomic, copy) dispatch_block_t cancel;
- (instancetype)initWithTitle:(NSString *)title cancel:(dispatch_block_t)cancel;
@end

@implementation YTLDownloadToastContent

- (instancetype)initWithTitle:(NSString *)title cancel:(dispatch_block_t)cancel {
    UILabel *label = [UILabel new];
    label.text = title;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.textColor = UIColor.whiteColor;

    YTLDownloadProgressView *bar = [[YTLDownloadProgressView alloc] initWithFrame:CGRectZero];
    bar.accessibilityLabel = title;

    UIButton *cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    cancelButton.tintColor = UIColor.whiteColor;
    [cancelButton setTitle:LOC(@"Cancel") forState:UIControlStateNormal];
    [cancelButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [cancelButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [cancelButton.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    UIStackView *controls = [[UIStackView alloc] initWithArrangedSubviews:@[bar, cancelButton]];
    controls.alignment = UIStackViewAlignmentCenter;
    controls.spacing = 12;

    self = [super initWithArrangedSubviews:@[label, controls]];
    if (self) {
        _progressBar = bar;
        _cancel = [cancel copy];
        [cancelButton addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
        self.axis = UILayoutConstraintAxisVertical;
        self.layoutMargins = UIEdgeInsetsMake(12, 16, 0, 16);
        self.layoutMarginsRelativeArrangement = YES;
        UIView *background = [UIView new];
        background.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1];
        background.layer.cornerRadius = 12;
        background.userInteractionEnabled = NO;
        background.translatesAutoresizingMaskIntoConstraints = NO;
        [self insertSubview:background atIndex:0];
        [NSLayoutConstraint activateConstraints:@[
            [background.topAnchor constraintEqualToAnchor:self.topAnchor],
            [background.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [background.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [background.trailingAnchor constraintEqualToAnchor:self.trailingAnchor]
        ]];
        self.frame = (CGRect){ CGPointZero, self.intrinsicContentSize };
    }
    return self;
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGFloat width = size.width > 0 ? MIN(size.width, 320.0) : 320.0;
    UIEdgeInsets margins = self.layoutMargins;
    CGFloat textWidth = MAX(width - margins.left - margins.right, 1);
    UILabel *label = (UILabel *)self.arrangedSubviews.firstObject;
    CGFloat textHeight = [label sizeThatFits:CGSizeMake(textWidth, CGFLOAT_MAX)].height;
    return CGSizeMake(width, margins.top + ceil(textHeight) + 44 + margins.bottom);
}

- (CGSize)intrinsicContentSize { return [self sizeThatFits:CGSizeMake(320, CGFLOAT_MAX)]; }

- (void)cancelTapped { if (self.cancel) self.cancel(); }

@end

@interface YTLVideoDownload : NSObject
@property (nonatomic, strong) YTLDownloadProgressView *progressBar;
@property (nonatomic, copy) NSString *videoTitle;
@property (nonatomic, copy) NSString *progressMessage;
@property (nonatomic, copy) void (^pendingResolutionPicker)(UIViewController *presenter);
@property (nonatomic, copy) dispatch_block_t cancelTransfer;
@property (nonatomic, strong) NSURL *file;
@property (nonatomic, copy) NSString *resultMessage;
@property (nonatomic) UIBackgroundTaskIdentifier backgroundTask;
@property (nonatomic) float fraction;
@property (nonatomic) BOOL saveToPhotos;
@property (nonatomic) BOOL askDestination;
@property (nonatomic) NSInteger preferredHeight;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL savingPhotos;
@property (nonatomic) BOOL presentationScheduled;
- (void)applicationDidBecomeActive:(NSNotification *)notification;
- (void)showProgress;
- (void)hideProgress;
- (void)presentResultWhenReady;
- (void)cancel;
- (void)updateProgress:(double)fraction;
- (void)finishWithFile:(NSURL *)file error:(NSString *)error;
@end

static YTLVideoDownload *YTLCurrentDownload;

@implementation YTLVideoDownload

- (instancetype)init {
    self = [super init];
    if (self) {
        _backgroundTask = UIBackgroundTaskInvalid;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationDidBecomeActive:)
            name:UIApplicationDidBecomeActiveNotification object:nil];
    }
    return self;
}

- (void)endBackgroundTask {
    if (self.backgroundTask == UIBackgroundTaskInvalid) return;
    UIBackgroundTaskIdentifier task = self.backgroundTask;
    self.backgroundTask = UIBackgroundTaskInvalid;
    [UIApplication.sharedApplication endBackgroundTask:task];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    if (self.finished || self.pendingResolutionPicker) {
        [self presentResultWhenReady];
        return;
    }
    if (!self.progressMessage) return;
    if (self.backgroundTask == UIBackgroundTaskInvalid) {
        __weak YTLVideoDownload *active = self;
        self.backgroundTask = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"YTLite video download"
            expirationHandler:^{ [active endBackgroundTask]; }];
    }
    [self showProgress];
}

- (void)showProgress {
    if (self.finished || !self.progressMessage || self.progressBar.window ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    Class manager = %c(GOOHUDManager);
    Class messageClass = %c(YTHUDSnackbarMessage);
    Class viewClass = %c(YTHUDSnackbarMessageView);
    if (![manager respondsToSelector:@selector(showMessage:)] ||
        ![manager respondsToSelector:@selector(dismissAndCallCompletionBlocksWithCategory:)] ||
        ![messageClass instancesRespondToSelector:@selector(initWithContentView:messageViewClass:)] || !viewClass) return;

    [self hideProgress];
    NSString *status = LOC(self.progressMessage);
    NSString *title = self.videoTitle.length ? [NSString stringWithFormat:@"%@\n%@", status, self.videoTitle] : status;
    __weak YTLVideoDownload *active = self;
    YTLDownloadToastContent *content = [[YTLDownloadToastContent alloc] initWithTitle:title cancel:^{ [active cancel]; }];
    [content.progressBar setProgress:self.fraction];
    self.progressBar = content.progressBar;

    YTHUDSnackbarMessage *message = [[messageClass alloc] initWithContentView:content messageViewClass:viewClass];
    message.accessibilityLabel = title;
    message.category = YTLDownloadToastCategory;
    message.duration = 10;
    [manager showMessage:message];
}

- (void)hideProgress {
    Class manager = %c(GOOHUDManager);
    if ([manager respondsToSelector:@selector(dismissAndCallCompletionBlocksWithCategory:)]) {
        [manager dismissAndCallCompletionBlocksWithCategory:YTLDownloadToastCategory];
    }
    self.progressBar = nil;
}

- (void)updateProgress:(double)fraction {
    if (self.finished || !isfinite(fraction) || fraction <= self.fraction) return;
    self.fraction = (float)fmin(fraction, 1.0);
    [self.progressBar advanceToProgress:self.fraction];
}

- (void)cancel {
    if (self.finished) return;
    self.finished = YES;
    if (self.cancelTransfer) self.cancelTransfer();
    self.cancelTransfer = nil;
    self.pendingResolutionPicker = nil;
    [self endBackgroundTask];
    [self hideProgress];
    if (YTLCurrentDownload == self) YTLCurrentDownload = nil;
}

- (void)finishWithFile:(NSURL *)file error:(NSString *)error {
    if (self.finished) {
        YTLRemoveVideoDownload(file);
        return;
    }
    self.finished = YES;
    self.cancelTransfer = nil;
    self.file = file;
    self.resultMessage = file ? nil : (error ?: @"VideoDownloadUnavailable");
    [self endBackgroundTask];
    [self hideProgress];
    [self presentResultWhenReady];
}

- (void)presentResultWhenReady {
    if (YTLCurrentDownload != self || (!self.finished && !self.pendingResolutionPicker) || self.savingPhotos ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;

    UIViewController *presenter = YTLDownloadPresenter();
    if (!presenter.viewIfLoaded.window || presenter.presentedViewController || presenter.isBeingDismissed ||
        presenter.isBeingPresented || [presenter isKindOfClass:UIAlertController.class]) {
        if (!self.presentationScheduled) {
            self.presentationScheduled = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                self.presentationScheduled = NO;
                [self presentResultWhenReady];
            });
        }
        return;
    }

    if (self.pendingResolutionPicker) {
        void (^showPicker)(UIViewController *) = self.pendingResolutionPicker;
        self.pendingResolutionPicker = nil;
        showPicker(presenter);
        return;
    }

    if (self.file && self.askDestination) {
        self.askDestination = NO;
        __weak YTLVideoDownload *download = self;
        UIAlertController *picker = [UIAlertController alertControllerWithTitle:LOC(@"VideoDownloadDestination")
            message:self.videoTitle preferredStyle:UIAlertControllerStyleAlert];
        [picker addAction:[UIAlertAction actionWithTitle:LOC(@"VideoSaveToPhotos") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            download.saveToPhotos = YES;
            [download presentResultWhenReady];
        }]];
        [picker addAction:[UIAlertAction actionWithTitle:LOC(@"VideoSaveToFiles") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            [download presentResultWhenReady];
        }]];
        [picker addAction:[UIAlertAction actionWithTitle:LOC(@"Cancel") style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
            YTLVideoDownload *job = download;
            YTLRemoveVideoDownload(job.file);
            job.file = nil;
            if (YTLCurrentDownload == job) YTLCurrentDownload = nil;
        }]];
        [presenter presentViewController:picker animated:YES completion:nil];
        return;
    }

    if (self.file && self.saveToPhotos) {
        self.saveToPhotos = NO;
        self.savingPhotos = YES;
        NSURL *file = self.file;
        YTLAddToPhotos(^{
            [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:file];
        }, ^(NSString *error) {
            self.savingPhotos = NO;
            self.resultMessage = error ?: @"Saved";
            if (!error) {
                YTLRemoveVideoDownload(self.file);
                self.file = nil;
            }
            [self presentResultWhenReady];
        });
        return;
    }

    if (self.resultMessage) YTLVideoToast(self.resultMessage, presenter);
    if (self.file) {
        YTLExportVideoToFiles(self.file, presenter);
        self.file = nil;
    }
    YTLCurrentDownload = nil;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

@end

%group YTLDownloadSABRRequest
%hook HAMDataLoadRequest
- (NSURLRequest *)buildURLRequest {
    NSURLRequest *request = %orig;
    if ([request.HTTPMethod isEqualToString:@"POST"]) {
        YTLRememberSABRRequest(request, YTLMediaObjectProperty(self, @selector(HTTPBody)) ?: request.HTTPBody);
    }
    return request;
}
%end
%end

static NSURLRequest *YTLWatchSABRRequest(YTPlayerViewController *player, NSString *videoID) {
    if (![videoID isEqual:YTLMediaObjectProperty(player, @selector(contentVideoID))] ||
        ([player respondsToSelector:@selector(isPlayingAd)] && player.isPlayingAd)) return nil;

    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSMutableArray<NSString *> *nonces = [NSMutableArray array];
    for (id source in watchResponseSourcesForVideo(player, videoID)) {
        id streaming = YTLMediaObjectProperty(source, @selector(streamingData));
        id raw = YTLMediaObjectProperty(streaming, @selector(streamingData)) ?: streaming;
        id value = YTLMediaObjectProperty(streaming, @selector(serverABRStreamingURL)) ?:
            YTLMediaObjectProperty(raw, @selector(serverAbrStreamingURL));
        if ([value isKindOfClass:NSString.class]) value = [NSURL URLWithString:value];
        if ([value isKindOfClass:NSURL.class]) [urls addObject:value];
        id nonce = YTLMediaObjectProperty(streaming, @selector(CPN));
        if ([nonce isKindOfClass:NSString.class] && [nonce length]) [nonces addObject:nonce];
    }
    id controller = YTLMediaObjectProperty(player, @selector(activeVideo));
    id active = YTLActiveVideoData(controller);
    if ([videoID isEqual:YTLPlaybackVideoID(active)]) {
        id nonce = YTLMediaObjectProperty(active, @selector(CPN));
        if ([nonce isKindOfClass:NSString.class] && [nonce length]) [nonces addObject:nonce];
    }
    id overlay = YTLMediaObjectProperty(player, @selector(activeVideoPlayerOverlay));
    if ([videoID isEqual:YTLPlaybackVideoID(overlay)]) {
        id nonce = YTLMediaObjectProperty(overlay, @selector(CPN));
        if ([nonce isKindOfClass:NSString.class] && [nonce length]) [nonces addObject:nonce];
    }
    return YTLSABRRequestForVideo(nonces, urls);
}

static void YTLWaitForSABRRequest(YTPlayerViewController *player, NSString *videoID, NSTimeInterval deadline,
                                  BOOL (^isCancelled)(void), void (^ready)(NSURLRequest *request)) {
    if (isCancelled()) return;
    if (![videoID isEqual:YTLMediaObjectProperty(player, @selector(contentVideoID))]) {
        ready(nil);
        return;
    }
    NSURLRequest *request = YTLWatchSABRRequest(player, videoID);
    if (request || NSProcessInfo.processInfo.systemUptime >= deadline) {
        ready(request);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        YTLWaitForSABRRequest(player, videoID, deadline, isCancelled, ready);
    });
}

static void YTLStartSelectedVideoDownload(YTLVideoDownload *download, NSString *videoID, NSArray<NSArray<NSURL *> *> *plans,
                                          NSURLRequest *request, NSInteger height) {
    if (!download || YTLCurrentDownload != download || download.finished) return;
    [download hideProgress];
    download.progressMessage = @"VideoDownloadInProgress";
    [download applicationDidBecomeActive:nil];

    __weak YTLVideoDownload *active = download;
    YTLVideoDownloadProgress progress = ^(double fraction) { [active updateProgress:fraction]; };
    void (^completed)(NSURL *, NSString *) = ^(NSURL *file, NSString *error) {
        YTLVideoDownload *job = active;
        if (job) [job finishWithFile:file error:error];
        else YTLRemoveVideoDownload(file);
    };
    if (plans.count) {
        download.cancelTransfer = YTLStartVideoDownload(plans, videoID, progress, ^(NSURL *file) {
            YTLVideoDownload *job = active;
            if (!file && job && !job.finished && YTLCurrentDownload == job) {
                NSArray<NSNumber *> *available = YTLSABRDownloadHeights(request);
                if (available.count && (height == 0 || [available containsObject:@(height)])) {
                    job.fraction = 0;
                    [job.progressBar setProgress:0];
                    job.cancelTransfer = YTLStartSABRDownload(request, videoID, height, progress, completed);
                    return;
                }
            }
            completed(file, nil);
        });
    } else if (request) {
        download.cancelTransfer = YTLStartSABRDownload(request, videoID, height, progress, completed);
    } else {
        completed(nil, @"VideoSABRNoRequest");
    }
}

static void YTLChooseVideoDownloadHeight(YTLVideoDownload *download, NSString *videoID,
                                         NSDictionary<NSNumber *, NSArray<NSArray<NSURL *> *> *> *directPlans,
                                         NSURLRequest *request) {
    if (!download || YTLCurrentDownload != download || download.finished) return;
    NSArray<NSNumber *> *sabrHeights = YTLSABRDownloadHeights(request);
    if (!directPlans[@0].count && !sabrHeights.count) {
        [download finishWithFile:nil error:request ? @"VideoSABRNoFormats" : @"VideoSABRNoRequest"];
        return;
    }

    NSMutableSet<NSNumber *> *heights = [NSMutableSet setWithArray:directPlans.allKeys];
    [heights addObjectsFromArray:sabrHeights];
    [heights removeObject:@0];
    NSInteger preferred = download.preferredHeight;
    if (preferred == -1 || (preferred > 0 && [heights containsObject:@(preferred)])) {
        NSInteger height = MAX(preferred, 0);
        YTLStartSelectedVideoDownload(download, videoID, directPlans[@(height)], request, height);
        return;
    }
    NSArray<NSNumber *> *sortedHeights = [heights.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSNumber *left, NSNumber *right) {
        return [right compare:left];
    }];
    download.progressMessage = nil;
    [download hideProgress];

    __weak YTLVideoDownload *active = download;
    download.pendingResolutionPicker = ^(UIViewController *presenter) {
        YTLVideoDownload *job = active;
        if (!job || job.finished) return;
        NSString *message = job.videoTitle;
        if (preferred > 0) {
            NSString *notice = [NSString stringWithFormat:LOC(@"VideoDownloadPreferredUnavailable"), (long)preferred];
            message = message.length ? [NSString stringWithFormat:@"%@\n\n%@", message, notice] : notice;
        }
        UIAlertController *picker = [UIAlertController alertControllerWithTitle:LOC(@"VideoDownloadResolution")
            message:message preferredStyle:UIAlertControllerStyleAlert];
        [picker addAction:[UIAlertAction actionWithTitle:LOC(@"VideoDownloadAutoResolution") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            YTLStartSelectedVideoDownload(active, videoID, directPlans[@0], request, 0);
        }]];
        for (NSNumber *height in sortedHeights) {
            NSString *label = [NSString stringWithFormat:@"%ldp", (long)height.integerValue];
            [picker addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
                YTLStartSelectedVideoDownload(active, videoID, directPlans[height], request, height.integerValue);
            }]];
        }
        [picker addAction:[UIAlertAction actionWithTitle:LOC(@"Cancel") style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
            [active cancel];
        }]];
        [presenter presentViewController:picker animated:YES completion:nil];
    };
    [download presentResultWhenReady];
}

@interface YTMainAppControlsOverlayView (YTLVideoDownloads)
@property(nonatomic, strong) UIButton *ytlVideoDownloadButton;
- (id)eventsDelegate;
- (void)ytlUpdateDownloadButtonVisible:(BOOL)visible;
- (void)ytlDownloadCurrentVideo:(UIButton *)sender;
@end

static BOOL YTLDownloadButtonEnabled(void) {
    return [[YTLUserDefaults standardUserDefaults] objectForKey:@"downloadButtonEnabled"] ?
        ytlBool(@"downloadButtonEnabled") : !ytlBool(@"noPlayerDownloadButton");
}

static YTPlayerViewController *YTLPlayerForControls(YTMainAppControlsOverlayView *controls) {
    Class playerClass = %c(YTPlayerViewController);
    id player = YTLMediaObjectProperty(controls, @selector(playerViewController));
    if ([player isKindOfClass:playerClass]) return player;

    id overlay = YTLMediaObjectProperty(controls, @selector(eventsDelegate));
    if ([overlay isKindOfClass:%c(YTMainAppVideoPlayerOverlayViewController)]) {
        player = YTLMediaObjectProperty(overlay, @selector(delegate));
        if ([player isKindOfClass:playerClass]) return player;
    }

    for (UIResponder *responder = controls.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:playerClass]) return (YTPlayerViewController *)responder;
        if ([responder isKindOfClass:%c(YTPlayerView)]) {
            player = YTLMediaObjectProperty(responder, @selector(playerViewDelegate));
            if ([player isKindOfClass:playerClass]) return player;
        } else if ([responder isKindOfClass:%c(YTWatchViewController)]) {
            player = YTLMediaObjectProperty(responder, @selector(playerViewController));
            if ([player isKindOfClass:playerClass]) return player;
        }
    }
    return nil;
}

%hook YTMainAppControlsOverlayView
%property (nonatomic, strong) UIButton *ytlVideoDownloadButton;

- (void)layoutSubviews {
    %orig;
    if ([self respondsToSelector:@selector(isOverlayVisible)]) {
        BOOL visible = ((BOOL (*)(id, SEL))objc_msgSend)(self, @selector(isOverlayVisible));
        [self ytlUpdateDownloadButtonVisible:visible];
    }
}

%new
- (void)ytlUpdateDownloadButtonVisible:(BOOL)visible {
    BOOL leftToRight = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionLeftToRight;
    CGRect area = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
    BOOL show = visible && self.window && CGRectGetWidth(area) >= 200 && CGRectGetHeight(area) >= 100 &&
        YTLDownloadButtonEnabled();
    UIButton *button = self.ytlVideoDownloadButton;
    if (show && !button) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setImage:[UIImage systemImageNamed:@"arrow.down.to.line"] forState:UIControlStateNormal];
        button.accessibilityLabel = LOC(@"SaveVideoFile");
        button.accessibilityIdentifier = @"Noctessia.VideoDownload";
        button.tintColor = UIColor.whiteColor;
        button.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        button.layer.cornerRadius = 22.0;
        [button addTarget:self action:@selector(ytlDownloadCurrentVideo:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:button];
        self.ytlVideoDownloadButton = button;
    }
    button.hidden = !show;
    if (show) {
        CGFloat x = leftToRight ? CGRectGetMinX(area) + 12 : CGRectGetMaxX(area) - 56;
        button.frame = CGRectMake(x, CGRectGetMidY(area) - 22, 44, 44);
    }
}

%new
- (void)ytlDownloadCurrentVideo:(UIButton *)sender {
    if (!self.window || !YTLDownloadButtonEnabled()) return;
    if (YTLCurrentDownload) {
        [YTLCurrentDownload showProgress];
        return;
    }
    YTPlayerViewController *player = YTLPlayerForControls(self);
    if ([player respondsToSelector:@selector(isPlayingAd)] && player.isPlayingAd) return;
    id identifier = YTLMediaObjectProperty(player, @selector(contentVideoID));
    if (![identifier isKindOfClass:NSString.class] || ![identifier length]) {
        YTLVideoToast(@"VideoDownloadNoPlaybackData", player ?: self);
        return;
    }
    NSString *videoID = [identifier copy];
    YTLVideoDownload *download = [YTLVideoDownload new];
    download.videoTitle = YTLPlaybackTitleFromSources(watchResponseSourcesForVideo(player, videoID));
    YTLCurrentDownload = download;
    NSInteger destination = ytlInt(@"downloadDestination");
    download.saveToPhotos = destination == 1 || (destination == 0 && ytlBool(@"saveDownloadsToPhotos"));
    download.askDestination = destination == 3;
    download.preferredHeight = ytlInt(@"downloadHeight");
    NSDictionary *directPlans = YTLWatchDownloadPlansByHeight(player, videoID);
    NSURLRequest *request = YTLWatchSABRRequest(player, videoID);
    if (directPlans[@0] || request) {
        YTLChooseVideoDownloadHeight(download, videoID, directPlans, request);
        return;
    }
    download.progressMessage = @"VideoDownloadPreparing";
    [download applicationDidBecomeActive:nil];
    __weak YTLVideoDownload *active = download;
    YTLWaitForSABRRequest(player, videoID, NSProcessInfo.processInfo.systemUptime + 8, ^BOOL{
        return !active || active.finished;
    }, ^(NSURLRequest *readyRequest) {
        YTLChooseVideoDownloadHeight(active, videoID, directPlans, readyRequest);
    });
}

// Hide Autoplay Switch
- (void)setAutoplaySwitchButtonRenderer:(id)arg1 { if (!ytlBool(@"hideAutoplay")) %orig; }

// Hide Subs Button
- (void)setClosedCaptionsOrSubtitlesButtonAvailable:(BOOL)arg1 { ytlBool(@"hideSubs") ? %orig(NO) : %orig; }

// Pause On Overlay
- (void)setOverlayVisible:(BOOL)visible {
    %orig;

    [self ytlUpdateDownloadButtonVisible:visible];
    if (!ytlBool(@"pauseOnOverlay")) return;

    YTPlayerViewController *player = YTLPlayerForControls(self);
    if (visible && [player respondsToSelector:@selector(pause)]) [player pause];
    if (!visible && [player respondsToSelector:@selector(play)]) [player play];
}
%end

// Remove HUD Messages
%hook YTHUDMessageView
- (id)initWithMessage:(id)message dismissHandler:(id)handler {
    return ytlBool(@"noHUDMsgs") ? nil : %orig;
}
%end

%hook YTColdConfig
// Hide Next & Previous buttons
- (BOOL)removeNextPaddleForSingletonVideos { return ytlBool(@"hidePrevNext") ? YES : %orig; }
- (BOOL)removePreviousPaddleForSingletonVideos { return ytlBool(@"hidePrevNext") ? YES : %orig; }
// Replace Next & Previous with Fast Forward & Rewind buttons
- (BOOL)replaceNextPaddleWithFastForwardButtonForSingletonVods { return ytlBool(@"replacePrevNext") ? YES : %orig; }
- (BOOL)replacePreviousPaddleWithRewindButtonForSingletonVods { return ytlBool(@"replacePrevNext") ? YES : %orig; }
// Disable Free Zoom
- (BOOL)videoZoomFreeZoomEnabledGlobalConfig { return ytlBool(@"noFreeZoom") ? NO : %orig; }
// Stick Sort Buttons in Comments Section
- (BOOL)enableHideChipsInTheCommentsHeaderOnScrollIos { return ytlBool(@"stickSortComments") ? NO : %orig; }
// Hide Sort Buttons in Comments Section
- (BOOL)enableChipsInTheCommentsHeaderIos { return ytlBool(@"hideSortComments") ? NO : %orig; }
// Use System Theme
- (BOOL)shouldUseAppThemeSetting { return YES; }
// Dismiss Panel By Swiping in Fullscreen Mode
- (BOOL)isLandscapeEngagementPanelSwipeRightToDismissEnabled { return YES; }
// Remove Video in Playlist By Swiping To The Right
- (BOOL)enableSwipeToRemoveInPlaylistWatchEp { return YES; }
// Enable Old-style Minibar For Playlist Panel
- (BOOL)queueClientGlobalConfigEnableFloatingPlaylistMinibar { return ytlBool(@"playlistOldMinibar") ? NO : %orig; }
%end

// Remove Dark Background in Overlay
%hook YTMainAppVideoPlayerOverlayView
- (void)setBackgroundVisible:(BOOL)arg1 isGradientBackground:(BOOL)arg2 { ytlBool(@"noDarkBg") ? %orig(NO, arg2) : %orig; }
%end

// No Endscreen Cards
%hook YTCreatorEndscreenView
- (void)setHidden:(BOOL)arg1 { ytlBool(@"endScreenCards") ? %orig(YES) : %orig; }
%end

// Disable Fullscreen Actions
%hook YTFullscreenActionsView
- (BOOL)enabled { return ytlBool(@"noFullscreenActions") ? NO : YES; }
- (void)setEnabled:(BOOL)arg1 { ytlBool(@"noFullscreenActions") ? %orig(NO) : %orig; }
%end

// Dont Show Related Videos on Finish
%hook YTFullscreenEngagementOverlayController
- (void)setRelatedVideosVisible:(BOOL)arg1 { ytlBool(@"noRelatedVids") ? %orig(NO) : %orig; }
%end

// Hide Paid Promotion Cards
%hook YTMainAppVideoPlayerOverlayViewController
- (void)setPaidContentWithPlayerData:(id)data { if (!ytlBool(@"noPromotionCards")) %orig; }
- (void)playerOverlayProvider:(YTPlayerOverlayProvider *)provider didInsertPlayerOverlay:(YTPlayerOverlay *)overlay {
    NSString *identifier = overlay.overlayIdentifier;
    if ([identifier isEqualToString:@"player_overlay_paid_content"] && ytlBool(@"noPromotionCards")) return;
    if ([identifier isEqualToString:@"player_overlay_product_in_video"] && ytlBool(@"noAds")) return;
    %orig;
}
%end

%hook YTInlineMutedPlaybackPlayerOverlayViewController
- (void)setPaidContentWithPlayerData:(id)data { if (!ytlBool(@"noPromotionCards")) %orig; }
%end

%hook YTInlinePlayerBarContainerView
- (void)setPlayerBarAlpha:(CGFloat)alpha { ytlBool(@"persistentProgressBar") ? %orig(1.0) : %orig; }
%end

// Remove Watermarks
%hook YTAnnotationsViewController
- (void)loadFeaturedChannelWatermark { if (!ytlBool(@"noWatermarks")) %orig; }
%end

%hook YTMainAppVideoPlayerOverlayView
- (BOOL)isWatermarkEnabled { return ytlBool(@"noWatermarks") ? NO : %orig; }
%end

// Forcibly Enable Miniplayer
%hook YTWatchMiniBarViewController
- (void)updateMiniBarPlayerStateFromRenderer { if (!ytlBool(@"miniplayer")) %orig; }
%end

// Portrait Fullscreen
%hook YTWatchViewController
- (unsigned long long)allowedFullScreenOrientations { return ytlBool(@"portraitFullscreen") ? UIInterfaceOrientationMaskAllButUpsideDown : %orig; }
%end

// Disable Autoplay
%hook YTPlaybackConfig
- (void)setStartPlayback:(BOOL)arg1 { ytlBool(@"disableAutoplay") ? %orig(NO) : %orig; }
%end

// Skip Content Warning (https://github.com/qnblackcat/uYouPlus/blob/main/uYouPlus.xm#L452-L454)
%hook YTPlayabilityResolutionUserActionUIController
- (void)showConfirmAlert { ytlBool(@"noContentWarning") ? [self confirmAlertDidPressConfirm] : %orig; }
%end

// Classic Video Quality (https://github.com/PoomSmart/YTClassicVideoQuality)
%hook YTVideoQualitySwitchControllerFactory
- (id)videoQualitySwitchControllerWithParentResponder:(id)responder {
    Class originalClass = %c(YTVideoQualitySwitchOriginalController);
    return ytlBool(@"classicQuality") && originalClass ? [[originalClass alloc] initWithParentResponder:responder] : %orig;
}
%end

// Extra Speed Options
%hook YTVarispeedSwitchController
- (void)setDelegate:(id)arg1 {
    NSMutableArray *optionsCopy = [[self valueForKey:@"_options"] mutableCopy];
    NSArray *speedOptions = @[@"2.5", @"3", @"3.5", @"4", @"5"];

    for (NSString *title in speedOptions) {
        float rate = [title floatValue];
        YTVarispeedSwitchControllerOption *option = [[%c(YTVarispeedSwitchControllerOption) alloc] initWithTitle:title rate:rate];
        [optionsCopy addObject:option];
    }

    if (ytlBool(@"extraSpeedOptions")) [self setValue:[optionsCopy copy] forKey:@"_options"];

    return %orig;
}
%end

// Temprorary Fix For 'Classic Video Quality' and 'Extra Speed Options'
%hook YTVersionUtils
+ (NSString *)appVersion {
    NSString *originalVersion = %orig;
    NSString *fakeVersion = @"18.18.2";

    return (!ytlBool(@"classicQuality") && !ytlBool(@"extraSpeedOptions") && [originalVersion compare:fakeVersion options:NSNumericSearch] == NSOrderedDescending) ? originalVersion : fakeVersion;
}
%end

// Show real version in YT Settings
%hook YTSettingsCell
- (void)setDetailText:(id)arg1 {
    NSDictionary *infoDictionary = [[NSBundle mainBundle] infoDictionary];
    NSString *appVersion = infoDictionary[@"CFBundleShortVersionString"];

    if ([arg1 isEqualToString:@"18.18.2"]) {
        arg1 = appVersion;
    } %orig(arg1);
}
%end

// Disable Snap To Chapter (https://github.com/qnblackcat/uYouPlus/blob/main/uYouPlus.xm#L457-464)
%hook YTSegmentableInlinePlayerBarView
- (void)didMoveToWindow { %orig; if (ytlBool(@"dontSnapToChapter")) self.enableSnapToChapter = NO; }
%end

// Red Progress Bar and Gray Buffer Progress
%hook YTInlinePlayerBarContainerView
- (id)quietProgressBarColor { return ytlBool(@"redProgressBar") ? [UIColor redColor] : %orig; }
%end

%hook YTSegmentableInlinePlayerBarView
- (void)setBufferedProgressBarColor:(id)arg1 { if (ytlBool(@"redProgressBar")) %orig([UIColor colorWithRed:0.65 green:0.65 blue:0.65 alpha:0.60]); }
%end

// Disable Hints
%hook YTSettings
- (BOOL)areHintsDisabled { return ytlBool(@"noHints") ? YES : NO; }
- (void)setHintsDisabled:(BOOL)arg1 { ytlBool(@"noHints") ? %orig(YES) : %orig; }
%end

%hook YTUserDefaults
- (BOOL)areHintsDisabled { return ytlBool(@"noHints") ? YES : NO; }
- (void)setHintsDisabled:(BOOL)arg1 { ytlBool(@"noHints") ? %orig(YES) : %orig; }
%end

void addEndTime(YTPlayerViewController *self, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (!ytlBool(@"videoEndTime")) return;

    CGFloat rate = video.playbackRate != 0 ? video.playbackRate : 1.0;
    NSTimeInterval remainingTime = (lround(video.totalMediaTime) - lround(time.time)) / rate;

    NSDate *estimatedEndTime = [NSDate dateWithTimeIntervalSinceNow:remainingTime];

    NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
    [dateFormatter setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
    [dateFormatter setDateFormat:ytlBool(@"24hrFormat") ? @"HH:mm" : @"h:mm a"];

    NSString *formattedEndTime = [dateFormatter stringFromDate:estimatedEndTime];

    YTPlayerView *playerView = (YTPlayerView *)self.view;
    if (![playerView.overlayView isKindOfClass:%c(YTMainAppVideoPlayerOverlayView)]) return;

    YTMainAppVideoPlayerOverlayView *overlay = (YTMainAppVideoPlayerOverlayView*)playerView.overlayView;
    YTLabel *durationLabel = overlay.playerBar.durationLabel;
    overlay.playerBar.endTimeString = formattedEndTime;

    if (![durationLabel.text containsString:formattedEndTime]) {
        durationLabel.text = [durationLabel.text stringByAppendingString:[NSString stringWithFormat:@" • %@", formattedEndTime]];
        [durationLabel sizeToFit];
    }
}

static void updateSponsorBlock(YTPlayerViewController *player, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ updateSponsorBlock(player, video, time); });
        return;
    }
    if (![player respondsToSelector:@selector(seekToTime:)] ||
        ([player respondsToSelector:@selector(isPlayingAd)] && player.isPlayingAd)) return;

    YTSingleVideoController *active = player.activeVideo;
    NSString *videoID = player.contentVideoID;
    if (!videoID.length || !active || !time) return;
    if (video != active && ![videoID isEqual:YTLPlaybackVideoID(YTLActiveVideoData(video))]) return;
    NSMutableArray *enabled = [NSMutableArray array];
    if (ytlBool(@"sponsorBlock")) {
        for (NSString *category in YTLSponsorCategories()) {
            if (ytlBool([@"sb_" stringByAppendingString:category])) [enabled addObject:category];
        }
    }
    YTLSkipSponsorSegment(player, videoID, time.time, active.totalMediaTime, enabled, ^(NSTimeInterval position) {
        [player seekToTime:position];
        if (ytlBool(@"sponsorBlockNotifications")) YTLVideoToast(@"SponsorBlockSkipped", player);
    });
}

%hook YTPlayerViewController
- (void)playbackControllerDidActivateVideo:(id)controller withPlayerResponse:(id)response {
    if (response) objc_setAssociatedObject(self, &watchPlaybackResponseKey, response, OBJC_ASSOCIATION_RETAIN);
    %orig;
}

- (void)playbackController:(id)controller didActivateVideo:(id)video withPlaybackData:(id)data {
    id response = YTLMediaObjectProperty(data, @selector(playerResponse));
    if (response) objc_setAssociatedObject(self, &watchPlaybackResponseKey, response, OBJC_ASSOCIATION_RETAIN);
    %orig;
}

- (void)loadWithPlayerTransition:(id)arg1 playbackConfig:(id)arg2 {
    %orig;

    if (ytlInt(@"wiFiQualityIndex") != 0 || ytlInt(@"cellQualityIndex") != 0) [self performSelector:@selector(autoQuality) withObject:nil afterDelay:1.0];
    if (ytlBool(@"autoFullscreen")) [self performSelector:@selector(autoFullscreen) withObject:nil afterDelay:0.75];
    if (ytlInt(@"autoSpeedIndex") != 3) [self performSelector:@selector(setAutoSpeed) withObject:nil afterDelay:0.75];
    if (ytlBool(@"disableAutoCaptions")) [self performSelector:@selector(turnOffCaptions) withObject:nil afterDelay:1.0];
}

%new
- (void)autoFullscreen {
    YTWatchController *watchController = [self valueForKey:@"_UIDelegate"];
    [watchController showFullScreen];
}

%new
- (void)turnOffCaptions {
    if ([self.view.superview isKindOfClass:NSClassFromString(@"YTWatchView")]) {
        [self setActiveCaptionTrack:nil];
    }
}

%new
- (void)setAutoSpeed {
    if ([self.activeVideoPlayerOverlay isKindOfClass:NSClassFromString(@"YTMainAppVideoPlayerOverlayViewController")]
        && [self.view.superview isKindOfClass:NSClassFromString(@"YTWatchView")]) {
        YTMainAppVideoPlayerOverlayViewController *overlayVC = (YTMainAppVideoPlayerOverlayViewController *)self.activeVideoPlayerOverlay;

        NSArray *speedLabels = @[@0.25, @0.5, @0.75, @1.0, @1.25, @1.5, @1.75, @2.0, @3.0, @4.0, @5.0];
        NSUInteger index = ytlIndex(@"autoSpeedIndex", speedLabels.count, 3);
        if (index != 3) [overlayVC setPlaybackRate:[speedLabels[index] floatValue]];
    }
}

%new
- (void)autoQuality {
    if (![self.view.superview isKindOfClass:NSClassFromString(@"YTWatchView")]) {
        return;
    }

    NetworkStatus status = [[Reachability reachabilityForInternetConnection] currentReachabilityStatus];
    if (status == NotReachable) return;

    NSArray *qualityLabels = @[@"Default", @"Best", @"2160p60", @"2160p", @"1440p60", @"1440p", @"1080p60", @"1080p", @"720p60", @"720p", @"480p", @"360p"];
    NSInteger qualityIndex = status == ReachableViaWiFi ? ytlInt(@"wiFiQualityIndex") : ytlInt(@"cellQualityIndex");
    if (qualityIndex <= 0 || (NSUInteger)qualityIndex >= qualityLabels.count) return;

    NSArray<MLFormat *> *formats = self.activeVideo.selectableVideoFormats;
    NSString *bestQualityLabel = nil;
    int highestResolution = 0;
    for (MLFormat *format in formats) {
        int reso = format.singleDimensionResolution;
        if (reso > highestResolution && format.qualityLabel.length > 0) {
            highestResolution = reso;
            bestQualityLabel = format.qualityLabel;
        }
    }
    if (!bestQualityLabel) return;

    NSString *qualityLabel = qualityIndex == 1 ? bestQualityLabel : qualityLabels[qualityIndex];

    if (![qualityLabel isEqualToString:bestQualityLabel]) {
        BOOL exactMatch = NO;
        NSString *closestQualityLabel = bestQualityLabel;

        for (MLFormat *format in formats) {
            if ([format.qualityLabel isEqualToString:qualityLabel]) {
                exactMatch = YES;
                break;
            }
        }

        if (!exactMatch) {
            NSInteger bestQualityDifference = NSIntegerMax;

            NSInteger targetQuality = qualityLabel.integerValue;
            for (MLFormat *format in formats) {
                NSArray *formatComponents = [format.qualityLabel componentsSeparatedByString:@"p"];
                NSInteger formatQuality = [formatComponents.firstObject integerValue];
                if (formatComponents.count == 2 && formatQuality > 0) {
                    NSInteger difference = labs(formatQuality - targetQuality);
                    if (difference < bestQualityDifference) {
                        bestQualityDifference = difference;
                        closestQualityLabel = format.qualityLabel;
                    }
                }
            }

            qualityLabel = closestQualityLabel;
        }
    }

    Class constraintClass = %c(MLQuickMenuVideoQualitySettingFormatConstraint);
    if ([constraintClass instancesRespondToSelector:@selector(initWithVideoQualitySetting:formatSelectionReason:qualityLabel:)]) {
        MLQuickMenuVideoQualitySettingFormatConstraint *constraint = [[constraintClass alloc] initWithVideoQualitySetting:3 formatSelectionReason:2 qualityLabel:qualityLabel];
        [self.activeVideo setVideoFormatConstraint:constraint];
    }
}

- (void)singleVideo:(YTSingleVideoController *)video currentVideoTimeDidChange:(YTSingleVideoTime *)time {
    %orig;

    addEndTime(self, video, time);
    updateSponsorBlock(self, video, time);
}

- (void)potentiallyMutatedSingleVideo:(YTSingleVideoController *)video currentVideoTimeDidChange:(YTSingleVideoTime *)time {
    %orig;

    addEndTime(self, video, time);
    updateSponsorBlock(self, video, time);
}
%end

%hook YTInlinePlayerBarContainerView
%property (nonatomic, strong) NSString *endTimeString;
- (void)setPeekableViewVisible:(BOOL)visible {
    %orig;

    if (!ytlBool(@"videoEndTime")) return;

    if (self.endTimeString && ![self.durationLabel.text containsString:self.endTimeString]) {
        self.durationLabel.text = [self.durationLabel.text stringByAppendingString:[NSString stringWithFormat:@" • %@", self.endTimeString]];
        [self.durationLabel sizeToFit];
    }
}
%end

// Exit Fullscreen on Finish
%hook YTWatchFlowController
- (BOOL)shouldExitFullScreenOnFinish { return ytlBool(@"exitFullscreen") ? YES : NO; }
%end

%hook YTMainAppVideoPlayerOverlayViewController
- (void)setPlayerResponse:(id)response CPN:(id)cpn {
    objc_setAssociatedObject(self, &watchPlaybackResponseKey, response, OBJC_ASSOCIATION_RETAIN);
    %orig;
}

// Disable Double Tap To Seek
- (BOOL)allowDoubleTapToSeekGestureRecognizer { return ytlBool(@"noDoubleTapToSeek") ? NO : %orig; }

// Disable Two Finger Double Tap
- (BOOL)allowTwoFingerDoubleTapGestureRecognizer { return ytlBool(@"noTwoFingerSnapToChapter") ? NO : %orig; }

// Copy Timestamped Link by Pressing On Pause
- (void)didPressPause:(id)arg1 {
    %orig;

    if (ytlBool(@"copyWithTimestamp")) {
        NSInteger mediaTimeInteger = (NSInteger)self.mediaTime;
        NSString *currentTimeLink = [NSString stringWithFormat:@"https://www.youtube.com/watch?v=%@&t=%lds", self.videoID, mediaTimeInteger];

        UIPasteboard *pasteboard = [UIPasteboard generalPasteboard];
        pasteboard.string = currentTimeLink;
    }
}
%end

// Fit 'Play All' Buttons Text For Localizations
%hook YTQTMButton
- (UILabel *)titleLabel {
    UILabel *label = %orig;

    if ([self.accessibilityIdentifier isEqualToString:@"id.playlist.playall.button"]) {
        label.adjustsFontSizeToFitWidth = YES;
    }

    return label;
}
%end

// Fix Playlist Mini-bar Height For Small Screens
%hook YTPlaylistMiniBarView
- (void)setFrame:(CGRect)frame {
    if (frame.size.height < 54.0) frame.size.height = 54.0;
    %orig(frame);
}
%end

// Remove "Play next in queue" from the menu @PoomSmart (https://github.com/qnblackcat/uYouPlus/issues/1138#issuecomment-1606415080)
%hook YTMenuItemVisibilityHandler
- (BOOL)shouldShowServiceItemRenderer:(YTIMenuConditionalServiceItemRenderer *)renderer {
    if (ytlBool(@"removePlayNext") && renderer.icon.iconType == 251) {
        return NO;
    } return %orig;
}
%end

// Remove Download button from the menu
%hook YTDefaultSheetController
- (void)addAction:(YTActionSheetAction *)action {
    NSString *identifier = [action valueForKey:@"_accessibilityIdentifier"];

    NSDictionary *actionsToRemove = @{
        @"7": @(ytlBool(@"removeDownloadMenu")),
        @"1": @(ytlBool(@"removeWatchLaterMenu")),
        @"3": @(ytlBool(@"removeSaveToPlaylistMenu")),
        @"5": @(ytlBool(@"removeShareMenu")),
        @"12": @(ytlBool(@"removeNotInterestedMenu")),
        @"31": @(ytlBool(@"removeDontRecommendMenu")),
        @"58": @(ytlBool(@"removeReportMenu"))
    };

    if (![actionsToRemove[identifier] boolValue]) {
        %orig;
    }
}
%end

// Hide buttons under the video player (@PoomSmart)
static BOOL findCell(ASNodeController *nodeController, NSArray <NSString *> *identifiers) {
    for (id child in [nodeController children]) {
        if ([child isKindOfClass:%c(ELMNodeController)]) {
            NSArray <ELMComponent *> *elmChildren = [(ELMNodeController *)child children];
            for (ELMComponent *elmChild in elmChildren) {
                for (NSString *identifier in identifiers) {
                    if ([[elmChild description] containsString:identifier])
                        return YES;
                }
            }
        }

        if ([child isKindOfClass:%c(ASNodeController)]) {
            ASDisplayNode *childNode = ((ASNodeController *)child).node; // ELMContainerNode
            NSArray *yogaChildren = childNode.yogaChildren;
            for (ASDisplayNode *displayNode in yogaChildren) {
                if ([identifiers containsObject:displayNode.accessibilityIdentifier])
                    return YES;
            }

            return findCell(child, identifiers);
        }

        return NO;
    }
    return NO;
}

static BOOL shouldHideFeedNode(ASCellNode *node, BOOL home) {
    NSString *identifier = node.accessibilityIdentifier;
    NSString *label = node.accessibilityLabel;
    return YTLIsPremiumOfferIdentifier(identifier) ||
        [label isEqualToString:@"Get YouTube Premium"] ||
        [label isEqualToString:@"YouTube Premium に登録"] ||
        [label isEqualToString:@"YouTube Premium に加入"] ||
        [identifier isEqualToString:@"statement_banner.view"] ||
        (ytlBool(@"noAds") && [identifier isEqualToString:@"eml.expandable_metadata.vpp"]) ||
        (YTLFeedKindsForTemplate(identifier) & YTLHiddenFeedKinds(home)) != 0;
}

@interface ASCollectionElement (NoctessiaFeed)
- (ASCellNode *)nodeIfAllocated;
@end

%hook ASCollectionView
- (CGSize)sizeForElement:(ASCollectionElement *)element {
    if ([self isKindOfClass:%c(YTAsyncCollectionView)] && [element respondsToSelector:@selector(nodeIfAllocated)] &&
        shouldHideFeedNode([element nodeIfAllocated], YTLIsHomeFeed(self))) {
        return CGSizeZero;
    }

    if ([self.accessibilityIdentifier isEqualToString:@"id.video.scrollable_action_bar"]) {
        ASCellNode *node = [element node];
        ASNodeController *nodeController = [node controller];

        if (ytlBool(@"noPlayerRemixButton") && findCell(nodeController, @[@"id.video.remix.button"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"noPlayerClipButton") && findCell(nodeController, @[@"clip_button.eml"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"noPlayerDownloadButton") && findCell(nodeController, @[@"id.ui.add_to.offline.button"])) {
            return CGSizeZero;
        }
    }

    return %orig;
}
%end

// Remove Premium Pop-up, Horizontal Video Carousel and Shorts (https://github.com/MiRO92/YTNoShorts)
static char hiddenFeedCellKey;

static void restoreFeedCell(UICollectionViewCell *cell) {
    if (objc_getAssociatedObject(cell, &hiddenFeedCellKey)) {
        cell.contentView.hidden = NO;
        objc_setAssociatedObject(cell, &hiddenFeedCellKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

%hook UICollectionViewCell
- (void)prepareForReuse {
    restoreFeedCell(self);
    %orig;
}
%end

%hook YTAsyncCollectionView
- (id)cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell *cell = %orig;
    BOOL home = YTLIsHomeFeed(self);
    BOOL hide = [cell isKindOfClass:%c(YTReelShelfCell)] ||
        ([cell isKindOfClass:%c(YTHorizontalCardListCell)] &&
            (ytlBool(@"noContinueWatching") || (home && ytlBool(@"hideHorizontalFeeds"))));

    if ([cell isKindOfClass:%c(_ASCollectionViewCell)] && [cell respondsToSelector:@selector(node)]) {
        hide = hide || shouldHideFeedNode([(_ASCollectionViewCell *)cell node], home);
    }

    // YouTube owns the collection's data source. Leave its item indexes intact.
    if (hide && !cell.contentView.hidden) {
        objc_setAssociatedObject(cell, &hiddenFeedCellKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        cell.contentView.hidden = YES;
    } else if (!hide) {
        restoreFeedCell(cell);
    }
    return cell;
}
%end

%hook YTShortsStartupCoordinator
- (id)evaluateResumeToShorts { return nil; }
%end

%hook YTAppDelegate
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url sourceApplication:(NSString *)source annotation:(id)annotation {
    return YTLIsShortsURL(url) ? NO : %orig;
}
%end

static BOOL YTLIsShortsCommand(id command) {
    if (([command respondsToSelector:@selector(hasReelWatchEndpoint)] &&
        ((BOOL (*)(id, SEL))objc_msgSend)(command, @selector(hasReelWatchEndpoint))) ||
        YTLMediaObjectProperty(command, @selector(yt_reelWatchEndpoint)) ||
        YTLMediaObjectProperty(command, @selector(yt_shortsCreationEndpoint))) return YES;
    id browse = YTLMediaObjectProperty(command, @selector(browseEndpoint));
    if ([YTLMediaObjectProperty(browse, @selector(browseId)) isEqual:@"FEshorts"]) return YES;
    id endpoint = YTLMediaObjectProperty(command, @selector(URLEndpoint));
    id url = YTLMediaObjectProperty(endpoint, @selector(URL)) ?: YTLMediaObjectProperty(endpoint, @selector(url));
    if ([url isKindOfClass:NSString.class]) url = [NSURL URLWithString:url];
    return [url isKindOfClass:NSURL.class] && YTLIsShortsURL(url);
}

static void YTLReportImageAction(UIResponder *responder, NSString *status, NSError *error) {
    NSString *message = !error ? LOC(status) : [NSString stringWithFormat:@"%@: %@", LOC(@"Error"), error.localizedDescription];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[%c(YTToastResponderEvent) eventWithMessage:message firstResponder:responder] send];
    });
}

static void downloadImageFromURL(UIResponder *responder, NSURL *URL, BOOL download) {
    NSString *URLString = URL.absoluteString;

    if (ytlBool(@"fixAlbums") && [URLString hasPrefix:@"https://yt3."]) {
        URLString = [URLString stringByReplacingOccurrencesOfString:@"https://yt3." withString:@"https://yt4."];
    }

    NSURL *downloadURL = nil;
    if ([URLString containsString:@"c-fcrop"]) {
        NSRange croppedURL = [URLString rangeOfString:@"c-fcrop"];
        if (croppedURL.location != NSNotFound) {
            NSString *newURL = [URLString stringByReplacingOccurrencesOfString:[URLString substringFromIndex:croppedURL.location] withString:@"nd-v1"];
            downloadURL = [NSURL URLWithString:newURL];
        }
    } else downloadURL = [NSURL URLWithString:URLString ?: @""];

    if (!downloadURL.host.length || ![downloadURL.scheme.lowercaseString isEqualToString:@"https"]) {
        YTLReportImageAction(responder, @"ImageLoadFailed", nil);
        return;
    }

    NSURLSession *session = [NSURLSession sharedSession];
    [[session dataTaskWithURL:downloadURL completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *image = !error && data.length ? [UIImage imageWithData:data] : nil;
        if (!image) {
            YTLReportImageAction(responder, @"ImageLoadFailed", error);
        } else if (download) {
            dispatch_async(dispatch_get_main_queue(), ^{
                YTLAddToPhotos(^{
                    PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAsset];
                    [request addResourceWithType:PHAssetResourceTypePhoto data:data options:nil];
                }, ^(NSString *saveError) { YTLVideoToast(saveError ?: @"Saved", responder); });
            });
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                UIPasteboard.generalPasteboard.image = image;
                YTLVideoToast(@"Copied", responder);
            });
        }
    }] resume];
}

static void YTLPerformLayerImageAction(CALayer *layer, UIColor *backgroundColor, UIResponder *responder, BOOL save) {
    CGSize size = layer.bounds.size;
    if (!layer || !isfinite(size.width) || !isfinite(size.height) || size.width <= 0 || size.height <= 0) {
        YTLVideoToast(@"ImageRenderFailed", responder);
        return;
    }
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextSetFillColorWithColor(context.CGContext, (backgroundColor ?: UIColor.clearColor).CGColor);
        CGContextFillRect(context.CGContext, (CGRect){CGPointZero, size});
        [layer renderInContext:context.CGContext];
    }];
    if (save) {
        YTLAddToPhotos(^{
            [PHAssetChangeRequest creationRequestForAssetFromImage:image];
        }, ^(NSString *error) { YTLVideoToast(error ?: @"Saved", responder); });
    } else {
        UIPasteboard.generalPasteboard.image = image;
        YTLVideoToast(@"Copied", responder);
    }
}

%hook ELMContainerNode
%property (nonatomic, strong) NSString *copiedComment;
%property (nonatomic, strong) NSURL *copiedURL;
%end

%hook ASDisplayNode
- (void)setFrame:(CGRect)frame {
    %orig;

    if (ytlBool(@"commentManager") && [YTLMediaObjectProperty(self, @selector(accessibilityIdentifier)) isEqual:@"id.comment.content.label"]) {
        if ([self isKindOfClass:NSClassFromString(@"ASTextNode")]) {
            ASTextNode *textNode = (ASTextNode *)self;

            NSString *comment;
            if ([textNode respondsToSelector:@selector(attributedText)]) {
                if (textNode.attributedText) comment = textNode.attributedText.string;
            }

            NSMutableArray *allObjects = self.supernodes.allObjects;
            for (ELMContainerNode *containerNode in allObjects) {
                if ([containerNode.description containsString:@"id.ui.comment_cell"] && comment) {
                    containerNode.copiedComment = comment;
                    break;
                }
            }
        }
    }

    if (ytlBool(@"postManager") && [self isKindOfClass:NSClassFromString(@"ELMExpandableTextNode")]) {
        ELMExpandableTextNode *expandableTextNode = (ELMExpandableTextNode *)self;

        if ([expandableTextNode.currentTextNode isKindOfClass:NSClassFromString(@"ASTextNode")]) {
            ASTextNode *textNode = (ASTextNode *)expandableTextNode.currentTextNode;

            NSString *text;
            if ([textNode respondsToSelector:@selector(attributedText)]) {
                if (textNode.attributedText) text = textNode.attributedText.string;
            }

            NSMutableArray *allObjects = self.supernodes.allObjects;
            for (ELMContainerNode *containerNode in allObjects) {
                if ([containerNode.description containsString:@"id.ui.backstage.original_post"] && text) {
                    containerNode.copiedComment = text;
                    break;
                }
            }
        }
    }
}
%end

%hook YTImageZoomNode
- (BOOL)gestureRecognizer:(id)arg1 shouldRecognizeSimultaneouslyWithGestureRecognizer:(id)arg2 {
    if (ytlBool(@"postManager")) {
        ASDisplayNode *displayNode = (ASDisplayNode *)self;
        id URL = YTLMediaObjectProperty(self, @selector(URL));
        if (![URL isKindOfClass:NSURL.class]) return %orig;

        NSMutableArray *allObjects = displayNode.supernodes.allObjects;
        for (ELMContainerNode *containerNode in allObjects) {
            if ([containerNode.description containsString:@"id.ui.backstage.original_post"]) {
                containerNode.copiedURL = URL;
                break;
            }
        }
    }

    return %orig;
}
%end

%hook _ASDisplayView
- (void)setKeepalive_node:(id)arg1 {
    %orig;
    static char imageGestureKey;
    UIGestureRecognizer *previous = objc_getAssociatedObject(self, &imageGestureKey);
    if (previous) [self removeGestureRecognizer:previous];
    objc_setAssociatedObject(self, &imageGestureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSArray *gesturesInfo = @[
        @{@"selector": @"postManager:", @"text": @"id.ui.backstage.original_post", @"key": @(ytlBool(@"postManager"))},
        @{@"selector": @"savePFP:", @"text": @"ELMImageNode-View", @"key": @(ytlBool(@"saveProfilePhoto"))},
        @{@"selector": @"commentManager:", @"text": @"id.ui.comment_cell", @"key": @(ytlBool(@"commentManager"))}
    ];

    for (NSDictionary *gestureInfo in gesturesInfo) {
        SEL selector = NSSelectorFromString(gestureInfo[@"selector"]);

        if ([gestureInfo[@"key"] boolValue] && [[self description] containsString:gestureInfo[@"text"]]) {
            UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:selector];
            longPress.minimumPressDuration = 0.3;
            [self addGestureRecognizer:longPress];
            objc_setAssociatedObject(self, &imageGestureKey, longPress, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            break;
        }
    }
}

%new
- (void)savePFP:(UILongPressGestureRecognizer *)sender {
    if (sender.state != UIGestureRecognizerStateBegan) return;
    id value = YTLMediaObjectProperty(self.keepalive_node, @selector(URL));
    if (![value isKindOfClass:NSURL.class]) return;
    NSURL *url = value;
    NSString *urlString = url.absoluteString;
    NSRange size = [urlString rangeOfString:@"=s[0-9]+-" options:NSRegularExpressionSearch];
    if (size.location != NSNotFound) {
        url = [NSURL URLWithString:[urlString stringByReplacingCharactersInRange:size withString:@"=s1024-"]] ?: url;
    }

    UIViewController *presenter = self.keepalive_node.closestViewController;
    YTDefaultSheetController *sheet = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];
    [sheet addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SaveProfilePicture") iconImage:YTImageNamed(@"yt_outline_image_24pt") style:0 handler:^{
        downloadImageFromURL(presenter, url, YES);
    }]];
    [sheet addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyProfilePicture") iconImage:YTImageNamed(@"yt_outline_library_image_24pt") style:0 handler:^{
        downloadImageFromURL(presenter, url, NO);
    }]];
    [sheet presentFromViewController:presenter animated:YES completion:nil];
}

%new
- (void)postManager:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateBegan) {
        ASDisplayNode *nodeForLayer = self.keepalive_node.yogaChildren.firstObject ?: self.keepalive_node;
        ELMContainerNode *containerNode = (ELMContainerNode *)self.keepalive_node;
        NSString *text = containerNode.copiedComment;
        NSURL *URL = containerNode.copiedURL;
        CALayer *layer = nodeForLayer.layer;
        UIColor *backgroundColor = containerNode.closestViewController.view.backgroundColor;

        YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];
        
        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyPostText") iconImage:YTImageNamed(@"yt_outline_message_bubble_right_24pt") style:0 handler:^ {
            if (text) {
                [UIPasteboard generalPasteboard].string = text;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            }
        }]];

        if (URL) {
            [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SaveCurrentImage") iconImage:YTImageNamed(@"yt_outline_image_24pt") style:0 handler:^ {
                downloadImageFromURL(containerNode.closestViewController, URL, YES);
            }]];

            [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyCurrentImage") iconImage:YTImageNamed(@"yt_outline_library_image_24pt") style:0 handler:^ {
                downloadImageFromURL(containerNode.closestViewController, URL, NO);
            }]];
        }

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SavePostAsImage") titleColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] iconImage:YTImageNamed(@"yt_outline_image_24pt") iconColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] disableAutomaticButtonColor:YES accessibilityIdentifier:nil handler:^ {
            YTLPerformLayerImageAction(layer, backgroundColor, containerNode.closestViewController, YES);
        }]];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyPostAsImage") titleColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] iconImage:YTImageNamed(@"yt_outline_library_image_24pt") iconColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] disableAutomaticButtonColor:YES accessibilityIdentifier:nil handler:^ {
            YTLPerformLayerImageAction(layer, backgroundColor, containerNode.closestViewController, NO);
        }]];

        [sheetController presentFromViewController:containerNode.closestViewController animated:YES completion:nil];
    }
}

%new
- (void)commentManager:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateBegan) {
        ELMContainerNode *containerNode = (ELMContainerNode *)self.keepalive_node;
        NSString *comment = containerNode.copiedComment;

        CALayer *layer = self.layer;
        UIColor *backgroundColor = containerNode.closestViewController.view.backgroundColor;

        YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyCommentText") iconImage:YTImageNamed(@"yt_outline_message_bubble_right_24pt") style:0 handler:^ {
            if (comment) {
                [UIPasteboard generalPasteboard].string = comment;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            }
        }]];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SaveCommentAsImage") iconImage:YTImageNamed(@"yt_outline_image_24pt") style:0 handler:^ {
            YTLPerformLayerImageAction(layer, backgroundColor, containerNode.closestViewController, YES);
        }]];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyCommentAsImage") iconImage:YTImageNamed(@"yt_outline_library_image_24pt") style:0 handler:^ {
            YTLPerformLayerImageAction(layer, backgroundColor, containerNode.closestViewController, NO);
        }]];

        [sheetController presentFromViewController:containerNode.closestViewController animated:YES completion:nil];
    }
}
%end

@protocol YTLPivotBarEditing <NSObject>
- (void)setRenderer:(YTIPivotBarRenderer *)renderer;
- (id)delegate;
- (void)selectItemWithPivotIdentifier:(NSString *)identifier;
@end

static char visiblePivotIdentifiersKey;
static char originalPivotRendererKey;
static char appliedPivotRendererKey;
static char floatingPivotShortcutsKey;
static char pivotShortcutSymbolKey;
static char pivotEditGestureKey;
static char pendingPivotSelectionKey;
static NSMapTable<UIView<YTLPivotBarEditing> *, UIWindow *> *pivotBarWindows;
static const NSUInteger YTLFloatingPivotTabLimit = 6;
static NSString *const YTLHomeExploreTabIdentifier = @"ATTRIBUTE_FILTER_TYPE_BROWSE_FEED_MORE";
static NSMapTable<UIWindow *, YTHomeTabsViewController *> *homeTabsForExplore;
static char pendingExploreKey;

static void YTLRegisterPivotBar(UIView<YTLPivotBarEditing> *bar) {
    if (!bar.window) return;
    if (!pivotBarWindows) pivotBarWindows = [NSMapTable weakToWeakObjectsMapTable];
    [pivotBarWindows setObject:bar.window forKey:bar];
}

static BOOL YTLPivotBarBelongsToWindow(UIView<YTLPivotBarEditing> *bar, UIWindow *window) {
    if (!window) return YES;
    UIWindow *registeredWindow = [pivotBarWindows objectForKey:bar];
    return registeredWindow == window || (window.windowScene && registeredWindow.windowScene == window.windowScene);
}

static UIView<YTLPivotBarEditing> *YTLPivotBarForWindow(UIWindow *window) {
    if (!window) return nil;
    UIView<YTLPivotBarEditing> *attachedBar = nil;
    for (UIView<YTLPivotBarEditing> *bar in pivotBarWindows.keyEnumerator) {
        if (!YTLPivotBarBelongsToWindow(bar, window)) continue;
        NSArray *identifiers = objc_getAssociatedObject(bar, &visiblePivotIdentifiersKey);
        if (!identifiers.count) continue;
        if (bar.window && !bar.hidden && bar.alpha > 0) return bar;
        attachedBar = bar;
    }
    return attachedBar;
}

NSArray<NSString *> *YTLVisibleTabIdentifiers(UIWindow *window) {
    return objc_getAssociatedObject(YTLPivotBarForWindow(window), &visiblePivotIdentifiersKey) ?: @[];
}

NSUInteger YTLTabBarDisplayLimit(UIWindow *window) {
    return [YTLPivotBarForWindow(window) isKindOfClass:%c(YTFloatingPivotBarView)] ? YTLFloatingPivotTabLimit : 0;
}

static NSString *YTLFirstNavigationTab(NSArray<NSString *> *identifiers) {
    if ([identifiers containsObject:@"FEwhat_to_watch"]) return @"FEwhat_to_watch";
    if ([identifiers containsObject:@"FElibrary"]) return @"FElibrary";
    for (NSString *identifier in identifiers) {
        if (![identifier isEqualToString:@"FEuploads"]) return identifier;
    }
    return nil;
}

static YTPivotBarViewController *YTLControllerForPivotBar(UIView<YTLPivotBarEditing> *bar) {
    id delegate = [bar respondsToSelector:@selector(delegate)] ? bar.delegate : nil;
    if (![delegate isKindOfClass:%c(YTPivotBarViewController)]) return nil;
    YTPivotBarViewController *controller = delegate;
    if ([controller respondsToSelector:@selector(pivotBarView)] && (UIView *)controller.pivotBarView != bar) return nil;
    return controller;
}

void YTLRefreshPivotBar(UIWindow *window) {
    for (UIView<YTLPivotBarEditing> *bar in pivotBarWindows.keyEnumerator.allObjects) {
        // Full-screen YouTube settings can temporarily detach this view.
        if (!YTLPivotBarBelongsToWindow(bar, window)) continue;
        YTIPivotBarRenderer *original = objc_getAssociatedObject(bar, &originalPivotRendererKey);
        if (!original) continue;

        YTPivotBarViewController *controller = YTLControllerForPivotBar(bar);
        NSString *selected = controller.selectedPivotIdentifier;
        [bar setRenderer:original];

        YTIPivotBarRenderer *applied = objc_getAssociatedObject(bar, &appliedPivotRendererKey);
        if (applied && [controller respondsToSelector:@selector(setRenderer:)]) [controller setRenderer:applied];
        if ([controller respondsToSelector:@selector(applyPresentationStyle)]) [controller applyPresentationStyle];

        NSArray *available = objc_getAssociatedObject(bar, &visiblePivotIdentifiersKey);
        objc_setAssociatedObject(bar, &pendingPivotSelectionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (selected && [available containsObject:selected]) {
            [bar selectItemWithPivotIdentifier:selected];
        } else if (selected) {
            NSString *fallback = YTLFirstNavigationTab(available);
            if (fallback && bar.window) {
                [controller selectItemWithPivotIdentifier:fallback];
            } else if (fallback) {
                objc_setAssociatedObject(bar, &pendingPivotSelectionKey, fallback, OBJC_ASSOCIATION_COPY_NONATOMIC);
            }
        }
    }
}

static NSString *YTLPivotIdentifier(YTIPivotBarSupportedRenderers *item) {
    // The protobuf returns an empty string for an unset identifier.
    NSString *identifier = item.pivotBarItemRenderer.pivotIdentifier;
    if (identifier.length) return identifier;
    identifier = item.pivotBarIconOnlyItemRenderer.pivotIdentifier;
    return identifier.length ? identifier : nil;
}

static NSUInteger YTLHomeExploreIndex(YTHomeTabsViewController *home) {
    if (![home respondsToSelector:@selector(indexOfTabWithIdentifier:)] ||
        ![home respondsToSelector:@selector(tabsCount)] || ![home respondsToSelector:@selector(didTouchTitleAtIndex:)]) return NSNotFound;
    NSUInteger index = [home indexOfTabWithIdentifier:YTLHomeExploreTabIdentifier];
    return index < home.tabsCount ? index : NSNotFound;
}

static void YTLHomeExploreTabsReady(YTHomeTabsViewController *home) {
    UIWindow *window = home.viewIfLoaded.window;
    if (!window || YTLHomeExploreIndex(home) == NSNotFound) return;
    if (!homeTabsForExplore) homeTabsForExplore = [NSMapTable weakToWeakObjectsMapTable];
    [homeTabsForExplore setObject:home forKey:window];
    if (!objc_getAssociatedObject(window, &pendingExploreKey)) return;

    objc_setAssociatedObject(window, &pendingExploreKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSUInteger index = YTLHomeExploreIndex(home);
        if (home.viewIfLoaded.window == window && index != NSNotFound) [home didTouchTitleAtIndex:index];
    });
}

static BOOL YTLOpenExplore(YTPivotBarViewController *controller) {
    UIWindow *window = controller.viewIfLoaded.window ?: controller.pivotBarView.window;
    if (!window) return NO;
    YTHomeTabsViewController *home = [homeTabsForExplore objectForKey:window];
    NSUInteger index = YTLHomeExploreIndex(home);
    if (index != NSNotFound && home.viewIfLoaded.window == window &&
        [controller.selectedPivotIdentifier isEqualToString:@"FEwhat_to_watch"]) {
        [home didTouchTitleAtIndex:index];
        return YES;
    }

    // Older releases can navigate directly to FEexplore.
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (index == NSNotFound && (!version.length || [version compare:@"21.47" options:NSNumericSearch] == NSOrderedAscending)) return NO;

    UIView *bar = controller.pivotBarView;
    BOOL hasHome = [YTLVisibleTabIdentifiers(window) containsObject:@"FEwhat_to_watch"];
    YTIPivotBarIconOnlyItemRenderer *homeShortcut = nil;
    if (!hasHome && [controller respondsToSelector:@selector(didTapItemWithIconOnlyItemRenderer:badgeNavigationCommand:interactionLoggingClientData:)]) {
        YTIPivotBarRenderer *original = objc_getAssociatedObject(bar, &originalPivotRendererKey);
        for (YTIPivotBarSupportedRenderers *item in original.itemsArray) {
            if (![YTLPivotIdentifier(item) isEqualToString:@"FEwhat_to_watch"]) continue;
            YTICommand *homeCommand = item.pivotBarItemRenderer.navigationEndpoint;
            if (!homeCommand.browseEndpoint.browseId.length && [item.pivotBarIconOnlyItemRenderer respondsToSelector:@selector(navigationEndpoint)]) {
                homeCommand = item.pivotBarIconOnlyItemRenderer.navigationEndpoint;
            }
            if (homeCommand.browseEndpoint.browseId.length) {
                Class rendererClass = %c(YTIPivotBarIconOnlyItemRenderer);
                if ([rendererClass instancesRespondToSelector:@selector(setNavigationEndpoint:)] &&
                    [rendererClass instancesRespondToSelector:@selector(setNavigationType:)]) {
                    homeShortcut = [rendererClass new];
                    homeShortcut.pivotIdentifier = @"FEexplore";
                    homeShortcut.navigationEndpoint = [(id)homeCommand copy];
                    homeShortcut.navigationEndpoint.browseEndpoint.canonicalBaseURL = @"/";
                    homeShortcut.navigationType = 2;
                }
            }
            break;
        }
    }
    if (!hasHome && !homeShortcut) return NO;

    id request = [NSObject new];
    objc_setAssociatedObject(window, &pendingExploreKey, request, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (hasHome) [controller selectItemWithPivotIdentifier:@"FEwhat_to_watch"];
    else [controller didTapItemWithIconOnlyItemRenderer:homeShortcut badgeNavigationCommand:nil interactionLoggingClientData:nil];
    YTLHomeExploreTabsReady(home);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (objc_getAssociatedObject(window, &pendingExploreKey) != request) return;
        objc_setAssociatedObject(window, &pendingExploreKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTLVideoToast(@"ExploreUnavailable", controller);
    });
    return YES;
}

%hook YTHomeTabsViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    YTLHomeExploreTabsReady(self);
}

- (void)reloadTabTitlesWithTabsArray:(NSArray *)tabs {
    %orig;
    YTLHomeExploreTabsReady(self);
}
%end

static YTIPivotBarIconOnlyItemRenderer *YTLConfigureFloatingTabShortcut(YTIPivotBarSupportedRenderers *item,
    YTIcon iconType, NSString *path) {
    Class rendererClass = %c(YTIPivotBarIconOnlyItemRenderer);
    if (![item respondsToSelector:@selector(setPivotBarIconOnlyItemRenderer:)] ||
        ![rendererClass instancesRespondToSelector:@selector(setNavigationEndpoint:)] ||
        ![rendererClass instancesRespondToSelector:@selector(setNavigationType:)]) return nil;

    YTIPivotBarItemRenderer *regular = item.pivotBarItemRenderer;
    YTIPivotBarIconOnlyItemRenderer *renderer = [rendererClass new];
    renderer.pivotIdentifier = regular.pivotIdentifier;
    renderer.navigationEndpoint = regular.navigationEndpoint;
    if (path) renderer.navigationEndpoint.browseEndpoint.canonicalBaseURL = path;
    renderer.navigationType = 2; // PivotBarNavigationTypeUnselectableTab dispatches the command directly.
    renderer.icon = regular.icon;
    renderer.icon.iconType = iconType;
    [item setPivotBarIconOnlyItemRenderer:renderer];
    return renderer;
}

static void YTLInstallPivotBarEditor(UIView<YTLPivotBarEditing> *bar) {
    YTLRegisterPivotBar(bar);
    UILongPressGestureRecognizer *press = objc_getAssociatedObject(bar, &pivotEditGestureKey);
    if (!press) {
        press = [[UILongPressGestureRecognizer alloc] initWithTarget:bar action:@selector(ytlEditTabBar:)];
        press.minimumPressDuration = 0.55;
        objc_setAssociatedObject(bar, &pivotEditGestureKey, press, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (press.view != bar) [bar addGestureRecognizer:press];

    if (!bar.window) return;
    YTPivotBarViewController *controller = YTLControllerForPivotBar(bar);
    NSArray *available = objc_getAssociatedObject(bar, &visiblePivotIdentifiersKey);
    YTIPivotBarRenderer *applied = objc_getAssociatedObject(bar, &appliedPivotRendererKey);
    if (objc_getAssociatedObject(applied, &floatingPivotShortcutsKey) && [controller respondsToSelector:@selector(renderer)] &&
        [controller respondsToSelector:@selector(setRenderer:)] && controller.renderer != applied) {
        [controller setRenderer:applied];
    }

    NSString *pendingSelection = objc_getAssociatedObject(bar, &pendingPivotSelectionKey);
    if (pendingSelection) {
        objc_setAssociatedObject(bar, &pendingPivotSelectionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSString *selected = controller.selectedPivotIdentifier;
        if ((!selected || ![available containsObject:selected]) && [available containsObject:pendingSelection]) {
            [controller selectItemWithPivotIdentifier:pendingSelection];
        }
    }
}

static YTIPivotBarRenderer *YTLConfiguredPivotRenderer(UIView<YTLPivotBarEditing> *bar, YTIPivotBarRenderer *renderer) {
    if (![renderer respondsToSelector:@selector(itemsArray)] || ![renderer respondsToSelector:@selector(copyWithZone:)] ||
        !renderer.itemsArray.count) {
        objc_setAssociatedObject(bar, &visiblePivotIdentifiersKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, &originalPivotRendererKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, &appliedPivotRendererKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return renderer;
    }

    if (renderer == objc_getAssociatedObject(bar, &appliedPivotRendererKey)) {
        return renderer;
    }
    // Keep the native renderer available so editing can restore a hidden destination.
    objc_setAssociatedObject(bar, &originalPivotRendererKey, renderer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTIPivotBarRenderer *filtered = [(id)renderer copy];
    BOOL floating = [bar isKindOfClass:%c(YTFloatingPivotBarView)];
    NSMutableArray<YTIPivotBarSupportedRenderers *> *items = filtered.itemsArray;
    NSIndexSet *removed = [items indexesOfObjectsPassingTest:^BOOL(YTIPivotBarSupportedRenderers *item, NSUInteger index, BOOL *stop) {
        NSString *identifier = YTLPivotIdentifier(item);
        if (!identifier) return NO;
        NSNumber *visibility = YTLTabVisibility(identifier);
        return [identifier isEqualToString:@"FEshorts"] || (visibility && !visibility.boolValue);
    }];
    [items removeObjectsAtIndexes:removed];

    NSMutableArray<NSString *> *visible = [NSMutableArray array];
    for (YTIPivotBarSupportedRenderers *item in items) {
        NSString *identifier = YTLPivotIdentifier(item);
        if (identifier) [visible addObject:identifier];
    }
    Class factory = %c(YTIPivotBarRenderer);
    if ([factory respondsToSelector:@selector(pivotSupportedRenderersWithBrowseId:title:iconType:)]) {
        NSDictionary *titles = YTLTabTitleKeys();
        static const struct {
            __unsafe_unretained NSString *identifier;
            __unsafe_unretained NSString *path;
            __unsafe_unretained NSString *symbol;
            YTIcon icon;
            YTIcon floatingIcon;
        } shortcuts[] = {
            {@"FEexplore", @"/feed/explore", @"safari", 292, 292}, // TabExplore
            {@"FEsubscriptions", @"/feed/subscriptions", @"play.rectangle.on.rectangle", 66, 1155}, // TabSubscriptions
            {@"FEhistory", @"/feed/history", @"clock.arrow.circlepath", 2, 1183}, // WatchHistory
            {@"FEpost_home", nil, @"text.bubble", 243, 243}, // Comment
            {@"VLWL", @"/playlist?list=WL", @"clock", 3, 1191}, // WatchLater
        };
        for (NSUInteger i = 0; i < sizeof(shortcuts) / sizeof(shortcuts[0]); i++) {
            NSString *identifier = shortcuts[i].identifier;
            if (!YTLTabVisibility(identifier).boolValue || [visible containsObject:identifier]) continue;
            YTIPivotBarSupportedRenderers *item = [factory pivotSupportedRenderersWithBrowseId:identifier
                title:LOC(titles[identifier]) iconType:shortcuts[i].icon];
            if (!item) continue;
            id shortcutRenderer = item.pivotBarItemRenderer;
            if (floating) {
                YTIPivotBarIconOnlyItemRenderer *iconOnly = YTLConfigureFloatingTabShortcut(item, shortcuts[i].floatingIcon, shortcuts[i].path);
                if (iconOnly) {
                    shortcutRenderer = iconOnly;
                    objc_setAssociatedObject(filtered, &floatingPivotShortcutsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
            objc_setAssociatedObject(shortcutRenderer, &pivotShortcutSymbolKey, shortcuts[i].symbol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            NSUInteger position = [identifier isEqualToString:@"FEexplore"] ? MIN((NSUInteger)1, items.count) : items.count;
            [items insertObject:item atIndex:position];
            [visible addObject:identifier];
        }
    }

    if (!YTLFirstNavigationTab(visible)) {
        for (YTIPivotBarSupportedRenderers *item in renderer.itemsArray) {
            NSString *identifier = YTLPivotIdentifier(item);
            if (!identifier || [identifier isEqualToString:@"FEuploads"] || [identifier isEqualToString:@"FEshorts"]) continue;
            [items insertObject:item atIndex:0];
            break;
        }
    }

    NSArray<NSString *> *order = YTLConfiguredTabOrder();
    if (order.count) {
        NSMutableArray *arranged = [NSMutableArray arrayWithCapacity:items.count];
        for (NSString *identifier in order) {
            for (YTIPivotBarSupportedRenderers *item in items) {
                if ([YTLPivotIdentifier(item) isEqualToString:identifier]) [arranged addObject:item];
            }
        }
        for (YTIPivotBarSupportedRenderers *item in items) {
            NSString *identifier = YTLPivotIdentifier(item);
            if (!identifier || ![order containsObject:identifier]) [arranged addObject:item];
        }
        [items setArray:arranged];
    }

    // The native floating view builds buttons for at most its first six renderers.
    if (floating && items.count > YTLFloatingPivotTabLimit) {
        [items removeObjectsInRange:NSMakeRange(YTLFloatingPivotTabLimit, items.count - YTLFloatingPivotTabLimit)];
    }

    [visible removeAllObjects];
    for (YTIPivotBarSupportedRenderers *item in items) {
        NSString *identifier = YTLPivotIdentifier(item);
        if (identifier) [visible addObject:identifier];
    }
    objc_setAssociatedObject(bar, &visiblePivotIdentifiersKey, visible.copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(bar, &appliedPivotRendererKey, filtered, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return filtered;
}

%hook YTPivotBarView
- (void)didMoveToWindow {
    %orig;
    YTLInstallPivotBarEditor((UIView<YTLPivotBarEditing> *)self);
}

%new
- (void)ytlEditTabBar:(UILongPressGestureRecognizer *)press {
    if (press.state == UIGestureRecognizerStateBegan) YTLPresentTabBarEditor(self);
}

- (void)setRenderer:(YTIPivotBarRenderer *)renderer {
    %orig(YTLConfiguredPivotRenderer((UIView<YTLPivotBarEditing> *)self, renderer));
    YTLInstallPivotBarEditor((UIView<YTLPivotBarEditing> *)self);
}
%end

%hook YTFloatingPivotBarView
- (void)didMoveToWindow {
    %orig;
    YTLInstallPivotBarEditor((UIView<YTLPivotBarEditing> *)self);
}

%new
- (void)ytlEditTabBar:(UILongPressGestureRecognizer *)press {
    if (press.state == UIGestureRecognizerStateBegan) YTLPresentTabBarEditor((UIView *)self);
}

- (void)setRenderer:(YTIPivotBarRenderer *)renderer {
    %orig(YTLConfiguredPivotRenderer((UIView<YTLPivotBarEditing> *)self, renderer));
    YTLInstallPivotBarEditor((UIView<YTLPivotBarEditing> *)self);
}
%end

// Hide Tab Bar Indicators
%hook YTPivotBarIndicatorView
- (void)setFillColor:(id)arg1 { %orig(ytlBool(@"removeIndicators") ? [UIColor clearColor] : arg1); }
- (void)setBorderColor:(id)arg1 { %orig(ytlBool(@"removeIndicators") ? [UIColor clearColor] : arg1); }
%end

// Hide Tab Labels
%hook YTPivotBarItemView
- (void)setupIconsAndTitles {
    %orig;

    NSString *symbol = objc_getAssociatedObject(self.renderer, &pivotShortcutSymbolKey);
    if (!symbol && [self respondsToSelector:@selector(iconOnlyItemRenderer)]) {
        symbol = objc_getAssociatedObject(self.iconOnlyItemRenderer, &pivotShortcutSymbolKey);
    }
    if (!symbol) return;

    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightRegular];
    UIImage *image = [UIImage systemImageNamed:symbol withConfiguration:configuration];
    if (!image) return;
    [self.navigationButton setImage:image forState:UIControlStateNormal];
    [self.navigationButton setImage:image forState:UIControlStateSelected];
}

- (void)setRenderer:(YTIPivotBarRenderer *)renderer {
    %orig;

    if (ytlBool(@"removeLabels")) {
        [self.navigationButton setTitle:@"" forState:UIControlStateNormal];
        [self.navigationButton setSizeWithPaddingAndInsets:NO];
    }

}
%end

%hook YTPivotBarViewController
- (void)didTapItemWithRenderer:(YTIPivotBarItemRenderer *)renderer {
    if ([renderer.pivotIdentifier isEqualToString:@"FEexplore"] &&
        objc_getAssociatedObject(renderer, &pivotShortcutSymbolKey) && YTLOpenExplore(self)) return;
    %orig;
}

- (void)didTapItemWithIconOnlyItemRenderer:(YTIPivotBarIconOnlyItemRenderer *)renderer
    badgeNavigationCommand:(id)command interactionLoggingClientData:(id)data {
    if ([renderer.pivotIdentifier isEqualToString:@"FEexplore"] &&
        objc_getAssociatedObject(renderer, &pivotShortcutSymbolKey) && YTLOpenExplore(self)) return;
    %orig;
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    static BOOL didApplyStartupTab;
    if (didApplyStartupTab) return;
    NSArray *available = objc_getAssociatedObject(self.pivotBarView, &visiblePivotIdentifiersKey);
    NSString *fallback = YTLFirstNavigationTab(available);
    if (!fallback) return;
    didApplyStartupTab = YES;
    NSString *selected = YTLStartupTab();
    if (![available containsObject:selected]) selected = fallback;
    if ([selected isEqualToString:@"FEexplore"] && YTLOpenExplore(self)) return;
    [self selectItemWithPivotIdentifier:selected];
}

- (void)selectItemWithPivotIdentifier:(NSString *)identifier {
    if (![identifier isEqualToString:@"FEshorts"]) %orig;
}

- (BOOL)shouldStopNavigationForNavigationEndpoint:(id)endpoint {
    return YTLIsShortsCommand(endpoint) || %orig;
}

- (BOOL)isFrostedPivotBarPermitted {
    return ytlBool(@"frostedPivot") || %orig;
}
%end

%hook YTSceneDelegate
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    NSMutableSet *allowed = [contexts mutableCopy];
    for (UIOpenURLContext *context in contexts) {
        if (YTLIsShortsURL(context.URL)) [allowed removeObject:context];
    }
    if (allowed.count) %orig(scene, allowed);
}
%end

%hook YTReelWatchRootViewController
- (void)startPlaybackIfShortsPlayerIsReady {}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UINavigationController *navigation = self.navigationController;
    if (navigation.topViewController == self && navigation.viewControllers.count > 1) {
        [navigation popViewControllerAnimated:NO];
    } else if (self.presentingViewController) {
        [self dismissViewControllerAnimated:NO completion:nil];
    }
}
%end

%hook YTEngagementPanelView
- (void)layoutSubviews {
    %orig;

    if (ytlBool(@"copyVideoInfo") && [self.panelIdentifier.identifierString isEqualToString:@"video-description-ep-identifier"]) {
        YTQTMButton *copyInfoButton = [%c(YTQTMButton) iconButton];
        copyInfoButton.accessibilityLabel = LOC(@"CopyVideoInfo");
        [copyInfoButton setTag:999];
        [copyInfoButton enableNewTouchFeedback];
        [copyInfoButton setImage:YTImageNamed(@"yt_outline_copy_24pt") forState:UIControlStateNormal];
        [copyInfoButton setTintColor:[UIColor labelColor]];
        [copyInfoButton setTranslatesAutoresizingMaskIntoConstraints:false];
        [copyInfoButton addTarget:self action:@selector(didTapCopyInfoButton:) forControlEvents:UIControlEventTouchUpInside];

        if (self.headerView && ![self.headerView viewWithTag:999]) {
            [self.headerView addSubview:copyInfoButton];

            [NSLayoutConstraint activateConstraints:@[
                [copyInfoButton.trailingAnchor constraintEqualToAnchor:self.headerView.trailingAnchor constant:-48],
                [copyInfoButton.centerYAnchor constraintEqualToAnchor:self.headerView.centerYAnchor],
                [copyInfoButton.widthAnchor constraintEqualToConstant:40.0],
                [copyInfoButton.heightAnchor constraintEqualToConstant:40.0],
            ]];
        }
    }
}

%new
- (void)didTapCopyInfoButton:(UIButton *)sender {
    YTPlayerViewController *playerVC = self.resizeDelegate.parentViewController.parentViewController.parentViewController.playerViewController;
    id data = [watchResponseSourcesForVideo(playerVC, playerVC.contentVideoID) firstObject];
    id details = YTLMediaObjectProperty(data, @selector(videoDetails));
    NSString *title = YTLMediaObjectProperty(details, @selector(title));
    NSString *shortDescription = YTLMediaObjectProperty(details, @selector(shortDescription));
    if (!title && !shortDescription) return;

    YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];

    [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyTitle") iconImage:YTImageNamed(@"yt_outline_text_box_24pt") style:0 handler:^ {
        [UIPasteboard generalPasteboard].string = title;
        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:self.resizeDelegate] send];
    }]];

    [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyDescription") iconImage:YTImageNamed(@"yt_outline_message_bubble_right_24pt") style:0 handler:^ {
        [UIPasteboard generalPasteboard].string = shortDescription;
        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:self.resizeDelegate] send];
    }]];

    [sheetController presentFromViewController:self.resizeDelegate animated:YES completion:nil];
}
%end

CGFloat rateBeforeSpeedmaster = 1.0;

static void manageSpeedmasterYTLite(UILongPressGestureRecognizer *gesture, YTMainAppVideoPlayerOverlayViewController *delegate, YTInlinePlayerScrubUserEducationView *edu) {
    NSArray *speedLabels = @[@0, @2.0, @0.25, @0.5, @0.75, @1.0, @1.25, @1.5, @1.75, @2.0, @3.0, @4.0, @5.0];
    NSNumber *speed = speedLabels[ytlIndex(@"speedIndex", speedLabels.count, 1)];

    YTLabel *label = [edu valueForKey:@"_userEducationLabel"];
    edu.labelType = 1;
    [label setValue:[NSString stringWithFormat:@"%@: %@×", LOC(@"PlaybackSpeed"), speed] forKey:@"text"];

    if (gesture.state == UIGestureRecognizerStateBegan) {
        rateBeforeSpeedmaster = delegate.currentPlaybackRate;
        [delegate setPlaybackRate:speed.floatValue];
        [edu setVisible:YES];
    }

    else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        [delegate setPlaybackRate:rateBeforeSpeedmaster];
        [edu setVisible:NO];
    }
}

%hook YTMainAppVideoPlayerOverlayView
- (void)setSeekAnywherePanGestureRecognizer:(id)arg1 {
    if (ytlInt(@"speedIndex") == 0) return %orig;

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(speedmasterYtLite:)];
    longPress.minimumPressDuration = 0.3;
    if (ytlInt(@"speedIndex") != 0) [self addGestureRecognizer:longPress];
}

%new
- (void)speedmasterYtLite:(UILongPressGestureRecognizer *)gesture {
    YTInlinePlayerScrubUserEducationView *edu = self.scrubUserEducationView;
    manageSpeedmasterYTLite(gesture, self.delegate, edu);
}
%end

%hook YTSpeedmasterController
- (void)speedmasterDidLongPressWithRecognizer:(UILongPressGestureRecognizer *)gesture {
    if (ytlInt(@"speedIndex") == 0) return;
    if (ytlInt(@"speedIndex") == 1) return %orig;

    YTMainAppVideoPlayerOverlayViewController *delegate = [self valueForKey:@"_delegate"];
    YTInlinePlayerScrubUserEducationView *edu = (YTInlinePlayerScrubUserEducationView *)delegate.videoPlayerOverlayView.scrubUserEducationView;
    manageSpeedmasterYTLite(gesture, delegate, edu);
}
%end

// Disable Right-To-Left Formatting
%hook NSParagraphStyle
+ (NSWritingDirection)defaultWritingDirectionForLanguage:(id)lang { return ytlBool(@"disableRTL") ? NSWritingDirectionLeftToRight : %orig; }
+ (NSWritingDirection)_defaultWritingDirection { return ytlBool(@"disableRTL") ? NSWritingDirectionLeftToRight : %orig; }
%end

// Fix Albums For Russian Users
static NSURL *newCoverURL(NSURL *originalURL) {
    NSString *host = originalURL.host;
    if (!host || !ytlBool(@"fixAlbums")) return originalURL;

    NSDictionary <NSString *, NSString *> *hostsToReplace = @{
        @"yt3.ggpht.com": @"yt4.ggpht.com",
        @"yt3.googleusercontent.com": @"yt4.googleusercontent.com",
    };

    NSString *replacement = hostsToReplace[host];
    if (replacement) {
        NSURLComponents *components = [NSURLComponents componentsWithURL:originalURL resolvingAgainstBaseURL:NO];
        components.host = replacement;
        return components.URL ?: originalURL;
    }
    return originalURL;
}

%hook YTImageSelectionStrategyImageURLs
- (id)initWithSelectedImageURL:(NSURL *)selectedImageURL updatedImageURL:(NSURL *)updatedImageURL {
    return %orig(newCoverURL(selectedImageURL), newCoverURL(updatedImageURL));
}
%end

// %hook ELMImageDownloader
// - (id)downloadImageWithURL:(id)arg1 targetSize:(CGSize)arg2 callbackQueue:(id)arg3 downloadProgress:(id)arg4 completion:(id)arg5 {
//     return %orig(newCoverURL(arg1), arg2, arg3, arg4, arg5);
// }
// %end

%group YTLDownloadPlaybackResponse
%hook YTMainAppVideoPlayerOverlayViewController
- (void)setPlayerResponse:(id)response CPN:(id)cpn loading:(BOOL)loading {
    objc_setAssociatedObject(self, &watchPlaybackResponseKey, response, OBJC_ASSOCIATION_RETAIN);
    %orig;
}
%end
%end

%ctor {
    %init;
    if ([%c(YTMainAppVideoPlayerOverlayViewController) instancesRespondToSelector:@selector(setPlayerResponse:CPN:loading:)]) {
        %init(YTLDownloadPlaybackResponse);
    }
    if ([%c(GOOHUDMessage) instancesRespondToSelector:@selector(duration)] &&
        [%c(GOOHUDMessage) instancesRespondToSelector:@selector(category)]) {
        %init(YTLDownloadProgressToast);
    }
    if ([%c(HAMDataLoadRequest) instancesRespondToSelector:@selector(buildURLRequest)]) {
        %init(YTLDownloadSABRRequest);
    }
    if (!ytlBool(@"advancedMode") && !ytlBool(@"advancedModeReminder")) {
        ytlSetBool(YES, @"advancedModeReminder");

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            YTAlertView *alertView = [%c(YTAlertView) confirmationDialogWithAction:^{
                ytlSetBool(YES, @"advancedMode");
            }
            actionTitle:LOC(@"Yes")
            cancelTitle:LOC(@"No")];
            alertView.title = @"Noctessia Tube";
            alertView.subtitle = [NSString stringWithFormat:LOC(@"AdvancedModeReminder"), @"Noctessia Tube", LOC(@"Version"), LOC(@"Advanced")];
            [alertView show];
        });
    }
}
