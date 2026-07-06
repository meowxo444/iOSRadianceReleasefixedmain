// YLPSettingsViewController.m — the YouLy+ settings panel.
//
// v10.2.7 (device-hardened). The previous pass relied on default cell styles, the system
// checkmark accessory (which inherits TIDAL's blue window tint), and accessory-view labels
// (which don't re-lay-out when their text changes). On-device that rendered as blue accents,
// missing subtitles, full-width rows, and blank live values. This version builds EVERY cell
// by hand with explicit colours and Auto Layout, bakes the cyan into the checkmark image
// (AlwaysOriginal, so tint can't override it), and puts live values inside the contentView
// (reloaded each second) so they always render. Result matches the design preview exactly:
//   dark #0A0A0C / cell #1A1A1C, one TIDAL-cyan accent (#0FC8D4), green live dot (#30D158).
//
//   0. KARAOKE MODE     — Word / Syllable / Line / Off   (radio, cyan check)
//   1. LYRICS PROVIDER  — Automatic / LyricsPlus (KPoe) / Radiant / LRCLIB
//   2. SYNC OFFSET      — slider (cyan) + fine-adjust stepper + reset
//   3. NOW PLAYING      — live Source (dot) / Lines / Clock
//   4. INTERFACE        — Floating mode button toggle
//   5. ABOUT            — tweak version, live TIDAL build, native pipeline

#import "YLPSettingsViewController.h"
#import "YLPController.h"          // diagnosticInfo / YLPDiagnosticInfo
#import "YLPModel.h"
#import "YLPModeButton.h"          // YLPCurrentMode / YLPSetMode / kYLPInterfaceChangedNotification
#import "YLPFetcher.h"             // [YLPFetcher shared].preferredSource
#import "YLPPlaybackClock.h"       // [YLPPlaybackClock shared].userOffset
#import <MediaPlayer/MediaPlayer.h>

static NSString *const kSuite         = @"com.aspiro.TIDAL.youlyplus";
static NSString *const kShowButtonKey = @"showModeButton";

#define YLP_BG      [UIColor colorWithRed:0.039 green:0.039 blue:0.047 alpha:1.0]
#define YLP_CELL    [UIColor colorWithRed:0.102 green:0.102 blue:0.110 alpha:1.0]
#define YLP_TEXT    [UIColor whiteColor]
#define YLP_SUB     [UIColor colorWithWhite:1.0 alpha:0.55]
#define YLP_FAINT   [UIColor colorWithWhite:1.0 alpha:0.42]
#define YLP_ACCENT  [UIColor colorWithRed:0.059 green:0.784 blue:0.831 alpha:1.0]
#define YLP_LIVE    [UIColor colorWithRed:0.188 green:0.820 blue:0.345 alpha:1.0]
#define YLP_SELBG   [UIColor colorWithWhite:1.0 alpha:0.08]

typedef NS_ENUM(NSInteger, YLPSection) {
    kSecMode = 0, kSecProvider, kSecSync, kSecNowPlaying, kSecInterface, kSecAbout, kSecCount
};

static NSArray<NSString *> *ProviderValues(void) { return @[ @"auto", @"kpoe", @"radiant", @"lrclib" ]; }
static NSArray<NSString *> *ProviderTitles(void) { return @[ @"Automatic", @"LyricsPlus (KPoe)", @"Radiant", @"LRCLIB" ]; }
static NSArray<NSString *> *ProviderSubs(void)   { return @[ @"Best match across every source", @"Word-timed karaoke when available", @"Word-timed, large catalogue", @"Fast, community line-sync" ]; }
static NSArray<NSString *> *ModeTitles(void)     { return @[ @"Word", @"Syllable", @"Line", @"Off" ]; }
static NSArray<NSString *> *ModeSubs(void)       { return @[ @"Highlight sweeps word by word", @"Finest sweep, syllable by syllable", @"Whole-line highlight (native)", @"Hide external lyrics overlay" ]; }

@interface YLPSettingsViewController ()
@property (nonatomic, strong) UISlider  *slider;
@property (nonatomic, strong) UIStepper *stepper;
@property (nonatomic, strong) UILabel   *offsetValueLabel;
@property (nonatomic, weak)   NSTimer   *liveTimer;
@end

@implementation YLPSettingsViewController

