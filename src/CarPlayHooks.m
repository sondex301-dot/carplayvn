// Injected into CarPlay process (CarPlay.app / DashBoard).
// Unlocks non-native apps on CarPlay, adds 5-column grid option, custom wallpaper,
// and long-press on icons for split-screen / full-UI mode.
#import "common.h"

struct CPVNIconImageInfo {
    struct CGSize size;
    double scale;
    double continuousCornerRadius;
};

static NSMutableSet *gForcedApps = nil;
static Class gAppInfoClass = nil;
static Class gAppClass = nil;
static __weak id gHomeViewController = nil;
static id gLongPressHandler = nil;

static void setObjectIvar(id object, const char *ivarName, id value)
{
    Ivar ivar = class_getInstanceVariable(object_getClass(object), ivarName);
    if (ivar)
    {
        object_setIvar(object, ivar, value);
    }
    else
    {
        setIvar(object, [NSString stringWithUTF8String:ivarName], value);
    }
}

static id getObjectIvar(id object, const char *ivarName)
{
    Ivar ivar = class_getInstanceVariable(object_getClass(object), ivarName);
    if (ivar)
    {
        return object_getIvar(object, ivar);
    }
    return nil;
}

static void addCarplayDeclarationsToAppLibrary(id appLibrary)
{
    if (!appLibrary || !RESPONDS(appLibrary, @"allInstalledApplications"))
    {
        return;
    }
    NSArray *userExcludedApps = CPVNExcludedApps();
    int added = 0;
    for (id appInfo in objcInvoke(appLibrary, @"allInstalledApplications"))
    {
        @try
        {
            if (getObjectIvar(appInfo, "_carPlayDeclaration") != nil)
            {
                continue;
            }
            NSString *appBundleID = objcInvoke(appInfo, @"bundleIdentifier");
            if (!appBundleID)
            {
                continue;
            }
            NSString *bundleType = RESPONDS(appInfo, @"bundleType") ? objcInvoke(appInfo, @"bundleType") : nil;
            if (![bundleType isEqualToString:@"User"] && [appBundleID hasPrefix:@"com.apple."])
            {
                continue;
            }
            if ([userExcludedApps containsObject:appBundleID])
            {
                continue;
            }
            id declaration = [[objc_getClass("CRCarPlayAppDeclaration") alloc] init];
            objcInvoke_1(declaration, @"setSupportsTemplates:", NO);
            objcInvoke_1(declaration, @"setSupportsMaps:", YES);
            objcInvoke_1(declaration, @"setBundleIdentifier:", appBundleID);
            if (RESPONDS(appInfo, @"bundleURL"))
            {
                objcInvoke_1(declaration, @"setBundlePath:", objcInvoke(appInfo, @"bundleURL"));
            }
            setObjectIvar(appInfo, "_carPlayDeclaration", declaration);
            [gForcedApps addObject:appBundleID];
            added++;
        }
        @catch (NSException *e)
        {
            CPVNLog(@"addCarplayDeclarations failed for %@: %@", appInfo, e);
        }
    }
    CPVNLog(@"addCarplayDeclarations added %d apps", added);
}

