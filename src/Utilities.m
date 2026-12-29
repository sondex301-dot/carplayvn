#import "common.h"
#import <substrate.h>
#import <mach-o/dyld.h>

static void *kCPVNLogQueueKey = &kCPVNLogQueueKey;

static dispatch_queue_t cpvnLogQueue(void)
{
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.carplayvn.log", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(queue, kCPVNLogQueueKey, kCPVNLogQueueKey, NULL);
    });
    return queue;
}

static void writeLogLineNow(NSString *safeProc, NSString *formattedLine)
{
    @try
    {
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:CPVN_LOG_DIR])
        {
            [fm createDirectoryAtPath:CPVN_LOG_DIR withIntermediateDirectories:YES attributes:nil error:nil];
        }
        NSString *path = [CPVN_LOG_DIR stringByAppendingPathComponent:[safeProc stringByAppendingString:@".log"]];
        if (![fm fileExistsAtPath:path])
        {
            [fm createFileAtPath:path contents:nil attributes:nil];
        }
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if ([attrs fileSize] > 400 * 1024)
        {
            NSData *data = [NSData dataWithContentsOfFile:path];
            if (data.length > 100 * 1024)
            {
                NSData *tail = [data subdataWithRange:NSMakeRange(data.length - 100 * 1024, 100 * 1024)];
                [tail writeToFile:path atomically:YES];
            }
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        [handle seekToEndOfFile];
        [handle writeData:[formattedLine dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    }
    @catch (NSException *e) {}
}

void CPVNWriteLogForProcess(NSString *processName, NSString *line)
{
    if (!line || line.length == 0)
    {
        return;
    }
    NSString *safeProc = (processName && processName.length > 0) ? processName : @"unknown";
    NSString *formattedLine = [line hasSuffix:@"\n"] ? line : [line stringByAppendingString:@"\n"];

    dispatch_async(cpvnLogQueue(), CPVN_HEAP(^{
        writeLogLineNow(safeProc, formattedLine);
    }));
}

static NSString *CPVNCurrentProcessName(void)
{
    return [[NSProcessInfo processInfo] processName] ?: @"unknown";
}

static NSString *formatLogLine(NSString *message)
{
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    [formatter setDateFormat:@"MM-dd HH:mm:ss"];
    return [NSString stringWithFormat:@"%@ %@\n", [formatter stringFromDate:[NSDate date]], message];
}

void CPVNLog(NSString *format, ...)
{
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSLog(@"[CarPlayVN] %@", message);

    NSString *line = formatLogLine(message);

    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if ([bundleID isEqualToString:@"com.apple.CarPlayApp"])
    {
        @try
        {
            [DistCenter() postNotificationName:CPVN_LOG_RELAY_NOTIF object:nil userInfo:@{
                @"process": @"CarPlay",
                @"line": line
            }];
        }
        @catch (NSException *e) {}
    }

    CPVNWriteLogForProcess(CPVNCurrentProcessName(), line);
}

void CPVNLogImmediate(NSString *format, ...)
{
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSLog(@"[CarPlayVN] %@", message);

    NSString *line = formatLogLine(message);
    NSString *safeProc = CPVNCurrentProcessName();

    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if ([bundleID isEqualToString:@"com.apple.CarPlayApp"])
    {
        @try
        {
            [DistCenter() postNotificationName:CPVN_LOG_RELAY_NOTIF object:nil userInfo:@{
                @"process": @"CarPlay",
                @"line": line
            }];
        }
        @catch (NSException *e) {}
    }

    @try
    {
        dispatch_queue_t q = cpvnLogQueue();
        if (dispatch_get_specific(kCPVNLogQueueKey) == kCPVNLogQueueKey)
        {
            writeLogLineNow(safeProc, line);
        }
        else
        {
            dispatch_sync(q, CPVN_HEAP(^{
                writeLogLineNow(safeProc, line);
            }));
        }
    }
    @catch (NSException *e) {}
}

Class CPVNFirstClass(NSArray<NSString *> *names)
{
    for (NSString *name in names)
    {
        Class cls = objc_getClass([name UTF8String]);
        if (cls)
        {
            return cls;
        }
    }
    return nil;
}

BOOL CPVNHookInstance(Class cls, NSString *selector, void *replacement, void **original)
{
    SEL sel = NSSelectorFromString(selector);
    if (!cls)
    {
        CPVNLog(@"HOOK SKIP (no class) -%@", selector);
        return NO;
    }
    if (!class_getInstanceMethod(cls, sel))
    {
        CPVNLog(@"HOOK SKIP (no method) -[%s %@]", class_getName(cls), selector);
        return NO;
    }
    MSHookMessageEx(cls, sel, (IMP)replacement, (IMP *)original);
    CPVNLog(@"HOOK OK -[%s %@]", class_getName(cls), selector);
    return YES;
}

BOOL CPVNHookClassMethod(Class cls, NSString *selector, void *replacement, void **original)
{
    if (!cls)
    {
        CPVNLog(@"HOOK SKIP (no class) +%@", selector);
        return NO;
    }
    SEL sel = NSSelectorFromString(selector);
    if (!class_getClassMethod(cls, sel))
    {
        CPVNLog(@"HOOK SKIP (no method) +[%s %@]", class_getName(cls), selector);
        return NO;
    }
    MSHookMessageEx(object_getClass(cls), sel, (IMP)replacement, (IMP *)original);
    CPVNLog(@"HOOK OK +[%s %@]", class_getName(cls), selector);
    return YES;
}

static void CPVNDumpMethods(NSString *className, NSArray<NSString *> *interesting)
{
    Class cls = objc_getClass([className UTF8String]);
    if (!cls)
    {
        CPVNLog(@"  [class] %@ : MISSING", className);
        return;
    }
    CPVNLog(@"  [class] %@ : present", className);
    for (int pass = 0; pass < 2; pass++)
    {
        Class target = (pass == 0) ? cls : object_getClass(cls);
        unsigned int count = 0;
        Method *methods = class_copyMethodList(target, &count);
        NSMutableArray *matched = [NSMutableArray array];
        for (unsigned int i = 0; i < count; i++)
        {
            NSString *name = NSStringFromSelector(method_getName(methods[i]));
            for (NSString *keyword in interesting)
            {
                if ([name rangeOfString:keyword options:NSCaseInsensitiveSearch].location != NSNotFound)
                {
                    [matched addObject:name];
                    break;
                }
            }
        }
        free(methods);
        if ([matched count])
        {
            CPVNLog(@"    %@ %@", (pass == 0) ? @"-" : @"+", [matched componentsJoinedByString:@" | "]);
        }
    }
}

void CPVNDumpDiagnostics(NSString *processTag)
{
    CPVNLog(@"===== CarPlayVN %@ diagnostics (%@, iOS %@) =====", CPVN_VERSION, processTag, [[UIDevice currentDevice] systemVersion]);
    NSDictionary<NSString *, NSArray *> *targets = nil;
    if ([processTag isEqualToString:@"CarPlay"])
    {
        targets = @{
            @"CARApplication": @[@"Library", @"launch"],
            @"DBApplication": @[@"Library", @"launch"],
            @"CARApplicationLaunchInfo": @[@"launchInfo"],
            @"DBApplicationLaunchInfo": @[@"launchInfo"],
            @"CARAppDockViewController": @[@"dock", @"refresh"],
            @"_CARDashboardHomeViewController": @[@"init", @"library", @"refresh"],
            @"CARIconView": @[@"init"],
            @"SBIconListGridLayoutConfiguration": @[@"PortraitColumns", @"iconImageInfo"],
            @"CRCarPlayAppDeclaration": @[@"set"],
        };
    }
    else
    {
        targets = @{
            @"SBAppViewController": @[@"init", @"scene", @"mode", @"transaction"],
            @"SBApplicationSceneHandleRequest": @[@"request"],
            @"SBSceneManagerCoordinator": @[@"manager"],
            @"SBDeviceApplicationSceneEntity": @[@"init"],
            @"SBSuspendedUnderLockManager": @[@"background"],
            @"FBScene": @[@"updateSettings", @"client"],
            @"UIRootSceneWindow": @[@"init"],
            @"AVExternalDevice": @[@"CarPlay", @"screenIDs"],
        };
    }

    for (NSString *className in [[targets allKeys] sortedArrayUsingSelector:@selector(compare:)])
    {
        @try { CPVNDumpMethods(className, targets[className]); }
        @catch (NSException *e) {}
    }
    CPVNLog(@"===== end diagnostics =====");
}
