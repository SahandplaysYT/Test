// Every layout value (COL_X, HEADER_Y, ART_POS, STEP_GAP, ...), color, easing
// and timeline step below is taken from the Lua. The Lua's canvas is scaled by
// k = clamp(viewH/720, .5, 3); this port does the same.
//
// Build with Theos (see README).

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import <CommonCrypto/CommonDigest.h>
#import <dlfcn.h>

// ═════════════════════════ CONFIG (Lua CONFIG) ═════════════════════════
static NSString *const kTitle      = @"Cubix Max";
static NSString *const kTagline    = @"Explore new possibilities, take control, and unlock the power to dominate.";
static NSString *const kGetKeyURL  = @"https://cubix.surge";
static NSString *const kAPIURL     = @"https://yourserver.com/api/verify";
static NSString *const kUserName   = @"";   // shown as the username; empty = device name
static const double kAPITimeout    = 8;
static const int    kMaxAttempts   = 5;
static const double kLockoutSecs   = 30;
static const double kBlurAlphaMax  = 1.0;   // Lua BLUR_SIZE 20  -> full blur
static const int    kWaveCols      = 90;    // Lua WAVE_COLUMNS

// Lua onGranted(info)
static void CubixOnGranted(NSDictionary *info) { NSLog(@"[Cubix] Access granted"); }

// ═════════════════════════ colors (Lua) ═════════════════════════
#define RGB(r,g,b)  [UIColor colorWithRed:(r)/255.0 green:(g)/255.0 blue:(b)/255.0 alpha:1]
#define PURPLE      RGB(150, 90, 255)
#define LAVENDER    RGB(205, 182, 255)
#define SOFT        RGB(232, 224, 248)
#define MUTED       RGB(150, 140, 175)
#define OK_COL      RGB(150, 235, 190)
#define ERR_COL     RGB(255, 120, 140)
#define WHITE       [UIColor whiteColor]
#define STEP_IDLE   RGB(30, 22, 54)
#define STEP_DONE   RGB(52, 172, 120)
#define STEP_ERR    RGB(214, 76, 102)
#define STEP_ON     RGB(122, 74, 240)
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
// weight: 0 Montserrat, 1 MontserratMedium, 2 MontserratBold
static UIFont *F(int w, CGFloat size) {
    NSString *n = w == 2 ? @"Montserrat-Bold" : w == 1 ? @"Montserrat-Medium" : @"Montserrat-Regular";
    UIFont *f = [UIFont fontWithName:n size:size];
    if (f) return f;
    return [UIFont systemFontOfSize:size weight:w == 2 ? UIFontWeightBold : w == 1 ? UIFontWeightMedium : UIFontWeightRegular];
}

// ═════════════════════════ tween engine (TweenService) ═════════════════════════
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
            double x = local < t.dur ? local / t.dur : 1 - (local - t.dur) / t.dur;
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

