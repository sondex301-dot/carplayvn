// Hosts 1 or 2 (resizable split-screen) real iOS apps on the CarPlay display (or test mode on iPhone).
// Based on CarPlayEnable (Ethan Arbuckle) & CarScreen+ (Apache License 2.0).
// Pure C/runtime classes (no @implementation) for arm64e compatibility.
#import "common.h"

#define CPVN_DIVIDER_WIDTH 14.0

typedef struct {
    __unsafe_unretained UIView *container;
    __unsafe_unretained UIImageView *launchImage;
    __unsafe_unretained id appViewController;
    __unsafe_unretained id sceneMonitor;
    __unsafe_unretained id application;
    __unsafe_unretained NSString *bundleID;
    int orientation;
    int desiredOrientation;
    int reassertCount;
    CFAbsoluteTime lastReassert;
    BOOL active;
} CPVNPane;

static CPVNPane gPanes[2];
static NSMutableArray *gStrongPaneObjects = nil;
static NSMutableArray *w_retiredControllers = nil;

static UIWindow *w_root = nil;
static UIView *w_canvas = nil;
static UIImageView *w_wallpaperView = nil;
static UIView *w_dock = nil;
static UIButton *w_exitButton = nil;
static UIView *w_divider = nil;
static id w_sessionStatus = nil;
static NSMutableArray *w_observers = nil;
static UITapGestureRecognizer *w_tap = nil;
static UITapGestureRecognizer *w_showTap = nil;
static id w_gestureIdentity = nil;
static id w_target = nil;
static dispatch_source_t w_pollTimer = nil;
static NSUInteger w_hideGeneration = 0;

static BOOL w_isSplit = NO;
static CGFloat w_splitRatio = 0.5;
static BOOL w_fullscreen = NO;
static BOOL w_testMode = NO;
static BOOL w_active = NO;
static BOOL w_dismissing = NO;

static void layoutAllPanes(BOOL force);
static void setupDock(void);
static void setupDivider(void);
static void setupWallpaper(void);
static void clearPaneRefs(int idx);
static void retainPaneObject(id obj);
static void rebuildStrongPaneObjects(void);

BOOL CPVNWindowIsActive(void) { return w_active; }
BOOL CPVNWindowIsTestMode(void) { return w_testMode; }

static void retainPaneObject(id obj)
{
    if (!gStrongPaneObjects)
    {
        gStrongPaneObjects = [NSMutableArray array];
    }
    if (obj)
    {
        [gStrongPaneObjects addObject:obj];
    }
}

static void rebuildStrongPaneObjects(void)
{
    NSMutableArray *kept = [NSMutableArray array];
    for (int i = 0; i < 2; i++)
    {
        if (gPanes[i].container)         [kept addObject:gPanes[i].container];
        if (gPanes[i].launchImage)       [kept addObject:gPanes[i].launchImage];
        if (gPanes[i].appViewController) [kept addObject:gPanes[i].appViewController];
        if (gPanes[i].sceneMonitor)      [kept addObject:gPanes[i].sceneMonitor];
        if (gPanes[i].application)       [kept addObject:gPanes[i].application];
        if (gPanes[i].bundleID)          [kept addObject:gPanes[i].bundleID];
    }
    gStrongPaneObjects = kept;
}

static void clearPaneRefs(int idx)
{
    gPanes[idx].container = nil;
    gPanes[idx].launchImage = nil;
    gPanes[idx].appViewController = nil;
    gPanes[idx].sceneMonitor = nil;
    gPanes[idx].application = nil;
    gPanes[idx].bundleID = nil;
    gPanes[idx].orientation = UIInterfaceOrientationLandscapeRight;
    gPanes[idx].desiredOrientation = UIInterfaceOrientationLandscapeRight;
    gPanes[idx].reassertCount = 0;
    gPanes[idx].lastReassert = 0;
    gPanes[idx].active = NO;
}

BOOL CPVNWindowHasSceneHandle(id sceneHandle, id *outSceneView)
{
    if (!w_active || !sceneHandle)
    {
        return NO;
    }
    for (int i = 0; i < 2; i++)
    {
        if (!gPanes[i].active || !gPanes[i].appViewController)
        {
            continue;
        }
        @try
        {
            id paneHandle = objcInvoke(gPanes[i].appViewController, @"sceneHandle");
            if (paneHandle && [paneHandle isEqual:sceneHandle])
            {
                if (outSceneView)
                {
                    id devVC = getIvar(gPanes[i].appViewController, @"_deviceAppViewController");
                    *outSceneView = devVC ? getIvar(devVC, @"_sceneView") : nil;
                }
                return YES;
            }
        }
        @catch (NSException *e) {}
    }
    return NO;
}

void CPVNWindowToggleQR(void)
{
    if (w_active && w_canvas)
    {
        CPVNQROverlayToggleInView(w_canvas);
    }
}

#pragma mark - Display & Wallpaper Helpers

id CPVNGetCarplayCADisplay(void)
{
    @try
    {
        id carplayAVDisplay = objcInvoke(objc_getClass("AVExternalDevice"), @"currentCarPlayExternalDevice");
        if (!carplayAVDisplay)
        {
            return nil;
        }
        NSString *carplayDisplayUniqueID = [objcInvoke(carplayAVDisplay, @"screenIDs") firstObject];
        for (id display in objcInvoke(objc_getClass("CADisplay"), @"displays"))
        {
            if ([carplayDisplayUniqueID isEqualToString:objcInvoke(display, @"uniqueId")])
            {
                return display;
            }
        }
    }
    @catch (NSException *e)
    {
        CPVNLog(@"CPVNGetCarplayCADisplay error: %@", e);
    }
    return nil;
}

static UIScreen *findCarScreen(void)
{
    for (UIScreen *screen in [UIScreen screens])
    {
        if (RESPONDS(screen, @"_isCarScreen") && objcInvokeT(screen, @"_isCarScreen", BOOL))
        {
            return screen;
        }
    }
    for (UIScreen *screen in [UIScreen screens])
    {
        if (screen != [UIScreen mainScreen])
        {
            return screen;
        }
    }
    return nil;
}

BOOL CPVNIsCarPlayDisplayAvailable(void)
{
    return (findCarScreen() != nil || CPVNGetCarplayCADisplay() != nil);
}

NSString *CPVNCarPlayDisplayDebugSummary(void)
{
    id avExt = nil;
    BOOL sessionActive = NO;
    id carDisplay = nil;
    NSUInteger screenCount = 0;
    NSUInteger displayCount = 0;
    @try
    {
        Class avExtClass = objc_getClass("AVExternalDevice");
        avExt = avExtClass && RESPONDS(avExtClass, @"currentCarPlayExternalDevice")
            ? objcInvoke(avExtClass, @"currentCarPlayExternalDevice") : nil;
        if (avExtClass && RESPONDS(avExtClass, @"isCarPlaySessionActive"))
        {
            sessionActive = objcInvokeT(avExtClass, @"isCarPlaySessionActive", BOOL);
        }
    }
    @catch (NSException *e) {}
    @try
    {
        carDisplay = CPVNGetCarplayCADisplay();
    }
    @catch (NSException *e) {}
    @try
    {
        screenCount = [UIScreen screens].count;
    }
    @catch (NSException *e) {}
    @try
    {
        Class caDisplayClass = objc_getClass("CADisplay");
        if (caDisplayClass && RESPONDS(caDisplayClass, @"displays"))
        {
            displayCount = [objcInvoke(caDisplayClass, @"displays") count];
        }
    }
    @catch (NSException *e) {}
    return [NSString stringWithFormat:@"avExt=%@ active=%d carScreen=%@ carDisplay=%@ screens=%lu caDisplays=%lu",
            avExt ? @"yes" : @"nil",
            sessionActive,
            findCarScreen() ? @"yes" : @"nil",
            carDisplay ? @"yes" : @"nil",
            (unsigned long)screenCount,
            (unsigned long)displayCount];
}

