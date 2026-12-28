#import <Preferences/Preferences.h>
#import <substrate.h>
#import <dlfcn.h>

#import "prefs.h"

#define DEBUG_TAG "PreferenceLoader"
#import "debug.h"

/* {{{ Imports (Preferences.framework) */
// Weak (3.2+, dlsym)
static NSString **pPSTableCellUseEtchedAppearanceKey = NULL;
/* }}} */

/* {{{ UIDevice 3.2 Additions */
@interface UIDevice (iPad)
- (BOOL)isWildcat;
@end
/* }}} */

/* {{{ Locals */
static BOOL _Firmware_lt_60 = NO;
/* }}} */

static NSMutableArray *_loadedSpecifiers = nil;
static NSInteger _extraPrefsGroupSectionID = 0;

/* {{{ iPad Hooks */
%group iPad
%hook PrefsListController
- (NSString *)tableView:(UITableView *)view titleForHeaderInSection:(NSInteger)section {
	if([_loadedSpecifiers count] == 0) return %orig;
	if(section == _extraPrefsGroupSectionID) return _Firmware_lt_60 ? @"Extensions" : NULL;
	return %orig;
}

- (CGFloat)tableView:(UITableView *)view heightForHeaderInSection:(NSInteger)section {
	if([_loadedSpecifiers count] == 0) return %orig;
	if(section == _extraPrefsGroupSectionID) return _Firmware_lt_60 ? 22.0f : 10.f;
	return %orig;
}
%end
%end
/* }}} */

static NSInteger PSSpecifierSort(PSSpecifier *a1, PSSpecifier *a2, void *context) {
	NSString *string1 = [a1 name];
	NSString *string2 = [a2 name];
	return [string1 localizedCaseInsensitiveCompare:string2];
}

%hook PrefsListController
- (id)specifiers {
	bool first = (MSHookIvar<id>(self, "_specifiers") == nil);
	if(first) {
		PLLog(@"initial invocation for -specifiers");
		%orig;
		[_loadedSpecifiers release];
		_loadedSpecifiers = [[NSMutableArray alloc] init];
		#if SIMULATOR
		NSArray *subpaths = [[NSFileManager defaultManager] subpathsOfDirectoryAtPath:@"/opt/simject/PreferenceLoader/Preferences" error:NULL];
		#else
		NSArray *subpaths = [[NSFileManager defaultManager] subpathsOfDirectoryAtPath:@"/var/jb/Library/PreferenceLoader/Preferences" error:NULL];
		#endif
		for(NSString *item in subpaths) {
			if(![[item pathExtension] isEqualToString:@"plist"]) continue;
			PLLog(@"processing %@", item);
			#if SIMULATOR
			NSString *fullPath = [NSString stringWithFormat:@"/opt/simject/PreferenceLoader/Preferences/%@", item];
			#else
			NSString *fullPath = [NSString stringWithFormat:@"/var/jb/Library/PreferenceLoader/Preferences/%@", item];
			#endif
			NSDictionary *plPlist = [NSDictionary dictionaryWithContentsOfFile:fullPath];
			if(![PSSpecifier environmentPassesPreferenceLoaderFilter:[plPlist objectForKey:@"filter"] ?: [plPlist objectForKey:PLFilterKey]]) continue;

			NSDictionary *entry = [plPlist objectForKey:@"entry"];
			if(!entry) continue;
			PLLog(@"found an entry key for %@!", item);

			if(![PSSpecifier environmentPassesPreferenceLoaderFilter:[entry objectForKey:PLFilterKey]]) continue;

			NSArray *specs = [self specifiersFromEntry:entry sourcePreferenceLoaderBundlePath:[fullPath stringByDeletingLastPathComponent] title:[[item lastPathComponent] stringByDeletingPathExtension]];
			if(!specs) continue;

			// But it's possible for there to be more than one with an isController == 0 (PSBundleController) bundle.
			// so, set all the specifiers to etched mode (if necessary).
			if(pPSTableCellUseEtchedAppearanceKey && [UIDevice instancesRespondToSelector:@selector(isWildcat)] && [[UIDevice currentDevice] isWildcat])
				for(PSSpecifier *specifier in specs) {
					[specifier setProperty:[NSNumber numberWithBool:1] forKey:*pPSTableCellUseEtchedAppearanceKey];
				}

			PLLog(@"appending to the array!");
			[_loadedSpecifiers addObjectsFromArray:specs];
		}

		[_loadedSpecifiers sortUsingFunction:(NSInteger (*)(id, id, void *))&PSSpecifierSort context:NULL];

		if([_loadedSpecifiers count] > 0) {
			PLLog(@"so we gots us some specifiers! that's awesome! let's add them to the list...");
			PSSpecifier *groupSpecifier = [PSSpecifier groupSpecifierWithName:_Firmware_lt_60 ? @"Extensions" : nil];
			[_loadedSpecifiers insertObject:groupSpecifier atIndex:0];
			NSMutableArray *_specifiers = MSHookIvar<NSMutableArray *>(self, "_specifiers");
			PLLog(@"_specifiers = %@", _specifiers);
			// Log type
			PLLog(@"_specifiers type = %s", class_getName([_specifiers class]));
			if (@available(iOS 18.0, *)) {
				_specifiers = [_specifiers mutableCopy];
			}
			NSInteger group, row;
			NSInteger firstindex;
			if ([self getGroup:&group row:&row ofSpecifierID:_Firmware_lt_60 ? @"General" : @"TWITTER"]) {
				firstindex = [self indexOfGroup:group] + [[self specifiersInGroup:group] count];
				PLLog(@"Adding to the end of group %ld at index %ld", (long)group, (long)firstindex);
			} else {
				firstindex = [_specifiers count];
				PLLog(@"Adding to the end of entire list");
			}
			NSIndexSet *indices = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(firstindex, [_loadedSpecifiers count])];
			[_specifiers insertObjects:_loadedSpecifiers atIndexes:indices];
			if (@available(iOS 18.0, *)) {
				MSHookIvar<id>(self, "_specifiers") = _specifiers;
			}
			PLLog(@"getting group index");
			NSUInteger groupIndex = 0;
			for(PSSpecifier *spec in _specifiers) {
				if(MSHookIvar<NSInteger>(spec, "cellType") != PSGroupCell) continue;
				if(spec == groupSpecifier) break;
				++groupIndex;
			}
			_extraPrefsGroupSectionID = groupIndex;
			PLLog(@"group index is %ld", (long)_extraPrefsGroupSectionID);
		}
	}
	return MSHookIvar<id>(self, "_specifiers");
}
%end

