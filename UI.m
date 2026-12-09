// Cubix Max intro + key screen – Objective-C port of Cubix20.lua (Theos tweak).
// Layout values, colors, easings, timeline and the Platoboost flow are taken from the Lua.
// Canvas scale: k = clamp(min(viewW/960, viewH/720), .5, 1.35)  (same as Lua getCanvasScale).

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import <CommonCrypto/CommonDigest.h>
#import <dlfcn.h>

// ═════════════════════════ CONFIG ═════════════════════════
static NSString *const kTitle       = @"Cubix Max";
static NSString *const kTagline     = @"Explore new possibilities, take control, and unlock the power to dominate.";
static const long      kPBService   = 36611;
static NSString *const kPBSecret    = @"REPLACE_WITH_A_NEW_SECRET";   // must match your Platoboost secret
static const BOOL      kPBUseNonce  = YES;
static const double    kAPITimeout  = 12;
static const BOOL      kSkipIntro   = NO;
static const BOOL      kRememberKey = YES;
static const double    kBlurAlphaMax = 1.0;
static const int       kWaveCols    = 90;
static NSString *const kSaveKey     = @"Cubix_key";
static NSString *const kPBHosts[]   = { @"https://api.platoboost.com", @"https://api.platoboost.net" };

static void CubixOnGranted(NSString *key) { NSLog(@"[Cubix] Access granted"); }

// ═════════════════════════ colors ═════════════════════════
#define RGB(r,g,b)  [UIColor colorWithRed:(r)/255.0 green:(g)/255.0 blue:(b)/255.0 alpha:1]
#define PURPLE      RGB(150, 90, 255)
#define LAVENDER    RGB(205, 182, 255)
#define SOFT        RGB(232, 224, 248)
#define MUTED       RGB(150, 140, 175)
#define OK_COL      RGB(150, 235, 190)
#define ERR_COL     RGB(255, 120, 140)
#define WHITE       [UIColor whiteColor]
#define INK         RGB(16, 10, 30)

// ═════════════════════════ resources / fonts ═════════════════════════
static NSString *ResPath(NSString *name) {
    NSMutableArray *dirs = [NSMutableArray new];
    Dl_info di;
    if (dladdr((void *)&ResPath, &di) && di.dli_fname)
        [dirs addObject:[[NSString stringWithUTF8String:di.dli_fname] stringByDeletingLastPathComponent]];
    NSString *bp = NSBundle.mainBundle.bundlePath;
    [dirs addObjectsFromArray:@[bp, [bp stringByAppendingPathComponent:@"Frameworks"],
        @"/var/jb/Library/Application Support/CubixUI", @"/Library/Application Support/CubixUI"]];
    for (NSString *d in dirs)
        for (NSString *sub in @[@"", @"CubixUI", @"resources"]) {
            NSString *p = [[d stringByAppendingPathComponent:sub] stringByAppendingPathComponent:name];
            if ([NSFileManager.defaultManager fileExistsAtPath:p]) return p;
        }
    return nil;
}
static void RegisterFonts(void) {
    for (NSString *n in @[@"Montserrat-Regular.ttf", @"Montserrat-Medium.ttf", @"Montserrat-Bold.ttf"]) {
        NSString *p = ResPath(n);
        if (p) CTFontManagerRegisterFontsForURL((__bridge CFURLRef)[NSURL fileURLWithPath:p], kCTFontManagerScopeProcess, NULL);
    }
}
// weight: 0 Regular, 1 Medium, 2 Bold
static UIFont *F(int w, CGFloat size) {
    NSString *n = w == 2 ? @"Montserrat-Bold" : w == 1 ? @"Montserrat-Medium" : @"Montserrat-Regular";
    UIFont *f = [UIFont fontWithName:n size:size];
    if (f) return f;
    return [UIFont systemFontOfSize:size weight:w == 2 ? UIFontWeightBold : w == 1 ? UIFontWeightMedium : UIFontWeightRegular];
}

// ═════════════════════════ tween engine ═════════════════════════
typedef NS_ENUM(int, ES) { ES_Linear, ES_Sine, ES_Quad, ES_Quart, ES_Quint, ES_Back };
typedef NS_ENUM(int, ED) { ED_Out, ED_In, ED_InOut };

static double easeIn(ES s, double t) {
    switch (s) {
        case ES_Sine:  return 1 - cos(t * M_PI_2);
        case ES_Quad:  return t * t;
        case ES_Quart: return t * t * t * t;
        case ES_Quint: return t * t * t * t * t;
        case ES_Back:  { double c = 1.70158; return t * t * ((c + 1) * t - c); }
        default:       return t;
    }
}
static double ease(ES s, ED d, double t) {
    t = MAX(0, MIN(1, t));
    if (s == ES_Linear) return t;
    if (d == ED_In)  return easeIn(s, t);
    if (d == ED_Out) return 1 - easeIn(s, 1 - t);
    return t < 0.5 ? easeIn(s, 2 * t) / 2 : 1 - easeIn(s, 2 - 2 * t) / 2;
}
static inline double L(double a, double b, double p) { return a + (b - a) * p; }
static UIColor *LC(UIColor *a, UIColor *b, double p) {
    CGFloat r1, g1, b1, a1, r2, g2, b2, a2;
    [a getRed:&r1 green:&g1 blue:&b1 alpha:&a1];
    [b getRed:&r2 green:&g2 blue:&b2 alpha:&a2];
    return [UIColor colorWithRed:L(r1,r2,p) green:L(g1,g2,p) blue:L(b1,b2,p) alpha:L(a1,a2,p)];
}

@interface CBTween : NSObject
@property (nonatomic) double dur, delay, elapsed;
@property (nonatomic) ES st;
@property (nonatomic) ED dr;
@property (nonatomic) BOOL started, cancelled, loops, reverses;
@property (nonatomic, copy) void (^begin)(void);
@property (nonatomic, copy) void (^step)(double);
- (void)cancel;
@end
@implementation CBTween
- (void)cancel { _cancelled = YES; }
@end

@interface CBEngine : NSObject {
    CADisplayLink *_link; double _last;
}
@property (nonatomic, strong) NSMutableArray<CBTween *> *tweens;
@property (nonatomic, strong) NSMutableArray *frameCbs; // void(^)(double dt)
+ (instancetype)shared;
- (void)start;
- (void)stop;
@end
@implementation CBEngine
+ (instancetype)shared {
    static CBEngine *e; static dispatch_once_t o;
    dispatch_once(&o, ^{ e = [CBEngine new]; e.tweens = [NSMutableArray new]; e.frameCbs = [NSMutableArray new]; });
    return e;
}
- (void)start {
    if (_link) return;
    _last = 0;
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)stop { [_link invalidate]; _link = nil; [self.tweens removeAllObjects]; [self.frameCbs removeAllObjects]; }
- (void)tick:(CADisplayLink *)l {
    double dt = _last ? MIN(l.timestamp - _last, 0.1) : 1.0 / 60;
    _last = l.timestamp;
    NSArray *snap = [self.tweens copy];
    for (CBTween *t in snap) {
        if (t.cancelled) continue;
        t.elapsed += dt;
        if (t.elapsed < t.delay) continue;
        if (!t.started) { t.started = YES; if (t.begin) t.begin(); }
        double local = t.elapsed - t.delay;
        if (t.loops) {
            double cyc = t.reverses ? t.dur * 2 : t.dur;
            local = fmod(local, cyc);
            double x = (!t.reverses || local < t.dur) ? local / t.dur : 1 - (local - t.dur) / t.dur;
            t.step(ease(t.st, t.dr, x));
        } else {
            double p = t.dur <= 0 ? 1 : MIN(1, local / t.dur);
            t.step(ease(t.st, t.dr, p));
            if (p >= 1) t.cancelled = YES;
        }
    }
    [self.tweens filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CBTween *t, id b) { return !t.cancelled; }]];
    for (void (^cb)(double) in [self.frameCbs copy]) cb(dt);
}
@end

