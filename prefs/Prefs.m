// Vietnamese Settings pane for CarPlayVN (English fallback when device language is English).
// Zero @implementation blocks: classes are registered at runtime for clean arm64e cross-compilation.
#import "../src/common.h"

void CPVNLog(NSString *format, ...)
{
    @try
    {
        va_list args;
        va_start(args, format);
        NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
        va_end(args);

        NSLog(@"[CarPlayVNPrefs] %@", message);

        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        [formatter setDateFormat:@"MM-dd HH:mm:ss"];
        NSString *line = [NSString stringWithFormat:@"%@ %@\n", [formatter stringFromDate:[NSDate date]], message];
        [DistCenter() postNotificationName:CPVN_LOG_RELAY_NOTIF object:nil userInfo:@{
            @"process": @"Preferences",
            @"line": line
        }];
    }
    @catch (NSException *e) {}
}

typedef NS_ENUM(NSInteger, CPVNSection) {
    CPVNSectionApps = 0,
    CPVNSectionSplit,
    CPVNSectionDisplay,
    CPVNSectionUtilities,
    CPVNSectionDiagnostics,
    CPVNSectionCount,
};

typedef NS_ENUM(NSInteger, CPVNAppListMode) {
    CPVNAppListModeLaunch = 0,
    CPVNAppListModeDashboard,
    CPVNAppListModeSplitLeft,
    CPVNAppListModeSplitRight,
};

enum {
    kTagSwitchSplit = 100,
    kTagSwitchFullscreen,
    kTagSwitchFiveCol,
    kTagSwitchWallpaper,
    kTagSwitchTestMode,
    kTagSwitchSpeedBubble,
    kTagSwitchAudioMix,
    kTagSwitchGreeting,
};

static Class gRootSuper = nil;
static Class gListClass = nil;
static char kTableKey, kAppListKey, kObserverKey, kResultObserverKey, kModeKey;
static BOOL gCarPlayConnected = NO;

static void postPrefsChanged(NSString *what)
{
    [DistCenter() postNotificationName:CPVN_PREFS_SYNC_NOTIF object:nil userInfo:@{@"prefs": CPVNPrefsSnapshot()}];
    [DistCenter() postNotification:[NSNotification notificationWithName:CPVN_PREFS_CHANGED_NOTIF object:what]];
}

static void requestAppList(void)
{
    [DistCenter() postNotification:[NSNotification notificationWithName:CPVN_APP_DATA_NOTIF object:kCPVNAppDataRequesting]];
}

