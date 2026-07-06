// YLPModeButton.h — lyrics display mode system + floating mode-switch button.
//
//   Word      — inject our lyrics + word-by-word karaoke sweep (default)
//   Syllable  — inject our lyrics + syllable-by-syllable karaoke sweep
//   Line      — inject our lyrics + native TIDAL line-by-line highlighting
//   Off       — don't inject external lyrics (show TIDAL's own, if any)
//
// The mode is persisted to NSUserDefaults and broadcast via notification so the
// karaoke driver, injection path, and button all react instantly.

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, YLPLyricsMode) {
    YLPLyricsModeWord      = 0,
    YLPLyricsModeSyllable  = 1,
    YLPLyricsModeLine      = 2,
    YLPLyricsModeOff       = 3,
};

/// Posted on the main thread when the mode changes.
extern NSString *const kYLPModeChangedNotification;

/// Posted (main thread) when an interface preference changes — e.g. the "Floating mode
/// button" toggle in the settings panel. The button observes this and shows/hides live.
extern NSString *const kYLPInterfaceChangedNotification;

#ifdef __cplusplus
extern "C" {
#endif

YLPLyricsMode YLPCurrentMode(void);
void YLPSetMode(YLPLyricsMode mode);
BOOL YLPShouldInjectExternal(void);
BOOL YLPWordSyncEnabled(void);
BOOL YLPIsSyllableMode(void);
NSString *YLPModeDisplayName(YLPLyricsMode mode);

/// Whether the floating mode button is enabled (defaults suite key "showModeButton",
/// default YES). Single source of truth used by both the button and the karaoke hook.
BOOL YLPShowModeButton(void);

#ifdef __cplusplus
}
#endif

@interface YLPModeButton : UIButton
+ (instancetype)sharedButton;
/// Add the button to a view (top-right, safe-area anchored). No-ops (and removes itself)
/// when the "Floating mode button" preference is off, so the settings toggle always wins.
- (void)addToView:(UIView *)view;
@end

NS_ASSUME_NONNULL_END
