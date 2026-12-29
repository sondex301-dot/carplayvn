// Injected into SpringBoard. Hosts single/split-screen apps on CarPlay, keeps them running
// when iPhone locks, plays greeting on CarPlay connect, and serves installed app list to Settings.
#import "common.h"
#import <substrate.h>

NSMutableArray<NSString *> *gCPVNLockAssertions = nil;

static int (*orig_BKSDisplayServicesSetScreenBlanked)(int) = NULL;
static BOOL gCarPlayWasConnected = NO;
static NSString *gActiveSingleBundleID = nil;
static BOOL gActiveWasSplit = NO;

int CPVNSetScreenBlanked(int blanked)
{
    if (orig_BKSDisplayServicesSetScreenBlanked)
    {
        return orig_BKSDisplayServicesSetScreenBlanked(blanked);
    }
    void *fn = dlsym(RTLD_DEFAULT, "BKSDisplayServicesSetScreenBlanked");
    return fn ? ((int (*)(int))fn)(blanked) : 0;
}

static NSString *bundleIDForScene(id scene)
{
    @try
    {
        id client = RESPONDS(scene, @"client") ? objcInvoke(scene, @"client") : nil;
        id process = RESPONDS(client, @"process") ? objcInvoke(client, @"process") : nil;
        if (RESPONDS(process, @"bundleIdentifier"))
        {
            return objcInvoke(process, @"bundleIdentifier");
        }
        id clientProcess = RESPONDS(scene, @"clientProcess") ? objcInvoke(scene, @"clientProcess") : nil;
        if (RESPONDS(clientProcess, @"bundleIdentifier"))
        {
            return objcInvoke(clientProcess, @"bundleIdentifier");
        }
    }
    @catch (NSException *e) {}
    return nil;
}

#pragma mark - Launching

static void postLaunchResult(NSString *status, NSString *message, NSString *mode, NSString *leftID, NSString *rightID)
{
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[@"status"] = status ?: @"error";
    if (message) info[@"message"] = message;
    if (mode)    info[@"mode"] = mode;
    if (leftID)  info[@"left"] = leftID;
    if (rightID) info[@"right"] = rightID;
    [DistCenter() postNotificationName:CPVN_LAUNCH_RESULT_NOTIF object:nil userInfo:info];
}

static BOOL isAppInstalled(NSString *bundleID)
{
    if (!bundleID || bundleID.length == 0)
    {
        return NO;
    }
    @try
    {
        id controller = objcInvoke(objc_getClass("SBApplicationController"), @"sharedInstance");
        id app = controller ? objcInvoke_1(controller, @"applicationWithBundleIdentifier:", bundleID) : nil;
        return (app != nil);
    }
    @catch (NSException *e)
    {
        return NO;
    }
}

static void doLaunchSingle(NSString *identifier, BOOL forceTestMode)
{
    CPVNPrefsReload();
    BOOL effectiveTest = forceTestMode || CPVNTestOnMainScreen();
    if (!effectiveTest && !CPVNIsCarPlayDisplayAvailable())
    {
        CPVNLog(@"CarPlay not connected - ignoring single launch for %@ (%@)", identifier, CPVNCarPlayDisplayDebugSummary());
        postLaunchResult(@"no_carplay",
                         CPVN_L(@"iPhone chưa kết nối màn hình CarPlay. Bạn có muốn bật Chế độ thử nghiệm để mở xoay ngang ngay trên iPhone không?",
                                @"iPhone is not connected to a CarPlay display. Enable Test Mode to preview it on the iPhone screen?"),
                         @"single", identifier, nil);
        return;
    }
    if (!isAppInstalled(identifier))
    {
        NSString *msg = [NSString stringWithFormat:CPVN_L(@"Ứng dụng %@ chưa được cài trên iPhone.", @"App %@ is not installed on this iPhone."), identifier];
        CPVNLog(@"Missing app for single launch: %@", identifier);
        postLaunchResult(@"missing_app", msg, @"single", identifier, nil);
        return;
    }
    @try
    {
        CPVNLogImmediate(@"Launching single %@ (forceTest=%d, prefTest=%d, %@)", identifier, forceTestMode, CPVNTestOnMainScreen(), CPVNCarPlayDisplayDebugSummary());
        gActiveSingleBundleID = [identifier copy];
        gActiveWasSplit = NO;
        CPVNWindowLaunchSingle(identifier, forceTestMode);
        postLaunchResult(@"ok", nil, @"single", identifier, nil);
    }
    @catch (NSException *e)
    {
        CPVNLogImmediate(@"Single launch failed for %@: %@", identifier, e);
        [gCPVNLockAssertions removeObject:identifier];
        gActiveSingleBundleID = nil;
        postLaunchResult(@"error", e.reason ?: e.name, @"single", identifier, nil);
    }
}