static CBTween *TW(double dur, ES st, ED dr, double delay, void (^begin)(void), void (^step)(double)) {
    CBTween *t = [CBTween new];
    t.dur = dur; t.st = st; t.dr = dr; t.delay = delay; t.begin = begin; t.step = step;
    [[CBEngine shared].tweens addObject:t];
    return t;
}
static CBTween *TWf(double dur, ES st, ED dr, double delay, double (^get)(void), void (^set)(double), double to) {
    __block double from = 0;
    return TW(dur, st, dr, delay, ^{ from = get(); }, ^(double p) { set(L(from, to, p)); });
}
static CBTween *TWAlpha(UIView *v, double to, double dur, ES st, ED dr, double dl) {
    return TWf(dur, st, dr, dl, ^double{ return v.alpha; }, ^(double x) { v.alpha = x; }, to);
}
static CBTween *TWCenter(UIView *v, CGPoint to, double dur, ES st, ED dr, double dl) {
    __block CGPoint f;
    return TW(dur, st, dr, dl, ^{ f = v.center; }, ^(double p) { v.center = CGPointMake(L(f.x, to.x, p), L(f.y, to.y, p)); });
}
static CBTween *TWSize(UIView *v, CGSize to, double dur, ES st, ED dr, double dl) {
    __block CGSize f;
    return TW(dur, st, dr, dl, ^{ f = v.bounds.size; }, ^(double p) {
        v.bounds = CGRectMake(0, 0, L(f.width, to.width, p), L(f.height, to.height, p));
    });
}
static CBTween *TWScale(UIView *v, double to, double dur, ES st, ED dr, double dl) {
    return TWf(dur, st, dr, dl, ^double{ return v.transform.a; }, ^(double x) { v.transform = CGAffineTransformMakeScale(x, x); }, to);
}
static CBTween *TWText(UILabel *l, UIColor *to, double dur, ES st, ED dr, double dl) {
    __block UIColor *f;
    return TW(dur, st, dr, dl, ^{ f = l.textColor; }, ^(double p) { l.textColor = LC(f, to, p); });
}
static CBTween *TWBorder(CALayer *ly, UIColor *to, double dur, ES st, ED dr, double dl) {
    __block UIColor *f;
    return TW(dur, st, dr, dl, ^{ f = [UIColor colorWithCGColor:ly.borderColor ?: UIColor.clearColor.CGColor]; },
              ^(double p) { ly.borderColor = LC(f, to, p).CGColor; });
}
static void At(double t, void (^b)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), b);
}

// ═════════════════════════ small views ═════════════════════════
@interface CBGrad : UIView
@property (nonatomic, readonly) CAGradientLayer *g;
@end
@implementation CBGrad
+ (Class)layerClass { return CAGradientLayer.class; }
- (CAGradientLayer *)g { return (CAGradientLayer *)self.layer; }
@end

static void GradRot(CAGradientLayer *g, double deg) { // Roblox UIGradient.Rotation
    double r = deg * M_PI / 180;
    g.startPoint = CGPointMake(0.5 - cos(r) / 2, 0.5 - sin(r) / 2);
    g.endPoint   = CGPointMake(0.5 + cos(r) / 2, 0.5 + sin(r) / 2);
}
static UIImage *GlowImg(void) { // stands in for the soft radial glow asset
    static UIImage *img; static dispatch_once_t o;
    dispatch_once(&o, ^{
        CGFloat S = 256;
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(S, S), NO, 1);
        CGContextRef c = UIGraphicsGetCurrentContext();
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat comps[] = {1,1,1,1, 1,1,1,.56, 1,1,1,.25, 1,1,1,.06, 1,1,1,0};
        CGFloat locs[] = {0, .25, .5, .75, 1};
        CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, locs, 5);
        CGContextDrawRadialGradient(c, g, CGPointMake(S/2, S/2), 0, CGPointMake(S/2, S/2), S/2, 0);
        img = [UIGraphicsGetImageFromCurrentImageContext() imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        UIGraphicsEndImageContext(); CGGradientRelease(g); CGColorSpaceRelease(cs);
    });
    return img;
}
static UILabel *Lbl(NSString *t, UIFont *f, UIColor *c, CGSize sz, NSTextAlignment al, BOOL wrap) {
    UILabel *l = [UILabel new];
    l.bounds = CGRectMake(0, 0, sz.width, sz.height);
    l.text = t; l.font = f; l.textColor = c; l.textAlignment = al;
    l.numberOfLines = wrap ? 0 : 1; l.backgroundColor = UIColor.clearColor;
    return l;
}
static UIView *MakeRect(UIColor *c, double transp, CGSize sz, CGPoint center, double rot, BOOL round) {
    UIView *v = [UIView new];
    v.backgroundColor = [c colorWithAlphaComponent:1 - transp];
    v.bounds = CGRectMake(0, 0, sz.width, sz.height); v.center = center;
    v.transform = CGAffineTransformMakeRotation(rot * M_PI / 180);
    if (round) v.layer.cornerRadius = MIN(sz.width, sz.height) / 2;
    return v;
}
static NSString *Sha256(NSString *s) {
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *o = [NSMutableString new];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [o appendFormat:@"%02x", h[i]];
    return o;
}
static NSString *Trim(NSString *s) { return [(s ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

// ═════════════════════════ Platoboost (Lua pb*) ═════════════════════════
static NSString *PBLink = @""; static NSTimeInterval PBLinkAt = 0; static BOOL PBSending = NO;

static NSString *PBHwid(void) { return UIDevice.currentDevice.identifierForVendor.UUIDString ?: @"unknown"; }
static NSString *PBNonce(void) {
    NSMutableString *s = [NSMutableString new];
    for (int i = 0; i < 16; i++) [s appendFormat:@"%c", (char)('a' + arc4random_uniform(26))];
    return s;
}
// Blocking – call off the main thread. Returns @{status, json?} or nil with *err set.
static NSDictionary *PBCall(NSString *path, NSString *method, NSDictionary *payload, NSString **err) {
    NSString *last = nil;
    for (size_t h = 0; h < sizeof(kPBHosts) / sizeof(kPBHosts[0]); h++) {
        NSURL *url = [NSURL URLWithString:[kPBHosts[h] stringByAppendingString:path]];
        if (!url) { last = @"Bad URL"; continue; }
        NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:url];
        rq.HTTPMethod = method; rq.timeoutInterval = kAPITimeout;
        if (payload) {
            [rq setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
            rq.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
        }
        __block NSData *data = nil; __block NSHTTPURLResponse *resp = nil; __block NSError *e = nil;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        [[NSURLSession.sharedSession dataTaskWithRequest:rq completionHandler:^(NSData *d, NSURLResponse *r, NSError *er) {
            data = d; resp = (NSHTTPURLResponse *)r; e = er; dispatch_semaphore_signal(sem);
        }] resume];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kAPITimeout + 3) * NSEC_PER_SEC)));
        if (resp) {
            if (resp.statusCode == 200 || resp.statusCode == 429) {
                id j = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
                return @{ @"status": @(resp.statusCode), @"json": j ?: NSNull.null };
            }
            last = [NSString stringWithFormat:@"Platoboost returned HTTP %ld", (long)resp.statusCode];
        } else last = e.localizedDescription ?: @"Could not reach Platoboost";
    }
    if (err) *err = last ?: @"Could not reach Platoboost";
    return nil;
}
static NSDictionary *PBDecode(NSDictionary *r) {
    if ([r[@"status"] integerValue] != 200) return nil;
    id j = r[@"json"];
    return [j isKindOfClass:NSDictionary.class] ? j : nil;
}
static BOOL JTrue(id v) { return [v isKindOfClass:NSNumber.class] && [v boolValue]; }
static NSDictionary *JData(NSDictionary *d) { id x = d[@"data"]; return [x isKindOfClass:NSDictionary.class] ? x : nil; }