static UIImage *GlowImg(void) { // stands in for rbxassetid://16300778179 (soft radial glow)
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
static UIImageView *GlowView(UIColor *tint, double transp, CGSize size, CGPoint center) {
    UIImageView *v = [[UIImageView alloc] initWithImage:GlowImg()];
    v.tintColor = tint; v.alpha = 1 - transp;
    v.bounds = CGRectMake(0, 0, size.width, size.height); v.center = center;
    return v;
}
static UILabel *Lbl(NSString *t, UIFont *f, UIColor *c, CGSize sz, NSTextAlignment al, BOOL wrap) {
    UILabel *l = [UILabel new];
    l.bounds = CGRectMake(0, 0, sz.width, sz.height);
    l.text = t; l.font = f; l.textColor = c; l.textAlignment = al;
    l.numberOfLines = wrap ? 0 : 1; l.backgroundColor = UIColor.clearColor;
    return l;
}
static UIView *Rect(UIColor *c, double transp, CGSize sz, CGPoint center, double rot, BOOL round) {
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
static NSString *FmtLeft(double sec) {
    if (sec <= 0) return @"0m";
    int d = (int)(sec / 86400), h = (int)fmod(sec, 86400) / 3600, m = (int)fmod(sec, 3600) / 60;
    if (d > 0) return [NSString stringWithFormat:@"%dd %dh", d, h];
    if (h > 0) return [NSString stringWithFormat:@"%dh %dm", h, m];
    return [NSString stringWithFormat:@"%dm", MAX(m, 1)];
}

// ═════════════════════════ step bubble ═════════════════════════
@interface CBCircle : UIView @end
@implementation CBCircle
+ (Class)layerClass { return CAGradientLayer.class; }
@end

@interface CBS : NSObject
@property (nonatomic, strong) UIImageView *shadow, *glow;
@property (nonatomic, strong) CBCircle *circle;
@property (nonatomic, strong) UIView *ring, *track, *fill, *checkA, *checkB;
@property (nonatomic, strong) UILabel *num, *label, *sub;
@property (nonatomic, strong) UIColor *bg, *strokeColor, *labelColor;
@property (nonatomic) double strokeT;
@property (nonatomic, strong) CBTween *pulse;
- (void)apply;
@end
@implementation CBS
- (void)apply { // bubble color × UIGradient(white → (120,110,150)), rotation 55
    CGFloat r, g, b, a; [self.bg getRed:&r green:&g blue:&b alpha:&a];
    CAGradientLayer *gl = (CAGradientLayer *)self.circle.layer;
    gl.colors = @[(id)self.bg.CGColor,
                  (id)[UIColor colorWithRed:r*120/255 green:g*110/255 blue:b*150/255 alpha:1].CGColor];
    self.circle.layer.borderColor = [self.strokeColor colorWithAlphaComponent:1 - self.strokeT].CGColor;
}
@end

// ═════════════════════════ button ═════════════════════════
@interface CBBtn : NSObject
@property (nonatomic, strong) UIView *holder, *bg, *wash, *gloss;
@property (nonatomic, strong) UIImageView *shadow;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIButton *hit;
@property (nonatomic) BOOL primary;
@end
@implementation CBBtn @end

// ═════════════════════════ main screen ═════════════════════════
typedef struct { CGFloat r, g, b, base, a1, f1, s1, a2, f2, s2, ph; } WaveCfg;
static const WaveCfg WC[3] = {
    { 48, 22, 118, 0.36,  0.062, 1.75,  0.38, 0.025, 4.2, -0.55, 0.0 },
    { 78, 38, 168, 0.255, 0.058, 2.05, -0.45, 0.022, 4.9,  0.72, 1.9 },
    {138, 78, 235, 0.155, 0.048, 2.45,  0.62, 0.018, 5.8, -0.95, 3.6 },
};

@interface CBVC : UIViewController
@end

@implementation CBVC {
    BOOL _built;
    CGFloat SW, SH, K, CW, CH;
    UIVisualEffectView *_blur;
    CBGrad *_bg;
    UIView *_waveHolder, *_canvas, *_intro, *_menu, *_cover;
    NSMutableArray<CAShapeLayer *> *_waveL;
    double _lvl[3], _waveT, _miniT, _cubeAlpha;
    UIImageView *_logo, *_glow;
    double _logoScale, _logoRot;
    NSMutableArray *_minis;
    NSMutableArray<UILabel *> *_letters;
    double _totalW;
    UIView *_loadTrack, *_loadFill;
    UILabel *_launching, *_username, *_status;
    NSMutableArray *_slides;
    UIView *_stepsHolder;
    CGPoint _stepsFinal;
    NSMutableArray<CBS *> *_steps;
    CBBtn *_start, *_sub;
    UIView *_startFill, *_spinner, *_check;
    CBGrad *_spinGrad;
    UIView *_checkShort, *_checkLong;
    NSMutableArray<CBTween *> *_float;
    BOOL _ready, _busy, _finished;
    int _fails; NSDate *_lockedUntil;
    UIImage *_logoImg;
}

- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize s = self.view.bounds.size;
    if (_built || s.width < s.height || s.height <= 0) return; // landscape only (like Roblox)
    _built = YES;
    [self build];
}

// Lua place(): AnchorPoint (0, .5), starts 50px left of its final spot
- (void)place:(UIView *)o left:(CGFloat)x midY:(CGFloat)y delay:(double)d {
    CGPoint f = CGPointMake(x + o.bounds.size.width / 2, y);
    o.center = CGPointMake(f.x - 50, f.y);
    [_slides addObject:@{ @"v": o, @"f": [NSValue valueWithCGPoint:f], @"d": @(d) }];
}
- (void)placeFinal:(UIView *)o final:(CGPoint)f delay:(double)d offset:(CGFloat)off {
    o.center = CGPointMake(f.x - off, f.y);
    [_slides addObject:@{ @"v": o, @"f": [NSValue valueWithCGPoint:f], @"d": @(d) }];
}

- (void)build {
    RegisterFonts();
    UIView *v = self.view;
    v.backgroundColor = UIColor.clearColor;
    SW = v.bounds.size.width; SH = v.bounds.size.height;
    K = MAX(0.5, MIN(3, SH / 720)); CW = SW / K; CH = SH / K;
    _slides = [NSMutableArray new]; _steps = [NSMutableArray new]; _float = [NSMutableArray new];
    _minis = [NSMutableArray new]; _letters = [NSMutableArray new]; _waveL = [NSMutableArray new];
    for (int i = 0; i < 3; i++) _lvl[i] = -0.65;
    _logoScale = 1; _logoRot = 0;

    NSString *lp = ResPath(@"logo.png");
    _logoImg = lp ? [UIImage imageWithContentsOfFile:lp] : nil;

    // Lighting BlurEffect (size 0 → BLUR_SIZE)
    _blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleRegular]];
    _blur.frame = v.bounds; _blur.alpha = 0; [v addSubview:_blur];

    // root frame + UIGradient (Rotation 90), BackgroundTransparency starts at 1
    _bg = [[CBGrad alloc] initWithFrame:v.bounds];
    _bg.g.colors = @[(id)RGB(4,3,9).CGColor, (id)RGB(12,8,24).CGColor, (id)RGB(58,24,120).CGColor, (id)RGB(104,48,200).CGColor];
    _bg.g.locations = @[@0, @0.35, @0.75, @1];
    GradRot(_bg.g, 90);
    _bg.alpha = 0; [v addSubview:_bg];

    // wave columns (3 layers × WAVE_COLUMNS), drawn as one path per layer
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

    // ───── intro: glow + logo + minis ─────
    const CGFloat HEADER_Y = 0.176, COL_X = 0.145, COL_W = 520;
    CGPoint ART_POS = CGPointMake(0.76 * CW, 0.46 * CH);
    CGFloat ART_SIZE = 270, ART_GLOW = 560;

    _glow = GlowView(PURPLE, 1, CGSizeMake(ART_GLOW, ART_GLOW), CGPointMake(ART_POS.x + 60, ART_POS.y));
    [_intro addSubview:_glow];

    _logo = [[UIImageView alloc] initWithImage:_logoImg];
    _logo.contentMode = UIViewContentModeScaleAspectFit;
    _logo.bounds = CGRectMake(0, 0, ART_SIZE, ART_SIZE);
    _logo.center = CGPointMake(ART_POS.x + 60, ART_POS.y);
    _logo.alpha = 0;
    [_intro addSubview:_logo];

    for (int i = 1; i <= 8; i++) {
        UIImageView *f = [[UIImageView alloc] initWithImage:_logoImg];
        f.contentMode = UIViewContentModeScaleAspectFit; f.alpha = 0;
        f.bounds = CGRectMake(0, 0, 24, 24);
        [_logo addSubview:f];
        [_minis addObject:@{ @"f": f, @"a": @((i / 8.0) * M_PI * 2),
            @"sp": @(0.30 + ((i * 37) % 10) / 45.0), @"rx": @(0.70 + ((i * 7) % 5) / 18.0),
            @"ry": @(0.26 + ((i * 13) % 6) / 30.0), @"ph": @(i * 1.7),
            @"sz": @(16 + ((i * 11) % 4) * 6), @"dir": @((i % 2 == 0) ? 1 : -1) }];
    }
    [[CBEngine shared].frameCbs addObject:^(double dt) { [ws miniFrame:dt]; }];

    // ───── intro: title letters, load bar, LAUNCHING ─────
    CGFloat TS = 54; UIFont *tf = F(2, TS);
    NSMutableArray *slotW = [NSMutableArray new]; _totalW = 0;
    for (NSUInteger i = 0; i < kTitle.length; i++) {
        NSString *ch = [kTitle substringWithRange:NSMakeRange(i, 1)];
        double w = [ch isEqual:@" "] ? 16 : ceil([ch sizeWithAttributes:@{ NSFontAttributeName: tf }].width) + 1;
        [slotW addObject:@(w)]; _totalW += w;
    }
    _loadTrack = Rect(LAVENDER, 1, CGSizeMake(_totalW, 2), CGPointMake(0.5 * CW, 0.735 * CH), 0, NO);
    _loadFill = [UIView new]; _loadFill.frame = CGRectMake(0, 0, 0, 2); _loadFill.alpha = 0;
    CBGrad *lg = [[CBGrad alloc] initWithFrame:CGRectMake(0, 0, _totalW, 2)];
    lg.g.colors = @[(id)PURPLE.CGColor, (id)WHITE.CGColor]; lg.g.startPoint = CGPointMake(0, .5); lg.g.endPoint = CGPointMake(1, .5);
    _loadFill.clipsToBounds = YES; [_loadFill addSubview:lg];
    [_loadTrack addSubview:_loadFill]; [_intro addSubview:_loadTrack];

    UIView *titleMask = [UIView new];
    titleMask.bounds = CGRectMake(0, 0, _totalW + 8, 84); titleMask.center = CGPointMake(0.5 * CW, 0.62 * CH);
    titleMask.clipsToBounds = YES; [_intro addSubview:titleMask];
    CGFloat rx = (_totalW + 8 - _totalW) / 2;
    for (NSUInteger i = 0; i < kTitle.length; i++) {
        double w = [slotW[i] doubleValue];
        UIView *slot = [[UIView alloc] initWithFrame:CGRectMake(rx, 0, w, 84)]; rx += w;
        UILabel *l = Lbl([kTitle substringWithRange:NSMakeRange(i, 1)], tf, WHITE, CGSizeMake(w, 84), NSTextAlignmentCenter, NO);
        l.center = CGPointMake(w / 2, 42 + 1.2 * 84); l.alpha = 0;
        [slot addSubview:l]; [titleMask addSubview:slot]; [_letters addObject:l];
    }
    _launching = Lbl(@"LAUNCHING", F(0, 11), MUTED, CGSizeMake(300, 16), NSTextAlignmentCenter, NO);
    _launching.center = CGPointMake(0.5 * CW, 0.778 * CH); _launching.alpha = 0;
    [_intro addSubview:_launching];

    // ───── menu (CanvasGroup) ─────
    _menu = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CW, CH)]; _menu.alpha = 0;
    [_canvas addSubview:_menu];

    CGFloat LOGO_REST_SIZE = 38;
    UIImageView *hl = [[UIImageView alloc] initWithImage:_logoImg];
    hl.contentMode = UIViewContentModeScaleAspectFit;
    hl.bounds = CGRectMake(0, 0, LOGO_REST_SIZE, LOGO_REST_SIZE);
    hl.center = CGPointMake(0.111 * CW, HEADER_Y * CH);
    [_menu addSubview:hl];

    NSString *uname = kUserName.length ? kUserName : UIDevice.currentDevice.name;
    _username = Lbl(uname, F(2, 22), WHITE, CGSizeMake(320, LOGO_REST_SIZE), NSTextAlignmentLeft, NO);
    [_menu addSubview:_username];
    [self placeFinal:_username final:CGPointMake(0.111 * CW + LOGO_REST_SIZE / 2 + 22 + 160, HEADER_Y * CH) delay:0.03 offset:14 + 0];
    // (offset: Lua starts it 14px left of final)

    UILabel *l1 = Lbl(@"Welcome to", F(0, 20), MUTED, CGSizeMake(COL_W, 26), NSTextAlignmentLeft, YES);
    [_menu addSubview:l1]; [self place:l1 left:COL_X * CW midY:0.31 * CH delay:0.00];
    UILabel *l2 = Lbl(kTitle, F(2, 50), WHITE, CGSizeMake(COL_W, 60), NSTextAlignmentLeft, YES);
    [_menu addSubview:l2]; [self place:l2 left:COL_X * CW midY:0.375 * CH delay:0.07];
    UILabel *l3 = Lbl(kTagline, F(0, 32), SOFT, CGSizeMake(COL_W, 120), NSTextAlignmentLeft, YES);
    CGFloat th = MIN(120, ceil([l3 sizeThatFits:CGSizeMake(COL_W, 1000)].height)); // TextYAlignment.Top
    l3.bounds = CGRectMake(0, 0, COL_W, th);
    [_menu addSubview:l3]; [self place:l3 left:COL_X * CW midY:0.54 * CH - 60 + th / 2 delay:0.14];

    // ───── steps ─────
    const CGFloat STEP_GAP = 185, BUB = 40;
    _stepsHolder = [UIView new]; _stepsHolder.bounds = CGRectMake(0, 0, COL_W, 90);
    [_menu addSubview:_stepsHolder];
    [self place:_stepsHolder left:COL_X * CW midY:0.68 * CH delay:0.18];
    _stepsFinal = CGPointMake(COL_X * CW + COL_W / 2, 0.68 * CH);
    NSArray *names = @[@"Account", @"Whitelist", @"Launch"];
    for (int i = 1; i <= 3; i++) {
        CBS *s = [CBS new];
        CGFloat x0 = (i - 1) * STEP_GAP, cx = x0 + BUB / 2, cy = BUB / 2;
        s.shadow = GlowView([UIColor blackColor], 0.45, CGSizeMake(66, 66), CGPointMake(cx, cy + 7));
        s.glow = GlowView(PURPLE, 1, CGSizeMake(96, 96), CGPointMake(cx, cy));
        s.ring = [UIView new]; s.ring.bounds = CGRectMake(0, 0, BUB, BUB); s.ring.center = CGPointMake(cx, cy);
        s.ring.layer.cornerRadius = BUB / 2; s.ring.layer.borderWidth = 1.5;
        s.ring.layer.borderColor = [LAVENDER colorWithAlphaComponent:0].CGColor;
        [_stepsHolder addSubview:s.shadow]; [_stepsHolder addSubview:s.glow]; [_stepsHolder addSubview:s.ring];

        if (i < 3) {
            CGFloat tw = STEP_GAP - BUB - 16;
            s.track = Rect(LAVENDER, 0.86, CGSizeMake(tw, 4), CGPointMake(x0 + BUB + 8 + tw / 2, cy), 0, YES);
            s.fill = [UIView new]; s.fill.frame = CGRectMake(0, 0, 0, 4); s.fill.clipsToBounds = YES;
            s.fill.layer.cornerRadius = 2;
            CBGrad *fg = [[CBGrad alloc] initWithFrame:CGRectMake(0, 0, tw, 4)];
            fg.g.colors = @[(id)PURPLE.CGColor, (id)WHITE.CGColor]; fg.g.startPoint = CGPointMake(0, .5); fg.g.endPoint = CGPointMake(1, .5);
            [s.fill addSubview:fg]; [s.track addSubview:s.fill];
            s.track.clipsToBounds = YES;
            [_stepsHolder addSubview:s.track];
        }

        s.circle = [[CBCircle alloc] initWithFrame:CGRectMake(x0, 0, BUB, BUB)];
        s.circle.layer.cornerRadius = BUB / 2; s.circle.layer.borderWidth = 1.5;
        GradRot((CAGradientLayer *)s.circle.layer, 55);
        s.bg = STEP_IDLE; s.strokeColor = PURPLE; s.strokeT = 0.45; s.labelColor = MUTED;
        [s apply];
        UIView *hi = Rect(WHITE, 0.72, CGSizeMake(17, 9), CGPointMake(8 + 8.5, 5 + 4.5), -28, YES);
        [s.circle addSubview:hi];
        s.num = Lbl([NSString stringWithFormat:@"%d", i], F(2, 15), MUTED, CGSizeMake(BUB, BUB), NSTextAlignmentCenter, NO);
        s.num.center = CGPointMake(BUB / 2, BUB / 2);
        [s.circle addSubview:s.num];
        s.checkA = Rect(WHITE, 0, CGSizeMake(0, 3), CGPointMake(BUB / 2 - 6, BUB / 2 + 4), 49, YES);
        s.checkB = Rect(WHITE, 0, CGSizeMake(0, 3), CGPointMake(BUB / 2 + 5, BUB / 2), -49, YES);
        [s.circle addSubview:s.checkA]; [s.circle addSubview:s.checkB];
        [_stepsHolder addSubview:s.circle];

        s.label = Lbl(names[i - 1], F(2, 13), MUTED, CGSizeMake(150, 16), NSTextAlignmentLeft, NO);
        s.label.center = CGPointMake(x0 + 75, 52 + 8);
        s.sub = Lbl(@"", F(0, 12), MUTED, CGSizeMake(150, 14), NSTextAlignmentLeft, NO);
        s.sub.center = CGPointMake(x0 + 75, 69 + 7);
        [_stepsHolder addSubview:s.label]; [_stepsHolder addSubview:s.sub];
        [_steps addObject:s];
    }
    _steps[0].sub.text = uname;

    // ───── buttons + status ─────
    _start = [self makeButton:@"Check whitelist" midY:0.805 * CH w:COL_W h:50 delay:0.26 primary:YES];
    _sub   = [self makeButton:@"Get access" midY:0.9 * CH w:130 h:36 delay:0.32 primary:NO];
    [_start.hit addTarget:self action:@selector(submit) forControlEvents:UIControlEventTouchUpInside];
    [_sub.hit addTarget:self action:@selector(copyKey) forControlEvents:UIControlEventTouchUpInside];

    _status = Lbl(@"", F(1, 14), MUTED, CGSizeMake(COL_W - 160, 30), NSTextAlignmentLeft, YES);
    [_menu addSubview:_status];
    [self placeFinal:_status final:CGPointMake(COL_X * CW + 160 + (COL_W - 160) / 2, 0.9 * CH) delay:0.38 offset:50];

    // startFill / spinner / check live inside the primary button holder
    UIView *sh = _start.holder; CGFloat bw = sh.bounds.size.width, bh = sh.bounds.size.height;
    _startFill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, bh)];
    _startFill.backgroundColor = WHITE; _startFill.alpha = 0; _startFill.layer.cornerRadius = 12;
    [sh insertSubview:_startFill aboveSubview:_start.bg];

    _spinner = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 24, 24)];
    _spinner.center = CGPointMake(bw / 2, bh / 2); _spinner.hidden = YES;
    CAShapeLayer *rm = [CAShapeLayer layer];
    rm.frame = _spinner.bounds;
    rm.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(_spinner.bounds, 1.5, 1.5)].CGPath;
    rm.fillColor = nil; rm.strokeColor = UIColor.blackColor.CGColor; rm.lineWidth = 3;
    _spinner.layer.mask = rm;
    _spinGrad = [[CBGrad alloc] initWithFrame:CGRectMake(-8, -8, 40, 40)];
    _spinGrad.g.colors = @[(id)WHITE.CGColor, (id)WHITE.CGColor, (id)[WHITE colorWithAlphaComponent:0.8].CGColor,
                           (id)[WHITE colorWithAlphaComponent:0].CGColor, (id)[WHITE colorWithAlphaComponent:0].CGColor,
                           (id)[WHITE colorWithAlphaComponent:0].CGColor];
    _spinGrad.g.locations = @[@0, @0.2, @0.56, @0.668, @0.8, @1];
    _spinGrad.g.startPoint = CGPointMake(0, .5); _spinGrad.g.endPoint = CGPointMake(1, .5);
    [_spinner addSubview:_spinGrad]; [sh addSubview:_spinner];

    _check = [UIView new]; _check.bounds = CGRectMake(0, 0, 30, 30); _check.center = CGPointMake(bw / 2 - 62, bh / 2);
    _checkShort = Rect(INK, 0, CGSizeMake(0, 3), CGPointMake(15 - 6, 15 + 3), 49, YES);
    _checkLong  = Rect(INK, 0, CGSizeMake(0, 3), CGPointMake(15 + 4, 15 - 1), -49, YES);
    [_check addSubview:_checkShort]; [_check addSubview:_checkLong]; [sh addSubview:_check];
    [sh bringSubviewToFront:_start.hit];

    // black cover (ZIndex 9)
    _cover = [[UIView alloc] initWithFrame:v.bounds]; _cover.backgroundColor = UIColor.blackColor;
    [v addSubview:_cover];

    [[CBEngine shared] start];
    [self runIntro];
}