static UIImage *loadCustomWallpaperImage(void)
{
    if (!CPVNCustomWallpaperEnabled())
    {
        return nil;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *names = @[@"wallpaper.jpg", @"wallpaper.png", @"wallpaper.jpeg"];
    for (NSString *name in names)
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
    return nil;
}

static CGSize sizeForOrientation(UIScreen *screen, int orientation)
{
    CGFloat w = [screen bounds].size.width;
    CGFloat h = [screen bounds].size.height;
    if (UIInterfaceOrientationIsLandscape((UIInterfaceOrientation)orientation))
    {
        return CGSizeMake(MAX(w, h), MIN(w, h));
    }
    return CGSizeMake(MIN(w, h), MAX(w, h));
}

static BOOL useRightHandDock(void)
{
    switch (CPVNDockAlignmentSetting())
    {
        case CPVNDockAlignmentLeft:  return NO;
        case CPVNDockAlignmentRight: return YES;
        default:
        {
            @try
            {
                id session = RESPONDS(w_sessionStatus, @"session") ? objcInvoke(w_sessionStatus, @"session") : nil;
                if (RESPONDS(session, @"_endpointValueForKey:"))
                {
                    return [objcInvoke_1(session, @"_endpointValueForKey:", @"RightHandDrive") boolValue];
                }
            }
            @catch (NSException *e) {}
            return NO;
        }
    }
}

static void applySceneOrientation(int idx, int orientation)
{
    if (idx < 0 || idx > 1 || !gPanes[idx].appViewController)
    {
        return;
    }
    @try
    {
        id appScene = objcInvoke(objcInvoke(gPanes[idx].appViewController, @"sceneHandle"), @"sceneIfExists");
        if (appScene && RESPONDS(appScene, @"updateSettingsWithBlock:"))
        {
            void (^block)(id) = CPVN_HEAP(^(id settings) {
                if (RESPONDS(settings, @"setInterfaceOrientation:"))
                {
                    ((void (*)(id, SEL, long long))objc_msgSend)(settings, NSSelectorFromString(@"setInterfaceOrientation:"), (long long)orientation);
                }
                for (NSString *name in @[
                    @"setSafeAreaInsetsPortrait:",
                    @"setSafeAreaInsetsPortraitUpsideDown:",
                    @"setSafeAreaInsetsLandscapeLeft:",
                    @"setSafeAreaInsetsLandscapeRight:",
                    @"setPeripheryInsets:"
                ])
                {
                    if (RESPONDS(settings, name))
                    {
                        ((void (*)(id, SEL, UIEdgeInsets))objc_msgSend)(settings, NSSelectorFromString(name), UIEdgeInsetsZero);
                    }
                }
            });
            objcInvoke_1(appScene, @"updateSettingsWithBlock:", block);
        }
    }
    @catch (NSException *e)
    {
        CPVNLog(@"applySceneOrientation[%d]: %@", idx, e);
    }
}

static void showExitButtonBriefly(void)
{
    if (!w_fullscreen || !w_exitButton)
    {
        return;
    }
    [UIView animateWithDuration:0.2 animations:CPVN_HEAP(^{
        [w_exitButton setAlpha:0.75];
    })];
    NSUInteger gen = ++w_hideGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), CPVN_HEAP(^{
        if (gen == w_hideGeneration && w_fullscreen && w_exitButton)
        {
            [UIView animateWithDuration:0.4 animations:CPVN_HEAP(^{
                [w_exitButton setAlpha:0.0];
            })];
        }
    }));
}

#pragma mark - Scene Hosting Lifecycle

static id sceneIdentityFor(id application, id manager)
{
    for (NSString *selector in @[@"_sceneIdentityForApplication:createPrimaryIfRequired:", @"sceneIdentityForApplication:createPrimaryIfRequired:"])
    {
        if (RESPONDS(manager, selector))
        {
            return ((id (*)(id, SEL, id, BOOL))objc_msgSend)(manager, NSSelectorFromString(selector), application, YES);
        }
    }
    [NSException raise:@"CarPlayVN" format:@"No scene identity API on %@", manager];
    return nil;
}

static void retirePaneController(int idx)
{
    id vc = gPanes[idx].appViewController;
    if (!vc)
    {
        return;
    }
    @try
    {
        if (RESPONDS(vc, @"_destroySceneViewController"))
        {
            objcInvoke(vc, @"_destroySceneViewController");
        }
    }
    @catch (NSException *e) {}
    @try
    {
        [[vc view] removeFromSuperview];
    }
    @catch (NSException *e) {}
    if (!w_retiredControllers)
    {
        w_retiredControllers = [NSMutableArray array];
    }
    [w_retiredControllers addObject:vc];
}

static void cleanupPane(int idx, BOOL removeLockAssertion)
{
    if (!gPanes[idx].active && !gPanes[idx].appViewController)
    {
        return;
    }
    NSString *hostedID = gPanes[idx].bundleID;
    @try { objcInvoke(gPanes[idx].sceneMonitor, @"invalidate"); } @catch (NSException *e) {}
    @try
    {
        if (hostedID)
        {
            [DistCenter() postNotificationName:CPVN_ORIENTATION_NOTIFICATION object:hostedID userInfo:@{@"orientation": @(-1)}];
        }
        id vc = gPanes[idx].appViewController;
        if (vc)
        {
            @try { ((void (*)(id, SEL, long long))objc_msgSend)(vc, NSSelectorFromString(@"_setCurrentMode:"), 0); } @catch (NSException *e) {}
            id sceneHandle = objcInvoke(vc, @"sceneHandle");
            id mainSceneLayoutClass = objc_getClass("SBMainDisplaySceneLayoutViewController");
            if (RESPONDS(mainSceneLayoutClass, @"mainDisplaySceneLayoutViewController"))
            {
                id layout = objcInvoke(mainSceneLayoutClass, @"mainDisplaySceneLayoutViewController");
                for (id controller in objcInvoke(layout, @"appViewControllers"))
                {
                    id sceneView = objcInvoke(objcInvoke(controller, @"_applicationSceneViewController"), @"_sceneView");
                    if (sceneHandle && [objcInvoke(sceneView, @"sceneHandle") isEqual:sceneHandle])
                    {
                        ((void (*)(id, SEL, long long, id, id))objc_msgSend)(sceneView, NSSelectorFromString(@"setDisplayMode:animationFactory:completion:"), 4, nil, nil);
                    }
                }
            }
            if (removeLockAssertion && hostedID)
            {
                [gCPVNLockAssertions removeObject:hostedID];
            }
            id appScene = objcInvoke(sceneHandle, @"sceneIfExists");
            if (appScene)
            {
                id sharedApp = [UIApplication sharedApplication];
                id frontmost = RESPONDS(sharedApp, @"_accessibilityFrontMostApplication") ? objcInvoke(sharedApp, @"_accessibilityFrontMostApplication") : nil;
                BOOL onMainScreen = frontmost && [objcInvoke(frontmost, @"bundleIdentifier") isEqualToString:hostedID];
                if (!onMainScreen && RESPONDS(appScene, @"updateSettingsWithBlock:"))
                {
                    void (^block)(id) = CPVN_HEAP(^(id settings) {
                        if (RESPONDS(settings, @"setForeground:"))
                        {
                            ((void (*)(id, SEL, BOOL))objc_msgSend)(settings, NSSelectorFromString(@"setForeground:"), NO);
                        }
                    });
                    objcInvoke_1(appScene, @"updateSettingsWithBlock:", block);
                }
            }
        }
    }
    @catch (NSException *e)
    {
        CPVNLog(@"cleanupPane[%d]: %@", idx, e);
    }

    retirePaneController(idx);
    [gPanes[idx].launchImage removeFromSuperview];
    [gPanes[idx].container removeFromSuperview];
    clearPaneRefs(idx);
    rebuildStrongPaneObjects();
}