static void addToRecentsAndCloseNative(NSString *bundleID)
{
    @try
    {
        id sharedApp = [UIApplication sharedApplication];
        if (RESPONDS(sharedApp, @"_currentAppHistory"))
        {
            id appHistory = objcInvoke(sharedApp, @"_currentAppHistory");
            NSString *previousBundleID = nil;
            if (RESPONDS(appHistory, @"orderedAppHistory"))
            {
                NSArray *ordered = objcInvoke(appHistory, @"orderedAppHistory");
                if ([ordered count] > 0)
                {
                    previousBundleID = objcInvoke([ordered firstObject], @"bundleIdentifier");
                }
            }
            if (RESPONDS(appHistory, @"_bundleIdentifierDidBecomeVisible:previousBundleIdentifier:"))
            {
                ((void (*)(id, SEL, id, id))objc_msgSend)(appHistory, NSSelectorFromString(@"_bundleIdentifierDidBecomeVisible:previousBundleIdentifier:"), bundleID, previousBundleID);
            }
        }
        if (RESPONDS(sharedApp, @"_currentDashboard"))
        {
            id dashboard = objcInvoke(sharedApp, @"_currentDashboard");
            id rootController = RESPONDS(dashboard, @"rootViewController") ? objcInvoke(dashboard, @"rootViewController") : nil;
            id dockController = RESPONDS(rootController, @"appDockViewController") ? objcInvoke(rootController, @"appDockViewController") : nil;
            if (RESPONDS(dockController, @"_refreshAppDock"))
            {
                objcInvoke(dockController, @"_refreshAppDock");
            }
            if (RESPONDS(dashboard, @"identifierToForegroundAppScenesMap") && RESPONDS(dashboard, @"handleEvent:"))
            {
                NSDictionary *foregroundScenes = objcInvoke(dashboard, @"identifierToForegroundAppScenesMap");
                if ([[foregroundScenes allKeys] count] > 0)
                {
                    Class eventClass = CPVNFirstClass(@[@"DBEvent", @"CAREvent"]);
                    id homeEvent = ((id (*)(id, SEL, long long, id))objc_msgSend)(eventClass, NSSelectorFromString(@"eventWithType:context:"), 1, @"Close carplay app");
                    if (homeEvent)
                    {
                        objcInvoke_1(dashboard, @"handleEvent:", homeEvent);
                    }
                }
            }
        }
    }
    @catch (NSException *e)
    {
        CPVNLog(@"addToRecentsAndCloseNative failed: %@", e);
    }
}

#pragma mark - +[CARApplication/DBApplication _newApplicationLibrary]

static id (*orig_newApplicationLibrary)(id, SEL);
static id hook_newApplicationLibrary(id self, SEL _cmd)
{
    @try
    {
        Class configClass = objc_getClass("FBSApplicationLibraryConfiguration");
        id allAppsConfig = [[configClass alloc] init];
        if (!gAppInfoClass || !RESPONDS(allAppsConfig, @"setApplicationInfoClass:") || !RESPONDS(allAppsConfig, @"setInstalledApplicationFilter:"))
        {
            id lib = orig_newApplicationLibrary(self, _cmd);
            addCarplayDeclarationsToAppLibrary(lib);
            return lib;
        }
        objcInvoke_1(allAppsConfig, @"setApplicationInfoClass:", gAppInfoClass);
        if (RESPONDS(allAppsConfig, @"setApplicationPlaceholderClass:"))
        {
            objcInvoke_1(allAppsConfig, @"setApplicationPlaceholderClass:", objc_getClass("FBSApplicationPlaceholder"));
        }
        if (RESPONDS(allAppsConfig, @"setAllowConcurrentLoading:"))
        {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(allAppsConfig, NSSelectorFromString(@"setAllowConcurrentLoading:"), YES);
        }
        objcInvoke_1(allAppsConfig, @"setInstalledApplicationFilter:", CPVN_HEAP(^BOOL(id appProxy, NSSet *arg2) {
            @try
            {
                if (RESPONDS(appProxy, @"appTags"))
                {
                    NSArray *tags = objcInvoke(appProxy, @"appTags");
                    if ([tags containsObject:@"hidden"])
                    {
                        return NO;
                    }
                }
            }
            @catch (NSException *e) {}
            return YES;
        }));

        id allAppsLibrary = objcInvoke_1([objc_getClass("FBSApplicationLibrary") alloc], @"initWithConfiguration:", allAppsConfig);
        addCarplayDeclarationsToAppLibrary(allAppsLibrary);

        NSArray *systemIdentifiers = @[
            @"com.apple.CarPlayTemplateUIHost",
            @"com.apple.MusicUIService",
            @"com.apple.springboard",
            @"com.apple.InCallService",
            @"com.apple.CarPlaySettings",
            @"com.apple.CarPlayApp"
        ];
        if (RESPONDS(allAppsLibrary, @"addApplicationProxy:withOverrideURL:"))
        {
            for (NSString *ident in systemIdentifiers)
            {
                id appProxy = objcInvoke_1(objc_getClass("LSApplicationProxy"), @"applicationProxyForIdentifier:", ident);
                id appState = objcInvoke(appProxy, @"appState");
                if (objcInvokeT(appState, @"isValid", BOOL))
                {
                    objcInvoke_2(allAppsLibrary, @"addApplicationProxy:withOverrideURL:", appProxy, nil);
                }
            }
        }
        return allAppsLibrary;
    }
    @catch (NSException *e)
    {
        CPVNLog(@"_newApplicationLibrary fallback: %@", e);
        return orig_newApplicationLibrary(self, _cmd);
    }
}

