// Draggable GPS Speed Bubble overlay with overspeed alert for CarPlayVN
// Uses runtime-registered class (no @implementation) for clean arm64e Linux cross-compilation.
#import "common.h"
#import <CoreLocation/CoreLocation.h>
#import <AudioToolbox/AudioToolbox.h>

static UIView *gBubbleView = nil;
static UILabel *gSpeedLabel = nil;
static UILabel *gUnitLabel = nil;
static UILabel *gLimitLabel = nil;
static CLLocationManager *gLocationManager = nil;
static id gBubbleController = nil;
static __weak UIView *gParentView = nil;
static BOOL gVisible = NO;
static CFAbsoluteTime gLastAlertTime = 0;
static NSInteger gCurrentSpeedKmh = 0;

static void updateBubbleAppearance(void);

static CGPoint clampedCenter(CGPoint proposed, CGSize bubbleSize, CGRect bounds)
{
    CGFloat halfW = bubbleSize.width * 0.5;
    CGFloat halfH = bubbleSize.height * 0.5;
    CGFloat minX = halfW + 4.0;
    CGFloat maxX = MAX(minX, bounds.size.width - halfW - 4.0);
    CGFloat minY = halfH + 4.0;
    CGFloat maxY = MAX(minY, bounds.size.height - halfH - 4.0);
    CGFloat x = MIN(MAX(proposed.x, minX), maxX);
    CGFloat y = MIN(MAX(proposed.y, minY), maxY);
    return CGPointMake(x, y);
}

static void saveBubbleNormalizedPosition(CGPoint center, CGRect bounds)
{
    if (bounds.size.width <= 1.0 || bounds.size.height <= 1.0)
    {
        return;
    }
    CGFloat nx = center.x / bounds.size.width;
    CGFloat ny = center.y / bounds.size.height;
    CPVNPrefsSet(@"speedBubbleX", @(nx));
    CPVNPrefsSet(@"speedBubbleY", @(ny));
}

static CGPoint loadBubbleInitialCenter(CGRect bounds)
{
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:CPVN_PREFS_PLIST];
    NSNumber *nx = prefs[@"speedBubbleX"];
    NSNumber *ny = prefs[@"speedBubbleY"];
    CGFloat x = nx ? [nx doubleValue] * bounds.size.width : (bounds.size.width - 54.0);
    CGFloat y = ny ? [ny doubleValue] * bounds.size.height : 58.0;
    return clampedCenter(CGPointMake(x, y), CGSizeMake(76.0, 76.0), bounds);
}

static void updateBubbleAppearance(void)
{
    if (!gBubbleView)
    {
        return;
    }
    NSInteger limit = CPVNSpeedLimitKmh();
    BOOL overSpeed = (limit > 0 && gCurrentSpeedKmh > limit);

    [gSpeedLabel setText:[NSString stringWithFormat:@"%ld", (long)gCurrentSpeedKmh]];
    if (limit > 0)
    {
        [gLimitLabel setText:[NSString stringWithFormat:@"Max %ld", (long)limit]];
    }
    else
    {
        [gLimitLabel setText:CPVN_L(@"Tắt CB", @"No Max")];
    }

    if (overSpeed)
    {
        [gBubbleView setBackgroundColor:[UIColor colorWithRed:0.85 green:0.12 blue:0.12 alpha:0.92]];
        gBubbleView.layer.borderColor = [[UIColor colorWithRed:1.0 green:0.42 blue:0.42 alpha:1.0] CGColor];
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - gLastAlertTime >= 8.0)
        {
            gLastAlertTime = now;
            AudioServicesPlaySystemSound(1057);
        }
    }
    else
    {
        [gBubbleView setBackgroundColor:[UIColor colorWithWhite:0.06 alpha:0.85]];
        if (limit > 0)
        {
            gBubbleView.layer.borderColor = [[UIColor colorWithRed:0.20 green:0.82 blue:0.55 alpha:0.95] CGColor];
        }
        else
        {
            gBubbleView.layer.borderColor = [[UIColor colorWithWhite:0.75 alpha:0.75] CGColor];
        }
    }
}