#if ROOTLESS
#import <objc/runtime.h>

#import <CoreSpotlight/CoreSpotlight.h>

static NSString *const PL27Domain = @"org.preferenceloader.PluginSettings";
static char PL27IDKey;
static NSDictionary *PL27Icons;

@interface CSSearchableItemAttributeSet (PL27Attributes)
- (void)setThumbnailBundleID:(NSString *)identifier;
- (void)setSubtitle:(NSString *)subtitle;
@end
@interface NSObject (PL27IconServices)
- (id)initWithCGImage:(CGImageRef)image scale:(CGFloat)scale;
- (id)initWithImages:(NSArray *)images;
@end

// 只解析本插件写入的缩略图标识，其他图标交给系统处理。
%group PL27IconsGroup
%hook ISIconFactory
- (id)initWithBundleIdentifier:(NSString *)identifier {
    if ([identifier hasPrefix:@"org.preferenceloader.PluginSettings."]) {
        UIImage *image;
        @synchronized (PL27Domain) {
            image = [[PL27Icons[identifier] retain] autorelease];
        }
        Class imageClass = NSClassFromString(@"ISImage");
        if (image.CGImage && [imageClass instancesRespondToSelector:@selector(initWithCGImage:scale:)] &&
            [self respondsToSelector:@selector(initWithImages:)]) {
            id icon = [[[imageClass alloc] initWithCGImage:image.CGImage scale:image.scale] autorelease];
            if (icon) return [(id)self initWithImages:@[icon]];
        }
    }
    return %orig;
}
%end
%end