static void setupLaunchImageForPane(int idx)
{
    @try
    {
        id appInfo = RESPONDS(gPanes[idx].application, @"info") ? objcInvoke(gPanes[idx].application, @"info") : nil;
        id manifest = appInfo ? CPVNAllocInit1(objc_getClass("XBApplicationSnapshotManifest"), @"initWithApplicationInfo:", appInfo) : nil;
        if (!manifest)
        {
            return;
        }
        id snapshot = nil;
        if (RESPONDS(manifest, @"_allSnapshotGroups"))
        {
            for (id group in objcInvoke(manifest, @"_allSnapshotGroups"))
            {
                for (id candidate in objcInvoke(group, @"snapshots"))
                {
                    long long o = objcInvokeT(candidate, @"interfaceOrientation", long long);
                    if (UIInterfaceOrientationIsLandscape((UIInterfaceOrientation)o))
                    {
                        snapshot = candidate;
                        break;
                    }
                    if (!snapshot)
                    {
                        snapshot = candidate;
                    }
                }
            }
        }
        if (!snapshot)
        {
            return;
        }
        UIImage *image = objcInvoke_1(snapshot, @"imageForInterfaceOrientation:", (long long)1);
        UIImageView *imgView = [[UIImageView alloc] initWithFrame:gPanes[idx].container.bounds];
        imgView.image = image;
        imgView.contentMode = UIViewContentModeScaleAspectFill;
        imgView.clipsToBounds = YES;
        [gPanes[idx].container addSubview:imgView];
        gPanes[idx].launchImage = imgView;
        retainPaneObject(imgView);
    }
    @catch (NSException *e)
    {
        CPVNLog(@"Launch image[%d] unavailable: %@", idx, e);
    }
}

static id CPVNWindowTarget(void);

