#import "common.h"

void CPVNInitSpringBoardHooks(void);
void CPVNInitCarPlayHooks(void);
void CPVNInitAppHooks(void);

__attribute__((constructor)) static void CarPlayVNInit(void)
{
    @autoreleasepool
    {
        if ([[[UIDevice currentDevice] systemVersion] compare:@"15.0" options:NSNumericSearch] == NSOrderedAscending)
        {
            return;
        }

        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
        NSString *bundlePath = [[NSBundle mainBundle] bundlePath];

        if ([bundleID isEqualToString:@"com.apple.springboard"])
        {
            CPVNLog(@"Loaded CarPlayVN %@ into SpringBoard", CPVN_VERSION);
            CPVNInitSpringBoardHooks();
            if (objc_getClass("DBDashboardHomeViewController") || objc_getClass("_CARDashboardHomeViewController"))
            {
                CPVNLog(@"CarPlay dashboard classes detected inside SpringBoard");
                CPVNInitCarPlayHooks();
            }
        }
        else if ([bundleID isEqualToString:@"com.apple.CarPlayApp"])
        {
            CPVNLog(@"Loaded CarPlayVN %@ into CarPlayApp", CPVN_VERSION);
            CPVNInitCarPlayHooks();
        }
        else if (bundlePath && [bundlePath hasSuffix:@".app"] && bundleID && ![bundleID hasPrefix:@"com.apple."]
                 && ([bundlePath containsString:@"/Bundle/Application/"] || [bundlePath containsString:@"/jb/"]))
        {
            CPVNInitAppHooks();
        }
    }
}