// 由系统负责匹配、排序和渲染。使用相对文件名区分同名插件。
static void PL27Index(NSArray *specs) {
    if (![CSSearchableIndex isIndexingAvailable]) return;
    NSMutableDictionary *icons = [NSMutableDictionary dictionary];
    NSMutableArray *items = [NSMutableArray array];
    NSMutableArray *keys = [NSMutableArray array];
    for (PSSpecifier *spec in specs) {
        NSString *key = objc_getAssociatedObject(spec, &PL27IDKey);
        if (!key || !spec.name.length) continue;
        CSSearchableItemAttributeSet *a = [[[CSSearchableItemAttributeSet alloc]
            initWithItemContentType:@"com.apple.systempreference.prefpane"] autorelease];
        a.title = spec.name;
        a.subject = spec.name;
        a.identifier = @"PluginSettings";
        a.contentDescription = @"插件设置";
        a.rankingHint = @98;
        if ([a respondsToSelector:@selector(setSubtitle:)]) [a setSubtitle:a.contentDescription];
        UIImage *image = [spec propertyForKey:@"iconImage"];
        if ([image isKindOfClass:[UIImage class]] && image.CGImage) icons[key] = image;
        if ([a respondsToSelector:@selector(setThumbnailBundleID:)])
            [a setThumbnailBundleID:icons[key] ? key : @"com.apple.Preferences"];
        NSString *path = [key stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
        a.URL = [NSURL URLWithString:[@"settings-navigation://org.preferenceloader.PluginSettings/" stringByAppendingString:path]];
        CSSearchableItem *item = [[[CSSearchableItem alloc] initWithUniqueIdentifier:key
            domainIdentifier:PL27Domain attributeSet:a] autorelease];
        [items addObject:item];
        [keys addObject:key];
    }
    @synchronized (PL27Domain) {
        [PL27Icons release];
        PL27Icons = [icons copy];
    }
    // 仅清理上次登记且本次已消失的插件，不重建系统索引。
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CSSearchableIndex *index = [CSSearchableIndex defaultSearchableIndex];
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSMutableArray *stale = [NSMutableArray array];
        for (NSString *old in [defaults stringArrayForKey:PL27Domain])
            if ([old hasPrefix:@"org.preferenceloader.PluginSettings."] && ![keys containsObject:old])
                [stale addObject:old];
        if (stale.count) [index deleteSearchableItemsWithIdentifiers:stale completionHandler:^(NSError *error) {
            if (error) NSLog(@"[PL27] 清理搜索条目失败 %@", error);
        }];
        [defaults setObject:keys forKey:PL27Domain];
        if (items.count) [index indexSearchableItems:items completionHandler:^(NSError *error) {
            if (error) NSLog(@"[PL27] 写入搜索条目失败 %@", error);
        }];
    });
}

// 读取原生结果的索引标识，不依赖显示文本、排序或行号。
static NSString *PL27ResultID(id node, NSUInteger depth) {
    if (!node || depth > 6) return nil;
    if ([node respondsToSelector:@selector(accessibilityIdentifier)]) {
        NSString *key = [node accessibilityIdentifier];
        if ([key hasPrefix:@"org.preferenceloader.PluginSettings."]) return key;
    }
    NSArray *children = [node respondsToSelector:@selector(accessibilityElements)] ? [node accessibilityElements] : nil;
    if (!children.count && [node isKindOfClass:[UIView class]]) children = [node subviews];
    for (id child in children) {
        NSString *key = PL27ResultID(child, depth + 1);
        if (key) return key;
    }
    return nil;
}

// 使用独立列表，避免读取 SwiftUI 宿主的私有字段。
extern NSString *const PSLazilyLoadedBundleKey;
@interface PSListController (PL27Detail)
- (void)lazyLoadBundle:(PSSpecifier *)specifier;
- (PSViewController *)controllerForSpecifier:(PSSpecifier *)specifier;
@end
@interface PL27ListController : PSListController <UIGestureRecognizerDelegate>
- (void)pl27Open:(PSSpecifier *)spec;
@property(nonatomic, retain) UIView *pl27Preview;
@end

// 使用独立 UIKit 栈承接原生推入和交互式返回，不改写 SwiftUI 的路由。
@interface PL27Navigation : UINavigationController <UINavigationControllerDelegate>
@end
@implementation PL27Navigation
- (void)navigationController:(UINavigationController *)nav willShowViewController:(UIViewController *)vc animated:(BOOL)animated {
    [nav setNavigationBarHidden:(vc == nav.viewControllers.firstObject) animated:animated];
}
- (void)navigationController:(UINavigationController *)nav didShowViewController:(UIViewController *)vc animated:(BOOL)animated {
    if (nav.viewControllers.count != 1 || !nav.parentViewController) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (nav.viewControllers.count != 1 || !nav.parentViewController) return;
        nav.delegate = nil;
        [nav willMoveToParentViewController:nil];
        [nav.view removeFromSuperview];
        [nav removeFromParentViewController];
    });
}
@end