static BOOL PBStart(NSString **out) { // YES: *out = link. NO: *out = message.
    if (PBLink.length && [NSDate date].timeIntervalSince1970 - PBLinkAt < 600) { *out = PBLink; return YES; }
    NSString *err = nil;
    NSDictionary *r = PBCall(@"/public/start", @"POST", @{ @"service": @(kPBService), @"identifier": Sha256(PBHwid()) }, &err);
    if (!r) { *out = err; return NO; }
    if ([r[@"status"] integerValue] == 429) { *out = @"Rate limited. Please wait 20 seconds."; return NO; }
    NSDictionary *d = PBDecode(r), *dd = JData(d);
    NSString *url = dd[@"url"] ?: dd[@"link"];
    if (d && JTrue(d[@"success"]) && [url isKindOfClass:NSString.class] && ([url hasPrefix:@"http://"] || [url hasPrefix:@"https://"])) {
        PBLink = url; PBLinkAt = [NSDate date].timeIntervalSince1970; *out = url; return YES;
    }
    NSString *m = d[@"message"];
    *out = [m isKindOfClass:NSString.class] ? m : @"Platoboost did not return a URL.";
    return NO;
}
static BOOL PBRedeem(NSString *key, NSString **reason) {
    NSString *nonce = PBNonce(), *err = nil;
    NSMutableDictionary *body = [@{ @"identifier": Sha256(PBHwid()), @"key": key } mutableCopy];
    if (kPBUseNonce) body[@"nonce"] = nonce;
    NSDictionary *r = PBCall([NSString stringWithFormat:@"/public/redeem/%ld", kPBService], @"POST", body, &err);
    if (!r) { *reason = err; return NO; }
    if ([r[@"status"] integerValue] == 429) { *reason = @"Rate limited. Please wait 20 seconds."; return NO; }
    NSDictionary *d = PBDecode(r), *dd = JData(d);
    if (!d || !JTrue(d[@"success"])) { *reason = [d[@"message"] isKindOfClass:NSString.class] ? d[@"message"] : @"Key redemption failed."; return NO; }
    if (!JTrue(dd[@"valid"])) { *reason = @"Key is invalid."; return NO; }
    if (kPBUseNonce && ![dd[@"hash"] isEqual:Sha256([NSString stringWithFormat:@"true-%@-%@", nonce, kPBSecret])]) {
        *reason = @"Integrity verification failed."; return NO;
    }
    return YES;
}
static BOOL PBVerify(NSString *key, NSString **reason) {
    if (PBSending) { *reason = @"A request is already being sent."; return NO; }
    PBSending = YES;
    NSString *nonce = PBNonce(), *err = nil;
    NSMutableCharacterSet *ok = [NSMutableCharacterSet alphanumericCharacterSet]; [ok addCharactersInString:@"-._~"];
    NSString *ep = [NSString stringWithFormat:@"/public/whitelist/%ld?identifier=%@&key=%@", kPBService,
                    [Sha256(PBHwid()) stringByAddingPercentEncodingWithAllowedCharacters:ok],
                    [key stringByAddingPercentEncodingWithAllowedCharacters:ok]];
    if (kPBUseNonce) ep = [ep stringByAppendingFormat:@"&nonce=%@", nonce];
    NSDictionary *r = PBCall(ep, @"GET", nil, &err);
    PBSending = NO;
    if (!r) { *reason = err; return NO; }
    if ([r[@"status"] integerValue] == 429) { *reason = @"Rate limited. Please wait 20 seconds."; return NO; }
    NSDictionary *d = PBDecode(r), *dd = JData(d);
    if (!d || !JTrue(d[@"success"])) { *reason = [d[@"message"] isKindOfClass:NSString.class] ? d[@"message"] : @"Server request failed."; return NO; }
    if (JTrue(dd[@"valid"])) {
        if (kPBUseNonce && ![dd[@"hash"] isEqual:Sha256([NSString stringWithFormat:@"true-%@-%@", nonce, kPBSecret])]) {
            *reason = @"Integrity verification failed."; return NO;
        }
        return YES;
    }
    if ([key hasPrefix:@"KEY_"]) return PBRedeem(key, reason);
    *reason = @"Key is invalid."; return NO;
}

// ═════════════════════════ button ═════════════════════════
@interface CBBtn : NSObject
@property (nonatomic, strong) UIView *holder;
@property (nonatomic, strong) CBGrad *bg;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIButton *hit;
@end
@implementation CBBtn @end

// ═════════════════════════ waves ═════════════════════════
typedef struct { CGFloat r, g, b, base, a1, f1, s1, a2, f2, s2, ph; } WaveCfg;
static const WaveCfg WC[3] = {
    { 48, 22, 118, 0.36,  0.062, 1.75,  0.38, 0.025, 4.2, -0.55, 0.0 },
    { 78, 38, 168, 0.255, 0.058, 2.05, -0.45, 0.022, 4.9,  0.72, 1.9 },
    {138, 78, 235, 0.155, 0.048, 2.45,  0.62, 0.018, 5.8, -0.95, 3.6 },
};

// ═════════════════════════ main screen ═════════════════════════
@interface CBVC : UIViewController <UITextFieldDelegate>
@end

@implementation CBVC {
    BOOL _built;
    CGFloat SW, SH, K, CW, CH;
    UIVisualEffectView *_blur;
    CBGrad *_bg;
    UIView *_waveHolder, *_canvas, *_intro, *_menu, *_cover;
    NSMutableArray<CAShapeLayer *> *_waveL;
    double _lvl[3], _waveT;
    UIImageView *_logo, *_glow;
    double _logoScale, _logoRot;
    NSMutableArray<UILabel *> *_letters;
    double _totalW;
    UIView *_loadTrack, *_loadFill;
    UILabel *_launching, *_status;
    CGFloat _statusTop;
    NSMutableArray *_slides;
    UITextField *_box; CGPoint _boxFinal; CGFloat _boxH;
    CBBtn *_start, *_sub;
    UIView *_startFill, *_spinner;
    CBGrad *_spinGrad;
    UIView *_checkShort, *_checkLong;
    NSMutableArray<CBTween *> *_float;
    BOOL _ready, _busy, _finished;
    UIImage *_logoImg;
}

- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize s = self.view.bounds.size;
    if (_built || s.width < s.height || s.height <= 0) return; // landscape only
    _built = YES;
    [self build];
}

