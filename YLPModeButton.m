// YLPModeButton.m
#import "YLPModeButton.h"

NSString *const kYLPModeChangedNotification      = @"YLPModeChangedNotification";
NSString *const kYLPInterfaceChangedNotification = @"YLPInterfaceChangedNotification";

static NSString *const kSuite   = @"com.aspiro.TIDAL.youlyplus";
static NSString *const kModeKey = @"lyricsMode";

// -----------------------------------------------------------------------
// Mode C API
// -----------------------------------------------------------------------

YLPLyricsMode YLPCurrentMode(void) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kSuite];
    NSInteger v = [d integerForKey:kModeKey];
    if (v < 0 || v > 3) return YLPLyricsModeWord;
    return (YLPLyricsMode)v;
}

void YLPSetMode(YLPLyricsMode mode) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kSuite];
    [d setInteger:(NSInteger)mode forKey:kModeKey];
    NSLog(@"[YouLy+] mode set to: %@", YLPModeDisplayName(mode));
    void (^post)(void) = ^{ [[NSNotificationCenter defaultCenter] postNotificationName:kYLPModeChangedNotification object:nil]; };
    if ([NSThread isMainThread]) post();
    else dispatch_async(dispatch_get_main_queue(), post);
}

BOOL YLPShouldInjectExternal(void) { return YLPCurrentMode() != YLPLyricsModeOff; }
BOOL YLPWordSyncEnabled(void) { YLPLyricsMode m = YLPCurrentMode(); return m == YLPLyricsModeWord || m == YLPLyricsModeSyllable; }
BOOL YLPIsSyllableMode(void) { return YLPCurrentMode() == YLPLyricsModeSyllable; }

NSString *YLPModeDisplayName(YLPLyricsMode mode) {
    switch (mode) {
        case YLPLyricsModeWord:      return @"Word";
        case YLPLyricsModeSyllable:  return @"Syllable";
        case YLPLyricsModeLine:      return @"Line";
        case YLPLyricsModeOff:       return @"Off";
    }
    return @"?";
}

BOOL YLPShowModeButton(void) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kSuite];
    id v = [d objectForKey:@"showModeButton"];
    return v ? [v boolValue] : YES;   // default ON
}

// -----------------------------------------------------------------------
// Button
// -----------------------------------------------------------------------

@implementation YLPModeButton {
    BOOL _registered;
}

+ (instancetype)sharedButton {
    static YLPModeButton *btn;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ btn = [self buttonWithType:UIButtonTypeCustom]; });
    return btn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) [self ylpCommonInit];
    return self;
}
- (void)awakeFromNib { [super awakeFromNib]; [self ylpCommonInit]; }

- (void)didMoveToWindow { [super didMoveToWindow]; [self ylpUpdateLabel]; }

- (void)ylpCommonInit {
    if (_registered) return;
    _registered = YES;

    self.layer.cornerRadius = 17;
    self.layer.masksToBounds = YES;
    self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor;
    self.layer.borderWidth = 0.5;

    self.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    [self setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self setTitleColor:[UIColor colorWithWhite:1 alpha:0.5] forState:UIControlStateHighlighted];
    self.contentEdgeInsets = UIEdgeInsetsMake(6, 16, 6, 16);

    [self addTarget:self action:@selector(ylpHandleTap) forControlEvents:UIControlEventTouchUpInside];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(ylpModeChanged)
                                                 name:kYLPModeChangedNotification object:nil];
    // React live to the "Floating mode button" toggle.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(ylpInterfaceChanged)
                                                 name:kYLPInterfaceChangedNotification object:nil];
    [self ylpUpdateLabel];
}

- (void)dealloc { if (_registered) [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (CGSize)intrinsicContentSize {
    NSString *title = YLPModeDisplayName(YLPCurrentMode());
    NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]};
    CGSize text = [title sizeWithAttributes:attrs];
    return CGSizeMake(ceil(text.width) + 32, 34);
}

- (void)addToView:(UIView *)view {
    if (!view) return;
    // Respect the settings toggle — this is the single gate, so every caller obeys it.
    if (!YLPShowModeButton()) { [self removeFromSuperview]; return; }
    [self removeFromSuperview];
    self.hidden = NO;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:self];
    if (@available(iOS 11.0, *)) {
        [NSLayoutConstraint activateConstraints:@[
            [self.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:14],
            [self.trailingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.trailingAnchor constant:-14],
            [self.heightAnchor constraintEqualToConstant:34],
        ]];
    } else {
        [NSLayoutConstraint activateConstraints:@[
            [self.topAnchor constraintEqualToAnchor:view.topAnchor constant:14],
            [self.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-14],
            [self.heightAnchor constraintEqualToConstant:34],
        ]];
    }
    [self ylpUpdateLabel];
}

- (void)ylpHandleTap {
    YLPLyricsMode next;
    switch (YLPCurrentMode()) {
        case YLPLyricsModeWord:      next = YLPLyricsModeSyllable; break;
        case YLPLyricsModeSyllable:  next = YLPLyricsModeLine;     break;
        case YLPLyricsModeLine:      next = YLPLyricsModeOff;      break;
        case YLPLyricsModeOff:       next = YLPLyricsModeWord;     break;
    }
    YLPSetMode(next);
}

- (void)ylpModeChanged { [self ylpUpdateLabel]; }

// Toggle flipped in settings: if now OFF, remove ourselves immediately (live). If ON, we
// re-appear the next time the lyrics screen calls addToView:.
- (void)ylpInterfaceChanged { if (!YLPShowModeButton()) [self removeFromSuperview]; }

- (void)ylpUpdateLabel {
    [self setTitle:YLPModeDisplayName(YLPCurrentMode()) forState:UIControlStateNormal];
    [self invalidateIntrinsicContentSize];
}

@end
