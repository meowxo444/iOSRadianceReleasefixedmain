// Tweak+Karaoke.xm — word-by-word overlay hooks.
//
// Logos merges multiple %hook blocks for the same class across files, so these LyricsScene
// methods compose with the base tweak's lyricsDidChange:/viewWillAppear: injection.
//
// v10.2.7: the floating mode button's visibility is controlled centrally inside
// -[YLPModeButton addToView:] (it obeys the "Floating mode button" settings toggle and the
// kYLPInterfaceChangedNotification), so this hook simply calls addToView: unconditionally.

#import <UIKit/UIKit.h>
#import "YLPKaraokeDriver.h"
#import "YLPPlaybackClock.h"
#import "YLPController.h"
#import "YLPModeButton.h"

%hook _TtC4WiMP11LyricsScene

- (id)collectionView:(id)collectionView cellForItemAtIndexPath:(id)indexPath {
    id cell = %orig;
    @try {
        NSInteger item = [indexPath respondsToSelector:@selector(item)] ? [(NSIndexPath *)indexPath item] : 0;
        if ([cell isKindOfClass:[UICollectionViewCell class]]) {
            [[YLPKaraokeDriver shared] decorateCell:cell index:item scene:self];
        }
    } @catch (__unused NSException *e) {}
    return cell;
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [YLPPlaybackClock.shared resync];
    [[YLPKaraokeDriver shared] sceneDidAppear:self];
    // addToView: obeys the settings toggle internally, so no guard is needed here.
    [[YLPModeButton sharedButton] addToView:((UIViewController *)self).view];
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    [[YLPModeButton sharedButton] removeFromSuperview];
    [[YLPKaraokeDriver shared] sceneDidDisappear:self];
}

%end
