#import "YTLite.h"
#import "Utils/YTLMediaFeatures.h"
#import <objc/runtime.h>

@interface YTSettingsSectionItemManager (YTLite)
- (void)updateYTLiteSectionWithEntry:(id)entry;
@end

@interface YTSettingsGroupData : NSObject
@property (nonatomic, readonly) NSUInteger type;
- (instancetype)initWithGroupType:(NSUInteger)type;
@end

static const NSInteger YTLiteSection = 789;
static const NSUInteger NoctessiaSettingsGroup = 0x6e747562; // ntub
static NSString *const NoctessiaSettingsTitle = @"Noctessia Tube";

static NSString *GetCacheSize() {
    NSString *cachePath = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSArray *filesArray = [[NSFileManager defaultManager] subpathsOfDirectoryAtPath:cachePath error:nil];

    unsigned long long int folderSize = 0;
    for (NSString *fileName in filesArray) {
        NSString *filePath = [cachePath stringByAppendingPathComponent:fileName];
        NSDictionary *fileAttributes = [[NSFileManager defaultManager] attributesOfItemAtPath:filePath error:nil];
        folderSize += [fileAttributes fileSize];
    }

    NSByteCountFormatter *formatter = [[NSByteCountFormatter alloc] init];
    formatter.countStyle = NSByteCountFormatterCountStyleFile;

    return [formatter stringFromByteCount:folderSize];
}

@interface YTLTabEditorCell : UITableViewCell
@property (nonatomic, strong) UILabel *tabLabel;
@property (nonatomic, strong) UISwitch *visibilitySwitch;
@property (nonatomic, strong) UIView *reorderHandle;
@end

@implementation YTLTabEditorCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (!self) return nil;

    _tabLabel = [UILabel new];
    _tabLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _tabLabel.adjustsFontForContentSizeCategory = YES;
    _tabLabel.numberOfLines = 0;
    _tabLabel.isAccessibilityElement = NO;
    _visibilitySwitch = [UISwitch new];
    [_visibilitySwitch setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    _reorderHandle = [UIView new];
    UIImageView *grip = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"line.3.horizontal"]];
    grip.tintColor = UIColor.secondaryLabelColor;
    grip.translatesAutoresizingMaskIntoConstraints = NO;
    [_reorderHandle addSubview:grip];

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_tabLabel, _visibilitySwitch, _reorderHandle]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:row];
    UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_reorderHandle.widthAnchor constraintEqualToConstant:44],
        [_reorderHandle.heightAnchor constraintEqualToConstant:44],
        [grip.centerXAnchor constraintEqualToAnchor:_reorderHandle.centerXAnchor],
        [grip.centerYAnchor constraintEqualToAnchor:_reorderHandle.centerYAnchor],
        [row.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:margins.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor],
    ]];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    return self;
}
@end

@interface YTLTabOrderViewController : UITableViewController <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *tabs;
@property (nonatomic, weak) UIWindow *tabWindow;
@property (nonatomic, strong) NSIndexPath *draggedTab;
@property (nonatomic) BOOL tabOrderChanged;
- (void)closeEditor;
@end

@implementation YTLTabOrderViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = LOC(@"EditTabBar");
    NSArray *order = YTLConfiguredTabOrder();
    NSMutableOrderedSet *tabs = [NSMutableOrderedSet orderedSetWithArray:order];
    if (!order.count) {
        NSArray *supported = YTLDefaultTabOrder();
        for (NSString *identifier in YTLVisibleTabIdentifiers(self.tabWindow)) {
            if ([supported containsObject:identifier]) [tabs addObject:identifier];
        }
        [tabs addObjectsFromArray:supported];
    }
    self.tabs = [tabs.array mutableCopy];
    [self.tableView registerClass:YTLTabEditorCell.class forCellReuseIdentifier:@"Tab"];
    self.tableView.delaysContentTouches = NO;
    UIPanGestureRecognizer *reorder = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragTab:)];
    reorder.delegate = self;
    reorder.maximumNumberOfTouches = 1;
    [self.tableView addGestureRecognizer:reorder];
    [self.tableView.panGestureRecognizer requireGestureRecognizerToFail:reorder];
}

- (void)closeEditor {
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.tabs.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    NSString *instructions = LOC(@"TabBarEditInstructions");
    NSUInteger limit = YTLTabBarDisplayLimit(self.tabWindow);
    if (!limit) return instructions;
    NSString *limitText = [NSString stringWithFormat:LOC(@"TabBarFloatingLimit"), (unsigned long)limit];
    return [NSString stringWithFormat:@"%@\n%@", instructions, limitText];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    YTLTabEditorCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Tab" forIndexPath:indexPath];
    NSString *identifier = self.tabs[indexPath.row];
    NSArray *rendered = YTLVisibleTabIdentifiers(self.tabWindow);
    NSNumber *saved = YTLTabVisibility(identifier);
    cell.tabLabel.text = LOC(YTLTabTitleKeys()[identifier]);
    cell.visibilitySwitch.accessibilityLabel = cell.tabLabel.text;
    cell.visibilitySwitch.accessibilityIdentifier = identifier;
    BOOL normallyVisible = [@[@"FEwhat_to_watch", @"FEsubscriptions", @"FElibrary"] containsObject:identifier];
    NSUInteger limit = YTLTabBarDisplayLimit(self.tabWindow);
    if (rendered.count) {
        cell.visibilitySwitch.on = [rendered containsObject:identifier] || (limit && rendered.count >= limit && saved.boolValue);
    } else {
        cell.visibilitySwitch.on = saved ? saved.boolValue : normallyVisible;
    }
    [cell.visibilitySwitch removeTarget:self action:@selector(setTabVisible:) forControlEvents:UIControlEventValueChanged];
    [cell.visibilitySwitch addTarget:self action:@selector(setTabVisible:) forControlEvents:UIControlEventValueChanged];
    return cell;
}