static void launchAppOnCarplay(NSString *identifier, BOOL forceTestMode)
{
    if (!identifier || identifier.length == 0)
    {
        return;
    }
    if (CPVNWindowIsActive())
    {
        BOOL isSame = (!gActiveWasSplit && gActiveSingleBundleID && [gActiveSingleBundleID isEqualToString:identifier]);
        CPVNWindowDismiss();
        gActiveSingleBundleID = nil;
        gActiveWasSplit = NO;
        if (!isSame)
        {
            NSString *nextID = [identifier copy];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), CPVN_HEAP(^{
                doLaunchSingle(nextID, forceTestMode);
            }));
        }
        return;
    }
    doLaunchSingle(identifier, forceTestMode);
}

static void doLaunchSplit(NSString *leftID, NSString *rightID, BOOL forceTestMode)
{
    CPVNPrefsReload();
    BOOL effectiveTest = forceTestMode || CPVNTestOnMainScreen();
    if (!effectiveTest && !CPVNIsCarPlayDisplayAvailable())
    {
        CPVNLog(@"CarPlay not connected - ignoring split launch (%@)", CPVNCarPlayDisplayDebugSummary());
        postLaunchResult(@"no_carplay",
                         CPVN_L(@"iPhone chưa kết nối màn hình CarPlay. Bạn có muốn bật Chế độ thử nghiệm để mở chia đôi màn hình ngay trên iPhone không?",
                                @"iPhone is not connected to a CarPlay display. Enable Test Mode to preview Split Screen on the iPhone screen?"),
                         @"split", leftID, rightID);
        return;
    }
    if (!isAppInstalled(leftID))
    {
        NSString *msg = [NSString stringWithFormat:CPVN_L(@"Ứng dụng %@ chưa được cài trên iPhone. Hãy chọn lại ứng dụng trong mục Chia đôi màn hình.", @"App %@ is not installed on this iPhone. Please pick another app in Split Screen settings."), leftID];
        CPVNLog(@"Missing left app for split launch: %@", leftID);
        postLaunchResult(@"missing_app", msg, @"split", leftID, rightID);
        return;
    }
    if (!isAppInstalled(rightID))
    {
        NSString *msg = [NSString stringWithFormat:CPVN_L(@"Ứng dụng %@ chưa được cài trên iPhone. Hãy chọn lại ứng dụng trong mục Chia đôi màn hình.", @"App %@ is not installed on this iPhone. Please pick another app in Split Screen settings."), rightID];
        CPVNLog(@"Missing right app for split launch: %@", rightID);
        postLaunchResult(@"missing_app", msg, @"split", leftID, rightID);
        return;
    }
    @try
    {
        CPVNLogImmediate(@"Launching split %@ | %@ (forceTest=%d, prefTest=%d, %@)", leftID, rightID, forceTestMode, CPVNTestOnMainScreen(), CPVNCarPlayDisplayDebugSummary());
        gActiveSingleBundleID = nil;
        gActiveWasSplit = YES;
        CPVNWindowLaunchSplit(leftID, rightID, forceTestMode);
        postLaunchResult(@"ok", nil, @"split", leftID, rightID);
    }
    @catch (NSException *e)
    {
        CPVNLogImmediate(@"Split launch failed (%@ | %@): %@", leftID, rightID, e);
        [gCPVNLockAssertions removeObject:leftID];
        [gCPVNLockAssertions removeObject:rightID];
        gActiveWasSplit = NO;
        postLaunchResult(@"error", e.reason ?: e.name, @"split", leftID, rightID);
    }
}

static void launchSplitOnCarplay(NSString *leftID, NSString *rightID, BOOL forceTestMode)
{
    if (!leftID || leftID.length == 0)
    {
        return;
    }
    if (!rightID || rightID.length == 0 || [rightID isEqualToString:leftID])
    {
        launchAppOnCarplay(leftID, forceTestMode);
        return;
    }
    if (CPVNWindowIsActive())
    {
        CPVNWindowDismiss();
        gActiveSingleBundleID = nil;
        gActiveWasSplit = NO;
        NSString *l = [leftID copy];
        NSString *r = [rightID copy];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), CPVN_HEAP(^{
            doLaunchSplit(l, r, forceTestMode);
        }));
        return;
    }
    doLaunchSplit(leftID, rightID, forceTestMode);
}