+ (instancetype)controller {
    UITableViewStyle s = UITableViewStyleGrouped;
    if (@available(iOS 13.0, *)) s = UITableViewStyleInsetGrouped;
    return [[self alloc] initWithStyle:s];
}
- (instancetype)initWithStyle:(UITableViewStyle)style { return [super initWithStyle:style]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"YouLy+";
    if (@available(iOS 13.0, *)) self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = YLP_BG;
    self.tableView.backgroundColor = YLP_BG;
    self.tableView.tintColor = YLP_ACCENT;
    self.tableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 16, 0, 16);
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
    self.tableView.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    if (@available(iOS 15.0, *)) self.tableView.sectionHeaderTopPadding = 12;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
    [self startLiveTimer];
}
- (void)viewDidDisappear:(BOOL)animated { [super viewDidDisappear:animated]; [self stopLiveTimer]; }

- (void)startLiveTimer {
    [self stopLiveTimer];
    self.liveTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(tickLive) userInfo:nil repeats:YES];
    self.liveTimer.tolerance = 0.3;
}
- (void)stopLiveTimer { [self.liveTimer invalidate]; self.liveTimer = nil; }
- (void)tickLive {
    if (self.viewIfLoaded.window == nil) return;
    NSMutableIndexSet *s = [NSMutableIndexSet indexSetWithIndex:kSecNowPlaying];
    [s addIndex:kSecAbout];
    [self.tableView reloadSections:s withRowAnimation:UITableViewRowAnimationNone];
}

#pragma mark - structure

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return kSecCount; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    switch (s) {
        case kSecMode: return 4; case kSecProvider: return 4; case kSecSync: return 3;
        case kSecNowPlaying: return 3; case kSecInterface: return 1; case kSecAbout: return 3;
    }
    return 0;
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    switch (s) {
        case kSecMode: return @"KARAOKE MODE"; case kSecProvider: return @"LYRICS PROVIDER";
        case kSecSync: return @"SYNC OFFSET"; case kSecNowPlaying: return @"NOW PLAYING";
        case kSecInterface: return @"INTERFACE"; case kSecAbout: return @"ABOUT";
    }
    return nil;
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    switch (s) {
        case kSecSync:      return @"Nudge the highlight earlier (−) or later (+) for Bluetooth latency. Applied on top of TIDAL's own timing.";
        case kSecInterface: return @"Show the Word / Syllable / Line / Off pill on the lyrics screen.";
        case kSecAbout:     return @"YouLy+ renders third-party synced lyrics in TIDAL's native lyrics screen. Lyrics by LRCLIB, LyricsPlus and Radiant.";
    }
    return nil;
}
- (void)tableView:(UITableView *)tv willDisplayHeaderView:(UIView *)v forSection:(NSInteger)s {
    if ([v isKindOfClass:[UITableViewHeaderFooterView class]]) {
        UITableViewHeaderFooterView *h = (id)v;
        h.textLabel.textColor = YLP_FAINT;
        h.textLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    }
}
- (void)tableView:(UITableView *)tv willDisplayFooterView:(UIView *)v forSection:(NSInteger)s {
    if ([v isKindOfClass:[UITableViewHeaderFooterView class]]) ((UITableViewHeaderFooterView *)v).textLabel.textColor = YLP_FAINT;
}

#pragma mark - cell factory

- (UITableViewCell *)baseCell {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.backgroundColor = YLP_CELL;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *sel = [UIView new]; sel.backgroundColor = YLP_SELBG; c.selectedBackgroundView = sel;
    return c;
}

