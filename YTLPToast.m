#import "YTLPToast.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static UIView *ytlp_currentToast = nil;
static NSUInteger ytlp_toastGeneration = 0;

// YouTube's own HUD, used as a fallback (or when ytlp_native_toast is set)
static void ytlp_showNativeToast(NSString *text) {
    Class HUD = objc_getClass("GOOHUDManagerInternal");
    Class HUDMsg = objc_getClass("YTHUDMessage");
    if (!HUD || !HUDMsg) return;
    id hud = ((id (*)(id, SEL))objc_msgSend)(HUD, sel_getUid("sharedInstance"));
    id message = ((id (*)(id, SEL, id))objc_msgSend)(HUDMsg, sel_getUid("messageWithText:"), text);
    if (hud && message) {
        ((void (*)(id, SEL, id))objc_msgSend)(hud, sel_getUid("showMessageMainThread:"), message);
    }
}

static UIWindow *ytlp_toastWindow(void) {
    UIWindow *fallback = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden) continue;
            if (window.isKeyWindow) return window;
            if (!fallback && window.windowLevel == UIWindowLevelNormal) fallback = window;
        }
    }
    return fallback;
}

// Dynamic colors: resolved with the trait collection of the view they end up in, i.e. the appearance
// of the window (device setting or the app's own override).
static UIColor *ytlp_toastBackgroundColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.16 green:0.16 blue:0.17 alpha:0.98]
            : [UIColor colorWithRed:0.96 green:0.96 blue:0.97 alpha:0.98];
    }];
}

static UIColor *ytlp_toastTextColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:0.96 alpha:1.0]
            : [UIColor colorWithWhite:0.08 alpha:1.0];
    }];
}

static void ytlp_presentToast(NSString *text) {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"ytlp_native_toast"]) {
        ytlp_showNativeToast(text);
        return;
    }
    UIWindow *window = ytlp_toastWindow();
    if (!window) {
        ytlp_showNativeToast(text);
        return;
    }

    // Replace a toast that is still on screen
    UIView *previous = ytlp_currentToast;
    ytlp_currentToast = nil;
    [previous removeFromSuperview];
    NSUInteger generation = ++ytlp_toastGeneration;

    UIView *toast = [[UIView alloc] init];
    toast.translatesAutoresizingMaskIntoConstraints = NO;
    toast.userInteractionEnabled = NO;
    toast.backgroundColor = ytlp_toastBackgroundColor();
    toast.layer.cornerRadius = 12.0;
    toast.layer.shadowColor = [UIColor blackColor].CGColor;
    toast.layer.shadowOpacity = 0.25f;
    toast.layer.shadowRadius = 8.0;
    toast.layer.shadowOffset = CGSizeMake(0.0, 2.0);
    toast.alpha = 0.0;

    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.numberOfLines = 0;
    label.textColor = ytlp_toastTextColor();
    label.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    label.text = text;
    [toast addSubview:label];
    [window addSubview:toast];

    UILayoutGuide *safe = window.safeAreaLayoutGuide;
    NSLayoutConstraint *preferredWidth = [toast.widthAnchor constraintEqualToConstant:560.0];
    preferredWidth.priority = UILayoutPriorityDefaultLow; // fills the width on phones, capped on iPad
    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:toast.topAnchor constant:14.0],
        [label.bottomAnchor constraintEqualToAnchor:toast.bottomAnchor constant:-14.0],
        [label.leadingAnchor constraintEqualToAnchor:toast.leadingAnchor constant:16.0],
        [label.trailingAnchor constraintEqualToAnchor:toast.trailingAnchor constant:-16.0],
        [toast.centerXAnchor constraintEqualToAnchor:window.centerXAnchor],
        [toast.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:12.0],
        [toast.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-12.0],
        [toast.widthAnchor constraintLessThanOrEqualToConstant:560.0],
        [toast.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-62.0],
        preferredWidth,
    ]];

    ytlp_currentToast = toast;
    toast.transform = CGAffineTransformMakeTranslation(0.0, 12.0);
    [UIView animateWithDuration:0.2 animations:^{
        toast.alpha = 1.0;
        toast.transform = CGAffineTransformIdentity;
    }];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);

    NSTimeInterval visible = MIN(4.0, 1.8 + (NSTimeInterval)text.length * 0.04);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(visible * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation != ytlp_toastGeneration) return; // a newer toast took over
        [UIView animateWithDuration:0.25 animations:^{
            toast.alpha = 0.0;
        } completion:^(BOOL finished) {
            if (generation == ytlp_toastGeneration) ytlp_currentToast = nil;
            [toast removeFromSuperview];
        }];
    });
}

void YTLPShowToast(NSString *text) {
    if (text.length == 0) return;
    if ([NSThread isMainThread]) {
        ytlp_presentToast(text);
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{ ytlp_presentToast(text); });
    }
}