- (void)setTabVisible:(UISwitch *)control {
    NSString *identifier = control.accessibilityIdentifier;
    if (!identifier.length) return;
    NSArray *rendered = YTLVisibleTabIdentifiers(self.tabWindow);
    if (!control.on && ![identifier isEqualToString:@"FEuploads"] && [rendered containsObject:identifier]) {
        BOOL hasAnotherDestination = NO;
        for (NSString *tab in rendered) {
            if (![tab isEqualToString:identifier] && ![tab isEqualToString:@"FEuploads"]) {
                hasAnotherDestination = YES;
                break;
            }
        }
        if (!hasAnotherDestination) {
            [control setOn:YES animated:YES];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:LOC(@"TabBarKeepOneTab")
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Done") style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
    }
    YTLSetTabVisibility(identifier, control.on);
    YTLRefreshPivotBar(self.tabWindow);
    [self.tableView reloadData];
}

- (void)saveTabOrder {
    [[YTLUserDefaults standardUserDefaults] setObject:self.tabs.copy forKey:@"tabOrder"];
    YTLRefreshPivotBar(self.tabWindow);
}

- (void)moveTabFromRow:(NSUInteger)source toRow:(NSUInteger)destination {
    NSString *identifier = self.tabs[source];
    [self.tabs removeObjectAtIndex:source];
    [self.tabs insertObject:identifier atIndex:destination];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    NSIndexPath *row = [self.tableView indexPathForRowAtPoint:[touch locationInView:self.tableView]];
    if (!row) return NO;
    YTLTabEditorCell *cell = [self.tableView cellForRowAtIndexPath:row];
    if (![touch.view isDescendantOfView:cell.reorderHandle]) return NO;
    self.draggedTab = row;
    self.tabOrderChanged = NO;
    return YES;
}

- (void)dragTab:(UIPanGestureRecognizer *)gesture {
    UITableView *table = self.tableView;
    if (!self.draggedTab) return;
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
        case UIGestureRecognizerStateEnded: {
            CGPoint point = [gesture locationInView:table];
            CGRect rows = [table rectForSection:0];
            CGPoint rowPoint = CGPointMake(CGRectGetMidX(rows), point.y);
            NSIndexPath *destination = [table indexPathForRowAtPoint:rowPoint];
            if (!destination && point.y < CGRectGetMinY([table rectForRowAtIndexPath:self.draggedTab])) {
                destination = [NSIndexPath indexPathForRow:0 inSection:0];
            } else if (!destination) {
                destination = [NSIndexPath indexPathForRow:self.tabs.count - 1 inSection:0];
            }
            if (![destination isEqual:self.draggedTab]) {
                [self moveTabFromRow:self.draggedTab.row toRow:destination.row];
                [table moveRowAtIndexPath:self.draggedTab toIndexPath:destination];
                self.draggedTab = destination;
                self.tabOrderChanged = YES;
                if (gesture.state != UIGestureRecognizerStateEnded) {
                    [table scrollToRowAtIndexPath:destination atScrollPosition:UITableViewScrollPositionNone animated:NO];
                }
            }
            if (gesture.state != UIGestureRecognizerStateEnded) return;
            break;
        }
        default:
            break;
    }
    if (self.tabOrderChanged) [self saveTabOrder];
    self.draggedTab = nil;
    self.tabOrderChanged = NO;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSUInteger row = indexPath.row;
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:LOC(YTLTabTitleKeys()[self.tabs[row]])
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak YTLTabOrderViewController *editor = self;
    if (row > 0) {
        [menu addAction:[UIAlertAction actionWithTitle:LOC(@"TabBarMoveUp") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            [editor moveTabFromRow:row toRow:row - 1];
            [editor saveTabOrder];
            [editor.tableView reloadData];
        }]];
    }
    if (row + 1 < self.tabs.count) {
        [menu addAction:[UIAlertAction actionWithTitle:LOC(@"TabBarMoveDown") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            [editor moveTabFromRow:row toRow:row + 1];
            [editor saveTabOrder];
            [editor.tableView reloadData];
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:LOC(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = cell ?: tableView;
    menu.popoverPresentationController.sourceRect = menu.popoverPresentationController.sourceView.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}
@end

void YTLPresentTabBarEditor(UIView *source) {
    UIWindow *window = source.window;
    UIViewController *presenter = window.rootViewController;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed) {
        presenter = presenter.presentedViewController;
    }
    if (!presenter || presenter.isBeingPresented || presenter.isBeingDismissed || presenter.presentedViewController) return;
    if ([presenter isKindOfClass:UINavigationController.class] &&
        [((UINavigationController *)presenter).topViewController isKindOfClass:YTLTabOrderViewController.class]) return;

    YTLTabOrderViewController *editor = [[YTLTabOrderViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    editor.tabWindow = window;
    editor.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
        target:editor action:@selector(closeEditor)];
    UINavigationController *sheet = [[UINavigationController alloc] initWithRootViewController:editor];
    sheet.modalPresentationStyle = UIModalPresentationPageSheet;
    [presenter presentViewController:sheet animated:YES completion:nil];
}

static YTSettingsSectionItem *YTLSettingsMenu(YTSettingsSectionItemManager *manager, YTSettingsViewController *navigation,
    NSString *titleKey, NSString *(^summary)(void), NSArray<YTSettingsSectionItem *> *(^items)(void), NSUInteger (^selected)(void)) {
    __weak YTSettingsViewController *weakNavigation = navigation;
    __weak YTSettingsSectionItemManager *weakManager = manager;
    return [%c(YTSettingsSectionItem) itemWithTitle:LOC(titleKey) accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:summary selectBlock:^BOOL(YTSettingsCell *cell, NSUInteger index) {
            if (!weakNavigation || !weakManager) return NO;
            NSArray *rows = items();
            if (!rows.count) return NO;
            YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(titleKey)
                pickerSectionTitle:nil rows:rows selectedItemIndex:selected ? selected() : NSNotFound
                parentResponder:[weakManager parentResponder]];
            [weakNavigation pushViewController:picker];
            return YES;
        }];
}

static YTSettingsSectionItem *YTLPickValue(YTSettingsSectionItemManager *manager, YTSettingsViewController *navigation,
    NSString *titleKey, NSArray<NSString *> *labels, NSUInteger (^selected)(void), void (^save)(NSUInteger)) {
    __weak YTSettingsViewController *weakNavigation = navigation;
    return YTLSettingsMenu(manager, navigation, titleKey, ^NSString *{
        NSUInteger index = selected();
        return index < labels.count ? labels[index] : nil;
    }, ^NSArray *{
        NSMutableArray *rows = [NSMutableArray arrayWithCapacity:labels.count];
        [labels enumerateObjectsUsingBlock:^(NSString *label, NSUInteger index, BOOL *stop) {
            [rows addObject:[%c(YTSettingsSectionItem) checkmarkItemWithTitle:label titleDescription:nil
                selectBlock:^BOOL(YTSettingsCell *cell, NSUInteger row) {
                    save(index);
                    [weakNavigation reloadData];
                    return YES;
                }]];
        }];
        return rows;
    }, selected);
}

// Settings
%group NoctessiaLegacySettings
%hook YTAppSettingsPresentationData
+ (NSArray *)settingsCategoryOrder {
    NSArray *order = %orig;
    if (!order || [order containsObject:@(YTLiteSection)]) return order;

    NSMutableArray *mutableOrder = [order mutableCopy];
    NSUInteger insertIndex = [order indexOfObject:@(1)];
    [mutableOrder insertObject:@(YTLiteSection) atIndex:insertIndex == NSNotFound ? order.count : insertIndex + 1];
    return mutableOrder;
}
%end
%end

%group NoctessiaGroupedSettings
%hook YTAppSettingsGroupPresentationData
+ (NSArray<YTSettingsGroupData *> *)orderedGroups {
    NSArray<YTSettingsGroupData *> *groups = %orig;
    if (!groups) return groups;
    for (YTSettingsGroupData *group in groups) {
        if ([group respondsToSelector:@selector(type)] && group.type == NoctessiaSettingsGroup) return groups;
    }

    YTSettingsGroupData *group = [[%c(YTSettingsGroupData) alloc] initWithGroupType:NoctessiaSettingsGroup];
    return group ? [groups arrayByAddingObject:group] : groups;
}
%end

%hook YTSettingsGroupData
- (NSString *)titleForSettingGroupType:(NSUInteger)type {
    return type == NoctessiaSettingsGroup ? NoctessiaSettingsTitle : %orig;
}

- (NSArray<NSNumber *> *)orderedCategoriesForGroupType:(NSUInteger)type {
    return type == NoctessiaSettingsGroup ? @[@(YTLiteSection)] : %orig;
}
%end
%end

%hook YTSettingsSectionController
- (void)setSelectedItem:(NSUInteger)selectedItem {
    if (selectedItem != NSNotFound) %orig;
}
%end

%hook YTSettingsCell
- (void)layoutSubviews {
    %orig;

    if (![self.accessibilityIdentifier isEqualToString:@"YTLiteSectionItem"]) return;

    UIColor *tintColor = [UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0];
    Class cellClass = object_getClass(self);
    if (![cellClass accessInstanceVariablesDirectly]) return;
    if (class_getInstanceVariable(cellClass, "_touchFeedbackController")) {
        YTTouchFeedbackController *feedback = [self valueForKey:@"_touchFeedbackController"];
        if ([feedback respondsToSelector:@selector(setFeedbackColor:)]) feedback.feedbackColor = tintColor;
    }
    if (class_getInstanceVariable(cellClass, "_switch")) {
        ABCSwitch *abcSwitch = [self valueForKey:@"_switch"];
        if ([abcSwitch respondsToSelector:@selector(setOnTintColor:)]) abcSwitch.onTintColor = tintColor;
    }
}
%end

%group NoctessiaSettingsItems
%hook YTSettingsSectionItemManager
%new
- (YTSettingsSectionItem *)switchWithTitle:(NSString *)title key:(NSString *)key {
    Class YTSettingsSectionItemClass = %c(YTSettingsSectionItem);
    NSString *titleDesc = [NSString stringWithFormat:@"%@Desc", title];

    YTSettingsSectionItem *item = [YTSettingsSectionItemClass switchItemWithTitle:LOC(title)
    titleDescription:LOC(titleDesc)
    accessibilityIdentifier:@"YTLiteSectionItem"
    switchOn:[key isEqualToString:@"downloadButtonEnabled"] && ![[YTLUserDefaults standardUserDefaults] objectForKey:key] ?
        !ytlBool(@"noPlayerDownloadButton") : ytlBool(key)
    switchBlock:^BOOL(YTSettingsCell *cell, BOOL enabled) {
        ytlSetBool(enabled, key);
        if ([@[@"removeLabels", @"removeIndicators", @"frostedPivot"] containsObject:key]) YTLRefreshPivotBar(cell.window);
        return YES;
    }
    settingItemId:0];

    return item;
}

%new
- (YTSettingsSectionItem *)linkWithTitle:(NSString *)title description:(NSString *)description link:(NSString *)link {
    return [%c(YTSettingsSectionItem) itemWithTitle:title
    titleDescription:description
    accessibilityIdentifier:@"YTLiteSectionItem"
    detailTextBlock:nil
    selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
        return [%c(YTUIUtils) openURL:[NSURL URLWithString:link]];
    }];
}

%new(v@:@)
- (void)updateYTLiteSectionWithEntry:(id)entry {
    NSMutableArray *sectionItems = [NSMutableArray array];
    Class YTSettingsSectionItemClass = %c(YTSettingsSectionItem);
    if (!YTSettingsSectionItemClass) return;
    YTSettingsViewController *settingsViewController;
    @try {
        settingsViewController = [self valueForKey:@"_settingsViewControllerDelegate"];
    } @catch (__unused NSException *exception) {
        return;
    }
    if (!settingsViewController) return;

    YTSettingsSectionItem *space = [%c(YTSettingsSectionItem) itemWithTitle:nil accessibilityIdentifier:@"YTLiteSectionItem" detailTextBlock:nil selectBlock:nil];

    YTSettingsSectionItem *general = [YTSettingsSectionItemClass itemWithTitle:LOC(@"General")
        accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:^NSString *() {
            return @"‣";
        }
        selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
            NSArray <YTSettingsSectionItem *> *rows = @[
            [self switchWithTitle:@"BackgroundPlayback" key:@"backgroundPlayback"]
        ];

        YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"General") pickerSectionTitle:nil rows:rows selectedItemIndex:NSNotFound parentResponder:[self parentResponder]];
        [settingsViewController pushViewController:picker];
        return YES;
    }];

    [sectionItems addObject:general];

    __weak YTSettingsSectionItemManager *manager = self;
    __weak YTSettingsViewController *navigation = settingsViewController;
    [sectionItems addObject:YTLSettingsMenu(self, settingsViewController, @"FeedSettings", nil, ^NSArray *{
        return @[
            [manager switchWithTitle:@"RemoveAds" key:@"noAds"],
            [manager switchWithTitle:@"FeedHideCommunity" key:@"hideCommunityPosts"],
            [manager switchWithTitle:@"FeedHideMixes" key:@"hideMixPlaylists"],
            [manager switchWithTitle:@"FeedHideLive" key:@"hideLiveInFeed"],
            [manager switchWithTitle:@"FeedHideShelves" key:@"hideHorizontalFeeds"],
            [manager switchWithTitle:@"FeedHideTopics" key:@"hideMoreTopicsChip"],
            [manager switchWithTitle:@"FeedHidePlayables" key:@"hidePlayables"],
            [manager switchWithTitle:@"NoContinueWatching" key:@"noContinueWatching"],
            [manager switchWithTitle:@"FixAlbums" key:@"fixAlbums"],
        ];
    }, nil)];

    [sectionItems addObject:YTLSettingsMenu(self, settingsViewController, @"DownloadSettings", nil, ^NSArray *{
        NSArray<NSNumber *> *heights = @[@0, @(-1), @2160, @1440, @1080, @720, @480, @360, @240, @144];
        NSArray *heightLabels = @[LOC(@"VideoDownloadAsk"), LOC(@"VideoDownloadAutoResolution"),
            @"2160p", @"1440p", @"1080p", @"720p", @"480p", @"360p", @"240p", @"144p"];
        return @[
            [manager switchWithTitle:@"VideoDownloadButtonEnabled" key:@"downloadButtonEnabled"],
            YTLPickValue(manager, navigation, @"VideoDownloadResolution", heightLabels, ^NSUInteger{
                NSUInteger index = [heights indexOfObject:@(ytlInt(@"downloadHeight"))];
                return index == NSNotFound ? 0 : index;
            }, ^(NSUInteger index) { ytlSetInt(heights[index].integerValue, @"downloadHeight"); }),
            YTLPickValue(manager, navigation, @"VideoDownloadDestination",
                @[LOC(@"VideoSaveToPhotos"), LOC(@"VideoSaveToFiles"), LOC(@"VideoDownloadAsk")], ^NSUInteger{
                    NSInteger saved = ytlInt(@"downloadDestination");
                    return saved >= 1 && saved <= 3 ? (NSUInteger)(saved - 1) : (ytlBool(@"saveDownloadsToPhotos") ? 0 : 1);
                }, ^(NSUInteger index) { ytlSetInt((NSInteger)index + 1, @"downloadDestination"); }),
            [manager switchWithTitle:@"PostManager" key:@"postManager"],
            [manager switchWithTitle:@"SaveProfilePhoto" key:@"saveProfilePhoto"],
            [manager switchWithTitle:@"CommentManager" key:@"commentManager"],
        ];
    }, nil)];

    [sectionItems addObject:YTLSettingsMenu(self, settingsViewController, @"SponsorBlock", nil, ^NSArray *{
        NSMutableArray *rows = [NSMutableArray arrayWithArray:@[
            [manager switchWithTitle:@"SponsorBlockEnabled" key:@"sponsorBlock"],
            [manager switchWithTitle:@"SponsorBlockNotifications" key:@"sponsorBlockNotifications"],
        ]];
        for (NSString *category in YTLSponsorCategories()) {
            NSString *key = [@"sb_" stringByAppendingString:category];
            [rows addObject:[manager switchWithTitle:key key:key]];
        }
        return rows;
    }, nil)];

    YTSettingsSectionItem *navbar = [YTSettingsSectionItemClass itemWithTitle:LOC(@"Navbar")
    accessibilityIdentifier:@"YTLiteSectionItem"
    detailTextBlock:^NSString *() {
        return @"‣";
    }
    selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
        NSArray <YTSettingsSectionItem *> *rows = @[
            [self switchWithTitle:@"RemoveCast" key:@"noCast"],
            [self switchWithTitle:@"RemoveNotifications" key:@"noNotifsButton"],
            [self switchWithTitle:@"RemoveSearch" key:@"noSearchButton"],
            [self switchWithTitle:@"RemoveVoiceSearch" key:@"noVoiceSearchButton"]
        ];

        if (ytlBool(@"advancedMode")) {
            rows = [rows arrayByAddingObjectsFromArray:@[
                [self switchWithTitle:@"StickyNavbar" key:@"stickyNavbar"],
                [self switchWithTitle:@"NoSubbar" key:@"noSubbar"],
                [self switchWithTitle:@"NoYTLogo" key:@"noYTLogo"],
                [self switchWithTitle:@"PremiumYTLogo" key:@"premiumYTLogo"]
            ]];
        }

        YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"Navbar") pickerSectionTitle:nil rows:rows selectedItemIndex:NSNotFound parentResponder:[self parentResponder]];
        [settingsViewController pushViewController:picker];
        return YES;
    }];

    [sectionItems addObject:navbar];

    if (ytlBool(@"advancedMode")) {
        YTSettingsSectionItem *overlay = [YTSettingsSectionItemClass itemWithTitle:LOC(@"Overlay")
        accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:^NSString *() {
            return @"‣";
        }
        selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
            NSArray <YTSettingsSectionItem *> *rows = @[
                [self switchWithTitle:@"HideAutoplay" key:@"hideAutoplay"],
                [self switchWithTitle:@"HideSubs" key:@"hideSubs"],
                [self switchWithTitle:@"NoHUDMsgs" key:@"noHUDMsgs"],
                [self switchWithTitle:@"HidePrevNext" key:@"hidePrevNext"],
                [self switchWithTitle:@"ReplacePrevNext" key:@"replacePrevNext"],
                [self switchWithTitle:@"NoDarkBg" key:@"noDarkBg"],
                [self switchWithTitle:@"NoEndScreenCards" key:@"endScreenCards"],
                [self switchWithTitle:@"NoFullscreenActions" key:@"noFullscreenActions"],
                [self switchWithTitle:@"PersistentProgressBar" key:@"persistentProgressBar"],
                [self switchWithTitle:@"StockVolumeHUD" key:@"stockVolumeHUD"],
                [self switchWithTitle:@"NoRelatedVids" key:@"noRelatedVids"],
                [self switchWithTitle:@"NoPromotionCards" key:@"noPromotionCards"],
                [self switchWithTitle:@"NoWatermarks" key:@"noWatermarks"],
                [self switchWithTitle:@"VideoEndTime" key:@"videoEndTime"],
                [self switchWithTitle:@"24hrFormat" key:@"24hrFormat"]
            ];

            YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"Overlay") pickerSectionTitle:nil rows:rows selectedItemIndex:NSNotFound parentResponder:[self parentResponder]];
            [settingsViewController pushViewController:picker];
            return YES;
        }];

        [sectionItems addObject:overlay];

        YTSettingsSectionItem *player = [YTSettingsSectionItemClass itemWithTitle:LOC(@"Player")
        accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:^NSString *() {
            return @"‣";
        }
        selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
            NSArray <YTSettingsSectionItem *> *rows = @[
                [self switchWithTitle:@"Miniplayer" key:@"miniplayer"],
                [self switchWithTitle:@"PortraitFullscreen" key:@"portraitFullscreen"],
                [self switchWithTitle:@"CopyWithTimestamp" key:@"copyWithTimestamp"],
                [self switchWithTitle:@"DisableAutoplay" key:@"disableAutoplay"],
                [self switchWithTitle:@"DisableAutoCaptions" key:@"disableAutoCaptions"],
                [self switchWithTitle:@"NoContentWarning" key:@"noContentWarning"],
                [self switchWithTitle:@"ClassicQuality" key:@"classicQuality"],
                [self switchWithTitle:@"ExtraSpeedOptions" key:@"extraSpeedOptions"],
                [self switchWithTitle:@"DontSnap2Chapter" key:@"dontSnapToChapter"],
                [self switchWithTitle:@"NoTwoFingerSnapToChapter" key:@"noTwoFingerSnapToChapter"],
                [self switchWithTitle:@"PauseOnOverlay" key:@"pauseOnOverlay"],
                [self switchWithTitle:@"RedProgressBar" key:@"redProgressBar"],
                [self switchWithTitle:@"NoPlayerRemixButton" key:@"noPlayerRemixButton"],
                [self switchWithTitle:@"NoPlayerClipButton" key:@"noPlayerClipButton"],
                [self switchWithTitle:@"NoPlayerDownloadButton" key:@"noPlayerDownloadButton"],
                [self switchWithTitle:@"NoHints" key:@"noHints"],
                [self switchWithTitle:@"NoFreeZoom" key:@"noFreeZoom"],
                [self switchWithTitle:@"AutoFullscreen" key:@"autoFullscreen"],
                [self switchWithTitle:@"ExitFullscreen" key:@"exitFullscreen"],
                [self switchWithTitle:@"NoDoubleTap2Seek" key:@"noDoubleTapToSeek"]
            ];

            YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"Player") pickerSectionTitle:nil rows:rows selectedItemIndex:NSNotFound parentResponder:[self parentResponder]];
            [settingsViewController pushViewController:picker];
            return YES;
        }];

        [sectionItems addObject:player];

    }

    [sectionItems addObject:YTLSettingsMenu(self, settingsViewController, @"Tabbar", nil, ^NSArray *{
        NSArray *ids = @[@"FEwhat_to_watch", @"FEexplore", @"FEsubscriptions", @"FElibrary", @"FEhistory", @"FEpost_home", @"VLWL"];
        NSMutableArray *labels = [NSMutableArray arrayWithCapacity:ids.count];
        NSDictionary *titles = YTLTabTitleKeys();
        for (NSString *identifier in ids) [labels addObject:LOC(titles[identifier])];
        return @[
            YTLPickValue(manager, navigation, @"Startup", labels, ^NSUInteger{
                return [ids indexOfObject:YTLStartupTab()];
            }, ^(NSUInteger index) {
                [[YTLUserDefaults standardUserDefaults] setObject:ids[index] forKey:@"startupTabIdentifier"];
            }),
            [%c(YTSettingsSectionItem) itemWithTitle:LOC(@"EditTabBar") accessibilityIdentifier:@"YTLiteSectionItem"
                detailTextBlock:nil selectBlock:^BOOL(YTSettingsCell *cell, NSUInteger index) {
                    if (!navigation) return NO;
                    YTLTabOrderViewController *editor = [[YTLTabOrderViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
                    editor.tabWindow = cell.window;
                    [navigation pushViewController:editor];
                    return YES;
                }],
            [manager switchWithTitle:@"RemoveLabels" key:@"removeLabels"],
            [manager switchWithTitle:@"RemoveIndicators" key:@"removeIndicators"],
            [manager switchWithTitle:@"FrostedTabBar" key:@"frostedPivot"],
        ];
    }, nil)];

    if (ytlBool(@"advancedMode")) {
        YTSettingsSectionItem *other = [YTSettingsSectionItemClass itemWithTitle:LOC(@"Other")
        accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:^NSString *() {
            return @"‣";
        }
        selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
            NSArray <YTSettingsSectionItem *> *rows = @[
                [self switchWithTitle:@"CopyVideoInfo" key:@"copyVideoInfo"],
                [self switchWithTitle:@"NativeShare" key:@"nativeShare"],
                [self switchWithTitle:@"RemovePlayNext" key:@"removePlayNext"],
                [self switchWithTitle:@"RemoveDownloadMenu" key:@"removeDownloadMenu"],
                [self switchWithTitle:@"RemoveWatchLaterMenu" key:@"removeWatchLaterMenu"],
                [self switchWithTitle:@"RemoveSaveToPlaylistMenu" key:@"removeSaveToPlaylistMenu"],
                [self switchWithTitle:@"RemoveShareMenu" key:@"removeShareMenu"],
                [self switchWithTitle:@"RemoveNotInterestedMenu" key:@"removeNotInterestedMenu"],
                [self switchWithTitle:@"RemoveDontRecommendMenu" key:@"removeDontRecommendMenu"],
                [self switchWithTitle:@"RemoveReportMenu" key:@"removeReportMenu"],
                [self switchWithTitle:@"NoSearchHistory" key:@"noSearchHistory"],
                [self switchWithTitle:@"NoRelatedWatchNexts" key:@"noRelatedWatchNexts"],
                [self switchWithTitle:@"StickSortComments" key:@"stickSortComments"],
                [self switchWithTitle:@"HideSortComments" key:@"hideSortComments"],
                [self switchWithTitle:@"PlaylistOldMinibar" key:@"playlistOldMinibar"],
                [self switchWithTitle:@"DisableRTL" key:@"disableRTL"]
            ];

            YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"Other") pickerSectionTitle:nil rows:rows selectedItemIndex:NSNotFound parentResponder:[self parentResponder]];
            [settingsViewController pushViewController:picker];
            return YES;
        }];

        [sectionItems addObject:other];

        [sectionItems addObject:space];

        YTSettingsSectionItem *speed = [YTSettingsSectionItemClass itemWithTitle:LOC(@"HoldToSpeed")
        accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:^NSString *() {
            NSArray *speedLabels = @[LOC(@"Disabled"), LOC(@"Default"), @"0.25×", @"0.5×", @"0.75×", @"1.0×", @"1.25×", @"1.5×", @"1.75×", @"2.0×", @"3.0×", @"4.0×", @"5.0×"];
            return speedLabels[ytlIndex(@"speedIndex", speedLabels.count, 1)];
        }
        selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
            NSMutableArray <YTSettingsSectionItem *> *rows = [NSMutableArray array];
            NSArray *speedLabels = @[LOC(@"Disable"), LOC(@"Default"), @"0.25×", @"0.5×", @"0.75×", @"1.0×", @"1.25×", @"1.5×", @"1.75×", @"2.0×", @"3.0×", @"4.0×", @"5.0×"];

            for (NSUInteger i = 0; i < speedLabels.count; i++) {
                NSString *title = speedLabels[i];
                YTSettingsSectionItem *item = [YTSettingsSectionItemClass checkmarkItemWithTitle:title titleDescription:nil selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
                    [settingsViewController reloadData];
                    ytlSetInt((int)arg1, @"speedIndex");
                    return YES;
                }];

                [rows addObject:item];
            }

            YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"HoldToSpeed") pickerSectionTitle:nil rows:rows selectedItemIndex:ytlIndex(@"speedIndex", rows.count, 1) parentResponder:[self parentResponder]];
            [settingsViewController pushViewController:picker];
            return YES;
        }];

        [sectionItems addObject:speed];

        YTSettingsSectionItem *autoSpeed = [YTSettingsSectionItemClass itemWithTitle:LOC(@"DefaultPlaybackRate")
        accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:^NSString *() {
            NSArray *speedLabels = @[@"0.25×", @"0.5×", @"0.75×", @"1.0×", @"1.25×", @"1.5×", @"1.75×", @"2.0×", @"3.0×", @"4.0×", @"5.0×"];
            return speedLabels[ytlIndex(@"autoSpeedIndex", speedLabels.count, 3)];
        }
        selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
            NSMutableArray <YTSettingsSectionItem *> *rows = [NSMutableArray array];
            NSArray *speedLabels = @[@"0.25×", @"0.5×", @"0.75×", @"1.0×", @"1.25×", @"1.5×", @"1.75×", @"2.0×", @"3.0×", @"4.0×", @"5.0×"];

            for (NSUInteger i = 0; i < speedLabels.count; i++) {
                NSString *title = speedLabels[i];
                YTSettingsSectionItem *item = [YTSettingsSectionItemClass checkmarkItemWithTitle:title titleDescription:nil selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
                    [settingsViewController reloadData];
                    ytlSetInt((int)arg1, @"autoSpeedIndex");
                    return YES;
                }];
                [rows addObject:item];
            }

            YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"DefaultPlaybackRate") pickerSectionTitle:nil rows:rows selectedItemIndex:ytlIndex(@"autoSpeedIndex", rows.count, 3) parentResponder:[self parentResponder]];
            [settingsViewController pushViewController:picker];
            return YES;
        }];

        [sectionItems addObject:autoSpeed];

        YTSettingsSectionItem *wifiQuality = [YTSettingsSectionItemClass itemWithTitle:LOC(@"PlaybackQualityOnWiFi")
        accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:^NSString *() {
            NSArray *qualityLabels = @[LOC(@"Default"), LOC(@"Best"), @"2160p60", @"2160p", @"1440p60", @"1440p", @"1080p60", @"1080p", @"720p60", @"720p", @"480p", @"360p"];
            return qualityLabels[ytlIndex(@"wiFiQualityIndex", qualityLabels.count, 0)];
        }
        selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
            NSMutableArray <YTSettingsSectionItem *> *rows = [NSMutableArray array];
            NSArray *qualityLabels = @[LOC(@"Default"), LOC(@"Best"), @"2160p60", @"2160p", @"1440p60", @"1440p", @"1080p60", @"1080p", @"720p60", @"720p", @"480p", @"360p"];

            for (NSUInteger i = 0; i < qualityLabels.count; i++) {
                NSString *title = qualityLabels[i];
                YTSettingsSectionItem *item = [YTSettingsSectionItemClass checkmarkItemWithTitle:title titleDescription:nil selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
                    [settingsViewController reloadData];
                    ytlSetInt((int)arg1, @"wiFiQualityIndex");
                    return YES;
                }];

                [rows addObject:item];
            }

            YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"SelectQuality") pickerSectionTitle:nil rows:rows selectedItemIndex:ytlIndex(@"wiFiQualityIndex", rows.count, 0) parentResponder:[self parentResponder]];
            [settingsViewController pushViewController:picker];
            return YES;
        }];

        [sectionItems addObject:wifiQuality];

        YTSettingsSectionItem *cellQuality = [YTSettingsSectionItemClass itemWithTitle:LOC(@"PlaybackQualityOnCellular")
        accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:^NSString *() {
            NSArray *qualityLabels = @[LOC(@"Default"), LOC(@"Best"), @"2160p60", @"2160p", @"1440p60", @"1440p", @"1080p60", @"1080p", @"720p60", @"720p", @"480p", @"360p"];
            return qualityLabels[ytlIndex(@"cellQualityIndex", qualityLabels.count, 0)];
        }
        selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
            NSMutableArray <YTSettingsSectionItem *> *rows = [NSMutableArray array];
            NSArray *qualityLabels = @[LOC(@"Default"), LOC(@"Best"), @"2160p60", @"2160p", @"1440p60", @"1440p", @"1080p60", @"1080p", @"720p60", @"720p", @"480p", @"360p"];

            for (NSUInteger i = 0; i < qualityLabels.count; i++) {
                NSString *title = qualityLabels[i];
                YTSettingsSectionItem *item = [YTSettingsSectionItemClass checkmarkItemWithTitle:title titleDescription:nil selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
                    [settingsViewController reloadData];
                    ytlSetInt((int)arg1, @"cellQualityIndex");
                    return YES;
                }];

                [rows addObject:item];
            }

            YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"SelectQuality") pickerSectionTitle:nil rows:rows selectedItemIndex:ytlIndex(@"cellQualityIndex", rows.count, 0) parentResponder:[self parentResponder]];
            [settingsViewController pushViewController:picker];
            return YES;
        }];

        [sectionItems addObject:cellQuality];

    }

    [sectionItems addObject:space];

    YTSettingsSectionItem *thanks = [YTSettingsSectionItemClass itemWithTitle:LOC(@"Contributors")
    accessibilityIdentifier:@"YTLiteSectionItem"
    detailTextBlock:^NSString *() {
        return @"‣";
    }
    selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
        NSArray <YTSettingsSectionItem *> *rows = @[
            [self linkWithTitle:@"Dayanch96" description:LOC(@"Developer") link:@"https://github.com/Dayanch96/"],
            [self linkWithTitle:@"Dan Pashin" description:LOC(@"SpecialThanks") link:@"https://github.com/danpashin/"],
            space,
            [self linkWithTitle:@"Stalker" description:LOC(@"ChineseSimplified") link:@"https://github.com/xiangfeidexiaohuo"],
            [self linkWithTitle:@"Clement" description:LOC(@"ChineseTraditional") link:@"https://twitter.com/a100900900"],
            [self linkWithTitle:@"Balackburn" description:LOC(@"French") link:@"https://github.com/Balackburn"],
            [self linkWithTitle:@"DeciBelioS" description:LOC(@"Spanish") link:@"https://github.com/Deci8BelioS"],
            [self linkWithTitle:@"SKEIDs" description:LOC(@"Japanese") link:@"https://github.com/SKEIDs"],
            [self linkWithTitle:@"Hiepvk" description:LOC(@"Vietnamese") link:@"https://github.com/hiepvk"]
        ];

        YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"About") pickerSectionTitle:LOC(@"Credits") rows:rows selectedItemIndex:NSNotFound parentResponder:[self parentResponder]];
        [settingsViewController pushViewController:picker];
        return YES;
    }];

    YTSettingsSectionItem *sources = [YTSettingsSectionItemClass itemWithTitle:LOC(@"OpenSourceLibs")
    accessibilityIdentifier:@"YTLiteSectionItem"
    detailTextBlock:^NSString *() {
        return @"‣";
    }
    selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
        NSArray <YTSettingsSectionItem *> *rows = @[
            [self linkWithTitle:@"PoomSmart" description:@"YouTube-X, YTNoPremium, YTClassicVideoQuality, YTShortsProgress, YTReExplore, SkipContentWarning, YTAutoFullscreen, YouTubeHeaders" link:@"https://github.com/PoomSmart/"],
            [self linkWithTitle:@"MiRO92" description:@"YTNoShorts" link:@"https://github.com/MiRO92/YTNoShorts"],
            [self linkWithTitle:@"Tony Million" description:@"Reachability" link:@"https://github.com/tonymillion/Reachability"],
            [self linkWithTitle:@"jkhsjdhjs" description:@"YouTube Native Share" link:@"https://github.com/jkhsjdhjs/youtube-native-share"]
        ];

        YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"About") pickerSectionTitle:LOC(@"Credits") rows:rows selectedItemIndex:NSNotFound parentResponder:[self parentResponder]];
        [settingsViewController pushViewController:picker];
        return YES;
    }];

    YTSettingsSectionItem *version = [YTSettingsSectionItemClass itemWithTitle:LOC(@"Version")
        accessibilityIdentifier:@"YTLiteSectionItem"
        detailTextBlock:^NSString *() {
            return @(OS_STRINGIFY(TWEAK_VERSION));
        }
        selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
            NSArray <YTSettingsSectionItem *> *rows = @[
                [self switchWithTitle:@"Advanced" key:@"advancedMode"],

                [%c(YTSettingsSectionItem) itemWithTitle:LOC(@"ClearCache") titleDescription:nil accessibilityIdentifier:@"YTLiteSectionItem" detailTextBlock:^NSString *() { return GetCacheSize(); } selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
                    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                        NSString *cachePath = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
                        [[NSFileManager defaultManager] removeItemAtPath:cachePath error:nil];
                    });

                    [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Done") firstResponder:[self parentResponder]] send];

                    return YES;
                }],

                [%c(YTSettingsSectionItem) itemWithTitle:LOC(@"ResetSettings") titleDescription:nil accessibilityIdentifier:@"YTLiteSectionItem" detailTextBlock:nil selectBlock:^BOOL (YTSettingsCell *cell, NSUInteger arg1) {
                    YTAlertView *alertView = [%c(YTAlertView) confirmationDialogWithAction:^{
                        [YTLUserDefaults resetUserDefaults];

                        [[UIApplication sharedApplication] performSelector:@selector(suspend)];
                        [NSThread sleepForTimeInterval:1.0];
                        exit(0);
                    }
                    actionTitle:LOC(@"Yes")
                    cancelTitle:LOC(@"No")];
                    alertView.title = LOC(@"Warning");
                    alertView.subtitle = LOC(@"ResetMessage");
                    [alertView show];

                    return YES;
                }]
            ];

        YTSettingsPickerViewController *picker = [[%c(YTSettingsPickerViewController) alloc] initWithNavTitle:LOC(@"About") pickerSectionTitle:nil rows:rows selectedItemIndex:NSNotFound parentResponder:[self parentResponder]];
        [settingsViewController pushViewController:picker];
        return YES;
    }];

    [sectionItems addObject:thanks];

    [sectionItems addObject:sources];

    [sectionItems addObject:version];

    if ([settingsViewController respondsToSelector:@selector(setSectionItems:forCategory:title:icon:titleDescription:headerHidden:)]) {
        YTIIcon *icon = [%c(YTIIcon) new];
        if ([icon respondsToSelector:@selector(setIconType:)]) icon.iconType = 44; // Settings gear
        [settingsViewController setSectionItems:sectionItems forCategory:YTLiteSection title:NoctessiaSettingsTitle icon:icon titleDescription:nil headerHidden:NO];
    } else if ([settingsViewController respondsToSelector:@selector(setSectionItems:forCategory:title:titleDescription:headerHidden:)]) {
        [settingsViewController setSectionItems:sectionItems forCategory:YTLiteSection title:NoctessiaSettingsTitle titleDescription:nil headerHidden:NO];
    }

}