// ───── Lua makeButton() ─────
- (CBBtn *)makeButton:(NSString *)txt midY:(CGFloat)y w:(CGFloat)w h:(CGFloat)h delay:(double)d primary:(BOOL)primary {
    CBBtn *b = [CBBtn new]; b.primary = primary;
    b.holder = [UIView new]; b.holder.bounds = CGRectMake(0, 0, w, h);
    [_menu addSubview:b.holder];
    [self place:b.holder left:0.145 * CW midY:y delay:d];

    b.shadow = GlowView(primary ? PURPLE : UIColor.blackColor, primary ? 0.62 : 0.8,
                        CGSizeMake(w + (primary ? 70 : 40), h + (primary ? 70 : 40)),
                        CGPointMake(w / 2, h / 2 + (primary ? 10 : 6)));
    [b.holder addSubview:b.shadow];

    CGFloat radius = primary ? 12 : 10;
    CBGrad *bg = [[CBGrad alloc] initWithFrame:CGRectMake(0, 0, w, h)];
    bg.layer.cornerRadius = radius; bg.clipsToBounds = YES; bg.layer.borderWidth = 1;
    if (primary) {
        bg.g.colors = @[(id)RGB(158,108,255).CGColor, (id)RGB(92,50,205).CGColor];
        GradRot(bg.g, 90);
        CBGrad *gloss = [[CBGrad alloc] initWithFrame:CGRectMake(0, 0, w, h / 2)];
        gloss.g.colors = @[(id)[WHITE colorWithAlphaComponent:0.12].CGColor, (id)[WHITE colorWithAlphaComponent:0].CGColor];
        GradRot(gloss.g, 90); [bg addSubview:gloss]; b.gloss = gloss;
        bg.layer.borderColor = [LAVENDER colorWithAlphaComponent:0.3].CGColor;
    } else {
        bg.g.colors = @[(id)[STEP_IDLE colorWithAlphaComponent:0.9].CGColor, (id)[STEP_IDLE colorWithAlphaComponent:0.9].CGColor];
        bg.layer.borderColor = [PURPLE colorWithAlphaComponent:0.5].CGColor;
    }
    b.wash = [[UIView alloc] initWithFrame:bg.bounds]; b.wash.backgroundColor = [WHITE colorWithAlphaComponent:0];
    [bg addSubview:b.wash];
    b.bg = bg; [b.holder addSubview:bg];

    b.label = Lbl(txt, F(primary ? 2 : 1, primary ? 16 : 14), WHITE, CGSizeMake(w, h), NSTextAlignmentCenter, NO);
    b.label.center = CGPointMake(w / 2, h / 2); [b.holder addSubview:b.label];

    b.hit = [UIButton buttonWithType:UIButtonTypeCustom]; b.hit.frame = CGRectMake(0, 0, w, h);
    [b.holder addSubview:b.hit];

    double baseGlow = primary ? 0.62 : 0.8, hoverGlow = primary ? 0.4 : 0.65, hs = primary ? 1.02 : 1.04;
    __weak CBVC *ws = self;
    [b.hit addAction:[UIAction actionWithHandler:^(UIAction *a) {          // MouseButton1Down
        if (ws->_finished) return;
        TWScale(b.holder, 0.97, 0.07, ES_Quad, ED_Out, 0);
        TWAlpha(b.shadow, 1 - 0.8, 0.07, ES_Quad, ED_Out, 0);
    }] forControlEvents:UIControlEventTouchDown];
    UIAction *up = [UIAction actionWithHandler:^(UIAction *a) {             // Up + MouseLeave
        if (ws->_finished) return;
        TWScale(b.holder, hs, 0.25, ES_Back, ED_Out, 0);
        TWAlpha(b.shadow, 1 - hoverGlow, 0.2, ES_Quad, ED_Out, 0);
        At(0.2, ^{
            if (ws->_finished) return;
            TWScale(b.holder, 1, 0.2, ES_Quad, ED_Out, 0);
            TWAlpha(b.shadow, 1 - baseGlow, 0.25, ES_Quad, ED_Out, 0);
        });
    }];
    [b.hit addAction:up forControlEvents:UIControlEventTouchUpInside];
    [b.hit addAction:up forControlEvents:UIControlEventTouchUpOutside];
    [b.hit addAction:up forControlEvents:UIControlEventTouchCancel];
    return b;
}