// Lua place(): AnchorPoint (0, .5), starts 50px left of its final spot
- (void)place:(UIView *)o left:(CGFloat)x midY:(CGFloat)y delay:(double)d {
    CGPoint f = CGPointMake(x + o.bounds.size.width / 2, y);
    o.center = CGPointMake(f.x - 50, f.y);
    [_slides addObject:@{ @"v": o, @"f": [NSValue valueWithCGPoint:f], @"d": @(d) }];
}
// Lua IS_TOUCH text size: max(size, 14 / k)
- (CGFloat)ts:(CGFloat)s { return MAX(s, 14.0 / K); }

- (void)build {
    RegisterFonts();
    UIView *v = self.view;
    v.backgroundColor = UIColor.clearColor;
    SW = v.bounds.size.width; SH = v.bounds.size.height;
    K = MAX(0.5, MIN(1.35, MIN(SW / 960.0, SH / 720.0)));
    CW = SW / K; CH = SH / K;
    _slides = [NSMutableArray new]; _float = [NSMutableArray new];
    _letters = [NSMutableArray new]; _waveL = [NSMutableArray new];
    for (int i = 0; i < 3; i++) _lvl[i] = -0.65;
    _logoScale = 1; _logoRot = -540;

    NSString *lp = ResPath(@"logo.png");
    _logoImg = lp ? [UIImage imageWithContentsOfFile:lp] : nil;

    // Lighting BlurEffect
    _blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleRegular]];
    _blur.frame = v.bounds; _blur.alpha = 0; [v addSubview:_blur];

    // root frame + UIGradient (Rotation 90)
    _bg = [[CBGrad alloc] initWithFrame:v.bounds];
    _bg.g.colors = @[(id)RGB(4,3,9).CGColor, (id)RGB(12,8,24).CGColor, (id)RGB(58,24,120).CGColor, (id)RGB(104,48,200).CGColor];
    _bg.g.locations = @[@0, @0.35, @0.75, @1];
    GradRot(_bg.g, 90);
    _bg.alpha = 0; [v addSubview:_bg];

    // waves (screen space, not scaled – same as Lua)
    _waveHolder = [[UIView alloc] initWithFrame:v.bounds]; _waveHolder.clipsToBounds = YES;
    [v addSubview:_waveHolder];
    for (int i = 0; i < 3; i++) {
        CAShapeLayer *sl = [CAShapeLayer layer];
        sl.frame = _waveHolder.bounds;
        sl.fillColor = RGB(WC[i].r, WC[i].g, WC[i].b).CGColor;
        [_waveHolder.layer addSublayer:sl]; [_waveL addObject:sl];
    }
    __weak CBVC *ws = self;
    [[CBEngine shared].frameCbs addObject:^(double dt) { [ws waveFrame:dt]; }];

    // canvas scaled by k
    _canvas = [UIView new];
    _canvas.bounds = CGRectMake(0, 0, CW, CH); _canvas.center = CGPointMake(SW / 2, SH / 2);
    _canvas.transform = CGAffineTransformMakeScale(K, K);
    [v addSubview:_canvas];

    _intro = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CW, CH)];
    [_canvas addSubview:_intro];

    const CGFloat COL_X = 0.145, COL_W = 520;
    CGPoint START = CGPointMake(-0.12 * CW, 0.40 * CH);
    CGPoint ART_POS = CGPointMake(0.76 * CW, 0.46 * CH);

    // ───── intro: glow + logo ─────
    _glow = [[UIImageView alloc] initWithImage:GlowImg()];
    _glow.tintColor = PURPLE; _glow.alpha = 0;
    _glow.bounds = CGRectMake(0, 0, 420, 420); _glow.center = START;
    [_intro addSubview:_glow];

    _logo = [[UIImageView alloc] initWithImage:_logoImg];
    _logo.contentMode = UIViewContentModeScaleAspectFit;
    _logo.bounds = CGRectMake(0, 0, 130, 130); _logo.center = START;
    [_intro addSubview:_logo];
    [self applyLogoTransform];

    // ───── intro: title letters ─────
    CGFloat TSZ = 54; UIFont *tf = F(2, TSZ);
    NSMutableArray *slotW = [NSMutableArray new]; _totalW = 0;
    for (NSUInteger i = 0; i < kTitle.length; i++) {
        NSString *ch = [kTitle substringWithRange:NSMakeRange(i, 1)];
        double w = [ch isEqual:@" "] ? 16 : ceil([ch sizeWithAttributes:@{ NSFontAttributeName: tf }].width) + 1;
        [slotW addObject:@(w)]; _totalW += w;
    }
    UIView *titleMask = [UIView new];
    titleMask.bounds = CGRectMake(0, 0, _totalW + 8, 84); titleMask.center = CGPointMake(0.5 * CW, 0.62 * CH);
    titleMask.clipsToBounds = YES; [_intro addSubview:titleMask];
    CGFloat rx = 4;
    for (NSUInteger i = 0; i < kTitle.length; i++) {
        double w = [slotW[i] doubleValue];
        UIView *slot = [[UIView alloc] initWithFrame:CGRectMake(rx, 0, w, 84)]; rx += w;
        UILabel *l = Lbl([kTitle substringWithRange:NSMakeRange(i, 1)], tf, WHITE, CGSizeMake(w, 84), NSTextAlignmentCenter, NO);
        l.center = CGPointMake(w / 2, 42 + 1.2 * 84); l.alpha = 0;
        [slot addSubview:l]; [titleMask addSubview:slot]; [_letters addObject:l];
    }

    // ───── intro: loading bar + LAUNCHING ─────
    _loadTrack = MakeRect(LAVENDER, 1, CGSizeMake(_totalW, 2), CGPointMake(0.5 * CW, 0.735 * CH), 0, NO);
    _loadTrack.backgroundColor = [LAVENDER colorWithAlphaComponent:0];
    _loadFill = [UIView new]; _loadFill.frame = CGRectMake(0, 0, 0, 2); _loadFill.alpha = 0; _loadFill.clipsToBounds = YES;
    CBGrad *lg = [[CBGrad alloc] initWithFrame:CGRectMake(0, 0, _totalW, 2)];
    lg.g.colors = @[(id)PURPLE.CGColor, (id)WHITE.CGColor]; lg.g.startPoint = CGPointMake(0, .5); lg.g.endPoint = CGPointMake(1, .5);
    [_loadFill addSubview:lg];
    [_loadTrack addSubview:_loadFill]; [_intro addSubview:_loadTrack];
    _launching = Lbl(@"LAUNCHING", F(0, 11), MUTED, CGSizeMake(200, 16), NSTextAlignmentCenter, NO);
    _launching.center = CGPointMake(0.5 * CW, 0.778 * CH); _launching.alpha = 0;
    [_intro addSubview:_launching];

    // ───── menu ─────
    _menu = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CW, CH)]; _menu.alpha = 0;
    [_canvas addSubview:_menu];

    _boxH = MAX(52, 48 / K);
    CGFloat boxTop = 0.705 * CH - _boxH / 2;

    UILabel *l1 = Lbl(@"Welcome to", F(0, [self ts:20]), MUTED, CGSizeMake(COL_W, 26), NSTextAlignmentLeft, YES);
    [_menu addSubview:l1]; [self place:l1 left:COL_X * CW midY:0.31 * CH delay:0.00];
    UILabel *l2 = Lbl(kTitle, F(2, [self ts:50]), WHITE, CGSizeMake(COL_W, 60), NSTextAlignmentLeft, YES);
    [_menu addSubview:l2]; [self place:l2 left:COL_X * CW midY:0.375 * CH delay:0.07];

    // tagline: top aligned inside the 120px slot; shrinks if it would run into the key box (small phone screens)
    CGFloat tsz = [self ts:32], tTop = 0.54 * CH - 60, th = 120;
    UILabel *l3 = Lbl(kTagline, F(0, tsz), SOFT, CGSizeMake(COL_W, 120), NSTextAlignmentLeft, YES);
    for (;; tsz -= 1) {
        l3.font = F(0, tsz);
        th = ceil([l3 sizeThatFits:CGSizeMake(COL_W, 2000)].height);
        if (tTop + th <= boxTop - 10 || tsz <= 18) break;
    }
    l3.bounds = CGRectMake(0, 0, COL_W, th);
    [_menu addSubview:l3]; [self place:l3 left:COL_X * CW midY:tTop + th / 2 delay:0.14];

    // key box
    _box = [UITextField new];
    _box.bounds = CGRectMake(0, 0, COL_W, _boxH);
    _box.backgroundColor = [RGB(24, 16, 44) colorWithAlphaComponent:0.75];
    _box.layer.cornerRadius = 12; _box.layer.borderWidth = 1.6;
    _box.layer.borderColor = [PURPLE colorWithAlphaComponent:0.4].CGColor;
    _box.clipsToBounds = YES;
    _box.font = F(0, [self ts:16]); _box.textColor = WHITE; _box.tintColor = LAVENDER;
    _box.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Enter your key"
        attributes:@{ NSForegroundColorAttributeName: RGB(125, 115, 160), NSFontAttributeName: _box.font }];
    _box.autocorrectionType = UITextAutocorrectionTypeNo;
    _box.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _box.spellCheckingType = UITextSpellCheckingTypeNo;
    _box.returnKeyType = UIReturnKeyDone;
    _box.keyboardAppearance = UIKeyboardAppearanceDark;
    _box.delegate = self;
    _box.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 16, 1)];  _box.leftViewMode = UITextFieldViewModeAlways;
    _box.rightView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 16, 1)]; _box.rightViewMode = UITextFieldViewModeAlways;
    if (kRememberKey) _box.text = Trim([NSUserDefaults.standardUserDefaults stringForKey:kSaveKey]);
    [_menu addSubview:_box];
    [self place:_box left:COL_X * CW midY:0.705 * CH delay:0.22];
    _boxFinal = CGPointMake(COL_X * CW + COL_W / 2, 0.705 * CH);

    // buttons
    CGFloat BTN_W = 230, BTN_GAP = 12, BTN_H = MAX(52, 44 / K);
    _start = [self makeButton:@"START" x:0 w:BTN_W h:BTN_H delay:0.30];
    _sub   = [self makeButton:@"GET KEY" x:BTN_W + BTN_GAP w:BTN_W h:BTN_H delay:0.36];
    [_start.hit addTarget:self action:@selector(submit) forControlEvents:UIControlEventTouchUpInside];
    [_sub.hit addTarget:self action:@selector(getKey) forControlEvents:UIControlEventTouchUpInside];

    // status (up to 2 lines, grows downward from its Lua position)
    UIFont *sf = F(1, [self ts:16]);
    CGFloat lineH = ceil(sf.lineHeight);
    _status = Lbl(@"", sf, MUTED, CGSizeMake(COL_W, lineH), NSTextAlignmentLeft, YES);
    _status.numberOfLines = 2;
    [_menu addSubview:_status];
    [self place:_status left:COL_X * CW midY:0.925 * CH delay:0.42];
    _statusTop = 0.925 * CH - lineH / 2;

    // startFill / spinner / check live inside the START holder
    UIView *sh = _start.holder; CGFloat bw = sh.bounds.size.width, bh = sh.bounds.size.height;
    _startFill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, bh)];
    _startFill.backgroundColor = WHITE; _startFill.alpha = 0; _startFill.layer.cornerRadius = 14; _startFill.clipsToBounds = YES;
    [sh insertSubview:_startFill aboveSubview:_start.bg];

    _spinner = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 24, 24)];
    _spinner.center = CGPointMake(bw / 2, bh / 2); _spinner.hidden = YES;
    CAShapeLayer *rm = [CAShapeLayer layer];
    rm.frame = _spinner.bounds;
    rm.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(_spinner.bounds, 1.5, 1.5)].CGPath;
    rm.fillColor = nil; rm.strokeColor = UIColor.blackColor.CGColor; rm.lineWidth = 3;
    _spinner.layer.mask = rm;
    _spinGrad = [[CBGrad alloc] initWithFrame:_spinner.bounds];
    _spinGrad.g.colors = @[(id)WHITE.CGColor, (id)[WHITE colorWithAlphaComponent:0.8].CGColor,
                           (id)[WHITE colorWithAlphaComponent:0].CGColor, (id)[WHITE colorWithAlphaComponent:0].CGColor];
    _spinGrad.g.locations = @[@0, @0.6, @0.78, @1];
    _spinGrad.g.startPoint = CGPointMake(0, .5); _spinGrad.g.endPoint = CGPointMake(1, .5);
    [_spinner addSubview:_spinGrad]; [sh addSubview:_spinner];

    UIView *check = [UIView new]; check.bounds = CGRectMake(0, 0, 30, 30); check.center = CGPointMake(bw / 2 - 40, bh / 2);
    _checkShort = MakeRect(INK, 0, CGSizeMake(0, 3), CGPointMake(15 - 6, 15 + 3), 49, YES);
    _checkLong  = MakeRect(INK, 0, CGSizeMake(0, 3), CGPointMake(15 + 4, 15 - 1), -49, YES);
    [check addSubview:_checkShort]; [check addSubview:_checkLong]; [sh addSubview:check];
    [sh bringSubviewToFront:_start.hit];

    // black cover
    _cover = [[UIView alloc] initWithFrame:v.bounds]; _cover.backgroundColor = UIColor.blackColor;
    [v addSubview:_cover];

    // tap outside the box dismisses the keyboard; keyboard pushes the canvas up so the box stays visible
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:v action:@selector(endEditing:)];
    tap.cancelsTouchesInView = NO; [v addGestureRecognizer:tap];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(kbChange:)
        name:UIKeyboardWillChangeFrameNotification object:nil];

    [[CBEngine shared] start];
    (void)ART_POS;
    if (kSkipIntro) [self runSkipIntro]; else [self runIntro];
}