// Radio row: title + subtitle stacked, baked-cyan checkmark on the right when selected.
- (UITableViewCell *)radioTitle:(NSString *)title sub:(NSString *)sub on:(BOOL)on {
    UITableViewCell *c = [self baseCell];
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    UILayoutGuide *g = c.contentView.layoutMarginsGuide;

    UIImageView *check = nil;
    if (on) {
        UIImage *img = nil;
        if (@available(iOS 13.0, *)) {
            UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
            img = [[UIImage systemImageNamed:@"checkmark" withConfiguration:cfg] imageWithTintColor:YLP_ACCENT renderingMode:UIImageRenderingModeAlwaysOriginal];
        }
        check = [[UIImageView alloc] initWithImage:img];
        check.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:check];
        [NSLayoutConstraint activateConstraints:@[
            [check.centerYAnchor constraintEqualToAnchor:c.contentView.centerYAnchor],
            [check.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        ]];
    }
    UILabel *t = [UILabel new]; t.translatesAutoresizingMaskIntoConstraints = NO;
    t.text = title; t.textColor = YLP_TEXT; t.font = [UIFont systemFontOfSize:16];
    UILabel *s = [UILabel new]; s.translatesAutoresizingMaskIntoConstraints = NO;
    s.text = sub; s.textColor = YLP_SUB; s.font = [UIFont systemFontOfSize:12.5]; s.numberOfLines = 0;
    [c.contentView addSubview:t]; [c.contentView addSubview:s];

    NSLayoutXAxisAnchor *rt = check ? check.leadingAnchor : g.trailingAnchor;
    CGFloat gap = check ? -12 : 0;
    [NSLayoutConstraint activateConstraints:@[
        [t.topAnchor constraintEqualToAnchor:g.topAnchor constant:9],
        [t.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [t.trailingAnchor constraintLessThanOrEqualToAnchor:rt constant:gap],
        [s.topAnchor constraintEqualToAnchor:t.bottomAnchor constant:2],
        [s.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [s.trailingAnchor constraintLessThanOrEqualToAnchor:rt constant:gap],
        [s.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-9],
    ]];
    return c;
}

// Live row: title left, right-aligned value inside contentView (+ optional green dot).
- (UITableViewCell *)liveTitle:(NSString *)title value:(NSString *)value dot:(NSNumber *)dotOn {
    UITableViewCell *c = [self baseCell];
    UILayoutGuide *g = c.contentView.layoutMarginsGuide;
    UIView *dot = nil;
    if (dotOn) {
        dot = [UIView new]; dot.translatesAutoresizingMaskIntoConstraints = NO;
        dot.backgroundColor = dotOn.boolValue ? YLP_LIVE : [UIColor colorWithWhite:1 alpha:0.22];
        dot.layer.cornerRadius = 4;
        [c.contentView addSubview:dot];
        [NSLayoutConstraint activateConstraints:@[
            [dot.widthAnchor constraintEqualToConstant:8], [dot.heightAnchor constraintEqualToConstant:8],
            [dot.centerYAnchor constraintEqualToAnchor:c.contentView.centerYAnchor],
            [dot.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        ]];
    }
    UILabel *t = [UILabel new]; t.translatesAutoresizingMaskIntoConstraints = NO;
    t.text = title; t.textColor = YLP_TEXT; t.font = [UIFont systemFontOfSize:16];
    UILabel *val = [UILabel new]; val.translatesAutoresizingMaskIntoConstraints = NO;
    val.text = value.length ? value : @"—"; val.textColor = YLP_SUB; val.font = [UIFont systemFontOfSize:15];
    val.textAlignment = NSTextAlignmentRight;
    [val setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [c.contentView addSubview:t]; [c.contentView addSubview:val];
    NSLayoutXAxisAnchor *rt = dot ? dot.leadingAnchor : g.trailingAnchor;
    CGFloat gap = dot ? -8 : 0;
    [NSLayoutConstraint activateConstraints:@[
        [t.topAnchor constraintEqualToAnchor:g.topAnchor constant:11],
        [t.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [t.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-11],
        [val.centerYAnchor constraintEqualToAnchor:t.centerYAnchor],
        [val.trailingAnchor constraintEqualToAnchor:rt constant:gap],
        [val.leadingAnchor constraintGreaterThanOrEqualToAnchor:t.trailingAnchor constant:8],
    ]];
    return c;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    switch (ip.section) {
        case kSecMode:
            return [self radioTitle:ModeTitles()[ip.row] sub:ModeSubs()[ip.row] on:(YLPCurrentMode() == (YLPLyricsMode)ip.row)];
        case kSecProvider: {
            NSString *cur = [YLPFetcher shared].preferredSource.lowercaseString ?: @"auto";
            return [self radioTitle:ProviderTitles()[ip.row] sub:ProviderSubs()[ip.row] on:[ProviderValues()[ip.row] isEqualToString:cur]];
        }
        case kSecSync:
            if (ip.row == 0) return [self sliderCell];
            if (ip.row == 1) return [self stepperCell];
            return [self resetCell];
        case kSecNowPlaying: {
            YLPDiagnosticInfo *d = [[YLPController shared] diagnosticInfo];
            BOOL have = d.lyricsLineCount > 0;
            if (ip.row == 0) return [self liveTitle:@"Source" value:(d.lyricsSource.length ? d.lyricsSource : @"—") dot:@(have)];
            if (ip.row == 1) return [self liveTitle:@"Lines"  value:(have ? [NSString stringWithFormat:@"%ld", (long)d.lyricsLineCount] : @"—") dot:nil];
            return [self liveTitle:@"Clock" value:(d.playbackClockSource.length ? d.playbackClockSource : @"Idle") dot:nil];
        }
        case kSecInterface: return [self switchCell];
        case kSecAbout: {
            if (ip.row == 0) return [self liveTitle:@"YouLy+ version" value:@"10.2.7" dot:nil];
            if (ip.row == 1) {
                NSBundle *b = [NSBundle mainBundle];
                NSString *v = [b objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?";
                NSString *n = [b objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"?";
                return [self liveTitle:@"TIDAL build" value:[NSString stringWithFormat:@"%@ (%@)", v, n] dot:nil];
            }
            YLPDiagnosticInfo *d = [[YLPController shared] diagnosticInfo];
            return [self liveTitle:@"Native pipeline" value:[self shortClass:d.nativePipelineService] dot:nil];
        }
    }
    return [self baseCell];
}

#pragma mark - sync cells

- (UITableViewCell *)sliderCell {
    UITableViewCell *c = [self baseCell];
    UILayoutGuide *g = c.contentView.layoutMarginsGuide;
    UILabel *title = [UILabel new]; title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"Offset"; title.textColor = YLP_TEXT; title.font = [UIFont systemFontOfSize:16];

    self.offsetValueLabel = [UILabel new]; self.offsetValueLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.offsetValueLabel.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightMedium];
    self.offsetValueLabel.textColor = YLP_SUB; self.offsetValueLabel.textAlignment = NSTextAlignmentRight;

    self.slider = [UISlider new]; self.slider.translatesAutoresizingMaskIntoConstraints = NO;
    self.slider.minimumValue = -2.0f; self.slider.maximumValue = 2.0f;
    self.slider.value = (float)[YLPPlaybackClock shared].userOffset;
    self.slider.minimumTrackTintColor = YLP_ACCENT;
    self.slider.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.18];
    self.slider.thumbTintColor = [UIColor whiteColor];
    [self.slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];

    [c.contentView addSubview:title]; [c.contentView addSubview:self.offsetValueLabel]; [c.contentView addSubview:self.slider];
    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:g.topAnchor constant:10],
        [title.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [self.offsetValueLabel.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [self.offsetValueLabel.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [self.slider.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:8],
        [self.slider.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [self.slider.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [self.slider.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-10],
    ]];
    [self updateOffsetLabel];
    return c;
}
- (UITableViewCell *)stepperCell {
    UITableViewCell *c = [self baseCell];
    UILayoutGuide *g = c.contentView.layoutMarginsGuide;
    UILabel *t = [UILabel new]; t.translatesAutoresizingMaskIntoConstraints = NO;
    t.text = @"Fine adjust"; t.textColor = YLP_TEXT; t.font = [UIFont systemFontOfSize:16];
    self.stepper = [UIStepper new]; self.stepper.translatesAutoresizingMaskIntoConstraints = NO;
    self.stepper.minimumValue = -2.0; self.stepper.maximumValue = 2.0; self.stepper.stepValue = 0.05;
    self.stepper.value = [YLPPlaybackClock shared].userOffset;
    self.stepper.tintColor = YLP_ACCENT;
    if (@available(iOS 13.0, *)) self.stepper.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self.stepper addTarget:self action:@selector(stepperChanged:) forControlEvents:UIControlEventValueChanged];
    [c.contentView addSubview:t]; [c.contentView addSubview:self.stepper];
    [NSLayoutConstraint activateConstraints:@[
        [t.topAnchor constraintEqualToAnchor:g.topAnchor constant:11],
        [t.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [t.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-11],
        [self.stepper.centerYAnchor constraintEqualToAnchor:t.centerYAnchor],
        [self.stepper.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
    ]];
    return c;
}
- (UITableViewCell *)resetCell {
    UITableViewCell *c = [self baseCell];
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    UILayoutGuide *g = c.contentView.layoutMarginsGuide;
    UILabel *t = [UILabel new]; t.translatesAutoresizingMaskIntoConstraints = NO;
    t.text = @"Reset to 0.00 s"; t.textColor = YLP_ACCENT; t.font = [UIFont systemFontOfSize:16]; t.textAlignment = NSTextAlignmentCenter;
    [c.contentView addSubview:t];
    [NSLayoutConstraint activateConstraints:@[
        [t.topAnchor constraintEqualToAnchor:g.topAnchor constant:11],
        [t.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-11],
        [t.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [t.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
    ]];
    return c;
}
- (UITableViewCell *)switchCell {
    UITableViewCell *c = [self baseCell];
    UILayoutGuide *g = c.contentView.layoutMarginsGuide;
    UILabel *t = [UILabel new]; t.translatesAutoresizingMaskIntoConstraints = NO;
    t.text = @"Floating mode button"; t.textColor = YLP_TEXT; t.font = [UIFont systemFontOfSize:16];
    UISwitch *sw = [UISwitch new]; sw.translatesAutoresizingMaskIntoConstraints = NO;
    sw.onTintColor = YLP_ACCENT;
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kSuite];
    sw.on = [d objectForKey:kShowButtonKey] ? [d boolForKey:kShowButtonKey] : YES;
    [sw addTarget:self action:@selector(switchToggled:) forControlEvents:UIControlEventValueChanged];
    [c.contentView addSubview:t]; [c.contentView addSubview:sw];
    [NSLayoutConstraint activateConstraints:@[
        [t.topAnchor constraintEqualToAnchor:g.topAnchor constant:11],
        [t.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-11],
        [t.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [sw.centerYAnchor constraintEqualToAnchor:t.centerYAnchor],
        [sw.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
    ]];
    return c;
}

#pragma mark - helpers / actions

- (void)updateOffsetLabel {
    double v = [YLPPlaybackClock shared].userOffset;
    self.offsetValueLabel.text = [NSString stringWithFormat:@"%@%.2f s", v >= 0 ? @"+" : @"", v];
}
- (void)sliderChanged:(UISlider *)s {
    [YLPPlaybackClock shared].userOffset = (double)s.value;
    self.stepper.value = (double)s.value; [self updateOffsetLabel];
}
- (void)stepperChanged:(UIStepper *)s {
    [YLPPlaybackClock shared].userOffset = s.value;
    self.slider.value = (float)s.value; [self updateOffsetLabel];
}
- (void)switchToggled:(UISwitch *)sw {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kSuite];
    [d setBool:sw.on forKey:kShowButtonKey];
    // tell the floating button to appear/disappear immediately
    [[NSNotificationCenter defaultCenter] postNotificationName:kYLPInterfaceChangedNotification object:nil];
}
- (void)haptic { if (@available(iOS 10.0, *)) { UISelectionFeedbackGenerator *g = [UISelectionFeedbackGenerator new]; [g selectionChanged]; } }

- (NSString *)shortClass:(NSString *)mangled {
    if (!mangled.length || [mangled hasPrefix:@"("]) return mangled.length ? mangled : @"—";
    if ([mangled hasPrefix:@"_TtC"]) {
        NSUInteger pos = 4, modLen = 0;
        while (pos < mangled.length && isdigit([mangled characterAtIndex:pos])) modLen = modLen*10 + ([mangled characterAtIndex:pos++]-'0');
        pos += modLen;
        NSUInteger clsLen = 0;
        while (pos < mangled.length && isdigit([mangled characterAtIndex:pos])) clsLen = clsLen*10 + ([mangled characterAtIndex:pos++]-'0');
        if (clsLen > 0 && pos + clsLen <= mangled.length) return [mangled substringWithRange:NSMakeRange(pos, clsLen)];
    }
    return mangled;
}

#pragma mark - selection

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == kSecMode) {
        YLPSetMode((YLPLyricsMode)ip.row);
        [tv reloadSections:[NSIndexSet indexSetWithIndex:kSecMode] withRowAnimation:UITableViewRowAnimationNone];
        [self haptic];
    } else if (ip.section == kSecProvider) {
        [YLPFetcher shared].preferredSource = ProviderValues()[ip.row];
        [tv reloadSections:[NSIndexSet indexSetWithIndex:kSecProvider] withRowAnimation:UITableViewRowAnimationNone];
        [self haptic];
    } else if (ip.section == kSecSync && ip.row == 2) {
        [YLPPlaybackClock shared].userOffset = 0.0;
        self.slider.value = 0.0f; self.stepper.value = 0.0; [self updateOffsetLabel];
        [self haptic];
    }
}

@end