// ───── per-frame: waves (RenderStepped) ─────
- (void)waveFrame:(double)dt {
    _waveT += dt;
    double tau = M_PI * 2;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (int li = 0; li < 3; li++) {
        const WaveCfg *c = &WC[li];
        double lv = _lvl[li] + c->base;
        UIBezierPath *p = [UIBezierPath bezierPath];
        for (int i = 1; i <= kWaveCols; i++) {
            double x = (i - 0.5) / kWaveCols;
            double h = lv + c->a1 * sin(x * tau * c->f1 + _waveT * c->s1 + c->ph)
                          + c->a2 * sin(x * tau * c->f2 + _waveT * c->s2 + c->ph * 0.5);
            h = MAX(0, MIN(0.92, h));
            if (h <= 0.0001) continue;
            [p appendPath:[UIBezierPath bezierPathWithRect:
                CGRectMake(SW * (i - 1) / kWaveCols, SH - h * SH, SW / kWaveCols + 1, h * SH)]];
        }
        _waveL[li].path = p.CGPath;
    }
    [CATransaction commit];
}
- (void)waveTo:(double[3])t dur:(double)dur st:(ES)st dr:(ED)dr stagger:(double)stg delay:(double)dl {
    __weak CBVC *ws = self;
    for (int i = 0; i < 3; i++) {
        int idx = i; double target = t[i];
        TWf(dur, st, dr, dl + i * stg, ^double{ return ws->_lvl[idx]; }, ^(double x) { ws->_lvl[idx] = x; }, target);
    }
}

