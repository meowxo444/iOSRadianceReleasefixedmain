// YLPSettingsInjector.m — swizzle-based section injection into TIDAL's SettingsScene.
//
// v10.2.7 hardening. The dataSource behind SettingsScene's tableView is a *shared*
// generic class (WiMP.TableConfigurer) used by many tables across the app. The previous
// implementation swizzled that class's methods with no per-table guard and prepended a
// section at index 0 — which meant that after Settings was opened once, EVERY
// TableConfigurer-backed table (settings sub-screens included) grew a phantom "YouLy+"
// section 0 with all native sections shifted. It also re-saved the (already swizzled) IMP
// as "original" if Settings was opened twice, recursing.
//
// This version fixes both:
//   1. PER-TABLE GATE. We tag only the SettingsScene's tableView (associated object). The
//      swizzled IMPs no-op — pure passthrough with the ORIGINAL arguments — for any table
//      that isn't tagged. So no other screen is ever touched.
//   2. APPEND, don't prepend. Our section is the LAST one (index == native count), so the
//      native sections keep their indices and forwarded calls need NO index adjustment.
//   3. FULL METHOD SET. TableConfigurer implements the whole header/footer/height family;
//      for our appended section those would otherwise be called on TIDAL's code with an
//      out-of-range section (sections[nativeCount]) → crash. We intercept all of them and
//      return safe values for our section only.
//   4. SWIZZLE-ONCE. Each (class, selector) is swizzled at most once ever (a saved-IMP
//      guard), and we only swizzle methods the class implements DIRECTLY (never an
//      inherited method, which would corrupt a superclass). No recursion on re-open.

#import "YLPSettingsInjector.h"
#import "YLPSettingsViewController.h"
#import <objc/runtime.h>
#import <objc/message.h>

// tag: this tableView is the Settings one (only tagged tables get our section)
static const void *kYLPSettingsTableKey = &kYLPSettingsTableKey;
// per-table cache of the native section count captured this reload cycle
static const void *kYLPNativeCountKey    = &kYLPNativeCountKey;

// per-class cache of original IMPs: NSValue(Class) -> { selName : NSValue(IMP) }
static NSMutableDictionary<NSValue *, NSMutableDictionary<NSString *, NSValue *> *> *sOrigIMPs;
static dispatch_once_t sOnce;

// selector cache keys
static NSString *const kNumSections = @"numberOfSectionsInTableView:";
static NSString *const kNumRows     = @"tableView:numberOfRowsInSection:";
static NSString *const kCellForRow  = @"tableView:cellForRowAtIndexPath:";
static NSString *const kTitleHeader = @"tableView:titleForHeaderInSection:";
static NSString *const kTitleFooter = @"tableView:titleForFooterInSection:";
static NSString *const kViewHeader  = @"tableView:viewForHeaderInSection:";
static NSString *const kViewFooter  = @"tableView:viewForFooterInSection:";
static NSString *const kHeightHeader= @"tableView:heightForHeaderInSection:";
static NSString *const kHeightFooter= @"tableView:heightForFooterInSection:";
static NSString *const kHeightRow   = @"tableView:heightForRowAtIndexPath:";
static NSString *const kEstHeightRow= @"tableView:estimatedHeightForRowAtIndexPath:";
static NSString *const kDidSelect   = @"tableView:didSelectRowAtIndexPath:";

#pragma mark - gating helpers

static BOOL ylpTagged(UITableView *tv) {
    return [objc_getAssociatedObject(tv, kYLPSettingsTableKey) boolValue];
}
static NSInteger ylpNativeCount(UITableView *tv) {
    NSNumber *n = objc_getAssociatedObject(tv, kYLPNativeCountKey);
    return n ? n.integerValue : -1;
}
// Our appended section is the trailing one, index == the native section count.
static BOOL ylpIsOurs(UITableView *tv, NSInteger section) {
    if (!ylpTagged(tv)) return NO;
    NSInteger nc = ylpNativeCount(tv);
    return nc >= 0 && section == nc;
}

static IMP origIMP(id obj, NSString *key) {
    @synchronized(sOrigIMPs) {
        NSValue *ck = [NSValue valueWithNonretainedObject:object_getClass(obj)];
        return [sOrigIMPs[ck][key] pointerValue];
    }
}

#pragma mark - the "YouLy+ Lyrics" entry cell (mockup-styled)