static void launchPaneAtIndex(int idx, NSString *bundleID, int initialOrientation)
{
    if (!bundleID || bundleID.length == 0)
    {
        return;
    }
    id app = objcInvoke_1(objcInvoke(objc_getClass("SBApplicationController"), @"sharedInstance"), @"applicationWithBundleIdentifier:", bundleID);
    assertGotExpectedObject(app, @"SBApplication");

    clearPaneRefs(idx);
    NSString *copiedID = [bundleID copy];
    retainPaneObject(copiedID);
    gPanes[idx].bundleID = copiedID;
    gPanes[idx].application = app;
    gPanes[idx].orientation = initialOrientation;
    gPanes[idx].desiredOrientation = initialOrientation;
    gPanes[idx].active = YES;
    retainPaneObject(app);

    if (![gCPVNLockAssertions containsObject:bundleID])
    {
        [gCPVNLockAssertions addObject:bundleID];
    }

    UIView *container = [[UIView alloc] initWithFrame:w_canvas.bounds];
    container.backgroundColor = [UIColor clearColor];
    container.clipsToBounds = YES;
    [w_canvas addSubview:container];
    gPanes[idx].container = container;
    retainPaneObject(container);

    id manager = objcInvoke(objc_getClass("SBSceneManagerCoordinator"), @"mainDisplaySceneManager");
    id layoutManager = nil;
    for (NSString *sel in @[@"layoutStateManager", @"_layoutStateManager"])
    {
        if (RESPONDS(manager, sel))
        {
            layoutManager = objcInvoke(manager, sel);
            break;
        }
    }

    id entity = nil;
    id sceneHandle = nil;
    id sceneIdentity = nil;
    Class entityCls = objc_getClass("SBDeviceApplicationSceneEntity");

    // Prefer generatingNewPrimarySceneIfRequired:YES so cold apps get a valid sceneHandle on iOS 15+.
    entity = CPVNAllocInit1Bool(entityCls, @"initWithApplicationForMainDisplay:generatingNewPrimarySceneIfRequired:", app, YES);
    if (entity)
    {
        sceneHandle = RESPONDS(entity, @"sceneHandle") ? objcInvoke(entity, @"sceneHandle") : nil;
    }
    if (!entity || !sceneHandle)
    {
        @try
        {
            id displayIdentity = manager && RESPONDS(manager, @"displayIdentity") ? objcInvoke(manager, @"displayIdentity") : nil;
            sceneIdentity = manager ? sceneIdentityFor(app, manager) : nil;
            Class reqCls = objc_getClass("SBApplicationSceneHandleRequest");
            if (reqCls && displayIdentity && sceneIdentity && RESPONDS(reqCls, @"defaultRequestForApplication:sceneIdentity:displayIdentity:"))
            {
                id request = objcInvoke_3(reqCls, @"defaultRequestForApplication:sceneIdentity:displayIdentity:", app, sceneIdentity, displayIdentity);
                assertGotExpectedObject(request, @"SBApplicationSceneHandleRequest");
                sceneHandle = objcInvoke_1(manager, @"fetchOrCreateApplicationSceneHandleForRequest:", request);
                if (sceneHandle)
                {
                    entity = CPVNAllocInit1(entityCls, @"initWithApplicationSceneHandle:", sceneHandle);
                }
            }
        }
        @catch (NSException *e)
        {
            CPVNLogImmediate(@"Pane[%d] legacy entity fallback error for %@: %@", idx, bundleID, e);
        }
    }
    if (!entity)
    {
        entity = CPVNAllocInit1(entityCls, @"initWithApplicationForMainDisplay:", app);
        sceneHandle = entity && RESPONDS(entity, @"sceneHandle") ? objcInvoke(entity, @"sceneHandle") : nil;
    }
    assertGotExpectedObject(entity, @"SBDeviceApplicationSceneEntity");
    CPVNLogImmediate(@"Pane[%d] entity ready for %@ (sceneHandle=%@)", idx, bundleID, sceneHandle ? @"yes" : @"nil");

    id appVC = CPVNAllocInit2(objc_getClass("SBAppViewController"), @"initWithIdentifier:andApplicationSceneEntity:", bundleID, entity);
    assertGotExpectedObject(appVC, @"SBAppViewController");
    gPanes[idx].appViewController = appVC;
    retainPaneObject(appVC);
    CPVNLogImmediate(@"Pane[%d] appVC ready for %@", idx, bundleID);

    if (RESPONDS(appVC, @"setIgnoresOcclusions:"))
    {
        @try { ((void (*)(id, SEL, BOOL))objc_msgSend)(appVC, NSSelectorFromString(@"setIgnoresOcclusions:"), NO); } @catch (NSException *e) {}
    }
    @try { setIvar(appVC, @"_currentMode", @(2)); } @catch (NSException *e) {}
    @try { objcInvoke(getIvar(appVC, @"_activationSettings"), @"clearActivationSettings"); } @catch (NSException *e) {}

    id transaction = ((id (*)(id, SEL, id, BOOL))objc_msgSend)(appVC, NSSelectorFromString(@"_createSceneUpdateTransactionForApplicationSceneEntity:deliveringActions:"), entity, YES);
    assertGotExpectedObject(transaction, @"SBApplicationSceneUpdateTransaction");
    CPVNLogImmediate(@"Pane[%d] transaction created for %@", idx, bundleID);

    NSMutableArray *transactions = nil;
    @try { transactions = getIvar(appVC, @"_activeTransitions"); } @catch (NSException *e) {}

    __weak id weakTransaction = transaction;
    int capturedIdx = idx;
    NSString *capturedBundle = [bundleID copy];
    objcInvoke_1(transaction, @"setCompletionBlock:", CPVN_HEAP(^void(int result) {
        @try
        {
            id t = weakTransaction;
            if (t && transactions)
            {
                [transactions removeObject:t];
            }
            id launch = t ? getIvar(t, @"_processLaunchTransaction") : nil;
            id process = RESPONDS(launch, @"process") ? objcInvoke(launch, @"process") : nil;
            void (^afterLaunch)(void) = CPVN_HEAP(^{
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), CPVN_HEAP(^{
                    if (gPanes[capturedIdx].active && [gPanes[capturedIdx].bundleID isEqualToString:capturedBundle])
                    {
                        [gPanes[capturedIdx].launchImage removeFromSuperview];
                        gPanes[capturedIdx].launchImage = nil;
                        rebuildStrongPaneObjects();
                    }
                }));
                if (w_active && gPanes[capturedIdx].active && [gPanes[capturedIdx].bundleID isEqualToString:capturedBundle])
                {
                    int targetOrient = gPanes[capturedIdx].desiredOrientation;
                    [DistCenter() postNotificationName:CPVN_ORIENTATION_NOTIFICATION object:capturedBundle userInfo:@{@"orientation": @(targetOrient)}];
                    applySceneOrientation(capturedIdx, targetOrient);
                }
                CPVNLog(@"Pane[%d] launched %@", capturedIdx, capturedBundle);
            });
            if (RESPONDS(process, @"_executeBlockAfterLaunchCompletes:"))
            {
                objcInvoke_1(process, @"_executeBlockAfterLaunchCompletes:", afterLaunch);
            }
            else
            {
                dispatch_async(dispatch_get_main_queue(), afterLaunch);
            }
        }
        @catch (NSException *e)
        {
            CPVNLog(@"Pane[%d] transaction completion error: %@", capturedIdx, e);
        }
    }));

    if (transactions)
    {
        [transactions addObject:transaction];
    }
    objcInvoke(transaction, @"begin");
    objcInvoke(appVC, @"_createSceneViewController");

    Class appSceneViewCls = objc_getClass("SBApplicationSceneView");
    id factory = (appSceneViewCls && RESPONDS(appSceneViewCls, @"defaultDisplayModeAnimationFactory"))
        ? objcInvoke(appSceneViewCls, @"defaultDisplayModeAnimationFactory") : nil;
    id appView = RESPONDS(appVC, @"appView") ? objcInvoke(appVC, @"appView") : nil;
    if (appView && RESPONDS(appView, @"setDisplayMode:animationFactory:completion:"))
    {
        ((void (*)(id, SEL, long long, id, id))objc_msgSend)(appView, NSSelectorFromString(@"setDisplayMode:animationFactory:completion:"), 4, factory, nil);
    }
    else if (RESPONDS(appVC, @"setDisplayMode:animationFactory:completion:"))
    {
        ((void (*)(id, SEL, long long, id, id))objc_msgSend)(appVC, NSSelectorFromString(@"setDisplayMode:animationFactory:completion:"), 4, factory, nil);
    }
    [[appVC view] setBackgroundColor:[UIColor clearColor]];

    setupLaunchImageForPane(idx);
    [container addSubview:[appVC view]];
    CPVNLogImmediate(@"Pane[%d] view attached for %@", idx, bundleID);

    @try
    {
        NSString *sceneID = nil;
        if (RESPONDS(layoutManager, @"primarySceneIdentifierForBundleIdentifier:"))
        {
            sceneID = objcInvoke_1(layoutManager, @"primarySceneIdentifierForBundleIdentifier:", bundleID);
        }
        if (!sceneID && RESPONDS(sceneIdentity, @"identifier"))
        {
            sceneID = objcInvoke(sceneIdentity, @"identifier");
        }
        if (!sceneID && RESPONDS(sceneHandle, @"sceneIdentifier"))
        {
            sceneID = objcInvoke(sceneHandle, @"sceneIdentifier");
        }
        id m = sceneID ? CPVNAllocInit1(objc_getClass("FBSceneMonitor"), @"initWithSceneID:", sceneID) : nil;
        if (m)
        {
            objcInvoke_1(m, @"setDelegate:", CPVNWindowTarget());
            gPanes[idx].sceneMonitor = m;
            retainPaneObject(m);
        }
    }
    @catch (NSException *e)
    {
        CPVNLog(@"Scene monitor[%d] unavailable: %@", idx, e);
    }

    if (!w_testMode)
    {
        @try
        {
            id mainLayoutClass = objc_getClass("SBMainDisplaySceneLayoutViewController");
            if (RESPONDS(mainLayoutClass, @"mainDisplaySceneLayoutViewController"))
            {
                id layout = objcInvoke(mainLayoutClass, @"mainDisplaySceneLayoutViewController");
                if (RESPONDS(layout, @"appViewControllers"))
                {
                    for (id controller in objcInvoke(layout, @"appViewControllers"))
                    {
                        id appSceneVC = RESPONDS(controller, @"_applicationSceneViewController") ? objcInvoke(controller, @"_applicationSceneViewController") : nil;
                        id sceneView = (appSceneVC && RESPONDS(appSceneVC, @"_sceneView")) ? objcInvoke(appSceneVC, @"_sceneView") : nil;
                        if (sceneView && sceneHandle && RESPONDS(sceneView, @"sceneHandle")
                            && [objcInvoke(sceneView, @"sceneHandle") isEqual:sceneHandle]
                            && RESPONDS(sceneView, @"cpvn_drawCarplayPlaceholder"))
                        {
                            objcInvoke(sceneView, @"cpvn_drawCarplayPlaceholder");
                        }
                    }
                }
            }
        }
        @catch (NSException *e)
        {
            CPVNLog(@"Placeholder setup[%d] failed: %@", idx, e);
        }
    }
}

#pragma mark - Layout & Orientation

static void layoutPaneInRect(int idx, CGRect targetRect, BOOL allowAutoOrientation)
{
    if (!gPanes[idx].active || !gPanes[idx].appViewController || !gPanes[idx].container)
    {
        return;
    }

    CGSize display = targetRect.size;
    if (display.width < 10.0 || display.height < 10.0)
    {
        return;
    }

    int orient = gPanes[idx].desiredOrientation;
    if (allowAutoOrientation && w_isSplit)
    {
        orient = (display.width < display.height * 1.05) ? UIInterfaceOrientationPortrait : UIInterfaceOrientationLandscapeRight;
        if (orient != gPanes[idx].desiredOrientation)
        {
            gPanes[idx].desiredOrientation = orient;
            gPanes[idx].reassertCount = 0;
            [DistCenter() postNotificationName:CPVN_ORIENTATION_NOTIFICATION object:gPanes[idx].bundleID userInfo:@{@"orientation": @(orient)}];
            applySceneOrientation(idx, orient);
        }
    }

    UIView *hostView = nil;
    @try
    {
        id devVC = getIvar(gPanes[idx].appViewController, @"_deviceAppViewController");
        id sceneView = devVC ? getIvar(devVC, @"_sceneView") : nil;
        hostView = sceneView ? getIvar(sceneView, @"_sceneContentContainerView") : nil;
    }
    @catch (NSException *e) {}

    CGSize app = sizeForOrientation([UIScreen mainScreen], orient);
    CGFloat sx = display.width / app.width;
    CGFloat sy = display.height / app.height;
    BOOL portrait = UIInterfaceOrientationIsPortrait((UIInterfaceOrientation)orient);

    if (w_isSplit)
    {
        CGFloat s = portrait ? MIN(sx, sy) : MAX(sx, sy);
        // Slightly fill split panes cleanly without extreme distortion
        if (portrait && display.width / display.height < 0.75)
        {
            s = MAX(sx, sy);
        }
        sx = sy = s;
    }
    else if (portrait || CPVNScaleModeSetting() == CPVNScaleModeFill || CPVNScaleModeSetting() == CPVNScaleModeCenterPortrait)
    {
        CGFloat s = portrait ? MIN(sx, sy) : MAX(sx, sy);
        sx = sy = s;
    }
    else if (CPVNScaleModeSetting() == CPVNScaleModeVideo)
    {
        CGFloat videoWidth = MIN(app.width, app.height * 16.0 / 9.0);
        sx = sy = MAX(display.width / videoWidth, display.height / app.height);
    }

    gPanes[idx].container.frame = targetRect;
    gPanes[idx].launchImage.frame = gPanes[idx].container.bounds;

    [hostView setTransform:CGAffineTransformIdentity];
    UIView *appView = [gPanes[idx].appViewController view];
    [appView setTransform:CGAffineTransformIdentity];
    [appView setBounds:CGRectMake(0, 0, app.width, app.height)];
    [appView setCenter:CGPointMake(display.width * 0.5, display.height * 0.5)];
    [appView setTransform:CGAffineTransformMakeScale(sx, sy)];
    gPanes[idx].orientation = orient;
}