@implementation PL27ListController
- (void)dealloc {
    [_pl27Preview removeFromSuperview];
    [_pl27Preview release];
    [super dealloc];
}

// 搜索过渡期间只展示插件区域的正常画面，避免临时安全区改变行高。
- (void)pl27KeyboardWillShow:(NSNotification *)notification {
    UIView *panel = self.viewIfLoaded;
    if (!panel.window || _pl27Preview || panel.hidden || panel.alpha != 1) return;
    UIView *root = panel.window.rootViewController.view;
    if (![panel isDescendantOfView:root]) return;
    for (UIViewController *child in panel.window.rootViewController.childViewControllers)
        if ([child isKindOfClass:[PL27Navigation class]]) return;
    if (!CGRectIntersectsRect([panel convertRect:panel.bounds toView:panel.window], panel.window.bounds)) return;
    UIView *preview = [panel snapshotViewAfterScreenUpdates:NO];
    if (!preview) return;
    preview.userInteractionEnabled = NO;
    preview.accessibilityElementsHidden = YES;
    preview.frame = panel.frame;
    self.pl27Preview = preview;
    [panel.superview insertSubview:preview aboveSubview:panel];
    panel.alpha = 0;
}

// 搜索键盘收起后，重新测量受临时安全区影响的 SwiftUI 单元格。
- (void)pl27KeyboardDidHide:(NSNotification *)notification {
    if (!self.viewIfLoaded.window && !_pl27Preview) return;
    [UIView performWithoutAnimation:^{
        UITableView *table = [self table];
        [table reloadData];
        [table layoutIfNeeded];
        if (self.pl27Preview) {
            self.view.alpha = 1;
            [self.pl27Preview removeFromSuperview];
            self.pl27Preview = nil;
        }
        [self.view.superview setNeedsLayout];
        [self.view.superview layoutIfNeeded];
    }];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    [self pl27Open:[self specifierAtIndexPath:index]];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    return self.parentViewController.navigationItem.searchController.isActive;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (void)pl27SelectResult:(UITapGestureRecognizer *)tap {
    UICollectionView *view = (UICollectionView *)tap.view;
    UISearchController *search = self.parentViewController.navigationItem.searchController;
    if (!search.isActive) return;
    NSIndexPath *path = [view indexPathForItemAtPoint:[tap locationInView:view]];
    if (!path) return;
    NSString *key = PL27ResultID([view cellForItemAtIndexPath:path], 0);
    if (!key) return;
    for (PSSpecifier *spec in self.specifiers) {
        if (![key isEqual:objc_getAssociatedObject(spec, &PL27IDKey)]) continue;
        // 保留原生搜索界面作为返回目标，只收起键盘。
        [search.searchBar.searchTextField resignFirstResponder];
        [self pl27Open:spec];
        break;
    }
}

- (void)pl27Open:(PSSpecifier *)spec {
    if (!spec) return;
    UIViewController *presented = self.presentedViewController;
    UISearchController *search = self.parentViewController.navigationItem.searchController;
    if (presented && (presented != search || !search.isActive || search.presentedViewController)) return;
    if ([spec propertyForKey:PSLazilyLoadedBundleKey]) [self lazyLoadBundle:spec];
    UIViewController *child = [self controllerForSpecifier:spec];
    if (!child) {
        NSLog(@"[PL27] 无法创建详情页 %@", spec.name);
        return;
    }
    child.title = spec.name;
    UIViewController *root = self.view.window.rootViewController;
    if (!root || root.presentedViewController) return;
    for (UIViewController *existing in root.childViewControllers)
        if ([existing isKindOfClass:[PL27Navigation class]]) return;
    UIViewController *home = [[[UIViewController alloc] init] autorelease];
    home.title = self.navigationController.navigationBar.topItem.title ?: [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleDisplayName"];
    home.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    // 滑动期间使用当前页面快照，让系统获得原生视差动画，返回后立即移除。
    UIView *snapshot = [root.view snapshotViewAfterScreenUpdates:NO];
    snapshot.frame = home.view.bounds;
    snapshot.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    if (snapshot) [home.view addSubview:snapshot];
    PL27Navigation *nav = [[[PL27Navigation alloc] initWithRootViewController:home] autorelease];
    [nav setNavigationBarHidden:YES animated:NO];
    [root addChildViewController:nav];
    nav.view.frame = root.view.bounds;
    nav.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [root.view addSubview:nav.view];
    [nav didMoveToParentViewController:root];
    [nav.view layoutIfNeeded];
    nav.delegate = nav;
    [nav pushViewController:child animated:YES];
}
- (NSMutableArray *)specifiers {
    if (_specifiers) return _specifiers;
    _specifiers = [[NSMutableArray alloc] init];
    NSString *base = @"/var/jb/Library/PreferenceLoader/Preferences";
    NSError *error = nil;
    NSArray *files = [[NSFileManager defaultManager] subpathsOfDirectoryAtPath:base error:&error];
    if (error) NSLog(@"[PL27] 读取目录失败 %@", error);
    for (NSString *file in files) {
        if (![file.pathExtension.lowercaseString isEqualToString:@"plist"]) continue;
        @try {
            NSString *path = [base stringByAppendingPathComponent:file];
            NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:path];
            NSDictionary *entry = plist[@"entry"];
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            if (![PSSpecifier environmentPassesPreferenceLoaderFilter:plist[@"filter"] ?: plist[PLFilterKey]] ||
                ![PSSpecifier environmentPassesPreferenceLoaderFilter:entry[PLFilterKey]]) continue;
            NSArray *items = [self specifiersFromEntry:entry
                sourcePreferenceLoaderBundlePath:path.stringByDeletingLastPathComponent
                title:file.lastPathComponent.stringByDeletingPathExtension];
            NSUInteger number = 0;
            for (PSSpecifier *item in items) {
                NSString *key = [NSString stringWithFormat:@"%@.%@.%lu", PL27Domain,
                    file.stringByDeletingPathExtension, (unsigned long)number++];
                objc_setAssociatedObject(item, &PL27IDKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
                [_specifiers addObject:item];
            }
        } @catch (NSException *exception) {
            NSLog(@"[PL27] 跳过 %@ %@", file, exception.name);
        }
    }
    [_specifiers sortUsingComparator:^NSComparisonResult(PSSpecifier *a, PSSpecifier *b) {
        return [(a.name ?: @"") localizedCaseInsensitiveCompare:(b.name ?: @"")];
    }];
    NSLog(@"[PL27] 已生成 %lu 个条目", (unsigned long)_specifiers.count);
    if (_specifiers.count) [_specifiers insertObject:[PSSpecifier groupSpecifierWithName:nil] atIndex:0];
    return _specifiers;
}
@end

// 只在首页的 SwiftUI 集合视图末尾挂载，系统各分区仍由 SwiftUI 管理。
static char PL27FooterKey;
static char PL27InsetKey;
static char PL27PendingKey;

static BOOL PL27IsSidebar(UICollectionView *view) {
    NSString *name = NSStringFromClass([view.dataSource class]);
    return [name containsString:@"SettingsSidebarListItemIdentifier"];
}

static void PL27Layout(UICollectionView *view) {
    PL27ListController *list = objc_getAssociatedObject(view, &PL27FooterKey);
    if (!list || !view.window || !list.specifiers.count) return;
    // 首页与搜索结果复用同一数据源，搜索期间只撤销插件占用的空间。
    BOOL searching = list.parentViewController.navigationItem.searchController.isActive;
    list.pl27Preview.hidden = searching;
    if (searching) {
        list.view.hidden = YES;
        CGFloat added = [objc_getAssociatedObject(view, &PL27InsetKey) doubleValue];
        if (added > 0) {
            objc_setAssociatedObject(view, &PL27InsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            UIEdgeInsets inset = view.contentInset;
            inset.bottom = MAX(0, inset.bottom - added);
            view.contentInset = inset;
        }
        return;
    }
    if (list.view.hidden) {
        list.view.hidden = NO;
        [[list table] reloadData];
        [[list table] layoutIfNeeded];
    }
    CGFloat width = view.bounds.size.width;
    if (width < 1) return;
    UITableView *table = [list table];
    CGFloat height = list.pl27Preview ? list.pl27Preview.bounds.size.height :
        MAX(table.contentSize.height, 52 * list.specifiers.count + 32);
    CGRect frame = CGRectMake(0, ceil(view.contentSize.height), width, ceil(height));
    if (list.pl27Preview && !CGRectEqualToRect(list.pl27Preview.frame, frame))
        list.pl27Preview.frame = frame;
    if (!CGRectEqualToRect(list.view.frame, frame)) list.view.frame = frame;
    CGFloat previous = [objc_getAssociatedObject(view, &PL27InsetKey) doubleValue];
    UIEdgeInsets inset = view.contentInset;
    if (fabs(previous - height) > 0.5 || inset.bottom < height - 0.5) {
        inset.bottom = MAX(0, inset.bottom - previous) + height;
        objc_setAssociatedObject(view, &PL27InsetKey, @(height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.contentInset = inset;
    }
}

static void PL27Mount(UICollectionView *view) {
    if (!view.window || !PL27IsSidebar(view)) return;
    if (objc_getAssociatedObject(view, &PL27FooterKey)) { PL27Layout(view); return; }
    UIResponder *owner = view.nextResponder;
    while (owner && ![owner isKindOfClass:[UIViewController class]]) owner = owner.nextResponder;
    if (!owner) return;
    UIViewController *host = (UIViewController *)owner;
    PL27ListController *list = [[[PL27ListController alloc] init] autorelease];
    objc_setAssociatedObject(view, &PL27FooterKey, list, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [host addChildViewController:list];
    UIView *panel = list.view;
    panel.frame = CGRectMake(0, view.contentSize.height, view.bounds.size.width, 180);
    panel.hidden = !list.specifiers.count;
    panel.accessibilityIdentifier = @"PL27Sidebar";
    UITableView *table = [list table];
    table.scrollEnabled = NO;
    table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [view addSubview:panel];
    [list didMoveToParentViewController:host];
    [[NSNotificationCenter defaultCenter] addObserver:list
        selector:@selector(pl27KeyboardWillShow:)
        name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:list
        selector:@selector(pl27KeyboardDidHide:)
        name:UIKeyboardDidHideNotification object:nil];
    UITapGestureRecognizer *tap = [[[UITapGestureRecognizer alloc] initWithTarget:list action:@selector(pl27SelectResult:)] autorelease];
    tap.delegate = list;
    tap.cancelsTouchesInView = NO;
    [view addGestureRecognizer:tap];
    [panel layoutIfNeeded];
    if ([[NSFileManager defaultManager] isReadableFileAtPath:@"/var/jb/Library/PreferenceLoader/Preferences"])
        PL27Index(list.specifiers);
    PL27Layout(view);
}

%group Settings27
%hook UICollectionView
- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self, &PL27FooterKey)) {
        PL27Layout(self);
    } else if (self.window && PL27IsSidebar(self) && !objc_getAssociatedObject(self, &PL27PendingKey)) {
        objc_setAssociatedObject(self, &PL27PendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        dispatch_async(dispatch_get_main_queue(), ^{
            PL27Mount(self);
            objc_setAssociatedObject(self, &PL27PendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        });
    }
}
%end
%end
#endif

%ctor {
#if ROOTLESS
	if (@available(iOS 27.0, *)) {
		if ([[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.Preferences"]) {
			if (NSClassFromString(@"ISIconFactory")) {
				%init(PL27IconsGroup);
			}
			%init(Settings27);
		}
		return;
	}
#endif
	Class targetRootClass = objc_getClass("PSUIPrefsListController");
	if (targetRootClass == Nil) {
		targetRootClass = objc_getClass("PrefsListController");
	}
	if (targetRootClass == Nil) {
		targetRootClass = objc_getClass("PSGGeneralController");
	}
	PLLog(@"targetRootClass = %s", class_getName(targetRootClass));
	%init(PrefsListController = targetRootClass);

	_Firmware_lt_60 = kCFCoreFoundationVersionNumber < 793.00;
	if(([UIDevice instancesRespondToSelector:@selector(isWildcat)] && [[UIDevice currentDevice] isWildcat]))
		%init(iPad, PrefsListController = targetRootClass);

	void *preferencesHandle = dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_LAZY | RTLD_NOLOAD);
	if(preferencesHandle) {
		pPSTableCellUseEtchedAppearanceKey = (NSString **)dlsym(preferencesHandle, "PSTableCellUseEtchedAppearanceKey");
		dlclose(preferencesHandle);
	}
}
