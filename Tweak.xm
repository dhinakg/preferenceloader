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

// 使用独立列表，避免读取 SwiftUI 宿主的私有字段。
extern NSString *const PSLazilyLoadedBundleKey;
@interface PSListController (PL27Detail)
- (void)lazyLoadBundle:(PSSpecifier *)specifier;
- (PSViewController *)controllerForSpecifier:(PSSpecifier *)specifier;
@end
@interface PL27ListController : PSListController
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
    if (self.presentedViewController) return;
    PSSpecifier *spec = [self specifierAtIndexPath:index];
    if (!spec) return;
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
    // 滑动期间使用首页快照，让系统获得原生视差动画，返回后立即移除。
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
            if (items.count) [_specifiers addObjectsFromArray:items];
        } @catch (NSException *exception) {
            NSLog(@"[PL27] 跳过 %@ %@", file, exception.name);
        }
    }
    [_specifiers sortUsingComparator:^NSComparisonResult(PSSpecifier *a, PSSpecifier *b) {
        return [(a.name ?: @"") localizedCaseInsensitiveCompare:(b.name ?: @"")];
    }];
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
    panel.hidden = !list.specifiers.count;
    panel.frame = CGRectMake(0, view.contentSize.height, view.bounds.size.width, 180);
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
    [panel layoutIfNeeded];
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