static void layoutAllPanes(BOOL force)
{
    if (!w_canvas)
    {
        return;
    }
    CGRect bounds = w_canvas.bounds;
    BOOL right = useRightHandDock();
    CGFloat dockWidth = w_fullscreen ? 0.0 : CPVN_DOCK_WIDTH;
    CGFloat contentX = right ? 0.0 : dockWidth;
    CGFloat contentW = bounds.size.width - dockWidth;
    CGFloat contentH = bounds.size.height;

    if (w_isSplit && gPanes[0].active && gPanes[1].active)
    {
        if (w_splitRatio < 0.35) w_splitRatio = 0.35;
        if (w_splitRatio > 0.65) w_splitRatio = 0.65;
        CGFloat usableW = contentW - CPVN_DIVIDER_WIDTH;
        CGFloat leftW = floor(usableW * w_splitRatio);
        CGFloat rightW = usableW - leftW;

        CGRect leftRect = CGRectMake(contentX, 0, leftW, contentH);
        CGRect divRect = CGRectMake(contentX + leftW, 0, CPVN_DIVIDER_WIDTH, contentH);
        CGRect rightRect = CGRectMake(contentX + leftW + CPVN_DIVIDER_WIDTH, 0, rightW, contentH);

        layoutPaneInRect(0, leftRect, force);
        layoutPaneInRect(1, rightRect, force);

        if (!w_divider)
        {
            setupDivider();
        }
        w_divider.frame = divRect;
        w_divider.hidden = NO;
        [w_canvas bringSubviewToFront:w_divider];
    }
    else
    {
        if (w_divider)
        {
            w_divider.hidden = YES;
        }
        CGRect fullRect = CGRectMake(contentX, 0, contentW, contentH);
        layoutPaneInRect(0, fullRect, NO);
    }

    if (w_dock)
    {
        w_dock.alpha = w_fullscreen ? 0.0 : 1.0;
        [w_canvas bringSubviewToFront:w_dock];
    }
    if (w_exitButton)
    {
        if (!w_fullscreen)
        {
            w_hideGeneration++;
            w_exitButton.alpha = 0.0;
        }
        [w_canvas bringSubviewToFront:w_exitButton];
    }
    if (CPVNSpeedBubbleIsVisible())
    {
        CPVNSpeedBubbleAttachToView(w_canvas);
    }
}

#pragma mark - Actions

static void act_enterFullscreen(id self, SEL _cmd)
{
    if (!w_isSplit && UIInterfaceOrientationIsPortrait((UIInterfaceOrientation)gPanes[0].orientation))
    {
        return;
    }
    [UIView animateWithDuration:0.2 animations:CPVN_HEAP(^{
        w_fullscreen = YES;
        layoutAllPanes(NO);
    }) completion:CPVN_HEAP(^(BOOL finished) {
        showExitButtonBriefly();
    })];
}

static void act_exitFullscreen(id self, SEL _cmd)
{
    if (!w_fullscreen)
    {
        return;
    }
    [UIView animateWithDuration:0.2 animations:CPVN_HEAP(^{
        w_fullscreen = NO;
        layoutAllPanes(NO);
    })];
}

static void act_showControls(id self, SEL _cmd)
{
    showExitButtonBriefly();
}

static void act_rotate(id self, SEL _cmd)
{
    if (!gPanes[0].active)
    {
        return;
    }
    int desired = UIInterfaceOrientationIsLandscape((UIInterfaceOrientation)gPanes[0].orientation)
        ? UIInterfaceOrientationPortrait
        : UIInterfaceOrientationLandscapeRight;
    gPanes[0].desiredOrientation = desired;
    gPanes[0].reassertCount = 0;
    [DistCenter() postNotificationName:CPVN_ORIENTATION_NOTIFICATION object:gPanes[0].bundleID userInfo:@{@"orientation": @(desired)}];
    applySceneOrientation(0, desired);
    if (!w_isSplit && UIInterfaceOrientationIsPortrait((UIInterfaceOrientation)desired))
    {
        w_fullscreen = NO;
    }
    layoutAllPanes(NO);
}

static void act_toggleSplit(id self, SEL _cmd)
{
    CPVNPrefsReload();
    if (w_isSplit)
    {
        // Collapse back to primary pane
        cleanupPane(1, YES);
        w_isSplit = NO;
        gPanes[0].desiredOrientation = UIInterfaceOrientationLandscapeRight;
        [DistCenter() postNotificationName:CPVN_ORIENTATION_NOTIFICATION object:gPanes[0].bundleID userInfo:@{@"orientation": @(UIInterfaceOrientationLandscapeRight)}];
        applySceneOrientation(0, UIInterfaceOrientationLandscapeRight);
        layoutAllPanes(YES);
        return;
    }

    NSString *primary = gPanes[0].bundleID;
    if (!primary)
    {
        return;
    }
    NSString *partner = CPVNSplitRightApp();
    if (!partner || [partner isEqualToString:primary])
    {
        partner = CPVNSplitLeftApp();
    }
    if (!partner || [partner isEqualToString:primary])
    {
        partner = @"com.google.Maps";
    }
    if ([partner isEqualToString:primary])
    {
        partner = @"com.google.ios.youtube";
    }

    @try
    {
        w_isSplit = YES;
        w_fullscreen = NO;
        w_splitRatio = CPVNSplitRatio();
        launchPaneAtIndex(1, partner, UIInterfaceOrientationPortrait);
        layoutAllPanes(YES);
    }
    @catch (NSException *e)
    {
        CPVNLog(@"Split launch failed for %@: %@", partner, e);
        cleanupPane(1, YES);
        w_isSplit = NO;
        layoutAllPanes(YES);
    }
}

static void act_toggleSpeed(id self, SEL _cmd)
{
    if (w_canvas)
    {
        CPVNSpeedBubbleToggle(w_canvas);
    }
}

static void act_toggleQR(id self, SEL _cmd)
{
    if (w_canvas)
    {
        CPVNQROverlayToggleInView(w_canvas);
    }
}

static void act_dismiss(id self, SEL _cmd)
{
    CPVNWindowDismiss();
}