static void showAlert(UIViewController *vc, NSString *title, NSString *message)
{
    if (!vc || !vc.view.window)
    {
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [vc presentViewController:alert animated:YES completion:nil];
}

static void configurePopover(UIAlertController *sheet, UIViewController *vc)
{
    UIPopoverPresentationController *pop = sheet.popoverPresentationController;
    if (pop && vc && vc.view)
    {
        pop.sourceView = vc.view;
        pop.sourceRect = CGRectMake(CGRectGetMidX(vc.view.bounds), CGRectGetMidY(vc.view.bounds), 1.0, 1.0);
        pop.permittedArrowDirections = 0;
    }
}

static UITableView *tableOf(id self) { return objc_getAssociatedObject(self, &kTableKey); }
static NSArray *appListOf(id self) { return objc_getAssociatedObject(self, &kAppListKey); }
static CPVNAppListMode modeOf(id self) { return (CPVNAppListMode)[objc_getAssociatedObject(self, &kModeKey) integerValue]; }

static NSString *appDisplayName(NSArray *apps, NSString *bundleID)
{
    if (!bundleID || bundleID.length == 0)
    {
        return CPVN_L(@"Chưa chọn", @"None");
    }
    for (NSDictionary *info in apps)
    {
        if ([info[@"bundleID"] isEqualToString:bundleID])
        {
            return info[@"name"] ?: bundleID;
        }
    }
    return bundleID;
}

static UIViewController *makeAppListController(NSArray *apps, CPVNAppListMode mode);

static void detachObservers(id self)
{
    @try
    {
        id obs = objc_getAssociatedObject(self, &kObserverKey);
        if (obs)
        {
            [DistCenter() removeObserver:obs];
            objc_setAssociatedObject(self, &kObserverKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id resObs = objc_getAssociatedObject(self, &kResultObserverKey);
        if (resObs)
        {
            [DistCenter() removeObserver:resObs];
            objc_setAssociatedObject(self, &kResultObserverKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    @catch (NSException *e)
    {
        CPVNLog(@"detachObservers error: %@", e);
    }
}

static void attachObserversIfNeeded(id self)
{
    if (objc_getAssociatedObject(self, &kObserverKey) != nil)
    {
        return;
    }
    __weak id weakSelf = self;
    id observer = [DistCenter() addObserverForName:CPVN_APP_DATA_NOTIF object:kCPVNAppDataReceiving queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        @try
        {
            NSArray *list = note.userInfo[@"appList"];
            NSNumber *conn = note.userInfo[@"carPlayConnected"];
            if ([conn isKindOfClass:[NSNumber class]])
            {
                gCarPlayConnected = [conn boolValue];
            }
            id strongSelf = weakSelf;
            if ([list isKindOfClass:[NSArray class]] && strongSelf)
            {
                NSMutableArray *cleanList = [NSMutableArray arrayWithCapacity:list.count];
                for (id item in list)
                {
                    if ([item isKindOfClass:[NSDictionary class]]
                        && [item[@"name"] isKindOfClass:[NSString class]]
                        && [item[@"bundleID"] isKindOfClass:[NSString class]])
                    {
                        [cleanList addObject:item];
                    }
                }
                NSSortDescriptor *byName = [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)];
                NSArray *sorted = [cleanList sortedArrayUsingDescriptors:@[byName]];
                objc_setAssociatedObject(strongSelf, &kAppListKey, sorted, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [tableOf(strongSelf) reloadData];
                CPVNLog(@"Received %lu apps (carPlayConnected=%d)", (unsigned long)sorted.count, gCarPlayConnected);
            }
        }
        @catch (NSException *e)
        {
            CPVNLog(@"appData observer error: %@", e);
        }
    })];
    objc_setAssociatedObject(self, &kObserverKey, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    id resultObserver = [DistCenter() addObserverForName:CPVN_LAUNCH_RESULT_NOTIF object:nil queue:[NSOperationQueue mainQueue] usingBlock:CPVN_HEAP(^(NSNotification *note) {
        @try
        {
            UIViewController *strongVC = weakSelf;
            if (!strongVC)
            {
                return;
            }
            NSDictionary *info = [note.userInfo isKindOfClass:[NSDictionary class]] ? note.userInfo : @{};
            NSString *status = info[@"status"];
            if (![status isKindOfClass:[NSString class]] || [status isEqualToString:@"ok"])
            {
                return;
            }
            UIViewController *presenter = strongVC.presentedViewController ?: (strongVC.navigationController.topViewController ?: strongVC);
            if (!presenter || !presenter.view.window || presenter.presentedViewController || [presenter isKindOfClass:[UIAlertController class]])
            {
                return;
            }
            NSString *message = [info[@"message"] isKindOfClass:[NSString class]] ? info[@"message"] : CPVN_L(@"Không thể mở ứng dụng.", @"Failed to launch app.");
            CPVNLog(@"Launch result: status=%@ mode=%@ msg=%@", status, info[@"mode"], message);
            if ([status isEqualToString:@"no_carplay"])
            {
                NSString *mode = [info[@"mode"] isKindOfClass:[NSString class]] ? info[@"mode"] : @"single";
                NSString *leftID = [info[@"left"] isKindOfClass:[NSString class]] ? info[@"left"] : @"";
                NSString *rightID = [info[@"right"] isKindOfClass:[NSString class]] ? info[@"right"] : @"";
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:CPVN_L(@"Chưa kết nối CarPlay", @"CarPlay Not Connected")
                                                                               message:message
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:CPVN_L(@"Bật thử nghiệm & Mở ngay", @"Enable Test Mode & Open")
                                                          style:UIAlertActionStyleDefault
                                                        handler:CPVN_HEAP(^(UIAlertAction *a) {
                    CPVNPrefsSet(@"testOnMainScreen", @YES);
                    postPrefsChanged(@"testOnMainScreen");
                    [tableOf(strongVC) reloadData];
                    if ([mode isEqualToString:@"split"])
                    {
                        [DistCenter() postNotificationName:CPVN_LAUNCH_SPLIT_NOTIFICATION object:nil userInfo:@{
                            @"left": leftID,
                            @"right": rightID,
                            @"testMode": @YES
                        }];
                    }
                    else if (leftID.length > 0)
                    {
                        [DistCenter() postNotificationName:CPVN_LAUNCH_NOTIFICATION object:nil userInfo:@{
                            @"identifier": leftID,
                            @"testMode": @YES
                        }];
                    }
                })]];
                [alert addAction:[UIAlertAction actionWithTitle:CPVN_L(@"Đóng", @"Close") style:UIAlertActionStyleCancel handler:nil]];
                [presenter presentViewController:alert animated:YES completion:nil];
            }
            else if ([status isEqualToString:@"missing_app"])
            {
                showAlert(presenter, CPVN_L(@"Chưa cài ứng dụng", @"App Not Installed"), message);
            }
            else
            {
                showAlert(presenter, CPVN_L(@"Lỗi mở CarPlay", @"Launch Error"), message);
            }
        }
        @catch (NSException *e)
        {
            CPVNLog(@"launchResult observer error: %@", e);
        }
    })];
    objc_setAssociatedObject(self, &kResultObserverKey, resultObserver, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - Root Controller

static void root_viewDidLoad(id self, SEL _cmd)
{
    struct objc_super sup = { self, gRootSuper };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);

    UIViewController *vc = self;
    [vc setTitle:@"CarPlayVN"];

    UITableView *table = [[UITableView alloc] initWithFrame:vc.view.bounds style:UITableViewStyleInsetGrouped];
    table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    table.delegate = (id<UITableViewDelegate>)self;
    table.dataSource = (id<UITableViewDataSource>)self;
    [vc.view addSubview:table];
    objc_setAssociatedObject(self, &kTableKey, table, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    attachObserversIfNeeded(self);
    CPVNLog(@"CPVNRootController viewDidLoad (v%@)", CPVN_VERSION);
}

static void root_viewWillAppear(id self, SEL _cmd, BOOL animated)
{
    struct objc_super sup = { self, gRootSuper };
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, _cmd, animated);
    CPVNPrefsReload();
    UITableView *table = tableOf(self);
    if (table)
    {
        table.delegate = (id<UITableViewDelegate>)self;
        table.dataSource = (id<UITableViewDataSource>)self;
        [table reloadData];
    }
    attachObserversIfNeeded(self);
    requestAppList();
}

static void root_viewDidDisappear(id self, SEL _cmd, BOOL animated)
{
    struct objc_super sup = { self, gRootSuper };
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&sup, _cmd, animated);
    UIViewController *vc = self;
    if ([vc isMovingFromParentViewController] || [vc isBeingDismissed])
    {
        detachObservers(self);
        UITableView *table = tableOf(self);
        if (table)
        {
            table.delegate = nil;
            table.dataSource = nil;
        }
        CPVNLog(@"CPVNRootController cleaned up on disappear");
    }
}

static NSInteger root_numberOfSections(id self, SEL _cmd, UITableView *tv)
{
    return CPVNSectionCount;
}

static NSInteger root_numberOfRows(id self, SEL _cmd, UITableView *tv, NSInteger section)
{
    switch (section)
    {
        case CPVNSectionApps:        return 3;
        case CPVNSectionSplit:       return 4;
        case CPVNSectionDisplay:     return 6;
        case CPVNSectionUtilities:   return 7;
        case CPVNSectionDiagnostics: return 2;
        default:                     return 0;
    }
}

static NSString *root_header(id self, SEL _cmd, UITableView *tv, NSInteger section)
{
    switch (section)
    {
        case CPVNSectionApps:        return CPVN_L(@"Ứng dụng CarPlay", @"CarPlay Apps");
        case CPVNSectionSplit:       return CPVN_L(@"Chia đôi màn hình", @"Split Screen");
        case CPVNSectionDisplay:     return CPVN_L(@"Hiển thị & Bố cục", @"Display & Layout");
        case CPVNSectionUtilities:   return CPVN_L(@"Tiện ích lái xe", @"Driving Utilities");
        case CPVNSectionDiagnostics: return CPVN_L(@"Chẩn đoán & Tài nguyên", @"Diagnostics & Assets");
        default:                     return nil;
    }
}

static NSString *root_footer(id self, SEL _cmd, UITableView *tv, NSInteger section)
{
    switch (section)
    {
        case CPVNSectionApps:
        {
            NSString *statusLine = gCarPlayConnected
                ? CPVN_L(@"Trạng thái CarPlay: Đã kết nối", @"CarPlay Status: Connected")
                : CPVN_L(@"Trạng thái CarPlay: Chưa kết nối (bật Chế độ thử nghiệm để xem trên iPhone)", @"CarPlay Status: Not connected (enable Test Mode to preview on iPhone)");
            NSString *tip = CPVN_L(@"Nhấn giữ biểu tượng trên màn hình CarPlay (1,2 giây) để mở chia đôi màn hình nhanh.", @"Long-press any CarPlay icon (1.2s) to launch it in Split Screen.");
            return [NSString stringWithFormat:@"%@\n%@", statusLine, tip];
        }
        case CPVNSectionSplit:
            return CPVN_L(@"Khi đang chia đôi màn hình, kéo thanh giữa để đổi tỷ lệ hoặc chạm đúp thanh giữa để hoán đổi 2 bên.", @"Drag the center handle while split to resize panes, or double-tap it to swap left and right.");
        case CPVNSectionDisplay:
            return CPVN_L(@"Bật 'Chế độ thử nghiệm' để kiểm tra giao diện xoay ngang ngay trên màn hình iPhone khi chưa cắm xe.", @"Enable Test Mode to preview the landscape CarPlay window right on your iPhone screen.");
        case CPVNSectionUtilities:
            return CPVN_L(@"Trộn âm dẫn đường giúp cảnh báo giọng nói Navitel / Vietmap / Maps không làm ngắt nhạc đang phát.", @"Audio mixing keeps Navitel / Vietmap / Maps voice prompts from pausing your music.");
        case CPVNSectionDiagnostics:
            return CPVN_L(@"Tài nguyên tùy chỉnh tại /var/mobile/Documents/CarPlayVN/:\n• wallpaper.jpg / wallpaper.png (hình nền)\n• qr.png / qr.jpg (ảnh mã QR ngân hàng)\n• greeting.mp3 / greeting.m4a / greeting.wav (âm thanh chào mừng)\n\nCarPlayVN v1.0.3 — Dopamine Rootless (iOS 15+)",
                          @"Custom assets folder /var/mobile/Documents/CarPlayVN/:\n• wallpaper.jpg / wallpaper.png (custom wallpaper)\n• qr.png / qr.jpg (payment QR image)\n• greeting.mp3 / greeting.m4a / greeting.wav (greeting sound)\n\nCarPlayVN v1.0.3 — Dopamine Rootless (iOS 15+)");
        default:
            return nil;
    }
}

static UISwitch *makeSwitch(id target, NSInteger tag, BOOL isOn)
{
    UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectZero];
    sw.tag = tag;
    sw.on = isOn;
    [sw addTarget:target action:NSSelectorFromString(@"switchChanged:") forControlEvents:UIControlEventValueChanged];
    return sw;
}

static NSString *scaleModeTitle(CPVNScaleMode mode)
{
    switch (mode)
    {
        case CPVNScaleModeStretch:        return CPVN_L(@"Kéo giãn", @"Stretch");
        case CPVNScaleModeFill:           return CPVN_L(@"Lấp đầy (giữ tỷ lệ)", @"Fill (keep ratio)");
        case CPVNScaleModeVideo:          return CPVN_L(@"Video 16:9", @"Video 16:9");
        case CPVNScaleModeCenterPortrait: return CPVN_L(@"Dọc căn giữa", @"Center Portrait");
        default:                          return CPVN_L(@"Kéo giãn", @"Stretch");
    }
}

static NSString *dockAlignmentTitle(CPVNDockAlignment align)
{
    switch (align)
    {
        case CPVNDockAlignmentLeft:  return CPVN_L(@"Trái", @"Left");
        case CPVNDockAlignmentRight: return CPVN_L(@"Phải", @"Right");
        case CPVNDockAlignmentAuto:  return CPVN_L(@"Tự động", @"Auto");
        default:                     return CPVN_L(@"Tự động", @"Auto");
    }
}

static UITableViewCell *root_cell(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip)
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    NSArray *apps = appListOf(self);

    switch (ip.section)
    {
        case CPVNSectionApps:
            if (ip.row == 0)
            {
                cell.textLabel.text = CPVN_L(@"Mở ngay lên CarPlay", @"Launch on CarPlay Now");
            }
            else if (ip.row == 1)
            {
                cell.textLabel.text = CPVN_L(@"Mở Chia đôi màn hình ngay", @"Launch Split Screen Now");
                cell.textLabel.textColor = [UIColor colorWithRed:0.0 green:0.48 blue:0.36 alpha:1.0];
            }
            else
            {
                cell.textLabel.text = CPVN_L(@"Ứng dụng hiện trên màn hình chính", @"Apps on CarPlay Home Screen");
            }
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;

        case CPVNSectionSplit:
            if (ip.row == 0)
            {
                cell.textLabel.text = CPVN_L(@"Bật chia đôi màn hình", @"Enable Split Screen");
                cell.accessoryView = makeSwitch(self, kTagSwitchSplit, CPVNSplitEnabled());
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            else if (ip.row == 1)
            {
                cell.textLabel.text = CPVN_L(@"Ứng dụng bên trái", @"Left Pane App");
                cell.detailTextLabel.text = appDisplayName(apps, CPVNSplitLeftApp());
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            else if (ip.row == 2)
            {
                cell.textLabel.text = CPVN_L(@"Ứng dụng bên phải", @"Right Pane App");
                cell.detailTextLabel.text = appDisplayName(apps, CPVNSplitRightApp());
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            else
            {
                cell.textLabel.text = CPVN_L(@"Tỷ lệ mặc định", @"Default Ratio");
                UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"40/60", @"50/50", @"60/40"]];
                CGFloat r = CPVNSplitRatio();
                if (r < 0.45) seg.selectedSegmentIndex = 0;
                else if (r > 0.55) seg.selectedSegmentIndex = 2;
                else seg.selectedSegmentIndex = 1;
                [seg addTarget:self action:NSSelectorFromString(@"ratioChanged:") forControlEvents:UIControlEventValueChanged];
                cell.accessoryView = seg;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            break;

        case CPVNSectionDisplay:
            if (ip.row == 0)
            {
                cell.textLabel.text = CPVN_L(@"Chế độ khớp màn hình", @"Screen Fit Mode");
                cell.detailTextLabel.text = scaleModeTitle(CPVNScaleModeSetting());
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            else if (ip.row == 1)
            {
                cell.textLabel.text = CPVN_L(@"Toàn màn hình khi mở", @"Start in Full Screen");
                cell.accessoryView = makeSwitch(self, kTagSwitchFullscreen, CPVNStartFullscreen());
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            else if (ip.row == 2)
            {
                cell.textLabel.text = CPVN_L(@"Lưới 5 cột màn hình chính", @"5-Column Home Icon Grid");
                cell.accessoryView = makeSwitch(self, kTagSwitchFiveCol, CPVNFiveColumnGrid());
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            else if (ip.row == 3)
            {
                cell.textLabel.text = CPVN_L(@"Hình nền tùy chỉnh", @"Custom Wallpaper");
                cell.accessoryView = makeSwitch(self, kTagSwitchWallpaper, CPVNCustomWallpaperEnabled());
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            else if (ip.row == 4)
            {
                cell.textLabel.text = CPVN_L(@"Vị trí thanh công cụ", @"Toolbar Position");
                cell.detailTextLabel.text = dockAlignmentTitle(CPVNDockAlignmentSetting());
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            else
            {
                cell.textLabel.text = CPVN_L(@"Chế độ thử nghiệm trên iPhone", @"Test Mode (on iPhone)");
                cell.accessoryView = makeSwitch(self, kTagSwitchTestMode, CPVNTestOnMainScreen());
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            break;

        case CPVNSectionUtilities:
            if (ip.row == 0)
            {
                cell.textLabel.text = CPVN_L(@"Bong bóng tốc độ GPS", @"GPS Speed Bubble");
                cell.accessoryView = makeSwitch(self, kTagSwitchSpeedBubble, CPVNSpeedBubbleEnabled());
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            else if (ip.row == 1)
            {
                cell.textLabel.text = CPVN_L(@"Giới hạn cảnh báo tốc độ", @"Speed Limit Alert");
                NSInteger limit = CPVNSpeedLimitKmh();
                cell.detailTextLabel.text = (limit > 0) ? [NSString stringWithFormat:@"%ld km/h", (long)limit] : CPVN_L(@"Tắt", @"Off");
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            else if (ip.row == 2)
            {
                cell.textLabel.text = CPVN_L(@"Trộn âm dẫn đường với nhạc", @"Mix Navigation Audio");
                cell.accessoryView = makeSwitch(self, kTagSwitchAudioMix, CPVNAudioMixEnabled());
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            else if (ip.row == 3)
            {
                cell.textLabel.text = CPVN_L(@"Lời chào khi kết nối CarPlay", @"CarPlay Greeting");
                cell.accessoryView = makeSwitch(self, kTagSwitchGreeting, CPVNGreetingEnabled());
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            else if (ip.row == 4)
            {
                cell.textLabel.text = CPVN_L(@"Sửa câu chào tiếng Việt", @"Edit Greeting Text");
                cell.detailTextLabel.text = CPVNGreetingText();
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            else if (ip.row == 5)
            {
                cell.textLabel.text = CPVN_L(@"Nghe thử lời chào", @"Test Greeting Sound");
                cell.textLabel.textColor = [UIColor systemBlueColor];
            }
            else
            {
                cell.textLabel.text = CPVN_L(@"Thiết lập mã QR thanh toán", @"Payment QR Settings");
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            break;

        case CPVNSectionDiagnostics:
            cell.textLabel.text = (ip.row == 0) ? CPVN_L(@"Sao chép log chẩn đoán", @"Copy Diagnostic Log") : CPVN_L(@"Xóa log", @"Clear Logs");
            cell.textLabel.textColor = (ip.row == 0) ? [UIColor systemBlueColor] : [UIColor systemRedColor];
            break;
    }
    return cell;
}

static void root_switchChanged(id self, SEL _cmd, UISwitch *sender)
{
    NSString *key = nil;
    NSString *notifObject = nil;
    switch (sender.tag)
    {
        case kTagSwitchSplit:       key = @"splitEnabled";           notifObject = kCPVNPrefsSplitLayout; break;
        case kTagSwitchFullscreen:  key = @"startFullscreen";        notifObject = @"startFullscreen";      break;
        case kTagSwitchFiveCol:     key = @"fiveColumnGrid";         notifObject = kCPVNPrefsIconLayout;  break;
        case kTagSwitchWallpaper:   key = @"customWallpaperEnabled"; notifObject = kCPVNPrefsIconLayout;  break;
        case kTagSwitchTestMode:    key = @"testOnMainScreen";       notifObject = @"testOnMainScreen";     break;
        case kTagSwitchSpeedBubble: key = @"speedBubbleEnabled";     notifObject = kCPVNPrefsSpeedBubble; break;
        case kTagSwitchAudioMix:    key = @"audioMixEnabled";        notifObject = @"audioMixEnabled";      break;
        case kTagSwitchGreeting:    key = @"greetingEnabled";        notifObject = @"greetingEnabled";      break;
        default: return;
    }
    CPVNPrefsSet(key, @(sender.isOn));
    postPrefsChanged(notifObject);
}

static void root_ratioChanged(id self, SEL _cmd, UISegmentedControl *sender)
{
    CGFloat ratio = 0.5;
    if (sender.selectedSegmentIndex == 0) ratio = 0.4;
    else if (sender.selectedSegmentIndex == 2) ratio = 0.6;
    CPVNPrefsSet(@"splitRatio", @(ratio));
    postPrefsChanged(kCPVNPrefsSplitLayout);
}

static void presentScaleModePicker(UIViewController *vc, UITableView *tv)
{
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:CPVN_L(@"Chế độ khớp màn hình", @"Screen Fit Mode") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *titles = @[
        CPVN_L(@"Kéo giãn (lấp kín)", @"Stretch (fill completely)"),
        CPVN_L(@"Lấp đầy (giữ tỷ lệ)", @"Fill (keep aspect ratio)"),
        CPVN_L(@"Video 16:9", @"Video 16:9")
    ];
    for (NSInteger i = 0; i < (NSInteger)titles.count; i++)
    {
        [sheet addAction:[UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault handler:CPVN_HEAP(^(UIAlertAction *a) {
            CPVNPrefsSet(@"scaleMode", @(i));
            postPrefsChanged(@"scaleMode");
            [tv reloadData];
        })]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:CPVN_L(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    configurePopover(sheet, vc);
    [vc presentViewController:sheet animated:YES completion:nil];
}

static void presentDockAlignmentPicker(UIViewController *vc, UITableView *tv)
{
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:CPVN_L(@"Vị trí thanh công cụ", @"Toolbar Position") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *titles = @[CPVN_L(@"Trái", @"Left"), CPVN_L(@"Phải", @"Right"), CPVN_L(@"Tự động theo xe", @"Auto")];
    for (NSInteger i = 0; i < (NSInteger)titles.count; i++)
    {
        [sheet addAction:[UIAlertAction actionWithTitle:titles[i] style:UIAlertActionStyleDefault handler:CPVN_HEAP(^(UIAlertAction *a) {
            CPVNPrefsSet(@"dockAlignment", @(i));
            postPrefsChanged(kCPVNPrefsDockAlign);
            [tv reloadData];
        })]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:CPVN_L(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    configurePopover(sheet, vc);
    [vc presentViewController:sheet animated:YES completion:nil];
}

static void presentSpeedLimitPicker(UIViewController *vc, UITableView *tv)
{
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:CPVN_L(@"Giới hạn cảnh báo tốc độ", @"Speed Limit Alert") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *limits = @[@50, @60, @80, @100, @120, @0];
    for (NSNumber *num in limits)
    {
        NSInteger val = num.integerValue;
        NSString *t = (val > 0) ? [NSString stringWithFormat:@"%ld km/h", (long)val] : CPVN_L(@"Tắt cảnh báo", @"Off");
        [sheet addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:CPVN_HEAP(^(UIAlertAction *a) {
            CPVNPrefsSet(@"speedLimitKmh", num);
            postPrefsChanged(kCPVNPrefsSpeedBubble);
            [tv reloadData];
        })]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:CPVN_L(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    configurePopover(sheet, vc);
    [vc presentViewController:sheet animated:YES completion:nil];
}

static void presentGreetingEditor(UIViewController *vc, UITableView *tv)
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:CPVN_L(@"Câu chào tiếng Việt", @"Greeting Text")
                                                                   message:CPVN_L(@"Được đọc khi kết nối CarPlay nếu không có file greeting.mp3 trong /var/mobile/Documents/CarPlayVN/",
                                                                                  @"Spoken on CarPlay connect when no greeting.mp3 file is found in /var/mobile/Documents/CarPlayVN/")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:CPVN_HEAP(^(UITextField *tf) {
        tf.text = CPVNGreetingText();
        tf.placeholder = CPVN_L(@"Nhập câu chào...", @"Enter greeting...");
    })];
    [alert addAction:[UIAlertAction actionWithTitle:CPVN_L(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:CPVN_L(@"Lưu", @"Save") style:UIAlertActionStyleDefault handler:CPVN_HEAP(^(UIAlertAction *a) {
        NSString *text = alert.textFields.firstObject.text ?: @"";
        CPVNPrefsSet(@"greetingText", text);
        postPrefsChanged(@"greetingText");
        [tv reloadData];
    })]];
    [vc presentViewController:alert animated:YES completion:nil];
}

static void presentQREditor(UIViewController *vc)
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:CPVN_L(@"Thiết lập mã QR thanh toán", @"Payment QR Settings")
                                                                   message:CPVN_L(@"Nếu có ảnh qr.png hoặc qr.jpg trong /var/mobile/Documents/CarPlayVN/, tweak sẽ ưu tiên hiển thị ảnh đó.",
                                                                                  @"If qr.png or qr.jpg exists in /var/mobile/Documents/CarPlayVN/, that image takes priority.")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:CPVN_HEAP(^(UITextField *tf) {
        tf.text = CPVNQRLabel();
        tf.placeholder = CPVN_L(@"Tiêu đề (VD: Quét mã chuyển khoản)", @"Title");
    })];
    [alert addTextFieldWithConfigurationHandler:CPVN_HEAP(^(UITextField *tf) {
        tf.text = CPVNQRPayload();
        tf.placeholder = CPVN_L(@"Nội dung mã QR / chuỗi VietQR", @"QR payload / URL / VietQR string");
    })];
    [alert addAction:[UIAlertAction actionWithTitle:CPVN_L(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:CPVN_L(@"Lưu", @"Save") style:UIAlertActionStyleDefault handler:CPVN_HEAP(^(UIAlertAction *a) {
        if (alert.textFields.count >= 2)
        {
            CPVNPrefsSet(@"qrLabel", alert.textFields[0].text ?: @"Quét mã QR chuyển khoản");
            CPVNPrefsSet(@"qrPayload", alert.textFields[1].text ?: @"");
            postPrefsChanged(@"qr");
        }
    })]];
    [vc presentViewController:alert animated:YES completion:nil];
}

static void copyDiagnosticLogs(UIViewController *vc)
{
    NSMutableString *all = [NSMutableString string];
    [all appendFormat:@"CarPlayVN %@ / iOS %@ / %@\n", CPVN_VERSION, [[UIDevice currentDevice] systemVersion], [[UIDevice currentDevice] model]];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *files = [[fm contentsOfDirectoryAtPath:CPVN_LOG_DIR error:nil] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *file in files)
    {
        NSString *path = [CPVN_LOG_DIR stringByAppendingPathComponent:file];
        NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        if (content)
        {
            if (content.length > 40000)
            {
                content = [content substringFromIndex:content.length - 40000];
            }
            [all appendFormat:@"\n##### %@ #####\n%@", file, content];
        }
    }
    if (files.count == 0)
    {
        [all appendString:CPVN_L(@"\n(Chưa có log — hãy Respring sau khi cài tweak)", @"\n(no logs yet — respring after installing)")];
    }
    [UIPasteboard generalPasteboard].string = all;
    showAlert(vc, CPVN_L(@"Đã sao chép", @"Copied"), [NSString stringWithFormat:CPVN_L(@"Đã sao chép %lu file log vào clipboard.", @"Copied %lu log file(s)."), (unsigned long)files.count]);
}

static void root_didSelect(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip)
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    UIViewController *vc = self;
    NSArray *apps = appListOf(self);

    switch (ip.section)
    {
        case CPVNSectionApps:
            if (ip.row == 1)
            {
                NSString *left = CPVNSplitLeftApp();
                NSString *right = CPVNSplitRightApp();
                BOOL testMode = CPVNTestOnMainScreen();
                CPVNLog(@"User tapped Launch Split (%@ | %@, testMode=%d)", left, right, testMode);
                [DistCenter() postNotificationName:CPVN_LAUNCH_SPLIT_NOTIFICATION object:nil userInfo:@{
                    @"left": left ?: @"",
                    @"right": right ?: @"",
                    @"testMode": @(testMode)
                }];
                return;
            }
            if (!apps)
            {
                showAlert(vc, nil, CPVN_L(@"Đang tải danh sách ứng dụng từ SpringBoard, vui lòng thử lại sau giây lát.", @"Loading app list from SpringBoard, please try again shortly."));
                requestAppList();
                return;
            }
            [vc.navigationController pushViewController:makeAppListController(apps, ip.row == 0 ? CPVNAppListModeLaunch : CPVNAppListModeDashboard) animated:YES];
            return;

        case CPVNSectionSplit:
            if (ip.row == 1 || ip.row == 2)
            {
                if (!apps)
                {
                    showAlert(vc, nil, CPVN_L(@"Đang tải danh sách ứng dụng, vui lòng thử lại.", @"Loading app list, please try again."));
                    requestAppList();
                    return;
                }
                [vc.navigationController pushViewController:makeAppListController(apps, ip.row == 1 ? CPVNAppListModeSplitLeft : CPVNAppListModeSplitRight) animated:YES];
            }
            return;

        case CPVNSectionDisplay:
            if (ip.row == 0) presentScaleModePicker(vc, tv);
            else if (ip.row == 4) presentDockAlignmentPicker(vc, tv);
            return;

        case CPVNSectionUtilities:
            if (ip.row == 1) presentSpeedLimitPicker(vc, tv);
            else if (ip.row == 4) presentGreetingEditor(vc, tv);
            else if (ip.row == 5)
            {
                [DistCenter() postNotification:[NSNotification notificationWithName:CPVN_GREETING_TEST_NOTIF object:nil]];
            }
            else if (ip.row == 6) presentQREditor(vc);
            return;

        case CPVNSectionDiagnostics:
            if (ip.row == 0)
            {
                copyDiagnosticLogs(vc);
            }
            else
            {
                NSFileManager *fm = [NSFileManager defaultManager];
                for (NSString *file in [fm contentsOfDirectoryAtPath:CPVN_LOG_DIR error:nil])
                {
                    [fm removeItemAtPath:[CPVN_LOG_DIR stringByAppendingPathComponent:file] error:nil];
                }
                showAlert(vc, nil, CPVN_L(@"Đã xóa toàn bộ log.", @"Logs cleared."));
            }
            return;
    }
}

#pragma mark - App List Controller

static NSInteger list_numberOfRows(id self, SEL _cmd, UITableView *tv, NSInteger section)
{
    return [appListOf(self) count];
}

static NSString *list_footer(id self, SEL _cmd, UITableView *tv, NSInteger section)
{
    switch (modeOf(self))
    {
        case CPVNAppListModeLaunch:
            return CPVN_L(@"Chạm vào ứng dụng để mở trực tiếp lên màn hình CarPlay (hoặc iPhone nếu bật Chế độ thử nghiệm).", @"Tap an app to launch directly on CarPlay (or on iPhone in Test Mode).");
        case CPVNAppListModeDashboard:
            return CPVN_L(@"Các ứng dụng có dấu tích sẽ hiển thị trên màn hình chính CarPlay. Cắm lại CarPlay nếu chưa cập nhật.", @"Checked apps appear on the CarPlay home screen. Reconnect CarPlay to refresh.");
        default:
            return CPVN_L(@"Chọn ứng dụng mặc định cho khung Chia đôi màn hình.", @"Select the default app for this split-screen pane.");
    }
}

static UITableViewCell *list_cell(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip)
{
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"app"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"app"];
    NSDictionary *app = appListOf(self)[ip.row];
    NSString *bundleID = app[@"bundleID"];
    cell.textLabel.text = app[@"name"];

    UIImage *icon = [UIImage imageWithData:app[@"iconImage"]];
    if (icon)
    {
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)];
        icon = [renderer imageWithActions:CPVN_HEAP(^(UIGraphicsImageRendererContext *ctx) {
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:6.5] addClip];
            [icon drawInRect:CGRectMake(0, 0, 29, 29)];
        })];
    }
    cell.imageView.image = icon;

    CPVNAppListMode mode = modeOf(self);
    BOOL checked = NO;
    if (mode == CPVNAppListModeDashboard)
    {
        checked = ![CPVNExcludedApps() containsObject:bundleID];
    }
    else if (mode == CPVNAppListModeSplitLeft)
    {
        checked = [bundleID isEqualToString:CPVNSplitLeftApp()];
    }
    else if (mode == CPVNAppListModeSplitRight)
    {
        checked = [bundleID isEqualToString:CPVNSplitRightApp()];
    }
    cell.accessoryType = checked ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

static void list_didSelect(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip)
{
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSString *bundleID = appListOf(self)[ip.row][@"bundleID"];
    CPVNAppListMode mode = modeOf(self);
    if (mode == CPVNAppListModeLaunch)
    {
        BOOL testMode = CPVNTestOnMainScreen();
        CPVNLog(@"User tapped Launch Single (%@, testMode=%d)", bundleID, testMode);
        [DistCenter() postNotificationName:CPVN_LAUNCH_NOTIFICATION object:nil userInfo:@{
            @"identifier": bundleID,
            @"testMode": @(testMode)
        }];
        return;
    }
    if (mode == CPVNAppListModeSplitLeft)
    {
        CPVNPrefsSet(@"splitLeftApp", bundleID);
        postPrefsChanged(kCPVNPrefsSplitLayout);
        [((UIViewController *)self).navigationController popViewControllerAnimated:YES];
        return;
    }
    if (mode == CPVNAppListModeSplitRight)
    {
        CPVNPrefsSet(@"splitRightApp", bundleID);
        postPrefsChanged(kCPVNPrefsSplitLayout);
        [((UIViewController *)self).navigationController popViewControllerAnimated:YES];
        return;
    }
    NSMutableArray *excluded = [CPVNExcludedApps() mutableCopy];
    if ([excluded containsObject:bundleID])
    {
        [excluded removeObject:bundleID];
    }
    else
    {
        [excluded addObject:bundleID];
    }
    CPVNPrefsSet(@"excludedApps", excluded);
    postPrefsChanged(kCPVNPrefsAppLibrary);
    [tv reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
}

static UIViewController *makeAppListController(NSArray *apps, CPVNAppListMode mode)
{
    UITableViewController *vc = [(UITableViewController *)[gListClass alloc] initWithStyle:UITableViewStyleInsetGrouped];
    objc_setAssociatedObject(vc, &kAppListKey, apps, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(vc, &kModeKey, @(mode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    switch (mode)
    {
        case CPVNAppListModeLaunch:     vc.title = CPVN_L(@"Mở lên CarPlay", @"Launch on CarPlay"); break;
        case CPVNAppListModeDashboard:  vc.title = CPVN_L(@"Ứng dụng CarPlay", @"Home Screen Apps"); break;
        case CPVNAppListModeSplitLeft:  vc.title = CPVN_L(@"Chọn app bên trái", @"Left Pane App"); break;
        case CPVNAppListModeSplitRight: vc.title = CPVN_L(@"Chọn app bên phải", @"Right Pane App"); break;
    }
    return vc;
}

#pragma mark - Runtime Class Registration

__attribute__((constructor)) static void registerCPVNPrefsClasses(void)
{
    gRootSuper = objc_getClass("PSViewController") ?: [UIViewController class];
    if (!objc_getClass("CPVNRootController"))
    {
        Class c = objc_allocateClassPair(gRootSuper, "CPVNRootController", 0);
        CPVNAddMethod(c, @"viewDidLoad", (void *)root_viewDidLoad, "v@:");
        CPVNAddMethod(c, @"viewWillAppear:", (void *)root_viewWillAppear, "v@:B");
        CPVNAddMethod(c, @"viewDidDisappear:", (void *)root_viewDidDisappear, "v@:B");
        CPVNAddMethod(c, @"numberOfSectionsInTableView:", (void *)root_numberOfSections, "q@:@");
        CPVNAddMethod(c, @"tableView:numberOfRowsInSection:", (void *)root_numberOfRows, "q@:@q");
        CPVNAddMethod(c, @"tableView:titleForHeaderInSection:", (void *)root_header, "@@:@q");
        CPVNAddMethod(c, @"tableView:titleForFooterInSection:", (void *)root_footer, "@@:@q");
        CPVNAddMethod(c, @"tableView:cellForRowAtIndexPath:", (void *)root_cell, "@@:@@");
        CPVNAddMethod(c, @"tableView:didSelectRowAtIndexPath:", (void *)root_didSelect, "v@:@@");
        CPVNAddMethod(c, @"switchChanged:", (void *)root_switchChanged, "v@:@");
        CPVNAddMethod(c, @"ratioChanged:", (void *)root_ratioChanged, "v@:@");
        Protocol *ds = objc_getProtocol("UITableViewDataSource");
        Protocol *dg = objc_getProtocol("UITableViewDelegate");
        if (ds) class_addProtocol(c, ds);
        if (dg) class_addProtocol(c, dg);
        objc_registerClassPair(c);
    }

    gListClass = objc_getClass("CPVNAppListController");
    if (!gListClass)
    {
        Class c = objc_allocateClassPair([UITableViewController class], "CPVNAppListController", 0);
        CPVNAddMethod(c, @"tableView:numberOfRowsInSection:", (void *)list_numberOfRows, "q@:@q");
        CPVNAddMethod(c, @"tableView:titleForFooterInSection:", (void *)list_footer, "@@:@q");
        CPVNAddMethod(c, @"tableView:cellForRowAtIndexPath:", (void *)list_cell, "@@:@@");
        CPVNAddMethod(c, @"tableView:didSelectRowAtIndexPath:", (void *)list_didSelect, "v@:@@");
        objc_registerClassPair(c);
        gListClass = c;
    }
}