// ───── per-frame: orbiting mini logos ─────
- (void)miniFrame:(double)dt {
    _miniT += dt;
    CGSize ls = _logo.bounds.size;
    for (NSDictionary *m in _minis) {
        UIImageView *f = m[@"f"];
        double a = [m[@"a"] doubleValue] + _miniT * [m[@"sp"] doubleValue] * [m[@"dir"] doubleValue];
        double depth = (sin(a) + 1) / 2;
        f.center = CGPointMake(ls.width * (0.5 + cos(a) * [m[@"rx"] doubleValue]),
                               ls.height * (0.5 + sin(a) * [m[@"ry"] doubleValue]
                                            + sin(_miniT * 1.2 + [m[@"ph"] doubleValue]) * 0.03 - 0.04));
        double s = [m[@"sz"] doubleValue] * (0.7 + 0.5 * depth);
        f.bounds = CGRectMake(0, 0, s, s);
        double rot = fmod(_miniT * 30 * [m[@"dir"] doubleValue] + [m[@"ph"] doubleValue] * 40, 360);
        f.transform = CGAffineTransformMakeRotation(rot * M_PI / 180);
        f.alpha = (1 - (0.6 - 0.45 * depth)) * _cubeAlpha;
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
        CGPoint c = CGPointMake(center.x, center.y - amp * p);
        ws->_logo.center = c; ws->_glow.center = c;
    });
    t.loops = YES; t.reverses = YES;
    [_float addObject:t];
}