static void act_dividerPan(id self, SEL _cmd, UIPanGestureRecognizer *pan)
{
    if (!w_isSplit || !w_canvas)
    {
        return;
    }
    BOOL right = useRightHandDock();
    CGFloat dockWidth = w_fullscreen ? 0.0 : CPVN_DOCK_WIDTH;
    CGFloat contentX = right ? 0.0 : dockWidth;
    CGFloat usableW = w_canvas.bounds.size.width - dockWidth - CPVN_DIVIDER_WIDTH;
    if (usableW <= 10.0)
    {
        return;
    }
    CGPoint pt = [pan locationInView:w_canvas];
    CGFloat rel = (pt.x - contentX - CPVN_DIVIDER_WIDTH * 0.5) / usableW;
    if (rel < 0.35) rel = 0.35;
    if (rel > 0.65) rel = 0.65;
    w_splitRatio = rel;
    layoutAllPanes(NO);

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled)
    {
        CPVNPrefsSet(@"splitRatio", @(w_splitRatio));
        layoutAllPanes(YES);
    }
}

static void act_swapPanes(id self, SEL _cmd)
{
    if (!w_isSplit || !gPanes[0].active || !gPanes[1].active)
    {
        return;
    }
    CPVNPane tmp = gPanes[0];
    gPanes[0] = gPanes[1];
    gPanes[1] = tmp;
    [UIView animateWithDuration:0.2 animations:CPVN_HEAP(^{
        layoutAllPanes(YES);
    })];
}

static void act_sceneDestroyed(id self, SEL _cmd, id monitor, id scene)
{
    CPVNLog(@"Hosted app scene was destroyed");
    dispatch_async(dispatch_get_main_queue(), CPVN_HEAP(^{
        if (!w_active || w_dismissing)
        {
            return;
        }
        int deadIdx = -1;
        for (int i = 0; i < 2; i++)
        {
            if (gPanes[i].sceneMonitor == monitor)
            {
                deadIdx = i;
                break;
            }
        }
        if (w_isSplit && deadIdx >= 0)
        {
            cleanupPane(deadIdx, YES);
            if (deadIdx == 0 && gPanes[1].active)
            {
                gPanes[0] = gPanes[1];
                clearPaneRefs(1);
            }
            w_isSplit = NO;
            gPanes[0].desiredOrientation = UIInterfaceOrientationLandscapeRight;
            applySceneOrientation(0, UIInterfaceOrientationLandscapeRight);
            layoutAllPanes(YES);
        }
        else
        {
            CPVNWindowDismiss();
        }
    }));
}

static id CPVNWindowTarget(void)
{
    static Class cls = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = objc_getClass("CPVNWindowTarget");
        if (!cls)
        {
            cls = objc_allocateClassPair([NSObject class], "CPVNWindowTarget", 0);
            CPVNAddMethod(cls, @"enterFullscreen", (void *)act_enterFullscreen, "v@:");
            CPVNAddMethod(cls, @"exitFullscreen", (void *)act_exitFullscreen, "v@:");
            CPVNAddMethod(cls, @"showControls", (void *)act_showControls, "v@:");
            CPVNAddMethod(cls, @"handleRotate", (void *)act_rotate, "v@:");
            CPVNAddMethod(cls, @"toggleSplit", (void *)act_toggleSplit, "v@:");
            CPVNAddMethod(cls, @"toggleSpeed", (void *)act_toggleSpeed, "v@:");
            CPVNAddMethod(cls, @"toggleQR", (void *)act_toggleQR, "v@:");
            CPVNAddMethod(cls, @"dismiss", (void *)act_dismiss, "v@:");
            CPVNAddMethod(cls, @"handleDividerPan:", (void *)act_dividerPan, "v@:@");
            CPVNAddMethod(cls, @"swapPanes", (void *)act_swapPanes, "v@:");
            CPVNAddMethod(cls, @"sceneMonitor:sceneWasDestroyed:", (void *)act_sceneDestroyed, "v@:@@");
            objc_registerClassPair(cls);
        }
    });
    if (!w_target)
    {
        w_target = [[cls alloc] init];
    }
    return w_target;
}

#pragma mark - UI Construction

static void createRootWindow(void)
{
    if (w_testMode)
    {
        UIWindowScene *mainScene = nil;
        for (UIScene *scene in [[UIApplication sharedApplication] connectedScenes])
        {
            if ([scene isKindOfClass:[UIWindowScene class]] && [(UIWindowScene *)scene screen] == [UIScreen mainScreen])
            {
                mainScene = (UIWindowScene *)scene;
                break;
            }
        }
        w_root = mainScene ? [[UIWindow alloc] initWithWindowScene:mainScene] : [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
        w_root.frame = [[UIScreen mainScreen] bounds];
        w_root.windowLevel = UIWindowLevelAlert + 100;
        w_root.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.9];

        CGSize landscape = sizeForOrientation([UIScreen mainScreen], UIInterfaceOrientationLandscapeRight);
        w_canvas = [[UIView alloc] initWithFrame:CGRectMake(0, 0, landscape.width, landscape.height)];
        w_canvas.center = CGPointMake(CGRectGetMidX(w_root.bounds), CGRectGetMidY(w_root.bounds));
        w_canvas.transform = CGAffineTransformMakeRotation(M_PI_2);
    }
    else
    {
        UIScreen *carScreen = findCarScreen();
        id displayConfiguration = RESPONDS(carScreen, @"displayConfiguration") ? objcInvoke(carScreen, @"displayConfiguration") : nil;
        if (!displayConfiguration)
        {
            id carDisplay = CPVNGetCarplayCADisplay();
            if (carDisplay)
            {
                displayConfiguration = CPVNAllocInit1Bool(objc_getClass("FBSDisplayConfiguration"), @"initWithCADisplay:isMainDisplay:", carDisplay, NO);
            }
        }
        if (!displayConfiguration)
        {
            [NSException raise:@"CarPlayVN" format:@"CarPlay display not found (is CarPlay connected?)"];
        }
        id rootSceneWindow = CPVNAllocInit1(objc_getClass("UIRootSceneWindow"), @"initWithDisplayConfiguration:", displayConfiguration);
        if (rootSceneWindow)
        {
            w_root = rootSceneWindow;
        }
        else if (carScreen)
        {
            w_root = [[UIWindow alloc] initWithFrame:[carScreen bounds]];
            [w_root setScreen:carScreen];
        }
        else
        {
            [NSException raise:@"CarPlayVN" format:@"Unable to create CarPlay root window"];
        }
        w_canvas = [[UIView alloc] initWithFrame:w_root.bounds];
        w_canvas.layer.cornerRadius = 13.0f;
    }

    w_canvas.layer.masksToBounds = YES;
    w_canvas.backgroundColor = [UIColor blackColor];
    [w_root addSubview:w_canvas];
    CPVNLogImmediate(@"createRootWindow ready (testMode=%d, root=%@, canvas=%@)", w_testMode, w_root ? NSStringFromClass([w_root class]) : @"nil", NSStringFromCGRect(w_canvas.bounds));
}

static void setupWallpaper(void)
{
    [w_wallpaperView removeFromSuperview];
    @try
    {
        CGRect bounds = w_canvas.bounds;
        w_wallpaperView = [[UIImageView alloc] initWithFrame:bounds];
        w_wallpaperView.contentMode = UIViewContentModeScaleAspectFill;
        UIImage *img = loadCustomWallpaperImage();
        if (!img)
        {
            id defaultWallpaper = objcInvoke(objc_getClass("CRSUIWallpaperPreferences"), @"defaultWallpaper");
            if (RESPONDS(defaultWallpaper, @"wallpaperImageCompatibleWithTraitCollection:"))
            {
                img = objcInvoke_1(defaultWallpaper, @"wallpaperImageCompatibleWithTraitCollection:", nil);
            }
        }
        w_wallpaperView.image = img;
        UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
        blur.frame = bounds;
        blur.alpha = loadCustomWallpaperImage() ? 0.35 : 0.9;
        [w_wallpaperView addSubview:blur];
        [w_canvas insertSubview:w_wallpaperView atIndex:0];
    }
    @catch (NSException *e)
    {
        CPVNLog(@"Wallpaper unavailable: %@", e);
    }
}