static void sb_didUpdateLocations(id self, SEL _cmd, CLLocationManager *manager, NSArray<CLLocation *> *locations)
{
    CLLocation *loc = [locations lastObject];
    if (!loc)
    {
        return;
    }
    double mps = loc.speed;
    NSInteger kmh = (mps > 0.0) ? (NSInteger)llround(mps * 3.6) : 0;
    if (kmh < 0)
    {
        kmh = 0;
    }
    gCurrentSpeedKmh = kmh;
    dispatch_async(dispatch_get_main_queue(), CPVN_HEAP(^{
        updateBubbleAppearance();
    }));
}

static void sb_didFailWithError(id self, SEL _cmd, CLLocationManager *manager, NSError *error)
{
    CPVNLog(@"SpeedBubble CLLocation error: %@", error.localizedDescription);
}

static void sb_handlePan(id self, SEL _cmd, UIPanGestureRecognizer *pan)
{
    UIView *parent = gParentView;
    if (!gBubbleView || !parent)
    {
        return;
    }
    CGPoint translation = [pan translationInView:parent];
    CGPoint nextCenter = CGPointMake(gBubbleView.center.x + translation.x, gBubbleView.center.y + translation.y);
    gBubbleView.center = clampedCenter(nextCenter, gBubbleView.bounds.size, parent.bounds);
    [pan setTranslation:CGPointZero inView:parent];

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled)
    {
        saveBubbleNormalizedPosition(gBubbleView.center, parent.bounds);
    }
}

static void sb_handleTap(id self, SEL _cmd, UITapGestureRecognizer *tap)
{
    if (tap.state != UIGestureRecognizerStateEnded)
    {
        return;
    }
    NSInteger current = CPVNSpeedLimitKmh();
    NSInteger next = 50;
    switch (current)
    {
        case 50:  next = 60;  break;
        case 60:  next = 80;  break;
        case 80:  next = 100; break;
        case 100: next = 120; break;
        case 120: next = 0;   break;
        case 0:   next = 50;  break;
        default:  next = 60;  break;
    }
    CPVNPrefsSet(@"speedLimitKmh", @(next));
    [DistCenter() postNotification:[NSNotification notificationWithName:CPVN_PREFS_CHANGED_NOTIF object:kCPVNPrefsSpeedBubble]];
    gLastAlertTime = 0;
    updateBubbleAppearance();
    CPVNLog(@"SpeedBubble limit cycled: %ld -> %ld", (long)current, (long)next);
}

static id getBubbleController(void)
{
    static Class cls = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = objc_getClass("CPVNSpeedBubbleController");
        if (!cls)
        {
            cls = objc_allocateClassPair([NSObject class], "CPVNSpeedBubbleController", 0);
            CPVNAddMethod(cls, @"locationManager:didUpdateLocations:", (void *)sb_didUpdateLocations, "v@:@@");
            CPVNAddMethod(cls, @"locationManager:didFailWithError:", (void *)sb_didFailWithError, "v@:@@");
            CPVNAddMethod(cls, @"handlePan:", (void *)sb_handlePan, "v@:@");
            CPVNAddMethod(cls, @"handleTap:", (void *)sb_handleTap, "v@:@");
            Protocol *clProto = objc_getProtocol("CLLocationManagerDelegate");
            if (clProto)
            {
                class_addProtocol(cls, clProto);
            }
            objc_registerClassPair(cls);
        }
    });
    if (!gBubbleController)
    {
        gBubbleController = [[cls alloc] init];
    }
    return gBubbleController;
}

