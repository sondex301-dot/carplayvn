#import "common.h"

static NSDictionary *gCPVNPrefs;

void CPVNPrefsReload(void)
{
    NSDictionary *prefs = [[NSDictionary alloc] initWithContentsOfFile:CPVN_PREFS_PLIST];
    gCPVNPrefs = prefs ?: @{};
}

static id prefValue(NSString *key, id fallback)
{
    if (!gCPVNPrefs)
    {
        CPVNPrefsReload();
    }
    id val = [gCPVNPrefs objectForKey:key];
    return val ?: fallback;
}

void CPVNPrefsSet(NSString *key, id value)
{
    if (!gCPVNPrefs)
    {
        CPVNPrefsReload();
    }
    NSMutableDictionary *copy = [gCPVNPrefs mutableCopy];
    if (value)
    {
        copy[key] = value;
    }
    else
    {
        [copy removeObjectForKey:key];
    }
    gCPVNPrefs = copy;
    [gCPVNPrefs writeToFile:CPVN_PREFS_PLIST atomically:YES];
}

NSArray<NSString *> *CPVNExcludedApps(void)
{
    return prefValue(@"excludedApps", @[@"com.netflix.Netflix", @"com.hulu.plus", @"com.amazon.aiv.AIVApp"]);
}

CPVNDockAlignment CPVNDockAlignmentSetting(void)
{
    return (CPVNDockAlignment)[prefValue(@"dockAlignment", @(CPVNDockAlignmentAuto)) integerValue];
}

CPVNScaleMode CPVNScaleModeSetting(void)
{
    return (CPVNScaleMode)[prefValue(@"scaleMode", @(CPVNScaleModeStretch)) integerValue];
}

BOOL CPVNStartFullscreen(void)
{
    return [prefValue(@"startFullscreen", @NO) boolValue];
}

BOOL CPVNTestOnMainScreen(void)
{
    return [prefValue(@"testOnMainScreen", @NO) boolValue];
}

BOOL CPVNFiveColumnGrid(void)
{
    return [prefValue(@"fiveColumnGrid", @YES) boolValue];
}

BOOL CPVNCustomWallpaperEnabled(void)
{
    return [prefValue(@"customWallpaperEnabled", @YES) boolValue];
}

BOOL CPVNSplitEnabled(void)
{
    return [prefValue(@"splitEnabled", @YES) boolValue];
}

CGFloat CPVNSplitRatio(void)
{
    CGFloat r = (CGFloat)[prefValue(@"splitRatio", @(0.5)) doubleValue];
    if (r < 0.35) r = 0.35;
    if (r > 0.65) r = 0.65;
    return r;
}

NSString *CPVNSplitLeftApp(void)
{
    return prefValue(@"splitLeftApp", @"com.google.Maps");
}

NSString *CPVNSplitRightApp(void)
{
    return prefValue(@"splitRightApp", @"com.google.ios.youtube");
}

BOOL CPVNSpeedBubbleEnabled(void)
{
    return [prefValue(@"speedBubbleEnabled", @YES) boolValue];
}

NSInteger CPVNSpeedLimitKmh(void)
{
    return [prefValue(@"speedLimitKmh", @(60)) integerValue];
}

BOOL CPVNAudioMixEnabled(void)
{
    return [prefValue(@"audioMixEnabled", @YES) boolValue];
}

NSArray<NSString *> *CPVNAudioMixApps(void)
{
    return prefValue(@"audioMixApps", @[
        @"su.navitel.Navitel",
        @"com.navitel.NavitelNavigator",
        @"com.google.Maps",
        @"vn.vietmap.live",
        @"com.vietmap.s2",
        @"com.waze.iphone"
    ]);
}

BOOL CPVNGreetingEnabled(void)
{
    return [prefValue(@"greetingEnabled", @YES) boolValue];
}

NSString *CPVNGreetingText(void)
{
    return prefValue(@"greetingText", @"Chào mừng bạn lên xe. Chúc bạn thượng lộ bình an!");
}

NSString *CPVNQRPayload(void)
{
    return prefValue(@"qrPayload", @"CarPlayVN - Nhap noi dung VietQR hoac chep anh qr.png vao /var/mobile/Documents/CarPlayVN/");
}

NSString *CPVNQRLabel(void)
{
    return prefValue(@"qrLabel", @"Quét mã QR chuyển khoản");
}

void CPVNAddMethod(Class cls, NSString *selector, void *imp, const char *types)
{
    SEL sel = NSSelectorFromString(selector);
    if (!class_addMethod(cls, sel, (IMP)imp, types))
    {
        class_replaceMethod(cls, sel, (IMP)imp, types);
    }
}
