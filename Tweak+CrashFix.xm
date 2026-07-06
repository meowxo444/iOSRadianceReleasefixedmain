// Tweak+CrashFix.xm — app-wide nil-safe wrappers for MediaController.timeElapsed
// and LocalMediaController.timeElapsed.
//
// THE CRASH
//   MediaController.timeElapsed loads a 2-word Swift class-existential at the ObjC-named
//   `delegate` ivar, then unconditionally dereferences [witness_table + 0x48] with NO nil
//   check. At track start the existential is empty (both words 0), so the deref faults with
//   EXC_BAD_ACCESS. TIDAL's own code calls timeElapsed from many places without any guard
//   (now-playing updater, elapsed-time timer, remote-command handlers), so those native
//   callers crash — not just our karaoke clock.
//
// THE FIX
//   Hook timeElapsed / isPlaying on BOTH MediaController and LocalMediaController (they are
//   NSObject siblings, not parent/child, so one hook doesn't cover the other). Each checks
//   the relevant nil-able field before calling %orig; if nil, return a safe default (0.0 /
//   NO) which TIDAL renders as 0:00 / paused.
//
// v10.2.7 CORRECTNESS FIX
//   The `delegate` existential offset is now resolved BY NAME at runtime
//   (class_getInstanceVariable("delegate") -> ivar_getOffset), cached once, with the 0x20
//   literal only as a last-resort fallback. Reason: on TIDAL 2.201.0 (build 8792) an
//   88-byte `_featureFlagsClient` struct was inserted ahead of `delegate`, moving it from
//   +0x20 to +0x78. The old hardcoded +0x20 read two words INSIDE that struct — non-null
//   garbage — so the guard always "passed" and %orig ran unguarded (the fix silently became
//   a no-op, and the crash it was meant to prevent could still fire). Name resolution makes
//   this correct on both 7555 and 8792. Every read is also bounds-checked against
//   malloc_size(self) so a wrong offset can never fault the guard itself.
//   (This mirrors what YLPPlaybackClock already does for the same existential.)

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <malloc/malloc.h>
#import "YLPSafe.h"   // YLPSafeIvarObject

// ---- resolve MediaController.delegate offset by name, once ------------------
static ptrdiff_t YLPMediaControllerDelegateOffset(void) {
    static ptrdiff_t off = 0x20;          // 7555 fallback
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = objc_getClass("_TtC4WiMP15MediaController");
        if (cls) {
            Ivar iv = class_getInstanceVariable(cls, "delegate");
            if (iv) off = ivar_getOffset(iv);   // 0x20 on 7555, 0x78 on 8792, etc.
        }
    });
    return off;
}

// Read the 2-word Swift class-existential (object, witness) at `off`, bounds-checked.
// Returns YES only if BOTH words are non-null (i.e. the existential is populated and
// -timeElapsed can safely dereference the witness table).
static BOOL YLPExistentialPopulated(id obj, ptrdiff_t off) {
    if (!obj) return NO;
    void *raw = (__bridge void *)obj;
    size_t sz = malloc_size(raw);
    if (sz && (size_t)off + 2 * sizeof(void *) > sz) return NO;   // offset out of allocation
    void *exObject  = *(void * const *)((uint8_t *)raw + off);
    void *exWitness = *(void * const *)((uint8_t *)raw + off + sizeof(void *));
    return (exObject != NULL && exWitness != NULL);
}

// ============================================================================
#pragma mark - MediaController — nil-existential guard
// ============================================================================

%hook _TtC4WiMP15MediaController

- (double)timeElapsed {
    if (!YLPExistentialPopulated(self, YLPMediaControllerDelegateOffset())) return 0.0;
    return %orig;
}

- (BOOL)isPlaying {
    if (!YLPExistentialPopulated(self, YLPMediaControllerDelegateOffset())) return NO;
    return %orig;
}

%end

// ============================================================================
#pragma mark - LocalMediaController — BoomBox engine guard
// ============================================================================

%hook _TtC4WiMP20LocalMediaController

- (double)timeElapsed {
    // Sibling of MediaController (both subclass NSObject). Its timeElapsed reads from the
    // BoomBox audio engine; guard the __boombox ivar (name-first via YLPSafeIvarObject,
    // so this is already build-agnostic). If BoomBox isn't up, there's no elapsed time.
    id boombox = YLPSafeIvarObject(self, "__boombox", 0x60);
    if (!boombox) return 0.0;
    return %orig;
}

%end
