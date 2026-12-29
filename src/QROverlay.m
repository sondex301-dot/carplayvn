// Payment QR Code overlay for CarPlayVN (custom qr.png/qr.jpg or generated CIQRCodeGenerator)
// Uses runtime-registered class (no @implementation) for clean arm64e Linux cross-compilation.
#import "common.h"
#import <CoreImage/CoreImage.h>

static UIView *gBackdrop = nil;
static id gQRTarget = nil;

static void qr_dismissOverlay(id self, SEL _cmd)
{
    CPVNQROverlayHide();
}

static id getQRTarget(void)
{
    static Class cls = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = objc_getClass("CPVNQROverlayTarget");
        if (!cls)
        {
            cls = objc_allocateClassPair([NSObject class], "CPVNQROverlayTarget", 0);
            CPVNAddMethod(cls, @"dismissOverlay", (void *)qr_dismissOverlay, "v@:");
            objc_registerClassPair(cls);
        }
    });
    if (!gQRTarget)
    {
        gQRTarget = [[cls alloc] init];
    }
    return gQRTarget;
}

static UIImage *loadCustomQRImage(void)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *names = @[@"qr.png", @"qr.jpg", @"qr.jpeg"];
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

static UIImage *generateQRCodeImage(NSString *payload)
{
    if (!payload || payload.length == 0)
    {
        payload = @"CarPlayVN";
    }
    NSData *data = [payload dataUsingEncoding:NSUTF8StringEncoding];
    if (!data)
    {
        return nil;
    }
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    if (!filter)
    {
        return nil;
    }
    [filter setValue:data forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];

    CIImage *ciImage = [filter outputImage];
    if (!ciImage)
    {
        return nil;
    }
    CIImage *scaled = [ciImage imageByApplyingTransform:CGAffineTransformMakeScale(10.0, 10.0)];
    CIContext *context = [CIContext contextWithOptions:nil];
    CGImageRef cgImage = [context createCGImage:scaled fromRect:scaled.extent];
    if (!cgImage)
    {
        return nil;
    }
    UIImage *result = [UIImage imageWithCGImage:cgImage];
    CGImageRelease(cgImage);
    return result;
}

void CPVNQROverlayHide(void)
{
    if (!gBackdrop)
    {
        return;
    }
    UIView *viewToRemove = gBackdrop;
    gBackdrop = nil;
    [UIView animateWithDuration:0.2 animations:CPVN_HEAP(^{
        viewToRemove.alpha = 0.0;
    }) completion:CPVN_HEAP(^(BOOL finished) {
        [viewToRemove removeFromSuperview];
    })];
}

void CPVNQROverlayToggleInView(UIView *parentView)
{
    if (gBackdrop)
    {
        CPVNQROverlayHide();
        return;
    }
    if (!parentView)
    {
        return;
    }
    CPVNPrefsReload();

    CGRect bounds = parentView.bounds;
    gBackdrop = [[UIView alloc] initWithFrame:bounds];
    gBackdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.68];
    gBackdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gBackdrop.alpha = 0.0;

    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:getQRTarget() action:NSSelectorFromString(@"dismissOverlay")];
    [gBackdrop addGestureRecognizer:dismissTap];

    CGFloat maxCardSize = MIN(bounds.size.height - 32.0, 340.0);
    if (maxCardSize < 160.0)
    {
        maxCardSize = MIN(bounds.size.height - 16.0, bounds.size.width - 32.0);
    }
    CGFloat cardWidth = MIN(maxCardSize, bounds.size.width - 40.0);
    CGFloat labelHeight = 28.0;
    CGFloat buttonHeight = 34.0;
    CGFloat qrSize = MAX(80.0, MIN(cardWidth - 28.0, maxCardSize - labelHeight - buttonHeight - 36.0));
    CGFloat cardHeight = qrSize + labelHeight + buttonHeight + 36.0;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cardWidth, cardHeight)];
    card.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 18.0;
    card.layer.shadowColor = [[UIColor blackColor] CGColor];
    card.layer.shadowOpacity = 0.35;
    card.layer.shadowRadius = 16.0;
    card.layer.shadowOffset = CGSizeMake(0, 6);
    [gBackdrop addSubview:card];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 10, cardWidth - 24, labelHeight)];
    titleLabel.text = CPVNQRLabel();
    titleLabel.textColor = [UIColor colorWithWhite:0.1 alpha:1.0];
    titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    titleLabel.textAlignment = NSTextAlignmentCenter;
    titleLabel.adjustsFontSizeToFitWidth = YES;
    titleLabel.minimumScaleFactor = 0.7;
    [card addSubview:titleLabel];

    UIImage *qrImage = loadCustomQRImage() ?: generateQRCodeImage(CPVNQRPayload());
    UIImageView *qrView = [[UIImageView alloc] initWithFrame:CGRectMake((cardWidth - qrSize) * 0.5, 10 + labelHeight + 4, qrSize, qrSize)];
    qrView.image = qrImage;
    qrView.contentMode = UIViewContentModeScaleAspectFit;
    qrView.layer.magnificationFilter = kCAFilterNearest;
    qrView.backgroundColor = [UIColor whiteColor];
    [card addSubview:qrView];

    UIButton *closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    closeButton.frame = CGRectMake((cardWidth - 120.0) * 0.5, cardHeight - buttonHeight - 10.0, 120.0, buttonHeight);
    closeButton.backgroundColor = [UIColor colorWithRed:0.0 green:0.48 blue:0.36 alpha:1.0];
    closeButton.layer.cornerRadius = buttonHeight * 0.5;
    [closeButton setTitle:CPVN_L(@"Đóng", @"Close") forState:UIControlStateNormal];
    [closeButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    closeButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [closeButton addTarget:getQRTarget() action:NSSelectorFromString(@"dismissOverlay") forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:closeButton];

    [parentView addSubview:gBackdrop];
    [parentView bringSubviewToFront:gBackdrop];

    [UIView animateWithDuration:0.2 animations:CPVN_HEAP(^{
        gBackdrop.alpha = 1.0;
    })];
}