#pragma mark - Launch & Dock Hooks

static id (*orig_launchInfo)(id, SEL, id, id);
static id hook_launchInfo(id self, SEL _cmd, id application, id activationSettings)
{
    NSString *bundleID = nil;
    @try
    {
        bundleID = RESPONDS(application, @"bundleIdentifier") ? objcInvoke(application, @"bundleIdentifier") : nil;
    }
    @catch (NSException *e) {}

    if (bundleID && [gForcedApps containsObject:bundleID])
    {
        [DistCenter() postNotificationName:CPVN_LAUNCH_NOTIFICATION object:nil userInfo:@{@"identifier": bundleID}];
        addToRecentsAndCloseNative(bundleID);
        return nil;
    }
    return orig_launchInfo(self, _cmd, application, activationSettings);
}

static void (*orig_dockButtonPressed)(id, SEL, id);
static void hook_dockButtonPressed(id self, SEL _cmd, id button)
{
    orig_dockButtonPressed(self, _cmd, button);
    @try
    {
        NSString *bundleID = RESPONDS(button, @"bundleIdentifier") ? objcInvoke(button, @"bundleIdentifier") : nil;
        if (bundleID && [gForcedApps containsObject:bundleID] && RESPONDS(self, @"setDockEnabled:"))
        {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(self, NSSelectorFromString(@"setDockEnabled:"), YES);
        }
    }
    @catch (NSException *e) {}
}

#pragma mark - Dashboard Home VC & Preference Reloading

static void (*orig_handleAppLibraryRefresh)(id, SEL);
static void hook_handleAppLibraryRefresh(id self, SEL _cmd)
{
    @try
    {
        id appLibrary = RESPONDS(self, @"library") ? objcInvoke(self, @"library") : getObjectIvar(self, "_library");
        addCarplayDeclarationsToAppLibrary(appLibrary);
    }
    @catch (NSException *e) {}
    orig_handleAppLibraryRefresh(self, _cmd);
}

static id (*orig_homeInitWithEnvironment)(id, SEL, id);
static id hook_homeInitWithEnvironment(id self, SEL _cmd, id environment)
{
    id _self = orig_homeInitWithEnvironment(self, _cmd, environment);
    gHomeViewController = _self;
    dispatch_async(dispatch_get_main_queue(), CPVN_HEAP(^{
        @try
        {
            id home = gHomeViewController;
            id library = RESPONDS(home, @"library") ? objcInvoke(home, @"library") : nil;
            addCarplayDeclarationsToAppLibrary(library);
            if (RESPONDS(home, @"_handleAppLibraryRefresh"))
            {
                objcInvoke(home, @"_handleAppLibraryRefresh");
            }
        }
        @catch (NSException *e) {}
    }));
    return _self;
}

static void (*orig_setLibrary)(id, SEL, id);
static void hook_setLibrary(id self, SEL _cmd, id library)
{
    addCarplayDeclarationsToAppLibrary(library);
    orig_setLibrary(self, _cmd, library);
}

#pragma mark - Fallback Library Filters (iOS 16/17 safety)

static id permissiveFilter(void)
{
    return CPVN_HEAP(^BOOL(id a, id b, id c) { return YES; });
}

static void (*orig_setInstalledFilter)(id, SEL, id);
static void hook_setInstalledFilter(id self, SEL _cmd, id filter)
{
    orig_setInstalledFilter(self, _cmd, filter ? permissiveFilter() : filter);
}

static void (*orig_setIdentityFilter)(id, SEL, id);
static void hook_setIdentityFilter(id self, SEL _cmd, id filter)
{
    orig_setIdentityFilter(self, _cmd, filter ? permissiveFilter() : filter);
}

#pragma mark - 5-Column Icon Grid

static NSUInteger (*orig_numberOfPortraitColumns)(id, SEL);
static NSUInteger hook_numberOfPortraitColumns(id self, SEL _cmd)
{
    NSUInteger cols = orig_numberOfPortraitColumns(self, _cmd);
    if (CPVNFiveColumnGrid() && cols < 5)
    {
        return 5;
    }
    return cols;
}