// ───── Lua setStep / setSub / fillLine ─────
- (void)setStep:(int)i state:(NSString *)state {
    CBS *s = _steps[i - 1];
    [s.pulse cancel]; s.pulse = nil;
    s.ring.bounds = CGRectMake(0, 0, 40, 40); s.ring.layer.cornerRadius = 20;
    s.ring.layer.borderColor = [LAVENDER colorWithAlphaComponent:0].CGColor;

    UIColor *bg = STEP_IDLE, *sc = PURPLE, *lc = MUTED, *gl = PURPLE; double st = 0.45, glT = 1;
    if ([state isEqual:@"active"]) { bg = STEP_ON; sc = LAVENDER; st = 0; lc = WHITE; gl = PURPLE; glT = 0.45; }
    else if ([state isEqual:@"done"]) { bg = STEP_DONE; sc = STEP_DONE; st = 0.3; lc = SOFT; gl = STEP_DONE; glT = 0.62; }
    else if ([state isEqual:@"error"]) { bg = STEP_ERR; sc = STEP_ERR; st = 0.2; lc = ERR_COL; gl = STEP_ERR; glT = 0.5; }

    UIColor *bg0 = s.bg, *sc0 = s.strokeColor, *lc0 = s.labelColor; double st0 = s.strokeT;
    TW(0.3, ES_Quad, ED_Out, 0, nil, ^(double p) {
        s.bg = LC(bg0, bg, p); s.strokeColor = LC(sc0, sc, p); s.strokeT = L(st0, st, p);
        s.labelColor = LC(lc0, lc, p); s.label.textColor = s.labelColor; [s apply];
    });
    s.glow.tintColor = gl;
    TWAlpha(s.glow, 1 - glT, 0.4, ES_Quad, ED_Out, 0);

    if ([state isEqual:@"done"]) {
        TWAlpha(s.num, 0, 0.15, ES_Quad, ED_Out, 0);
        TWSize(s.checkA, CGSizeMake(10, 3), 0.11, ES_Sine, ED_In, 0.08);
        TWSize(s.checkB, CGSizeMake(19, 3), 0.20, ES_Quart, ED_Out, 0.18);
    } else {
        TWSize(s.checkA, CGSizeMake(0, 3), 0.1, ES_Quad, ED_Out, 0);
        TWSize(s.checkB, CGSizeMake(0, 3), 0.1, ES_Quad, ED_Out, 0);
        s.num.text = [state isEqual:@"error"] ? @"!" : [NSString stringWithFormat:@"%d", i];
        s.num.textColor = [state isEqual:@"idle"] ? MUTED : WHITE;
        TWAlpha(s.num, 1, 0.2, ES_Quad, ED_Out, 0);
    }
    if (![state isEqual:@"idle"]) {
        s.circle.transform = CGAffineTransformMakeScale(0.8, 0.8);
        TWScale(s.circle, 1, 0.5, ES_Back, ED_Out, 0);
    }
    if ([state isEqual:@"active"]) {
        s.ring.layer.borderColor = [LAVENDER colorWithAlphaComponent:0.75].CGColor;
        CBTween *t = TW(1.5, ES_Quad, ED_Out, 0, nil, ^(double p) {
            double sz = L(40, 62, p);
            s.ring.bounds = CGRectMake(0, 0, sz, sz); s.ring.layer.cornerRadius = sz / 2;
            s.ring.layer.borderColor = [LAVENDER colorWithAlphaComponent:L(0.75, 0, p)].CGColor;
        });
        t.loops = YES; s.pulse = t;
    }
}
- (void)setSub:(int)i text:(NSString *)msg {
    UILabel *l = _steps[i - 1].sub; l.text = msg; l.alpha = 0;
    TWAlpha(l, 1, 0.3, ES_Quad, ED_Out, 0);
}
- (void)fillLine:(int)i on:(BOOL)on {
    CBS *s = _steps[i - 1];
    if (!s.fill) return;
    CGFloat full = s.track.bounds.size.width;
    TWf(0.7, ES_Quart, ED_Out, 0, ^double{ return s.fill.bounds.size.width / full; },
        ^(double x) { s.fill.frame = CGRectMake(0, 0, full * x, 4); }, on ? 1 : 0);
}
- (void)setStatus:(NSString *)msg color:(UIColor *)c {
    _status.text = msg; _status.textColor = c ?: MUTED; _status.alpha = 0;
    TWAlpha(_status, 1, 0.28, ES_Quad, ED_Out, 0);
}
- (void)shakeBox {
    for (int i = 1; i <= 5; i++) {
        double m = (6 - i) * 3; double off = (i % 2 == 0) ? m : -m;
        TWCenter(_stepsHolder, CGPointMake(_stepsFinal.x + off, _stepsFinal.y), 0.04, ES_Sine, ED_Out, (i - 1) * 0.04);
    }
    TWCenter(_stepsHolder, _stepsFinal, 0.08, ES_Quad, ED_Out, 0.2);
}
- (void)setLoading:(BOOL)on {
    if (on) {
        _start.label.text = @""; _spinner.hidden = NO;
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        a.fromValue = @0; a.toValue = @(M_PI * 2); a.duration = 0.75; a.repeatCount = HUGE_VALF;
        [_spinGrad.layer addAnimation:a forKey:@"spin"];
    } else {
        [_spinGrad.layer removeAnimationForKey:@"spin"]; _spinner.hidden = YES;
        _start.label.text = @"Check whitelist";
    }
}

// ───── Lua intro timeline ─────
- (void)runIntro {
    __weak CBVC *ws = self;
    CGPoint ART_POS = CGPointMake(0.76 * CW, 0.46 * CH);
    At(0.25, ^{
        CBVC *s = ws;
        // reveal(0.75)
        s->_bg.alpha = 0.9;                                       // BG_TRANSPARENCY 0.1
        TWAlpha(s->_cover, 0, 0.75, ES_Quad, ED_Out, 0);
        TWAlpha(s->_blur, kBlurAlphaMax, 1.15, ES_Sine, ED_Out, 0);
        double z[3] = {0, 0, 0};
        [s waveTo:z dur:1.65 st:ES_Quint dr:ED_Out stagger:0.12 delay:0.04];
        TWCenter(s->_logo, ART_POS, 1.0, ES_Quint, ED_Out, 0);
        TWAlpha(s->_logo, 1, 1.0, ES_Quint, ED_Out, 0);
        TWCenter(s->_glow, ART_POS, 1.0, ES_Quint, ED_Out, 0);
        TWAlpha(s->_glow, 1 - 0.52, 1.0, ES_Quint, ED_Out, 0);
        TWf(1.4, ES_Quad, ED_Out, 0.5, ^double{ return ws->_cubeAlpha; }, ^(double x) { ws->_cubeAlpha = x; }, 1);
        // menuIn()
        TWAlpha(s->_menu, 1, 0.55, ES_Quad, ED_Out, 0);
        for (NSDictionary *d in s->_slides)
            TWCenter(d[@"v"], [d[@"f"] CGPointValue], 0.75, ES_Quint, ED_Out, [d[@"d"] doubleValue]);
        At(1.1, ^{ [ws startFloat:ART_POS amp:7 period:1.65]; });
    });
    At(0.9, ^{ [ws setStep:1 state:@"active"]; });
    At(1.6, ^{
        CBVC *s = ws;
        [s setStep:1 state:@"done"]; [s fillLine:1 on:YES];
        At(0.35, ^{ [s setStep:2 state:@"active"]; [s setSub:2 text:@"Press the button"]; });
        [s setSub:3 text:@"Waiting"];
    });
    At(1.9, ^{ ws->_ready = YES; });
}

// ───── actions ─────
- (NSString *)hwid { return UIDevice.currentDevice.identifierForVendor.UUIDString ?: @"unknown"; }

- (void)copyKey {
    if (!_ready || _finished) return;
    UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"%@?hwid=%@", kGetKeyURL, Sha256([self hwid])];
    [self setStatus:@"Link copied." color:OK_COL];
}

