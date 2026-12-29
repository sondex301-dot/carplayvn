// CarPlayVN - iOS 15.0+ Dopamine Rootless CarPlay Enhancement Tweak
// Based on CarPlayEnable (Ethan Arbuckle) & CarScreen+ (Apache License 2.0)
#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <Block.h>

// Copy stack blocks to heap so arm64e pointer auth (if run on A12+) signs isa cleanly.
#define CPVN_HEAP(...) ((__bridge_transfer id)_Block_copy((__bridge const void *)(__VA_ARGS__)))

#ifdef __cplusplus
#define CPVN_EXTERN extern "C"
#else
#define CPVN_EXTERN extern
#endif

// ---- Paths ----
#define CPVN_VERSION @"1.0.3"
#define CPVN_LOG_DIR @"/var/mobile/Library/Logs/CarPlayVN"
#define CPVN_ASSETS_DIR @"/var/mobile/Documents/CarPlayVN"
#define CPVN_PREFS_DOMAIN @"com.carplayvn.preferences"
#define CPVN_PREFS_PLIST @"/var/mobile/Library/Preferences/com.carplayvn.preferences.plist"
#define CPVN_PREFS_FALLBACK_PLIST @"/var/mobile/Documents/CarPlayVN/preferences.plist"

// ---- Distributed Notifications ----
#define CPVN_LAUNCH_NOTIFICATION       @"com.carplayvn.launch"
#define CPVN_LAUNCH_SPLIT_NOTIFICATION @"com.carplayvn.launchSplit"
#define CPVN_LAUNCH_RESULT_NOTIF       @"com.carplayvn.launch.result"
#define CPVN_ORIENTATION_NOTIFICATION  @"com.carplayvn.orientation"
#define CPVN_PREFS_CHANGED_NOTIF       @"com.carplayvn.preferences.changed"
#define CPVN_PREFS_SYNC_NOTIF          @"com.carplayvn.preferences.sync"
#define CPVN_APP_DATA_NOTIF            @"com.carplayvn.prefs.app_data"
#define CPVN_GREETING_TEST_NOTIF       @"com.carplayvn.greeting.test"
#define CPVN_TOGGLE_QR_NOTIF           @"com.carplayvn.qr.toggle"
#define CPVN_LOG_RELAY_NOTIF           @"com.carplayvn.log.relay"

#define kCPVNAppDataRequesting @"Requesting"
#define kCPVNAppDataReceiving  @"Receiving"
#define kCPVNPrefsAppLibrary   @"appLibrary"
#define kCPVNPrefsDockAlign    @"dockAlignment"
#define kCPVNPrefsIconLayout   @"iconLayout"
#define kCPVNPrefsSplitLayout  @"splitLayout"
#define kCPVNPrefsSpeedBubble  @"speedBubble"

#define CPVN_DOCK_WIDTH 46.0

// ---- Localization (Vietnamese default; English if device language is English) ----
static inline BOOL CPVNIsEnglish(void)
{
    static int cached = -1;
    if (cached < 0)
    {
        NSString *lang = [[NSLocale preferredLanguages] firstObject];
        cached = (lang && [lang hasPrefix:@"en"]) ? 1 : 0;
    }
    return cached == 1;
}
#define CPVN_L(vi, en) (CPVNIsEnglish() ? (en) : (vi))