// ───── Lua makeButton() ─────
- (CBBtn *)makeButton:(NSString *)txt x:(CGFloat)xOff w:(CGFloat)w h:(CGFloat)h delay:(double)d {
    CBBtn *b = [CBBtn new];
    b.holder = [UIView new]; b.holder.bounds = CGRectMake(0, 0, w, h);
    [_menu addSubview:b.holder];
    [self place:b.holder left:0.145 * CW + xOff midY:0.855 * CH delay:d];

    CBGrad *bg = [[CBGrad alloc] initWithFrame:CGRectMake(0, 0, w, h)];
    bg.layer.cornerRadius = 14; bg.clipsToBounds = YES; bg.layer.borderWidth = 1.2;
    bg.g.colors = @[(id)RGB(8,6,14).CGColor, (id)RGB(14,9,26).CGColor, (id)RGB(78,36,160).CGColor];
    bg.g.locations = @[@0, @0.6, @1];
    GradRot(bg.g, 90);
    bg.layer.borderColor = [PURPLE colorWithAlphaComponent:0.5].CGColor;
    bg.alpha = 0.95;
    b.bg = bg; [b.holder addSubview:bg];

    b.label = Lbl(txt, F(2, [self ts:16]), WHITE, CGSizeMake(w, h), NSTextAlignmentCenter, NO);
    b.label.center = CGPointMake(w / 2, h / 2); [b.holder addSubview:b.label];

    b.hit = [UIButton buttonWithType:UIButtonTypeCustom]; b.hit.frame = CGRectMake(0, 0, w, h);
    [b.holder addSubview:b.hit];

    __weak CBVC *ws = self; UIView *holder = b.holder;
    [b.hit addAction:[UIAction actionWithHandler:^(UIAction *a) {          // MouseButton1Down
        CBVC *s = ws; if (!s || s->_finished) return;
        TWScale(holder, 0.97, 0.07, ES_Quad, ED_Out, 0);
    }] forControlEvents:UIControlEventTouchDown];
    UIAction *up = [UIAction actionWithHandler:^(UIAction *a) {             // Up / Leave
        CBVC *s = ws; if (!s || s->_finished) return;
        TWScale(holder, 1, 0.14, ES_Quad, ED_Out, 0);
    }];
    [b.hit addAction:up forControlEvents:UIControlEventTouchUpInside];
    [b.hit addAction:up forControlEvents:UIControlEventTouchUpOutside];
    [b.hit addAction:up forControlEvents:UIControlEventTouchCancel];
    return b;
}