static struct CPVNIconImageInfo (*orig_iconImageInfoForGridSizeClass)(id, SEL, NSUInteger);
static struct CPVNIconImageInfo hook_iconImageInfoForGridSizeClass(id self, SEL _cmd, NSUInteger gridSizeClass)
{
    struct CPVNIconImageInfo info = orig_iconImageInfoForGridSizeClass(self, _cmd, gridSizeClass);
    if (CPVNFiveColumnGrid() && info.size.width > 50.0)
    {
        info.size = CGSizeMake(50.0, 50.0);
    }
    return info;
}

#pragma mark - Long-Press Icon for Split-Screen / Full UI Mode

static void lp_handleIconLongPress(id self, SEL _cmd, UILongPressGestureRecognizer *gesture)
{
    if (gesture.state != UIGestureRecognizerStateBegan)
    {
        return;
    }
    @try
    {
        UIView *iconView = gesture.view;
        id icon = RESPONDS(iconView, @"icon") ? objcInvoke(iconView, @"icon") : nil;
        NSString *bundleID = RESPONDS(icon, @"applicationBundleID") ? objcInvoke(icon, @"applicationBundleID") : nil;
        if (!bundleID || bundleID.length == 0)
        {
            return;
        }
        CPVNPrefsReload();
        if (CPVNSplitEnabled())
        {
            NSString *right = CPVNSplitRightApp();
            if (!right || [right isEqualToString:bundleID])
            {
                right = CPVNSplitLeftApp();
            }
            if (!right || [right isEqualToString:bundleID])
            {
                right = @"com.google.Maps";
            }
            if ([right isEqualToString:bundleID])
            {
                right = @"com.google.ios.youtube";
            }
            [DistCenter() postNotificationName:CPVN_LAUNCH_SPLIT_NOTIFICATION object:nil userInfo:@{
                @"left": bundleID,
                @"right": right
            }];
            addToRecentsAndCloseNative(bundleID);
        }
        else
        {
            [DistCenter() postNotificationName:CPVN_LAUNCH_NOTIFICATION object:nil userInfo:@{@"identifier": bundleID}];
            addToRecentsAndCloseNative(bundleID);
        }
    }
    @catch (NSException *e)
    {
        CPVNLog(@"Long-press icon error: %@", e);
    }
}

static id getLongPressHandler(void)
{
    static Class cls = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = objc_getClass("CPVNIconLongPressHandler");
        if (!cls)
        {
            cls = objc_allocateClassPair([NSObject class], "CPVNIconLongPressHandler", 0);
            CPVNAddMethod(cls, @"handleLongPress:", (void *)lp_handleIconLongPress, "v@:@");
            objc_registerClassPair(cls);
        }
    });
    if (!gLongPressHandler)
    {
        gLongPressHandler = [[cls alloc] init];
    }
    return gLongPressHandler;
}

static id (*orig_iconViewInit)(id, SEL, NSUInteger, id);
static id hook_iconViewInit(id self, SEL _cmd, NSUInteger options, id provider)
{
    id iconView = orig_iconViewInit(self, _cmd, options, provider);
    if (iconView && [iconView isKindOfClass:[UIView class]])
    {
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:getLongPressHandler() action:NSSelectorFromString(@"handleLongPress:")];
        lp.minimumPressDuration = 1.2;
        [(UIView *)iconView addGestureRecognizer:lp];
    }
    return iconView;
}

#pragma mark - Custom CarPlay Wallpaper

static UIImage *(*orig_wallpaperImage)(id, SEL, id);
static UIImage *hook_wallpaperImage(id self, SEL _cmd, id traitCollection)
{
    if (CPVNCustomWallpaperEnabled())
    {
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *name in @[@"wallpaper.jpg", @"wallpaper.png", @"wallpaper.jpeg"])
        {
            NSString *path = [CPVN_ASSETS_DIR stringByAppendingPathComponent:name];
            if ([fm fileExistsAtPath:path])
            {
                UIImage *img = [UIImage imageWithContentsOfFile:path];
                if (img)
                {
                    return img;
                }
            }
        }
    }
    return orig_wallpaperImage(self, _cmd, traitCollection);
}

#pragma mark - Preferences Observer