- (void)updateSectionForCategory:(NSUInteger)category withEntry:(id)entry {
    if (category == YTLiteSection) {
        [self updateYTLiteSectionWithEntry:entry];
        return;
    } %orig;
}

%end
%end

static void installSettingsHooks(void) {
    static BOOL legacyInstalled, groupedInstalled, itemsInstalled;
    Class legacy = objc_lookUpClass("YTAppSettingsPresentationData");
    if (!legacyInstalled && [legacy respondsToSelector:@selector(settingsCategoryOrder)]) {
        %init(NoctessiaLegacySettings);
        legacyInstalled = YES;
    }

    Class presentation = objc_lookUpClass("YTAppSettingsGroupPresentationData");
    Class group = objc_lookUpClass("YTSettingsGroupData");
    if (!groupedInstalled && [presentation respondsToSelector:@selector(orderedGroups)] &&
        [group instancesRespondToSelector:@selector(initWithGroupType:)] &&
        [group instancesRespondToSelector:@selector(titleForSettingGroupType:)] &&
        [group instancesRespondToSelector:@selector(orderedCategoriesForGroupType:)]) {
        %init(NoctessiaGroupedSettings);
        groupedInstalled = YES;
    }

    Class itemManager = objc_lookUpClass("YTSettingsSectionItemManager");
    if (!itemsInstalled && [itemManager instancesRespondToSelector:@selector(updateSectionForCategory:withEntry:)]) {
        %init(NoctessiaSettingsItems);
        itemsInstalled = YES;
    }
}

%ctor {
    %init;
    installSettingsHooks();
    // Some builds load their settings classes after this tweak's constructor runs.
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                     object:nil queue:NSOperationQueue.mainQueue
                                                 usingBlock:^(__unused NSNotification *notification) {
        installSettingsHooks();
    }];
}