static void sendInstalledAppListToPreferences(void)
{
    @try
    {
        id appController = objcInvoke(objc_getClass("SBApplicationController"), @"sharedInstance");
        NSMutableArray *appList = [[NSMutableArray alloc] init];
        for (id app in objcInvoke(appController, @"allInstalledApplications"))
        {
            NSString *identifier = objcInvoke(app, @"bundleIdentifier");
            if (!identifier)
            {
                continue;
            }
            NSString *bundleType = RESPONDS(app, @"bundleType") ? objcInvoke(app, @"bundleType") : nil;
            if (![bundleType isEqualToString:@"User"] && [identifier hasPrefix:@"com.apple."])
            {
                continue;
            }
            NSData *iconData = [NSData data];
            @try
            {
                UIImage *icon = ((id (*)(id, SEL, id, int, CGFloat))objc_msgSend)([UIImage class], NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:"), identifier, 0, [UIScreen mainScreen].scale);
                if (icon)
                {
                    iconData = UIImagePNGRepresentation(icon) ?: [NSData data];
                }
            }
            @catch (NSException *e) {}

            NSString *name = RESPONDS(app, @"displayName") ? objcInvoke(app, @"displayName") : identifier;
            [appList addObject:@{
                @"name": name ?: identifier,
                @"bundleID": identifier,
                @"iconImage": iconData
            }];
        }
        BOOL connected = CPVNIsCarPlayDisplayAvailable();
        [DistCenter() postNotification:[NSNotification notificationWithName:CPVN_APP_DATA_NOTIF
                                                                    object:kCPVNAppDataReceiving
                                                                  userInfo:@{
                                                                      @"appList": appList,
                                                                      @"carPlayConnected": @(connected)
                                                                  }]];
        CPVNLog(@"Sent %lu apps to Preferences (carPlayConnected=%d, %@)", (unsigned long)appList.count, connected, CPVNCarPlayDisplayDebugSummary());
    }
    @catch (NSException *e)
    {
        CPVNLog(@"sendInstalledAppListToPreferences failed: %@", e);
    }
}

#pragma mark - Keep Hosted Apps Alive While Locked

static BOOL (*orig_shouldBeBackgroundUnderLock)(id, SEL, id, id);
static BOOL hook_shouldBeBackgroundUnderLock(id self, SEL _cmd, id scene, id settings)
{
    BOOL shouldBg = orig_shouldBeBackgroundUnderLock(self, _cmd, scene, settings);
    if (shouldBg)
    {
        NSString *bundleID = bundleIDForScene(scene);
        if (bundleID && [gCPVNLockAssertions containsObject:bundleID])
        {
            return NO;
        }
    }
    return shouldBg;
}

static BOOL settingsAreBackground(id settings)
{
    if (RESPONDS(settings, @"isForeground"))
    {
        return objcInvokeT(settings, @"isForeground", BOOL) == NO;
    }
    return NO;
}

static void (*orig_updateSettings3)(id, SEL, id, id, id);
static void hook_updateSettings3(id self, SEL _cmd, id settings, id context, id completion)
{
    if (gCPVNLockAssertions.count == 0)
    {
        return orig_updateSettings3(self, _cmd, settings, context, completion);
    }
    NSString *bundleID = bundleIDForScene(self);
    if (bundleID && [gCPVNLockAssertions containsObject:bundleID] && settingsAreBackground(settings))
    {
        return;
    }
    orig_updateSettings3(self, _cmd, settings, context, completion);
}

static void (*orig_updateSettings2)(id, SEL, id, id);
static void hook_updateSettings2(id self, SEL _cmd, id settings, id context)
{
    if (gCPVNLockAssertions.count == 0)
    {
        return orig_updateSettings2(self, _cmd, settings, context);
    }
    NSString *bundleID = bundleIDForScene(self);
    if (bundleID && [gCPVNLockAssertions containsObject:bundleID] && settingsAreBackground(settings))
    {
        return;
    }
    orig_updateSettings2(self, _cmd, settings, context);
}

static int hook_BKSDisplayServicesSetScreenBlanked(int blanked)
{
    if (blanked == 1 && CPVNWindowIsActive() && !CPVNWindowIsTestMode())
    {
        orig_BKSDisplayServicesSetScreenBlanked(1);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), CPVN_HEAP(^{
            orig_BKSDisplayServicesSetScreenBlanked(0);
        }));
        return 0;
    }
    return orig_BKSDisplayServicesSetScreenBlanked(blanked);
}