- (void)submit {
    if (!_ready || _busy || _finished) return;
    if (_lockedUntil && _lockedUntil.timeIntervalSinceNow > 0) {
        [self setStatus:[NSString stringWithFormat:@"Too many tries. Wait %ds.", (int)ceil(_lockedUntil.timeIntervalSinceNow)] color:ERR_COL];
        [self shakeBox]; return;
    }
    _busy = YES;
    [self setLoading:YES];
    [self setStep:2 state:@"active"]; [self setSub:2 text:@"Checking..."]; [self setStatus:@"" color:MUTED];

    NSDate *t0 = NSDate.date;
    __weak CBVC *ws = self;
    void (^finish)(BOOL, NSString *, NSDictionary *) = ^(BOOL ok, NSString *reason, NSDictionary *info) {
        double el = -[t0 timeIntervalSinceNow];
        At(MAX(0, 0.9 - el), ^{ [ws handleOK:ok reason:reason info:info]; });
    };
    if (kAPIURL.length == 0) { finish(NO, @"config", nil); return; }
    NSURLComponents *c = [NSURLComponents componentsWithString:kAPIURL];
    c.queryItems = @[[NSURLQueryItem queryItemWithName:@"name" value:UIDevice.currentDevice.name],
                     [NSURLQueryItem queryItemWithName:@"hwid" value:[self hwid]]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:c.URL];
    req.timeoutInterval = kAPITimeout;
    [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![j isKindOfClass:NSDictionary.class]) { finish(NO, @"network", nil); return; }
            if ([j[@"valid"] boolValue] || [j[@"success"] boolValue]) { finish(YES, nil, j); return; }
            finish(NO, [NSString stringWithFormat:@"%@", j[@"reason"] ?: @"not_whitelisted"], j);
        });
    }] resume];
}

- (void)handleOK:(BOOL)ok reason:(NSString *)reason info:(NSDictionary *)info {
    if (ok) { _fails = 0; [self grant:info]; return; }
    [self setLoading:NO];
    if ([reason isEqual:@"network"]) {
        [self setSub:2 text:@"No connection"]; [self setStatus:@"Couldn't reach the server. Try again." color:ERR_COL];
    } else if ([reason isEqual:@"config"]) {
        [self setSub:2 text:@"Not set up"]; [self setStatus:@"API_URL is not set." color:ERR_COL];
    } else {
        _fails++;
        [self setStep:2 state:@"error"]; [self shakeBox];
        if ([reason isEqual:@"expired"]) {
            [self setSub:2 text:@"Expired"]; [self setStatus:@"Your access has expired." color:ERR_COL];
        } else if ([reason isEqual:@"hwid"]) {
            [self setSub:2 text:@"Other device"]; [self setStatus:@"Access is tied to another device." color:ERR_COL];
        } else {
            [self setSub:2 text:@"Not whitelisted"];
            [self setStatus:(kMaxAttempts - _fails > 0) ? @"You're not whitelisted yet." : @"Not whitelisted." color:ERR_COL];
        }
        __weak CBVC *ws = self;
        At(1.4, ^{ if (!ws->_finished) [ws setStep:2 state:@"active"]; });
        if (_fails >= kMaxAttempts) {
            [self setStatus:[NSString stringWithFormat:@"Too many tries. Wait %ds.", (int)kLockoutSecs] color:ERR_COL];
            [self startLockout];
        }
    }
    _busy = NO;
}
- (void)startLockout {
    _lockedUntil = [NSDate dateWithTimeIntervalSinceNow:kLockoutSecs]; _fails = 0;
    [self lockTick];
}
- (void)lockTick {
    double left = _lockedUntil.timeIntervalSinceNow;
    if (left > 0 && !_finished) {
        _start.label.text = [NSString stringWithFormat:@"Wait %ds", (int)ceil(left)];
        __weak CBVC *ws = self; At(0.25, ^{ [ws lockTick]; });
    } else if (!_finished && !_busy) {
        _start.label.text = @"Check whitelist"; [self setStatus:@"" color:MUTED];
    }
}