static UIButton *makeDockButton(NSString *symbol, NSString *action, CGFloat x, CGFloat y, CGFloat size)
{
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:config] forState:UIControlStateNormal];
    [button addTarget:CPVNWindowTarget() action:NSSelectorFromString(action) forControlEvents:UIControlEventTouchUpInside];
    button.frame = CGRectMake(x, y, size, size);
    button.tintColor = [UIColor whiteColor];
    return button;
}

static void setupDock(void)
{
    [w_dock removeFromSuperview];
    [w_exitButton removeFromSuperview];

    CGRect bounds = w_canvas.bounds;
    BOOL right = useRightHandDock();
    CGFloat dockX = right ? (bounds.size.width - CPVN_DOCK_WIDTH) : 0.0;
    w_dock = [[UIView alloc] initWithFrame:CGRectMake(dockX, 0, CPVN_DOCK_WIDTH, bounds.size.height)];
    w_dock.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];

    CGFloat btnSize = 34.0;
    CGFloat inset = (CPVN_DOCK_WIDTH - btnSize) * 0.5;
    CGFloat topY = 8.0;
    CGFloat availableH = bounds.size.height - 16.0;
    CGFloat step = MIN(42.0, (availableH - btnSize) / 5.0);
    if (step < 32.0) step = 32.0;

    NSArray<NSArray<NSString *> *> *topButtons = @[
        @[@"arrow.up.left.and.arrow.down.right", @"enterFullscreen"],
        @[@"rectangle.split.2x1", @"toggleSplit"],
        @[@"rotate.right", @"handleRotate"],
        @[@"speedometer", @"toggleSpeed"],
        @[@"qrcode", @"toggleQR"]
    ];

    for (NSUInteger i = 0; i < topButtons.count; i++)
    {
        CGFloat y = topY + (CGFloat)i * step;
        if (y + btnSize > bounds.size.height - btnSize - 10.0)
        {
            break;
        }
        [w_dock addSubview:makeDockButton(topButtons[i][0], topButtons[i][1], inset, y, btnSize)];
    }

    UIButton *homeBtn = makeDockButton(@"house.fill", @"dismiss", inset, bounds.size.height - btnSize - 8.0, btnSize);
    homeBtn.tintColor = [UIColor colorWithRed:0.46 green:0.89 blue:0.74 alpha:1.0];
    [w_dock addSubview:homeBtn];

    w_dock.alpha = w_fullscreen ? 0.0 : 1.0;
    [w_canvas addSubview:w_dock];

    w_exitButton = makeDockButton(@"arrow.down.right.and.arrow.up.left", @"exitFullscreen", dockX + inset, 8.0, btnSize);
    w_exitButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    w_exitButton.layer.cornerRadius = btnSize * 0.5;
    w_exitButton.alpha = w_fullscreen ? 0.75 : 0.0;
    [w_canvas addSubview:w_exitButton];
}

static void setupDivider(void)
{
    [w_divider removeFromSuperview];
    w_divider = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CPVN_DIVIDER_WIDTH, w_canvas.bounds.size.height)];
    w_divider.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.95];

    UIView *pill = [[UIView alloc] initWithFrame:CGRectMake((CPVN_DIVIDER_WIDTH - 4.0) * 0.5, 0, 4.0, 44.0)];
    pill.center = CGPointMake(CPVN_DIVIDER_WIDTH * 0.5, w_canvas.bounds.size.height * 0.5);
    pill.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    pill.backgroundColor = [UIColor colorWithWhite:0.85 alpha:0.75];
    pill.layer.cornerRadius = 2.0;
    [w_divider addSubview:pill];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:CPVNWindowTarget() action:NSSelectorFromString(@"handleDividerPan:")];
    [w_divider addGestureRecognizer:pan];

    UITapGestureRecognizer *swapTap = [[UITapGestureRecognizer alloc] initWithTarget:CPVNWindowTarget() action:NSSelectorFromString(@"swapPanes")];
    swapTap.numberOfTapsRequired = 2;
    [w_divider addGestureRecognizer:swapTap];

    w_divider.hidden = YES;
    [w_canvas addSubview:w_divider];
}

static void setupTapToExitFullscreen(void)
{
    if (w_testMode)
    {
        return;
    }
    @try
    {
        w_tap = [[UITapGestureRecognizer alloc] initWithTarget:CPVNWindowTarget() action:NSSelectorFromString(@"exitFullscreen")];
        w_tap.numberOfTapsRequired = 2;
        id manager = objcInvoke(objc_getClass("_UISystemGestureManager"), @"sharedInstance");
        id config = RESPONDS(w_root, @"displayConfiguration") ? objcInvoke(w_root, @"displayConfiguration") : nil;
        id identity = RESPONDS(config, @"identity") ? objcInvoke(config, @"identity") : nil;
        if (identity && RESPONDS(manager, @"addGestureRecognizer:toDisplayWithIdentity:"))
        {
            objcInvoke_2(manager, @"addGestureRecognizer:toDisplayWithIdentity:", w_tap, identity);
            w_gestureIdentity = identity;

            w_showTap = [[UITapGestureRecognizer alloc] initWithTarget:CPVNWindowTarget() action:NSSelectorFromString(@"showControls")];
            w_showTap.numberOfTapsRequired = 1;
            w_showTap.cancelsTouchesInView = NO;
            w_showTap.delaysTouchesBegan = NO;
            w_showTap.delaysTouchesEnded = NO;
            objcInvoke_2(manager, @"addGestureRecognizer:toDisplayWithIdentity:", w_showTap, identity);
        }
        else
        {
            w_tap = nil;
        }
    }
    @catch (NSException *e)
    {
        w_tap = nil;
    }
}

#pragma mark - Orientation Polling

static long long currentPaneOrientation(int idx)
{
    if (!gPanes[idx].active || !gPanes[idx].appViewController)
    {
        return 0;
    }
    @try
    {
        id scene = objcInvoke(objcInvoke(gPanes[idx].appViewController, @"sceneHandle"), @"sceneIfExists");
        id clientSettings = RESPONDS(scene, @"clientSettings") ? objcInvoke(scene, @"clientSettings") : nil;
        if (RESPONDS(clientSettings, @"interfaceOrientation"))
        {
            return objcInvokeT(clientSettings, @"interfaceOrientation", long long);
        }
    }
    @catch (NSException *e) {}
    return 0;
}

static void stopOrientationPolling(void)
{
    if (w_pollTimer)
    {
        dispatch_source_cancel(w_pollTimer);
        w_pollTimer = nil;
    }
}