// ───── keyboard / text field ─────
- (void)kbChange:(NSNotification *)n {
    if (!_built) return;
    CGRect kb = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    double dur = [n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    CGFloat shift = 0;
    if (kb.origin.y < SH - 1) {
        CGFloat boxBottom = SH / 2 + (_boxFinal.y - CH / 2) * K + _boxH * K / 2; // unshifted
        shift = MAX(0, boxBottom + 12 - kb.origin.y);
    }
    CGAffineTransform t = CGAffineTransformConcat(CGAffineTransformMakeScale(K, K), CGAffineTransformMakeTranslation(0, -shift));
    [UIView animateWithDuration:dur ?: 0.25 animations:^{ self->_canvas.transform = t; }];
}
- (void)textFieldDidBeginEditing:(UITextField *)tf {
    if (_finished) return;
    TWBorder(_box.layer, PURPLE, 0.18, ES_Quad, ED_Out, 0);
    TWf(0.18, ES_Quad, ED_Out, 0, ^double{ CGFloat a; [self->_box.backgroundColor getRed:NULL green:NULL blue:NULL alpha:&a]; return a; },
        ^(double x) { self->_box.backgroundColor = [RGB(24, 16, 44) colorWithAlphaComponent:x]; }, 0.92);
}
- (void)textFieldDidEndEditing:(UITextField *)tf {
    if (_finished) return;
    TWBorder(_box.layer, [PURPLE colorWithAlphaComponent:0.4], 0.22, ES_Quad, ED_Out, 0);
    TWf(0.22, ES_Quad, ED_Out, 0, ^double{ CGFloat a; [self->_box.backgroundColor getRed:NULL green:NULL blue:NULL alpha:&a]; return a; },
        ^(double x) { self->_box.backgroundColor = [RGB(24, 16, 44) colorWithAlphaComponent:x]; }, 0.75);
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf { [tf resignFirstResponder]; [self submit]; return NO; }

// ───── per-frame: waves (stair-step columns, one polygon per layer) ─────
- (void)waveFrame:(double)dt {
    _waveT += dt;
    double tau = M_PI * 2; CGFloat cw = SW / kWaveCols;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (int li = 0; li < 3; li++) {
        const WaveCfg *c = &WC[li];
        double lv = _lvl[li] + c->base;
        CGMutablePathRef p = CGPathCreateMutable();
        CGPathMoveToPoint(p, NULL, 0, SH);
        for (int i = 1; i <= kWaveCols; i++) {
            double x = (i - 0.5) / kWaveCols;
            double h = lv + c->a1 * sin(x * tau * c->f1 + _waveT * c->s1 + c->ph)
                          + c->a2 * sin(x * tau * c->f2 + _waveT * c->s2 + c->ph * 0.5);
            h = MAX(0, MIN(0.92, h));
            CGFloat top = SH - h * SH;
            CGPathAddLineToPoint(p, NULL, cw * (i - 1), top);
            CGPathAddLineToPoint(p, NULL, cw * i, top);
        }
        CGPathAddLineToPoint(p, NULL, SW, SH);
        CGPathCloseSubpath(p);
        _waveL[li].path = p; CGPathRelease(p);
    }
    [CATransaction commit];
}
- (void)waveTo:(double[3])t dur:(double)dur st:(ES)st dr:(ED)dr stagger:(double)stg delay:(double)dl {
    __weak CBVC *ws = self;
    for (int i = 0; i < 3; i++) {
        int idx = i; double target = t[i];
        TWf(dur, st, dr, dl + i * stg,
            ^double{ CBVC *s = ws; return s ? s->_lvl[idx] : 0; },
            ^(double x) { CBVC *s = ws; if (!s) return; s->_lvl[idx] = x; }, target);
    }
}

- (void)applyLogoTransform {
    _logo.transform = CGAffineTransformScale(CGAffineTransformMakeRotation(_logoRot * M_PI / 180), _logoScale, _logoScale);
}

// ───── Lua startFloat ─────
- (void)startFloat:(CGPoint)center amp:(double)amp period:(double)period {
    for (CBTween *t in _float) [t cancel];
    [_float removeAllObjects];
    __weak CBVC *ws = self;
    CBTween *t = TW(period, ES_Sine, ED_InOut, 0, nil, ^(double p) {
        CBVC *s = ws; if (!s) return;
        CGPoint c = CGPointMake(center.x, center.y - amp * p);
        s->_logo.center = c; s->_glow.center = c;
    });
    t.loops = YES; t.reverses = YES;
    [_float addObject:t];
}

// ───── status / loading / shake ─────
- (void)setStatus:(NSString *)msg color:(UIColor *)c {
    _status.text = msg; _status.textColor = c ?: MUTED;
    CGFloat h = MAX(ceil(_status.font.lineHeight), ceil([_status sizeThatFits:CGSizeMake(520, 1000)].height));
    h = MIN(h, ceil(_status.font.lineHeight) * 2 + 2);
    _status.bounds = CGRectMake(0, 0, 520, h);
    _status.center = CGPointMake(_status.center.x, _statusTop + h / 2);
    _status.alpha = 0;
    TWAlpha(_status, 1, 0.28, ES_Quad, ED_Out, 0);
}
- (void)shakeBox {
    for (int i = 1; i <= 5; i++) {
        double m = (6 - i) * 3; double off = (i % 2 == 0) ? m : -m;
        TWCenter(_box, CGPointMake(_boxFinal.x + off, _boxFinal.y), 0.04, ES_Sine, ED_Out, (i - 1) * 0.04);
    }
    TWCenter(_box, _boxFinal, 0.08, ES_Quad, ED_Out, 0.2);
}
- (void)setLoading:(BOOL)on {
    if (on) {
        _start.label.text = @""; _spinner.hidden = NO;
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        a.fromValue = @0; a.toValue = @(M_PI * 2); a.duration = 0.75; a.repeatCount = HUGE_VALF;
        [_spinGrad.layer addAnimation:a forKey:@"spin"];
    } else {
        [_spinGrad.layer removeAnimationForKey:@"spin"]; _spinner.hidden = YES;
        _start.label.text = @"START";
    }
}

// ───── Lua timeline ─────
- (void)reveal:(double)dur {
    _bg.alpha = 0.9;                                           // BG_TRANSPARENCY 0.1
    TWAlpha(_cover, 0, dur, ES_Quad, ED_Out, 0);
    TWAlpha(_blur, kBlurAlphaMax, 1.15, ES_Sine, ED_Out, 0);
    double z[3] = {0, 0, 0};
    [self waveTo:z dur:1.65 st:ES_Quint dr:ED_Out stagger:0.12 delay:0.04];
}
- (void)menuIn {
    TWAlpha(_menu, 1, 0.55, ES_Quad, ED_Out, 0);
    for (NSDictionary *d in _slides)
        TWCenter(d[@"v"], [d[@"f"] CGPointValue], 0.75, ES_Quint, ED_Out, [d[@"d"] doubleValue]);
}
- (void)runSkipIntro {
    __weak CBVC *ws = self;
    CGPoint ART_POS = CGPointMake(0.76 * CW, 0.46 * CH);
    _logoRot = 0; [self applyLogoTransform];
    _logo.center = ART_POS; _logo.bounds = CGRectMake(0, 0, 270, 270); _logo.alpha = 0;
    _glow.center = ART_POS; _glow.bounds = CGRectMake(0, 0, 560, 560);
    At(0.25, ^{
        CBVC *s = ws; if (!s) return;
        [s reveal:0.75];
        TWAlpha(s->_logo, 1, 0.75, ES_Quad, ED_Out, 0);
        TWAlpha(s->_glow, 1 - 0.52, 0.75, ES_Quad, ED_Out, 0);
        [s menuIn];
        [s startFloat:ART_POS amp:7 period:1.65];
    });
    At(1.7, ^{ CBVC *s = ws; if (s) s->_ready = YES; });
}

- (void)runIntro {
    __weak CBVC *ws = self;
    CGPoint LAND = CGPointMake(0.5 * CW, 0.40 * CH);
    const double T_REVEAL = 0.04, T_ROLL = 0.32, T_LAND = 1.10, T_TITLE = 1.25, T_SHINE = 2.15, T_BAR = 1.65, T_OUT = 3.55;
    const double T_MENU = T_OUT + 1.25;

    At(T_REVEAL, ^{ [ws reveal:0.50]; });

    // logo roll-in with ghost trails
    At(T_ROLL, ^{
        CBVC *s = ws; if (!s) return;
        for (int i = 1; i <= 3; i++) {
            UIImageView *g = [[UIImageView alloc] initWithImage:s->_logoImg];
            g.contentMode = UIViewContentModeScaleAspectFit;
            g.bounds = s->_logo.bounds; g.center = s->_logo.center;
            g.transform = CGAffineTransformMakeRotation(-540 * M_PI / 180);
            g.alpha = 1 - (0.58 + i * 0.12);
            [s->_intro insertSubview:g belowSubview:s->_logo];
            TWCenter(g, LAND, 0.92 + i * 0.04, ES_Quint, ED_Out, i * 0.045);
            TWf(0.92 + i * 0.04, ES_Quint, ED_Out, i * 0.045, ^double{ return -540; },
                ^(double x) { g.transform = CGAffineTransformMakeRotation(x * M_PI / 180); }, 0);
            TWAlpha(g, 0, 0.38, ES_Quad, ED_In, 0.48 + i * 0.04);
            At(1.55, ^{ [g removeFromSuperview]; });
        }
        TWCenter(s->_logo, LAND, 0.92, ES_Quint, ED_Out, 0);
        TWf(0.92, ES_Quint, ED_Out, 0, ^double{ return s->_logoRot; },
            ^(double x) { s->_logoRot = x; [s applyLogoTransform]; }, 0);
        TWCenter(s->_glow, LAND, 0.92, ES_Quint, ED_Out, 0);
        TWAlpha(s->_glow, 1 - 0.58, 0.85, ES_Sine, ED_Out, 0);
    });

    // soft bounce + float
    At(T_LAND, ^{
        CBVC *s = ws; if (!s) return;
        s->_logoScale = 0.90; [s applyLogoTransform];
        TWf(0.65, ES_Back, ED_Out, 0, ^double{ return s->_logoScale; },
            ^(double x) { s->_logoScale = x; [s applyLogoTransform]; }, 1);
        s->_glow.alpha = 1 - 0.38;
        TWAlpha(s->_glow, 1 - 0.68, 0.95, ES_Sine, ED_Out, 0);
        [s startFloat:LAND amp:5 period:1.45];
    });

    // letters rise one by one, then a soft shine pass
    [_letters enumerateObjectsUsingBlock:^(UILabel *lbl, NSUInteger i, BOOL *stop) {
        CGFloat w = lbl.bounds.size.width;
        At(T_TITLE + i * 0.048, ^{
            TWCenter(lbl, CGPointMake(w / 2, 42), 0.80, ES_Quint, ED_Out, 0);
            TWAlpha(lbl, 1, 0.28, ES_Quad, ED_Out, 0);
        });
        At(T_SHINE + i * 0.045, ^{
            TWText(lbl, LAVENDER, 0.22, ES_Sine, ED_Out, 0);
            TWText(lbl, WHITE, 0.40, ES_Sine, ED_InOut, 0.22);
        });
    }];

    // loading bar + LAUNCHING
    At(T_BAR, ^{
        CBVC *s = ws; if (!s) return;
        TWf(0.35, ES_Quad, ED_Out, 0, ^double{ CGFloat a; [s->_loadTrack.backgroundColor getRed:NULL green:NULL blue:NULL alpha:&a]; return a; },
            ^(double x) { s->_loadTrack.backgroundColor = [LAVENDER colorWithAlphaComponent:x]; }, 1 - 0.82);
        TWAlpha(s->_loadFill, 1, 0.35, ES_Quad, ED_Out, 0);
        TWAlpha(s->_launching, 1 - 0.32, 0.35, ES_Quad, ED_Out, 0);
        double tw = s->_totalW;
        TWf(T_OUT - T_BAR - 0.08, ES_Quad, ED_InOut, 0, ^double{ return s->_loadFill.bounds.size.width / tw; },
            ^(double x) { s->_loadFill.frame = CGRectMake(0, 0, tw * x, 2); }, 1);
    });

    At(T_OUT, ^{ [ws introOut]; });
    At(T_MENU, ^{ [ws menuIn]; });
    At(T_MENU + 1.25, ^{ CBVC *s = ws; if (s) s->_ready = YES; });
}

- (void)introOut {
    __weak CBVC *ws = self;
    CGPoint ART_POS = CGPointMake(0.76 * CW, 0.46 * CH);
    for (CBTween *t in _float) [t cancel];
    [_float removeAllObjects];
    [_letters enumerateObjectsUsingBlock:^(UILabel *lbl, NSUInteger i, BOOL *stop) {
        double d = i * 0.028; CGFloat w = lbl.bounds.size.width;
        TWCenter(lbl, CGPointMake(w / 2, 42 - 1.25 * 84), 0.55, ES_Quint, ED_In, d);
        TWAlpha(lbl, 0, 0.28, ES_Quad, ED_In, d + 0.22);
    }];
    TWAlpha(_loadTrack, 0, 0.22, ES_Sine, ED_Out, 0);
    TWAlpha(_launching, 0, 0.22, ES_Sine, ED_Out, 0);

    // cube: spin + grow + fly right
    TWCenter(_logo, ART_POS, 1.2, ES_Quart, ED_InOut, 0.04);
    TWSize(_logo, CGSizeMake(270, 270), 1.2, ES_Quart, ED_InOut, 0.04);
    TWf(1.2, ES_Quart, ED_InOut, 0.04, ^double{ return self->_logoRot; },
        ^(double x) { self->_logoRot = x; [self applyLogoTransform]; }, 360);
    TWCenter(_glow, ART_POS, 1.2, ES_Quart, ED_InOut, 0.04);
    TWSize(_glow, CGSizeMake(560, 560), 1.2, ES_Quart, ED_InOut, 0.04);
    TWAlpha(_glow, 1 - 0.52, 1.2, ES_Quart, ED_InOut, 0.04);

    // waves: surge then settle
    double surge[3] = {0.60, 0.52, 0.42}, zero[3] = {0, 0, 0};
    [self waveTo:surge dur:0.90 st:ES_Sine dr:ED_InOut stagger:0.07 delay:0.10];
    [self waveTo:zero dur:1.50 st:ES_Quint dr:ED_Out stagger:0.08 delay:1.20];

    At(1.28, ^{
        CBVC *s = ws; if (!s) return;
        s->_logoRot = 0; [s applyLogoTransform];
        [s startFloat:ART_POS amp:7 period:1.65];
    });
}

// ───── actions ─────
- (void)getKey {
    if (!_ready || _finished) return;
    if (PBSending) { [self setStatus:@"Please wait for the current request..." color:SOFT]; return; }
    PBSending = YES;
    [self setStatus:@"Connecting to Platoboost and creating your key link..." color:SOFT];
    __weak CBVC *ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *out = nil; BOOL ok = PBStart(&out);
        dispatch_async(dispatch_get_main_queue(), ^{
            PBSending = NO;
            CBVC *s = ws; if (!s) return;
            if (!ok) { [s setStatus:out ?: @"Key link error." color:ERR_COL]; return; }
            UIPasteboard.generalPasteboard.string = out;
            [s setStatus:@"Key link copied! Paste it into your browser." color:OK_COL];
        });
    });
}