static void registerPreferenceObserver(void)
{
    [DistCenter() addObserverForName:CPVN_PREFS_CHANGED_NOTIF object:nil queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        CPVNPrefsReload();
        id home = gHomeViewController;
        @try
        {
            if ([note.object isEqualToString:kCPVNPrefsAppLibrary])
            {
                if (home && gAppClass && RESPONDS(home, @"setLibrary:") && RESPONDS(home, @"_handleAppLibraryRefresh"))
                {
                    id updatedLib = objcInvoke(gAppClass, @"_newApplicationLibrary");
                    objcInvoke_1(home, @"setLibrary:", updatedLib);
                    objcInvoke(home, @"_handleAppLibraryRefresh");
                }
            }
            else if ([note.object isEqualToString:kCPVNPrefsIconLayout])
            {
                if (home && RESPONDS(home, @"resetIconState"))
                {
                    objcInvoke(home, @"resetIconState");
                }
            }
        }
        @catch (NSException *e)
        {
            CPVNLog(@"CarPlay pref reload failed: %@", e);
        }
    })];
}

void CPVNInitCarPlayHooks(void)
{
    gForcedApps = [NSMutableSet set];
    CPVNPrefsReload();
    CPVNDumpDiagnostics(@"CarPlay");

    gAppInfoClass = CPVNFirstClass(@[@"DBApplicationInfo", @"CARApplicationInfo"]);
    NSString *principal = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"NSPrincipalClass"];
    NSMutableArray *candidates = [@[@"DBApplication", @"CARApplication"] mutableCopy];
    if (principal)
    {
        [candidates insertObject:principal atIndex:0];
    }
    gAppClass = nil;
    for (NSString *name in candidates)
    {
        Class c = objc_getClass([name UTF8String]);
        if (c && class_getClassMethod(c, NSSelectorFromString(@"_newApplicationLibrary")))
        {
            gAppClass = c;
            break;
        }
    }

    CPVNHookClassMethod(gAppClass, @"_newApplicationLibrary", (void *)hook_newApplicationLibrary, (void **)&orig_newApplicationLibrary);
    CPVNHookClassMethod(CPVNFirstClass(@[@"DBApplicationLaunchInfo", @"CARApplicationLaunchInfo"]), @"launchInfoForApplication:withActivationSettings:", (void *)hook_launchInfo, (void **)&orig_launchInfo);
    CPVNHookInstance(CPVNFirstClass(@[@"DBAppDockViewController", @"CARAppDockViewController"]), @"_dockButtonPressed:", (void *)hook_dockButtonPressed, (void **)&orig_dockButtonPressed);

    Class homeClass = CPVNFirstClass(@[@"DBDashboardHomeViewController", @"_CARDashboardHomeViewController"]);
    CPVNHookInstance(homeClass, @"_handleAppLibraryRefresh", (void *)hook_handleAppLibraryRefresh, (void **)&orig_handleAppLibraryRefresh);
    CPVNHookInstance(homeClass, @"initWithEnvironment:", (void *)hook_homeInitWithEnvironment, (void **)&orig_homeInitWithEnvironment);
    CPVNHookInstance(homeClass, @"setLibrary:", (void *)hook_setLibrary, (void **)&orig_setLibrary);

    if (!gAppClass)
    {
        Class cfg = objc_getClass("FBSApplicationLibraryConfiguration");
        CPVNHookInstance(cfg, @"setInstalledApplicationFilter:", (void *)hook_setInstalledFilter, (void **)&orig_setInstalledFilter);
        CPVNHookInstance(cfg, @"setApplicationIdentityFilter:", (void *)hook_setIdentityFilter, (void **)&orig_setIdentityFilter);
    }

    // 5-column icon grid
    Class gridCfg = objc_getClass("SBIconListGridLayoutConfiguration");
    CPVNHookInstance(gridCfg, @"numberOfPortraitColumns", (void *)hook_numberOfPortraitColumns, (void **)&orig_numberOfPortraitColumns);
    CPVNHookInstance(gridCfg, @"iconImageInfoForGridSizeClass:", (void *)hook_iconImageInfoForGridSizeClass, (void **)&orig_iconImageInfoForGridSizeClass);

    // Icon long-press for split-screen / full UI
    Class iconViewClass = CPVNFirstClass(@[@"DBIconView", @"CARIconView"]);
    CPVNHookInstance(iconViewClass, @"initWithConfigurationOptions:listLayoutProvider:", (void *)hook_iconViewInit, (void **)&orig_iconViewInit);

    // Custom wallpaper
    Class wpClass = objc_getClass("CRSUIWallpaper");
    CPVNHookInstance(wpClass, @"wallpaperImageCompatibleWithTraitCollection:", (void *)hook_wallpaperImage, (void **)&orig_wallpaperImage);

    registerPreferenceObserver();
}