// ───── Lua playSuccess (exact timeline) ─────
- (void)grant:(NSDictionary *)info {
    _finished = YES;
    [self setLoading:NO]; [self setStatus:@"" color:MUTED];
    [self playSuccess:info];
}
- (void)playSuccess:(NSDictionary *)info {
    __weak CBVC *ws = self;
    CGPoint LAND = CGPointMake(0.5 * CW, 0.40 * CH);
    CGFloat LOGO_SIZE = 130, GLOW_SIZE = 420;

    // t = 0
    [self setStep:2 state:@"done"]; [self setSub:2 text:@"Whitelisted"]; [self fillLine:2 on:YES];
    [self setStep:3 state:@"active"]; [self setSub:3 text:@"Starting..."];
    _start.holder.transform = CGAffineTransformIdentity;
    _startFill.alpha = 1; _startFill.frame = CGRectMake(0, 0, 0, _start.holder.bounds.size.height);
    CGFloat full = _start.holder.bounds.size.width;
    TWf(0.40, ES_Quart, ED_InOut, 0, ^double{ return ws->_startFill.frame.size.width; },
        ^(double x) { CGRect r = ws->_startFill.frame; r.size.width = x; ws->_startFill.frame = r; }, full);
    UIView *bg = _start.bg;
    TW(0.40, ES_Sine, ED_Out, 0, nil, ^(double p) {
        bg.layer.borderColor = [LC([LAVENDER colorWithAlphaComponent:0.3], WHITE, p) CGColor];
    });

    // t = 0.28  "Verified" + check
    At(0.28, ^{
        CBVC *s = ws;
        s->_start.label.text = @"Verified"; s->_start.label.textColor = INK; s->_start.label.alpha = 0;
        CGFloat w = s->_start.holder.bounds.size.width, h = s->_start.holder.bounds.size.height;
        s->_start.label.center = CGPointMake(w / 2 + 12, h / 2 + 6);
        TWAlpha(s->_start.label, 1, 0.28, ES_Quart, ED_Out, 0);
        TWCenter(s->_start.label, CGPointMake(w / 2 + 12, h / 2), 0.28, ES_Quart, ED_Out, 0);
        TWSize(s->_checkShort, CGSizeMake(10, 3), 0.11, ES_Sine, ED_In, 0.06);
        TWSize(s->_checkLong, CGSizeMake(21, 3), 0.20, ES_Quart, ED_Out, 0.18);
    });

    // t = 1.08  menu items slide out + fade
    At(0.28 + 0.80, ^{
        CBVC *s = ws; int order = 0;
        for (NSDictionary *d in s->_slides) {
            UIView *o = d[@"v"]; if (o == s->_username) continue;
            double dl = order++ * 0.04; CGPoint f = [d[@"f"] CGPointValue];
            TWCenter(o, CGPointMake(f.x - 20, f.y), 0.32, ES_Quad, ED_In, dl);
            TWAlpha(o, 0, 0.26, ES_Sine, ED_Out, dl);
        }
    });

    // t = 1.68  logo lands, waves rise
    At(0.28 + 0.80 + 0.60, ^{
        CBVC *s = ws;
        for (CBTween *t in s->_float) [t cancel]; [s->_float removeAllObjects];
        TWCenter(s->_logo, LAND, 1.1, ES_Quart, ED_InOut, 0);
        TWSize(s->_logo, CGSizeMake(LOGO_SIZE, LOGO_SIZE), 1.1, ES_Quart, ED_InOut, 0);
        TWf(1.1, ES_Quart, ED_InOut, 0, ^double{ return ws->_logoRot; },
            ^(double x) { ws->_logoRot = x; [ws applyLogoTransform]; }, 360);
        TWCenter(s->_glow, LAND, 1.1, ES_Quart, ED_InOut, 0);
        TWSize(s->_glow, CGSizeMake(GLOW_SIZE, GLOW_SIZE), 1.1, ES_Quart, ED_InOut, 0);
        TWAlpha(s->_glow, 1 - 0.6, 1.1, ES_Quart, ED_InOut, 0);
        double w[3] = {0.12, 0.09, 0.06};
        [s waveTo:w dur:1.0 st:ES_Sine dr:ED_InOut stagger:0.06 delay:0];
    });

    // t = 2.83  title letters in, float, tag line
    At(0.28 + 0.80 + 0.60 + 1.15, ^{
        CBVC *s = ws;
        s->_logoRot = 0; s->_logoScale = 0.9; [s applyLogoTransform];
        TWf(0.6, ES_Back, ED_Out, 0, ^double{ return ws->_logoScale; },
            ^(double x) { ws->_logoScale = x; [ws applyLogoTransform]; }, 1);
        [s startFloat:LAND amp:5 period:1.45];
        [s->_letters enumerateObjectsUsingBlock:^(UILabel *lbl, NSUInteger i, BOOL *stop) {
            CGFloat midY = 42, w = lbl.bounds.size.width;
            TWCenter(lbl, CGPointMake(w / 2, midY), 0.80, ES_Quint, ED_Out, i * 0.05);
            TWAlpha(lbl, 1, 0.30, ES_Quad, ED_Out, i * 0.05);
        }];
        NSMutableArray *parts = [NSMutableArray new];
        if (info[@"tier"]) [parts addObject:[NSString stringWithFormat:@"%@", info[@"tier"]]];
        if ([info[@"expires"] doubleValue] > 0)
            [parts addObject:[FmtLeft([info[@"expires"] doubleValue] - NSDate.date.timeIntervalSince1970) stringByAppendingString:@" left"]];
        if (parts.count) {
            UILabel *tag = Lbl([parts componentsJoinedByString:@"  \u00B7  "], F(0, 14), MUTED, CGSizeMake(520, 22), NSTextAlignmentCenter, NO);
            tag.center = CGPointMake(0.5 * s->CW, 0.84 * s->CH + 16); tag.alpha = 0;
            [s->_intro addSubview:tag];
            TWCenter(tag, CGPointMake(0.5 * s->CW, 0.84 * s->CH), 0.5, ES_Quart, ED_Out, 0.9);
            TWAlpha(tag, 1, 0.5, ES_Quart, ED_Out, 0.9);
        }
    });

    // t = 3.73  load bar
    At(0.28 + 0.80 + 0.60 + 1.15 + 0.90, ^{
        CBVC *s = ws;
        TWf(0.35, ES_Quad, ED_Out, 0, ^double{ return ws->_loadTrack.backgroundColor ? CGColorGetAlpha(ws->_loadTrack.backgroundColor.CGColor) : 0; },
            ^(double x) { ws->_loadTrack.backgroundColor = [LAVENDER colorWithAlphaComponent:x]; }, 1 - 0.82);
        TWAlpha(s->_loadFill, 1, 0.35, ES_Quad, ED_Out, 0);
        TWAlpha(s->_launching, 1 - 0.32, 0.35, ES_Quad, ED_Out, 0);
        CGFloat tw = s->_totalW;
        TWf(1.8, ES_Quad, ED_InOut, 0, ^double{ return ws->_loadFill.bounds.size.width / tw; },
            ^(double x) { ws->_loadFill.frame = CGRectMake(0, 0, tw * x, 2); }, 1);
    });

    // t = 5.73  everything out, onGranted, teardown
    At(0.28 + 0.80 + 0.60 + 1.15 + 0.90 + 2.0, ^{
        CBVC *s = ws;
        for (CBTween *t in s->_float) [t cancel]; [s->_float removeAllObjects];
        [s->_letters enumerateObjectsUsingBlock:^(UILabel *lbl, NSUInteger i, BOOL *stop) {
            double d = i * 0.028; CGFloat w = lbl.bounds.size.width;
            TWCenter(lbl, CGPointMake(w / 2, 42 - 1.25 * 84), 0.5, ES_Quint, ED_In, d);
            TWAlpha(lbl, 0, 0.25, ES_Quad, ED_In, d + 0.2);
        }];
        TWf(0.45, ES_Quad, ED_In, 0, ^double{ return ws->_logoScale; },
            ^(double x) { ws->_logoScale = x; [ws applyLogoTransform]; }, 1.2);
        TWf(0.4, ES_Quad, ED_In, 0, ^double{ return ws->_cubeAlpha; }, ^(double x) { ws->_cubeAlpha = x; }, 0);
        dispatch_async(dispatch_get_main_queue(), ^{
            CubixOnGranted(info);
            [[NSNotificationCenter defaultCenter] postNotificationName:@"CubixAccessGranted" object:nil userInfo:info];
        });
        TWAlpha(s->_menu, 0, 0.35, ES_Sine, ED_Out, 0);
        TWAlpha(s->_intro, 0, 0.40, ES_Sine, ED_Out, 0.05);
        double w[3] = {-0.68, -0.68, -0.68};
        [s waveTo:w dur:0.70 st:ES_Sine dr:ED_In stagger:0.06 delay:0.05];
        TWAlpha(s->_bg, 0, 0.55, ES_Sine, ED_InOut, 0.12);
        TWAlpha(s->_blur, 0, 0.55, ES_Sine, ED_InOut, 0.12);
        At(0.85, ^{ [ws destroy]; });
    });
}

- (void)destroy {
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
            gWindow.hidden = NO;
        }];
    });
}
EOF
wc -l CubixUI.m; which clang gcc 2>/dev/null