- (void)submit {
    if (!_ready || _busy || _finished) return;
    NSString *key = Trim(_box.text);
    if (key.length == 0) { [self setStatus:@"Enter your key." color:ERR_COL]; [self shakeBox]; return; }
    [_box resignFirstResponder];
    _busy = YES;
    [self setLoading:YES];
    [self setStatus:@"Checking key..." color:SOFT];
    NSDate *t0 = NSDate.date;
    __weak CBVC *ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *reason = nil; BOOL ok = PBVerify(key, &reason);
        double el = -[t0 timeIntervalSinceNow];
        dispatch_async(dispatch_get_main_queue(), ^{
            At(MAX(0, 0.65 - el), ^{
                CBVC *s = ws; if (!s) return;
                if (ok) { [s grant:key]; return; }
                [s setLoading:NO];
                [s setStatus:reason ?: @"Key verification failed." color:ERR_COL];
                [s shakeBox];
                s->_busy = NO;
            });
        });
    });
}

- (void)grant:(NSString *)key {
    _finished = YES;
    if (kRememberKey) [NSUserDefaults.standardUserDefaults setObject:key forKey:kSaveKey];
    [self setLoading:NO]; [self setStatus:@"" color:MUTED];
    [self playSuccess:key];
}

// ───── Lua playSuccess ─────
- (void)playSuccess:(NSString *)key {
    __weak CBVC *ws = self;

    // t = 0: white fill sweeps across START
    _start.holder.transform = CGAffineTransformIdentity;
    UIView *sf = _startFill;
    sf.alpha = 1; sf.frame = CGRectMake(0, 0, 0, _start.holder.bounds.size.height);
    CGFloat full = _start.holder.bounds.size.width;
    TWf(0.40, ES_Quart, ED_InOut, 0, ^double{ return sf.frame.size.width; },
        ^(double x) { CGRect r = sf.frame; r.size.width = x; sf.frame = r; }, full);
    TWBorder(_start.bg.layer, WHITE, 0.40, ES_Sine, ED_Out, 0);

    // t = 0.28: VERIFIED + check
    At(0.28, ^{
        CBVC *s = ws; if (!s) return;
        UILabel *lb = s->_start.label;
        lb.text = @"VERIFIED"; lb.textColor = INK; lb.alpha = 0;
        CGFloat w = s->_start.holder.bounds.size.width, h = s->_start.holder.bounds.size.height;
        lb.center = CGPointMake(w / 2 + 12, h / 2 + 6);
        TWAlpha(lb, 1, 0.28, ES_Quart, ED_Out, 0);
        TWCenter(lb, CGPointMake(w / 2 + 12, h / 2), 0.28, ES_Quart, ED_Out, 0);
        TWSize(s->_checkShort, CGSizeMake(10, 3), 0.11, ES_Sine, ED_In, 0.06);
        TWSize(s->_checkLong, CGSizeMake(21, 3), 0.20, ES_Quart, ED_Out, 0.18);
    });

    // t = 1.08: everything slides out + fades
    At(0.28 + 0.80, ^{
        CBVC *s = ws; if (!s) return;
        int order = 0;
        for (NSDictionary *d in s->_slides) {
            UIView *o = d[@"v"];
            double dl = order++ * 0.04;
            TWCenter(o, CGPointMake(o.center.x - 20, o.center.y), 0.32, ES_Quad, ED_In, dl);
            TWAlpha(o, 0, 0.26, ES_Sine, ED_Out, dl);
        }
    });

    // t = 1.68: thin progress bar
    At(0.28 + 0.80 + 0.60, ^{
        CBVC *s = ws; if (!s) return;
        UIView *track = MakeRect(LAVENDER, 0.85, CGSizeMake(260, 2), CGPointMake(0.145 * s->CW + 130, 0.59 * s->CH), 0, NO);
        UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 2)]; bar.backgroundColor = WHITE;
        [track addSubview:bar]; [s->_menu addSubview:track];
        TWf(1.05, ES_Quad, ED_InOut, 0.18, ^double{ return bar.frame.size.width / 260.0; },
            ^(double x) { bar.frame = CGRectMake(0, 0, 260 * x, 2); }, 1);
    });

    // t = 3.08: granted, everything out, teardown
    At(0.28 + 0.80 + 0.60 + 1.40, ^{
        CBVC *s = ws; if (!s) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            CubixOnGranted(key);
            [NSNotificationCenter.defaultCenter postNotificationName:@"CubixAccessGranted" object:nil userInfo:@{ @"key": key }];
        });
        TWAlpha(s->_menu, 0, 0.38, ES_Sine, ED_Out, 0);
        TWAlpha(s->_intro, 0, 0.38, ES_Sine, ED_Out, 0.08);
        double w[3] = {-0.68, -0.68, -0.68};
        [s waveTo:w dur:0.70 st:ES_Sine dr:ED_In stagger:0.06 delay:0.06];
        TWAlpha(s->_bg, 0, 0.55, ES_Sine, ED_InOut, 0.12);
        TWAlpha(s->_blur, 0, 0.55, ES_Sine, ED_InOut, 0.12);
        At(0.85, ^{ [ws destroy]; });
    });
}

- (void)destroy {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [[CBEngine shared] stop];
    self.view.window.hidden = YES;
}
@end

// ═════════════════════════ entry point ═════════════════════════
static UIWindow *gWindow;

__attribute__((constructor)) static void CubixInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            if (gWindow) return;
            UIWindowScene *scene = nil;
            for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
                if ([s isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)s; break; }
            gWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                            : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
            gWindow.windowLevel = UIWindowLevelAlert + 1000;
            gWindow.rootViewController = [CBVC new];
            [gWindow makeKeyAndVisible];   // key window so the text field can open the keyboard
        }];
    });
}