static void startOrientationPolling(void)
{
    stopOrientationPolling();
    w_pollTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(w_pollTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), (uint64_t)(0.25 * NSEC_PER_SEC), (uint64_t)(0.05 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(w_pollTimer, CPVN_HEAP(^{
        if (!w_active || w_dismissing)
        {
            return;
        }
        int paneCount = w_isSplit ? 2 : 1;
        for (int i = 0; i < paneCount; i++)
        {
            if (!gPanes[i].active) continue;
            long long actual = currentPaneOrientation(i);
            BOOL wantLandscape = UIInterfaceOrientationIsLandscape((UIInterfaceOrientation)gPanes[i].desiredOrientation);
            if (actual >= 1 && actual <= 4 && wantLandscape && UIInterfaceOrientationIsLandscape((UIInterfaceOrientation)actual))
            {
                gPanes[i].reassertCount = 0;
            }
            if (actual >= 1 && actual <= 4 && wantLandscape && UIInterfaceOrientationIsPortrait((UIInterfaceOrientation)actual)
                && gPanes[i].reassertCount < 6 && CFAbsoluteTimeGetCurrent() - gPanes[i].lastReassert >= 0.85)
            {
                gPanes[i].reassertCount++;
                gPanes[i].lastReassert = CFAbsoluteTimeGetCurrent();
                [DistCenter() postNotificationName:CPVN_ORIENTATION_NOTIFICATION object:gPanes[i].bundleID userInfo:@{@"orientation": @(gPanes[i].desiredOrientation)}];
                applySceneOrientation(i, gPanes[i].desiredOrientation);
            }
            if (actual >= 1 && actual <= 4 && actual != gPanes[i].orientation)
            {
                gPanes[i].orientation = (int)actual;
                layoutAllPanes(NO);
            }
        }
    }));
    dispatch_resume(w_pollTimer);
}

static void resetWindowState(void)
{
    stopOrientationPolling();
    CPVNSpeedBubbleDetach();
    CPVNQROverlayHide();
    for (int i = 0; i < 2; i++)
    {
        if (gPanes[i].appViewController)
        {
            retirePaneController(i);
        }
        clearPaneRefs(i);
    }
    rebuildStrongPaneObjects();
    [w_root setHidden:YES];
    w_root = nil;
    w_canvas = nil;
    w_wallpaperView = nil;
    w_dock = nil;
    w_exitButton = nil;
    w_divider = nil;
    w_sessionStatus = nil;
    w_tap = nil;
    w_showTap = nil;
    w_gestureIdentity = nil;
    w_isSplit = NO;
    w_fullscreen = NO;
    w_active = NO;
    w_dismissing = NO;
}

#pragma mark - Public Launch / Dismiss

static void commonWindowSetup(BOOL forceTestMode)
{
    w_testMode = forceTestMode || CPVNTestOnMainScreen();
    w_observers = [NSMutableArray array];
    w_fullscreen = NO;
    w_dismissing = NO;
    w_splitRatio = CPVNSplitRatio();

    @try
    {
        w_sessionStatus = CPVNAllocInit0(objc_getClass("CARSessionStatus"), @"initForCarPlayShell");
    }
    @catch (NSException *e) {}

    createRootWindow();
    setupWallpaper();
    setupDock();
    setupDivider();
}

static void finishWindowLaunch(void)
{
    w_active = YES;
    layoutAllPanes(YES);

    if (CPVNSpeedBubbleEnabled())
    {
        @try
        {
            CPVNSpeedBubbleAttachToView(w_canvas);
        }
        @catch (NSException *e)
        {
            CPVNLog(@"SpeedBubble attach failed: %@", e);
        }
    }

    w_root.alpha = 0.0;
    w_root.hidden = NO;
    if (!w_testMode)
    {
        CPVNSetScreenBlanked(0);
    }
    [UIView animateWithDuration:0.35 animations:CPVN_HEAP(^{
        w_root.alpha = 1.0;
    })];

    id observer = [DistCenter() addObserverForName:CPVN_PREFS_CHANGED_NOTIF object:nil queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        if (!w_active || w_dismissing)
        {
            return;
        }
        CPVNPrefsReload();
        setupWallpaper();
        setupDock();
        if (CPVNSpeedBubbleEnabled())
        {
            @try
            {
                CPVNSpeedBubbleAttachToView(w_canvas);
            }
            @catch (NSException *e)
            {
                CPVNLog(@"SpeedBubble re-attach failed: %@", e);
            }
        }
        else
        {
            CPVNSpeedBubbleDetach();
        }
        layoutAllPanes(NO);
    })];
    [w_observers addObject:observer];

    setupTapToExitFullscreen();
    startOrientationPolling();
    CPVNLogImmediate(@"finishWindowLaunch complete (testMode=%d, isSplit=%d, rootHidden=%d)", w_testMode, w_isSplit, w_root.hidden);
}

void CPVNWindowLaunchSingle(NSString *bundleID, BOOL forceTestMode)
{
    if (!bundleID || bundleID.length == 0)
    {
        return;
    }
    CPVNPrefsReload();
    w_isSplit = NO;
    @try
    {
        commonWindowSetup(forceTestMode);
        launchPaneAtIndex(0, bundleID, UIInterfaceOrientationLandscapeRight);
        w_fullscreen = CPVNStartFullscreen();
        finishWindowLaunch();
        if (w_fullscreen)
        {
            showExitButtonBriefly();
        }
        CPVNLogImmediate(@"Single launch ready: %@ (testMode=%d)", bundleID, w_testMode);
    }
    @catch (NSException *e)
    {
        [gCPVNLockAssertions removeObject:bundleID];
        resetWindowState();
        @throw;
    }
}

void CPVNWindowLaunchSplit(NSString *leftBundleID, NSString *rightBundleID, BOOL forceTestMode)
{
    if (!leftBundleID || leftBundleID.length == 0)
    {
        return;
    }
    if (!rightBundleID || rightBundleID.length == 0 || [rightBundleID isEqualToString:leftBundleID])
    {
        CPVNWindowLaunchSingle(leftBundleID, forceTestMode);
        return;
    }
    CPVNPrefsReload();
    w_isSplit = YES;
    @try
    {
        commonWindowSetup(forceTestMode);
        launchPaneAtIndex(0, leftBundleID, UIInterfaceOrientationPortrait);
        launchPaneAtIndex(1, rightBundleID, UIInterfaceOrientationPortrait);
        finishWindowLaunch();
        CPVNLogImmediate(@"Split launch ready: %@ | %@ (testMode=%d)", leftBundleID, rightBundleID, w_testMode);
    }
    @catch (NSException *e)
    {
        [gCPVNLockAssertions removeObject:leftBundleID];
        [gCPVNLockAssertions removeObject:rightBundleID];
        resetWindowState();
        @throw;
    }
}

void CPVNWindowDismiss(void)
{
    if (!w_active || w_dismissing)
    {
        return;
    }
    w_dismissing = YES;
    stopOrientationPolling();
    CPVNSpeedBubbleDetach();
    CPVNQROverlayHide();

    for (id observer in w_observers)
    {
        [DistCenter() removeObserver:observer];
    }
    [w_observers removeAllObjects];

    @try
    {
        if (w_tap && w_gestureIdentity)
        {
            id manager = objcInvoke(objc_getClass("_UISystemGestureManager"), @"sharedInstance");
            objcInvoke_2(manager, @"removeGestureRecognizer:fromDisplayWithIdentity:", w_tap, w_gestureIdentity);
            if (w_showTap)
            {
                objcInvoke_2(manager, @"removeGestureRecognizer:fromDisplayWithIdentity:", w_showTap, w_gestureIdentity);
            }
        }
    }
    @catch (NSException *e) {}

    void (^cleanup)(void) = CPVN_HEAP(^{
        cleanupPane(0, YES);
        cleanupPane(1, YES);

        id sharedApp = [UIApplication sharedApplication];
        if (!w_testMode && RESPONDS(sharedApp, @"isLocked") && objcInvokeT(sharedApp, @"isLocked", BOOL))
        {
            void *getBacklight = dlsym(RTLD_DEFAULT, "BKSHIDServicesGetBacklightFactor");
            if (getBacklight && ((float (*)(void))getBacklight)() < 0.2f)
            {
                CPVNSetScreenBlanked(1);
            }
        }
        resetWindowState();
    });

    [UIView animateWithDuration:0.3 animations:CPVN_HEAP(^{
        w_root.alpha = 0.0;
    }) completion:CPVN_HEAP(^(BOOL finished) {
        cleanup();
    })];
}