// ---- Logging & Hooking Helpers (Utilities.m) ----
CPVN_EXTERN void CPVNLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
CPVN_EXTERN void CPVNLogImmediate(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
CPVN_EXTERN void CPVNWriteLogForProcess(NSString *processName, NSString *line);
CPVN_EXTERN void CPVNDumpDiagnostics(NSString *processTag);
CPVN_EXTERN BOOL CPVNHookInstance(Class cls, NSString *selector, void *replacement, void **original);
CPVN_EXTERN BOOL CPVNHookClassMethod(Class cls, NSString *selector, void *replacement, void **original);
CPVN_EXTERN Class CPVNFirstClass(NSArray<NSString *> *names);
CPVN_EXTERN void CPVNAddMethod(Class cls, NSString *selector, void *imp, const char *types);

// ---- Dynamic Message Helpers ----
#define getIvar(object, ivar) [object valueForKey:ivar]
#define setIvar(object, ivar, value) [object setValue:value forKey:ivar]
#define RESPONDS(obj, sel) ((obj) != nil && [(id)(obj) respondsToSelector:NSSelectorFromString(sel)])

#define objcInvokeT(a, b, t) ((t (*)(id, SEL))objc_msgSend)(a, NSSelectorFromString(b))
#define objcInvoke(a, b) objcInvokeT(a, b, id)
#define objcInvoke_1(a, b, c) ((id (*)(id, SEL, typeof(c)))objc_msgSend)(a, NSSelectorFromString(b), c)
#define objcInvoke_2(a, b, c, d) ((id (*)(id, SEL, typeof(c), typeof(d)))objc_msgSend)(a, NSSelectorFromString(b), c, d)
#define objcInvoke_3(a, b, c, d, e) ((id (*)(id, SEL, typeof(c), typeof(d), typeof(e)))objc_msgSend)(a, NSSelectorFromString(b), c, d, e)

// ARC-safe dynamic alloc+init helpers: keep raw void* across alloc and init so ARC never releases
// the pre-init pointer after init consumes it (prevents double-free when init returns nil or replaces self).
static inline id CPVNAllocInit0(Class cls, NSString *initSelName)
{
    SEL sel = initSelName ? NSSelectorFromString(initSelName) : NULL;
    if (!cls || !sel || ![cls instancesRespondToSelector:sel]) return nil;
    void *raw = ((void *(*)(Class, SEL))objc_msgSend)(cls, @selector(alloc));
    if (!raw) return nil;
    void *res = ((void *(*)(void *, SEL))objc_msgSend)(raw, sel);
    return (__bridge_transfer id)res;
}

static inline id CPVNAllocInit1(Class cls, NSString *initSelName, id arg1)
{
    SEL sel = initSelName ? NSSelectorFromString(initSelName) : NULL;
    if (!cls || !sel || ![cls instancesRespondToSelector:sel]) return nil;
    void *raw = ((void *(*)(Class, SEL))objc_msgSend)(cls, @selector(alloc));
    if (!raw) return nil;
    void *res = ((void *(*)(void *, SEL, id))objc_msgSend)(raw, sel, arg1);
    return (__bridge_transfer id)res;
}

static inline id CPVNAllocInit1Bool(Class cls, NSString *initSelName, id arg1, BOOL arg2)
{
    SEL sel = initSelName ? NSSelectorFromString(initSelName) : NULL;
    if (!cls || !sel || ![cls instancesRespondToSelector:sel]) return nil;
    void *raw = ((void *(*)(Class, SEL))objc_msgSend)(cls, @selector(alloc));
    if (!raw) return nil;
    void *res = ((void *(*)(void *, SEL, id, BOOL))objc_msgSend)(raw, sel, arg1, arg2);
    return (__bridge_transfer id)res;
}

static inline id CPVNAllocInit1UInt(Class cls, NSString *initSelName, NSUInteger arg1)
{
    SEL sel = initSelName ? NSSelectorFromString(initSelName) : NULL;
    if (!cls || !sel || ![cls instancesRespondToSelector:sel]) return nil;
    void *raw = ((void *(*)(Class, SEL))objc_msgSend)(cls, @selector(alloc));
    if (!raw) return nil;
    void *res = ((void *(*)(void *, SEL, NSUInteger))objc_msgSend)(raw, sel, arg1);
    return (__bridge_transfer id)res;
}

static inline id CPVNAllocInit2(Class cls, NSString *initSelName, id arg1, id arg2)
{
    SEL sel = initSelName ? NSSelectorFromString(initSelName) : NULL;
    if (!cls || !sel || ![cls instancesRespondToSelector:sel]) return nil;
    void *raw = ((void *(*)(Class, SEL))objc_msgSend)(cls, @selector(alloc));
    if (!raw) return nil;
    void *res = ((void *(*)(void *, SEL, id, id))objc_msgSend)(raw, sel, arg1, arg2);
    return (__bridge_transfer id)res;
}

#define assertGotExpectedObject(obj, type) \
    if (!obj || ![obj isKindOfClass:NSClassFromString(type)]) \
        [NSException raise:@"UnexpectedObjectException" format:@"Expected %@ but got %@", type, obj]

#define DistCenter() ((NSNotificationCenter *)[objc_getClass("NSDistributedNotificationCenter") defaultCenter])

// ---- Preference Types & Accessors (Preferences.m) ----
typedef NS_ENUM(NSInteger, CPVNDockAlignment) {
    CPVNDockAlignmentLeft = 0,
    CPVNDockAlignmentRight = 1,
    CPVNDockAlignmentAuto = 2,
};

typedef NS_ENUM(NSInteger, CPVNScaleMode) {
    CPVNScaleModeStretch = 0,
    CPVNScaleModeFill = 1,
    CPVNScaleModeVideo = 2,
    CPVNScaleModeCenterPortrait = 3,
};

CPVN_EXTERN void CPVNPrefsReload(void);
CPVN_EXTERN void CPVNPrefsSet(NSString *key, id value);
CPVN_EXTERN NSDictionary *CPVNPrefsSnapshot(void);
CPVN_EXTERN void CPVNPrefsApplyDictionary(NSDictionary *dict, BOOL persistToDisk);

CPVN_EXTERN NSArray<NSString *> *CPVNExcludedApps(void);
CPVN_EXTERN CPVNDockAlignment CPVNDockAlignmentSetting(void);
CPVN_EXTERN CPVNScaleMode CPVNScaleModeSetting(void);
CPVN_EXTERN BOOL CPVNStartFullscreen(void);
CPVN_EXTERN BOOL CPVNTestOnMainScreen(void);
CPVN_EXTERN BOOL CPVNFiveColumnGrid(void);
CPVN_EXTERN BOOL CPVNCustomWallpaperEnabled(void);

// Split-Screen
CPVN_EXTERN BOOL CPVNSplitEnabled(void);
CPVN_EXTERN CGFloat CPVNSplitRatio(void);
CPVN_EXTERN NSString *CPVNSplitLeftApp(void);
CPVN_EXTERN NSString *CPVNSplitRightApp(void);

// Speed Bubble
CPVN_EXTERN BOOL CPVNSpeedBubbleEnabled(void);
CPVN_EXTERN NSInteger CPVNSpeedLimitKmh(void);

// Audio Mixing & Greeting
CPVN_EXTERN BOOL CPVNAudioMixEnabled(void);
CPVN_EXTERN NSArray<NSString *> *CPVNAudioMixApps(void);
CPVN_EXTERN BOOL CPVNGreetingEnabled(void);
CPVN_EXTERN NSString *CPVNGreetingText(void);

// Payment QR
CPVN_EXTERN NSString *CPVNQRPayload(void);
CPVN_EXTERN NSString *CPVNQRLabel(void);

// ---- Hosted CarPlay Window (CarplayWindow.m) ----
CPVN_EXTERN void CPVNWindowLaunchSingle(NSString *bundleID, BOOL forceTestMode);
CPVN_EXTERN void CPVNWindowLaunchSplit(NSString *leftBundleID, NSString *rightBundleID, BOOL forceTestMode);
CPVN_EXTERN void CPVNWindowDismiss(void);
CPVN_EXTERN BOOL CPVNWindowIsActive(void);
CPVN_EXTERN BOOL CPVNWindowIsTestMode(void);
CPVN_EXTERN BOOL CPVNWindowHasSceneHandle(id sceneHandle, id *outSceneView);
CPVN_EXTERN void CPVNWindowToggleQR(void);
CPVN_EXTERN BOOL CPVNIsCarPlayDisplayAvailable(void);
CPVN_EXTERN NSString *CPVNCarPlayDisplayDebugSummary(void);

// ---- Overlays & Utilities ----
CPVN_EXTERN void CPVNSpeedBubbleAttachToView(UIView *parentView);
CPVN_EXTERN void CPVNSpeedBubbleDetach(void);
CPVN_EXTERN void CPVNSpeedBubbleToggle(UIView *parentView);
CPVN_EXTERN BOOL CPVNSpeedBubbleIsVisible(void);

CPVN_EXTERN void CPVNQROverlayToggleInView(UIView *parentView);
CPVN_EXTERN void CPVNQROverlayHide(void);

CPVN_EXTERN void CPVNPlayCarPlayGreeting(void);
CPVN_EXTERN void CPVNInstallAudioMixHooks(void);

// ---- SpringBoard Globals (SpringBoardHooks.m) ----
CPVN_EXTERN NSMutableArray<NSString *> *gCPVNLockAssertions;
CPVN_EXTERN int CPVNSetScreenBlanked(int blanked);
CPVN_EXTERN id CPVNGetCarplayCADisplay(void);