static UITableViewCell *ylpEntryCell(UITableView *tv) {
    static NSString *rid = @"ylp_settings_entry_cell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:rid];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:rid];
    // Let TIDAL's table provide the (dark) cell background so we blend in natively.
    cell.textLabel.text = @"YouLy+ Lyrics";
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    cell.detailTextLabel.text = @"Synced lyrics · providers · offset";
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.5];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    @try {
        if (@available(iOS 13.0, *)) {
            UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
            UIImage *icon = [UIImage systemImageNamed:@"quote.bubble.fill" withConfiguration:cfg];
            cell.imageView.image = icon;
            cell.imageView.tintColor = [UIColor colorWithRed:0.059 green:0.784 blue:0.831 alpha:1.0]; // TIDAL-cyan
        }
    } @catch (__unused NSException *e) {}
    return cell;
}

#pragma mark - swizzled implementations (append at bottom; passthrough when untagged)

static NSInteger swz_numSections(id self, SEL _cmd, UITableView *tv) {
    IMP orig = origIMP(self, kNumSections);
    NSInteger n = orig ? ((NSInteger(*)(id,SEL,UITableView*))orig)(self,_cmd,tv) : 0;
    if (ylpTagged(tv)) {
        objc_setAssociatedObject(tv, kYLPNativeCountKey, @(n), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return n + 1;                     // our section trails the native ones
    }
    return n;
}
static NSInteger swz_numRows(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    if (ylpIsOurs(tv, section)) return 1;
    IMP orig = origIMP(self, kNumRows);
    return orig ? ((NSInteger(*)(id,SEL,UITableView*,NSInteger))orig)(self,_cmd,tv,section) : 0;
}
static UITableViewCell *swz_cellForRow(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (ylpIsOurs(tv, ip.section)) return ylpEntryCell(tv);
    IMP orig = origIMP(self, kCellForRow);
    return orig ? ((UITableViewCell*(*)(id,SEL,UITableView*,NSIndexPath*))orig)(self,_cmd,tv,ip) : [UITableViewCell new];
}
static NSString *swz_titleHeader(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    if (ylpIsOurs(tv, section)) return @"YOULY+";
    IMP orig = origIMP(self, kTitleHeader);
    return orig ? ((NSString*(*)(id,SEL,UITableView*,NSInteger))orig)(self,_cmd,tv,section) : nil;
}
static NSString *swz_titleFooter(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    if (ylpIsOurs(tv, section)) return nil;
    IMP orig = origIMP(self, kTitleFooter);
    return orig ? ((NSString*(*)(id,SEL,UITableView*,NSInteger))orig)(self,_cmd,tv,section) : nil;
}
static UIView *swz_viewHeader(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    if (ylpIsOurs(tv, section)) return nil;             // use the title string, not a custom view
    IMP orig = origIMP(self, kViewHeader);
    return orig ? ((UIView*(*)(id,SEL,UITableView*,NSInteger))orig)(self,_cmd,tv,section) : nil;
}
static UIView *swz_viewFooter(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    if (ylpIsOurs(tv, section)) return nil;
    IMP orig = origIMP(self, kViewFooter);
    return orig ? ((UIView*(*)(id,SEL,UITableView*,NSInteger))orig)(self,_cmd,tv,section) : nil;
}
static CGFloat swz_heightHeader(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    if (ylpIsOurs(tv, section)) return 40.0;
    IMP orig = origIMP(self, kHeightHeader);
    return orig ? ((CGFloat(*)(id,SEL,UITableView*,NSInteger))orig)(self,_cmd,tv,section) : UITableViewAutomaticDimension;
}
static CGFloat swz_heightFooter(id self, SEL _cmd, UITableView *tv, NSInteger section) {
    if (ylpIsOurs(tv, section)) return 18.0;
    IMP orig = origIMP(self, kHeightFooter);
    return orig ? ((CGFloat(*)(id,SEL,UITableView*,NSInteger))orig)(self,_cmd,tv,section) : UITableViewAutomaticDimension;
}
static CGFloat swz_heightRow(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (ylpIsOurs(tv, ip.section)) return 62.0;
    IMP orig = origIMP(self, kHeightRow);
    return orig ? ((CGFloat(*)(id,SEL,UITableView*,NSIndexPath*))orig)(self,_cmd,tv,ip) : UITableViewAutomaticDimension;
}
static CGFloat swz_estHeightRow(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (ylpIsOurs(tv, ip.section)) return 62.0;
    IMP orig = origIMP(self, kEstHeightRow);
    return orig ? ((CGFloat(*)(id,SEL,UITableView*,NSIndexPath*))orig)(self,_cmd,tv,ip) : 44.0;
}
static void swz_didSelect(id self, SEL _cmd, UITableView *tv, NSIndexPath *ip) {
    if (ylpIsOurs(tv, ip.section)) {
        [tv deselectRowAtIndexPath:ip animated:YES];
        UIResponder *r = tv;
        while (r && ![r isKindOfClass:[UIViewController class]]) r = r.nextResponder;
        UIViewController *host = (UIViewController *)r;
        if (host.navigationController) {
            [host.navigationController pushViewController:[YLPSettingsViewController controller] animated:YES];
        }
        return;
    }
    IMP orig = origIMP(self, kDidSelect);
    if (orig) ((void(*)(id,SEL,UITableView*,NSIndexPath*))orig)(self,_cmd,tv,ip);
}

#pragma mark - swizzle machinery (swizzle-once, direct-only)

static BOOL classImplementsDirectly(Class cls, SEL sel) {
    unsigned int n = 0; Method *methods = class_copyMethodList(cls, &n);
    BOOL found = NO;
    for (unsigned int i = 0; i < n; i++) { if (method_getName(methods[i]) == sel) { found = YES; break; } }
    if (methods) free(methods);
    return found;
}

static void swizzleOne(Class cls, SEL sel, IMP newImp, NSString *key) {
    if (!classImplementsDirectly(cls, sel)) return;   // never touch inherited methods
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    @synchronized(sOrigIMPs) {
        NSValue *ck = [NSValue valueWithNonretainedObject:cls];
        NSMutableDictionary *d = sOrigIMPs[ck];
        if (!d) { d = [NSMutableDictionary dictionary]; sOrigIMPs[ck] = d; }
        if (d[key]) return;                            // already swizzled -> no re-save (no recursion)
        d[key] = [NSValue valueWithPointer:method_getImplementation(m)];
    }
    method_setImplementation(m, newImp);               // preserves the method's type encoding
}

static void swizzleAllOn(Class cls) {
    if (!cls) return;
    swizzleOne(cls, @selector(numberOfSectionsInTableView:),                 (IMP)swz_numSections, kNumSections);
    swizzleOne(cls, @selector(tableView:numberOfRowsInSection:),             (IMP)swz_numRows,     kNumRows);
    swizzleOne(cls, @selector(tableView:cellForRowAtIndexPath:),             (IMP)swz_cellForRow,  kCellForRow);
    swizzleOne(cls, @selector(tableView:titleForHeaderInSection:),           (IMP)swz_titleHeader, kTitleHeader);
    swizzleOne(cls, @selector(tableView:titleForFooterInSection:),           (IMP)swz_titleFooter, kTitleFooter);
    swizzleOne(cls, @selector(tableView:viewForHeaderInSection:),            (IMP)swz_viewHeader,  kViewHeader);
    swizzleOne(cls, @selector(tableView:viewForFooterInSection:),            (IMP)swz_viewFooter,  kViewFooter);
    swizzleOne(cls, @selector(tableView:heightForHeaderInSection:),          (IMP)swz_heightHeader,kHeightHeader);
    swizzleOne(cls, @selector(tableView:heightForFooterInSection:),          (IMP)swz_heightFooter,kHeightFooter);
    swizzleOne(cls, @selector(tableView:heightForRowAtIndexPath:),           (IMP)swz_heightRow,   kHeightRow);
    swizzleOne(cls, @selector(tableView:estimatedHeightForRowAtIndexPath:),  (IMP)swz_estHeightRow,kEstHeightRow);
    swizzleOne(cls, @selector(tableView:didSelectRowAtIndexPath:),           (IMP)swz_didSelect,   kDidSelect);
}

#pragma mark - locate the settings tableView

static UITableView *findTableView(UIView *view) {
    if ([view isKindOfClass:[UITableView class]]) return (UITableView *)view;
    for (UIView *sub in view.subviews) {
        UITableView *t = findTableView(sub);
        if (t) return t;
    }
    return nil;
}

@implementation YLPSettingsInjector

+ (void)injectIntoSettingsScene:(id)scene {
    if (!scene) return;
    dispatch_once(&sOnce, ^{ sOrigIMPs = [NSMutableDictionary dictionary]; });

    UITableView *tv = nil;
    @try {
        id v = [scene valueForKey:@"tableView"];       // Swift lazy storage exposes this if @objc
        if ([v isKindOfClass:[UITableView class]]) tv = v;
    } @catch (__unused NSException *e) {}
    if (!tv && [scene isKindOfClass:[UIViewController class]]) {
        tv = findTableView(((UIViewController *)scene).view);   // hierarchy fallback
    }
    if (!tv) return;

    // Tag THIS tableView (idempotent). Only tagged tables ever get our section.
    objc_setAssociatedObject(tv, kYLPSettingsTableKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // Swizzle the dataSource + delegate classes once ever. In TIDAL both are the same
    // TableConfigurer instance, but we handle the general case.
    id ds = tv.dataSource;
    id dl = tv.delegate;
    if (ds) swizzleAllOn(object_getClass(ds));
    if (dl) swizzleAllOn(object_getClass(dl));

    [tv reloadData];   // query the now-swizzled data source so our section appears
}

@end