#pragma mark - Scene View Fixes & Vietnamese Placeholder

static void (*orig_updateReferenceSize)(id, SEL, CGSize, long long);
static void hook_updateReferenceSize(id self, SEL _cmd, CGSize size, long long orientation)
{
    if (orientation > 4)
    {
        orientation = UIInterfaceOrientationLandscapeRight;
    }
    orig_updateReferenceSize(self, _cmd, size, orientation);
}

static void (*orig_updateContentViewInterfaceOrientation)(id, SEL, long long);
static void hook_updateContentViewInterfaceOrientation(id self, SEL _cmd, long long orientation)
{
    if (CPVNWindowIsActive())
    {
        long long deviceOrient = [[UIDevice currentDevice] orientation];
        if (deviceOrient >= 1 && deviceOrient <= 4)
        {
            orientation = deviceOrient;
        }
    }
    orig_updateContentViewInterfaceOrientation(self, _cmd, orientation);
}

static BOOL isMainScreenCounterpartToHostedApp(id sceneView)
{
    if (!CPVNWindowIsActive() || CPVNWindowIsTestMode() || !sceneView)
    {
        return NO;
    }
    @try
    {
        id handle = objcInvoke(sceneView, @"sceneHandle");
        id hostedSceneView = nil;
        if (CPVNWindowHasSceneHandle(handle, &hostedSceneView))
        {
            return hostedSceneView && ![sceneView isEqual:hostedSceneView];
        }
    }
    @catch (NSException *e) {}
    return NO;
}

static char kPlaceholderKey;

static void cpvn_drawCarplayPlaceholder(id self, SEL _cmd)
{
    @try
    {
        UIView *backgroundView = objcInvoke(self, @"backgroundView");
        if (!backgroundView)
        {
            return;
        }
        if (!objc_getAssociatedObject(backgroundView, &kPlaceholderKey))
        {
            UILabel *label = [[UILabel alloc] initWithFrame:backgroundView.bounds];
            label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            label.text = CPVN_L(@"Đang chạy trên màn hình CarPlay", @"Running on CarPlay");
            label.textAlignment = NSTextAlignmentCenter;
            label.textColor = [UIColor whiteColor];
            label.font = [UIFont systemFontOfSize:22 weight:UIFontWeightSemibold];
            label.numberOfLines = 2;
            [backgroundView addSubview:label];
            objc_setAssociatedObject(backgroundView, &kPlaceholderKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (RESPONDS(backgroundView, @"setWallpaperStyle:"))
        {
            ((void (*)(id, SEL, long long))objc_msgSend)(backgroundView, NSSelectorFromString(@"setWallpaperStyle:"), 18);
        }
        id animationFactory = objcInvoke(objc_getClass("SBApplicationSceneView"), @"defaultDisplayModeAnimationFactory");
        ((void (*)(id, SEL, long long, id, id))objc_msgSend)(self, NSSelectorFromString(@"setDisplayMode:animationFactory:completion:"), 1, animationFactory, nil);
    }
    @catch (NSException *e)
    {
        CPVNLog(@"cpvn_drawCarplayPlaceholder failed: %@", e);
    }
}

static void (*orig_setDisplayMode)(id, SEL, long long, id, id);
static void hook_setDisplayMode(id self, SEL _cmd, long long mode, id factory, id completion)
{
    if (mode == 4 && isMainScreenCounterpartToHostedApp(self))
    {
        mode = 1;
    }
    orig_setDisplayMode(self, _cmd, mode, factory, completion);
}

#pragma mark - Connection Events & Observers

static void handleCarPlayConnectionChanged(void)
{
    dispatch_async(dispatch_get_main_queue(), CPVN_HEAP(^{
        BOOL connected = CPVNIsCarPlayDisplayAvailable();
        if (connected && !gCarPlayWasConnected)
        {
            CPVNLog(@"CarPlay connected - scheduling greeting");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), CPVN_HEAP(^{
                CPVNPlayCarPlayGreeting();
            }));
        }
        else if (!connected && gCarPlayWasConnected)
        {
            CPVNLog(@"CarPlay disconnected - dismissing window");
            if (CPVNWindowIsActive() && !CPVNWindowIsTestMode())
            {
                CPVNWindowDismiss();
                gActiveSingleBundleID = nil;
                gActiveWasSplit = NO;
            }
        }
        gCarPlayWasConnected = connected;
    }));
}