static void startLocationUpdates(void)
{
    @try
    {
        if (!gLocationManager)
        {
            gLocationManager = [[CLLocationManager alloc] init];
            gLocationManager.delegate = (id<CLLocationManagerDelegate>)getBubbleController();
            gLocationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation;
            gLocationManager.distanceFilter = kCLDistanceFilterNone;
            gLocationManager.activityType = CLActivityTypeAutomotiveNavigation;
        }
        if ([gLocationManager respondsToSelector:@selector(requestWhenInUseAuthorization)])
        {
            CLAuthorizationStatus status = [gLocationManager authorizationStatus];
            if (status == kCLAuthorizationStatusNotDetermined)
            {
                [gLocationManager requestWhenInUseAuthorization];
            }
        }
        [gLocationManager startUpdatingLocation];
    }
    @catch (NSException *e)
    {
        CPVNLog(@"SpeedBubble startLocationUpdates failed: %@", e);
    }
}

void CPVNSpeedBubbleAttachToView(UIView *parentView)
{
    if (!parentView)
    {
        return;
    }
    CPVNPrefsReload();
    gParentView = parentView;

    if (!gBubbleView)
    {
        CGFloat size = 76.0;
        gBubbleView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size, size)];
        gBubbleView.layer.cornerRadius = 38.0;
        gBubbleView.layer.borderWidth = 2.5;
        gBubbleView.layer.masksToBounds = YES;

        gSpeedLabel = [[UILabel alloc] initWithFrame:CGRectMake(4, 12, size - 8, 30)];
        gSpeedLabel.textAlignment = NSTextAlignmentCenter;
        gSpeedLabel.textColor = [UIColor whiteColor];
        gSpeedLabel.font = [UIFont monospacedDigitSystemFontOfSize:26 weight:UIFontWeightBold];
        gSpeedLabel.adjustsFontSizeToFitWidth = YES;
        gSpeedLabel.minimumScaleFactor = 0.6;
        [gBubbleView addSubview:gSpeedLabel];

        gUnitLabel = [[UILabel alloc] initWithFrame:CGRectMake(4, 39, size - 8, 13)];
        gUnitLabel.textAlignment = NSTextAlignmentCenter;
        gUnitLabel.textColor = [UIColor colorWithWhite:0.88 alpha:0.95];
        gUnitLabel.font = [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
        gUnitLabel.text = @"km/h";
        [gBubbleView addSubview:gUnitLabel];

        gLimitLabel = [[UILabel alloc] initWithFrame:CGRectMake(4, 53, size - 8, 13)];
        gLimitLabel.textAlignment = NSTextAlignmentCenter;
        gLimitLabel.textColor = [UIColor colorWithWhite:0.92 alpha:0.9];
        gLimitLabel.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightMedium];
        [gBubbleView addSubview:gLimitLabel];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:getBubbleController() action:NSSelectorFromString(@"handlePan:")];
        [gBubbleView addGestureRecognizer:pan];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:getBubbleController() action:NSSelectorFromString(@"handleTap:")];
        [gBubbleView addGestureRecognizer:tap];
    }

    if (gBubbleView.superview != parentView)
    {
        [gBubbleView removeFromSuperview];
        [parentView addSubview:gBubbleView];
    }
    gBubbleView.center = loadBubbleInitialCenter(parentView.bounds);
    [parentView bringSubviewToFront:gBubbleView];
    gBubbleView.hidden = NO;
    gVisible = YES;
    updateBubbleAppearance();
    startLocationUpdates();
}

void CPVNSpeedBubbleDetach(void)
{
    @try
    {
        if (gLocationManager)
        {
            [gLocationManager stopUpdatingLocation];
        }
    }
    @catch (NSException *e) {}

    if (gBubbleView)
    {
        [gBubbleView removeFromSuperview];
        gBubbleView = nil;
        gSpeedLabel = nil;
        gUnitLabel = nil;
        gLimitLabel = nil;
    }
    gParentView = nil;
    gVisible = NO;
    gCurrentSpeedKmh = 0;
}

void CPVNSpeedBubbleToggle(UIView *parentView)
{
    if (gVisible && gBubbleView && !gBubbleView.hidden)
    {
        CPVNSpeedBubbleDetach();
    }
    else
    {
        CPVNSpeedBubbleAttachToView(parentView);
    }
}

BOOL CPVNSpeedBubbleIsVisible(void)
{
    return gVisible && gBubbleView && !gBubbleView.hidden;
}