void CPVNInitSpringBoardHooks(void)
{
    gCPVNLockAssertions = [[NSMutableArray alloc] init];
    gCarPlayWasConnected = CPVNIsCarPlayDisplayAvailable();

    CPVNHookInstance(objc_getClass("SBSuspendedUnderLockManager"), @"_shouldBeBackgroundUnderLockForScene:withSettings:", (void *)hook_shouldBeBackgroundUnderLock, (void **)&orig_shouldBeBackgroundUnderLock);
    CPVNHookInstance(objc_getClass("FBScene"), @"updateSettings:withTransitionContext:completion:", (void *)hook_updateSettings3, (void **)&orig_updateSettings3);
    CPVNHookInstance(objc_getClass("FBScene"), @"updateSettings:withTransitionContext:", (void *)hook_updateSettings2, (void **)&orig_updateSettings2);
    CPVNHookInstance(objc_getClass("SBSceneView"), @"_updateReferenceSize:andOrientation:", (void *)hook_updateReferenceSize, (void **)&orig_updateReferenceSize);
    CPVNHookInstance(objc_getClass("SBMainSwitcherViewController"), @"_updateContentViewInterfaceOrientation:", (void *)hook_updateContentViewInterfaceOrientation, (void **)&orig_updateContentViewInterfaceOrientation);

    Class sceneViewClass = objc_getClass("SBDeviceApplicationSceneView");
    if (sceneViewClass)
    {
        class_addMethod(sceneViewClass, NSSelectorFromString(@"cpvn_drawCarplayPlaceholder"), (IMP)cpvn_drawCarplayPlaceholder, "v@:");
        CPVNHookInstance(sceneViewClass, @"setDisplayMode:animationFactory:completion:", (void *)hook_setDisplayMode, (void **)&orig_setDisplayMode);
    }

    void *blankFn = dlsym(RTLD_DEFAULT, "BKSDisplayServicesSetScreenBlanked");
    if (blankFn)
    {
        MSHookFunction(blankFn, (void *)hook_BKSDisplayServicesSetScreenBlanked, (void **)&orig_BKSDisplayServicesSetScreenBlanked);
        CPVNLog(@"HOOK OK BKSDisplayServicesSetScreenBlanked");
    }

    [DistCenter() addObserverForName:CPVN_PREFS_SYNC_NOTIF object:nil queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        NSDictionary *prefs = note.userInfo[@"prefs"];
        if ([prefs isKindOfClass:[NSDictionary class]])
        {
            CPVNPrefsApplyDictionary(prefs, YES);
            CPVNLog(@"Synced prefs from Settings (testMode=%d, left=%@, right=%@)",
                    CPVNTestOnMainScreen(), CPVNSplitLeftApp(), CPVNSplitRightApp());
        }
    })];

    [DistCenter() addObserverForName:CPVN_LOG_RELAY_NOTIF object:nil queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        NSString *proc = note.userInfo[@"process"] ?: @"CarPlay";
        NSString *line = note.userInfo[@"line"];
        if ([line isKindOfClass:[NSString class]])
        {
            CPVNWriteLogForProcess(proc, line);
        }
    })];

    [DistCenter() addObserverForName:CPVN_LAUNCH_NOTIFICATION object:nil queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        NSString *identifier = note.userInfo[@"identifier"];
        BOOL forceTest = [note.userInfo[@"testMode"] boolValue];
        launchAppOnCarplay(identifier, forceTest);
    })];

    [DistCenter() addObserverForName:CPVN_LAUNCH_SPLIT_NOTIFICATION object:nil queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        NSString *leftID = note.userInfo[@"left"];
        NSString *rightID = note.userInfo[@"right"];
        BOOL forceTest = [note.userInfo[@"testMode"] boolValue];
        launchSplitOnCarplay(leftID, rightID, forceTest);
    })];

    [DistCenter() addObserverForName:CPVN_APP_DATA_NOTIF object:kCPVNAppDataRequesting queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        sendInstalledAppListToPreferences();
    })];

    [DistCenter() addObserverForName:CPVN_GREETING_TEST_NOTIF object:nil queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        CPVNPlayCarPlayGreeting();
    })];

    [DistCenter() addObserverForName:CPVN_TOGGLE_QR_NOTIF object:nil queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        CPVNWindowToggleQR();
    })];

    [[NSNotificationCenter defaultCenter] addObserverForName:@"CarPlayIsConnectedDidChange" object:nil queue:nil usingBlock:CPVN_HEAP(^(NSNotification *note) {
        handleCarPlayConnectionChanged();
    })];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)), dispatch_get_main_queue(), CPVN_HEAP(^{
        CPVNDumpDiagnostics(@"SpringBoard");
    }));
}
