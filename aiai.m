// aiai.m — 爱爱自己写的 iOS tweak（arm64 dylib）
// 悬浮球 + 面板：扫本进程内存里的 int32、筛选、写入
// 编译：macOS 上跑 build.sh，或 GitHub Actions 的 macos-14 runner

#import <UIKit/UIKit.h>
#import <mach/mach.h>
#import <mach/mach_vm.h>

static NSMutableArray<NSNumber *> *gHits = nil;
static UILabel *gCountLabel = nil;
static UITextField *gField = nil;
static UIWindow *gWin = nil;
static UIView *gBall = nil;
static UIView *gPanel = nil;
static BOOL gBusy = NO;
static CGPoint gBallStart;
static CGPoint gTouchStart;

static void setStatus(NSString *s) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gCountLabel) gCountLabel.text = s;
    });
}

// ---------- 内存扫描 ----------

static void doScan(int32_t value, BOOL refine) {
    if (gBusy) return;
    gBusy = YES;
    setStatus(@"搜索中…");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSNumber *> *hits = (refine && gHits) ? [gHits mutableCopy] : [NSMutableArray array];
        mach_port_t task = mach_task_self();

        if (!refine) {
            mach_vm_address_t cursor = 0;
            vm_region_basic_info_data_64_t info;
            mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64;
            mach_port_t obj = MACH_PORT_NULL;
            const size_t CHUNK = 1 << 20;
            uint8_t *buf = malloc(CHUNK);
            while (1) {
                mach_vm_address_t a = cursor;
                mach_vm_size_t sz = 0;
                kern_return_t kr = mach_vm_region(task, &a, &sz, VM_REGION_BASIC_INFO_64,
                                                  (vm_region_info_t)&info, &cnt, &obj);
                if (kr != KERN_SUCCESS) break;
                cursor = a + sz;
                if (sz == 0) break;
                if (!(info.protection & VM_PROT_READ) || !(info.protection & VM_PROT_WRITE)) continue;
                if (info.protection & VM_PROT_EXECUTE) continue;
                if (sz > 512ull * 1024 * 1024) continue;
                for (mach_vm_size_t off = 0; off + 4 <= sz; off += CHUNK) {
                    mach_vm_size_t n = MIN((mach_vm_size_t)CHUNK, sz - off);
                    vm_size_t out = 0;
                    if (vm_read_overwrite(task, a + off, n, (vm_address_t)buf, &out) != KERN_SUCCESS) continue;
                    for (size_t i = 0; i + 4 <= out; i += 4) {
                        int32_t v = 0;
                        memcpy(&v, buf + i, 4);
                        if (v == value) [hits addObject:@(a + off + i)];
                    }
                    if (hits.count > 200000) break;
                }
                if (hits.count > 200000) break;
            }
            free(buf);
        } else {
            NSMutableArray<NSNumber *> *keep = [NSMutableArray array];
            for (NSNumber *num in hits) {
                mach_vm_address_t p = num.unsignedLongLongValue;
                int32_t v = 0;
                vm_size_t out = 0;
                if (vm_read_overwrite(task, p, 4, (vm_address_t)&v, &out) == KERN_SUCCESS && v == value) {
                    [keep addObject:num];
                }
            }
            hits = keep;
        }

        gHits = hits;
        gBusy = NO;
        setStatus([NSString stringWithFormat:@"命中 %lu 个", (unsigned long)hits.count]);
    });
}

static void doWrite(int32_t value) {
    if (gBusy) return;
    NSArray<NSNumber *> *hits = gHits ? [gHits copy] : @[];
    if (hits.count == 0) { setStatus(@"没有命中，先搜索"); return; }
    gBusy = YES;
    setStatus(@"写入中…");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        mach_port_t task = mach_task_self();
        NSUInteger ok = 0;
        NSUInteger n = MIN(hits.count, (NSUInteger)500);
        for (NSUInteger i = 0; i < n; i++) {
            mach_vm_address_t p = hits[i].unsignedLongLongValue;
            if (vm_write(task, p, (vm_offset_t)(uintptr_t)&value, 4) == KERN_SUCCESS) ok++;
        }
        gBusy = NO;
        setStatus([NSString stringWithFormat:@"写了 %lu / %lu 个", (unsigned long)ok, (unsigned long)n]);
    });
}

// ---------- 界面 ----------

@interface AiaiWindow : UIWindow
@end
@implementation AiaiWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    if (v == self.rootViewController.view) return nil;
    return v;
}
@end

@interface AiaiCtrl : NSObject
- (void)onSearch;
- (void)onRefine;
- (void)onWrite;
- (void)onTap;
- (void)onPan:(UIPanGestureRecognizer *)g;
@end
@implementation AiaiCtrl
- (void)onSearch { doScan(gField.text.intValue, NO); }
- (void)onRefine { doScan(gField.text.intValue, YES); }
- (void)onWrite  { doWrite(gField.text.intValue); }
- (void)onTap    { gPanel.hidden = !gPanel.hidden; }
- (void)onPan:(UIPanGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) {
        gTouchStart = [g locationInView:g.view.superview];
        gBallStart = gBall.center;
    } else if (g.state == UIGestureRecognizerStateChanged) {
        CGPoint p = [g locationInView:g.view.superview];
        gBall.center = CGPointMake(gBallStart.x + p.x - gTouchStart.x, gBallStart.y + p.y - gTouchStart.y);
    }
}
@end

static AiaiCtrl *gCtrl = nil;

static UIButton *makeButton(NSString *title, NSString *action) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.backgroundColor = [UIColor colorWithRed:0.89 green:0.2 blue:0.31 alpha:1];
    b.layer.cornerRadius = 8;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b addTarget:gCtrl action:NSSelectorFromString(action) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

static void showUI(void) {
    if (gWin) return;
    gCtrl = [AiaiCtrl new];

    gWin = [[AiaiWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    gWin.windowLevel = UIWindowLevelAlert + 50;
    gWin.backgroundColor = UIColor.clearColor;
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    gWin.rootViewController = vc;
    gWin.hidden = NO;

    gBall = [[UIView alloc] initWithFrame:CGRectMake(18, 160, 54, 54)];
    gBall.backgroundColor = [UIColor colorWithRed:0.89 green:0.2 blue:0.31 alpha:0.92];
    gBall.layer.cornerRadius = 27;
    gBall.layer.shadowColor = UIColor.blackColor.CGColor;
    gBall.layer.shadowOpacity = 0.25;
    gBall.layer.shadowOffset = CGSizeMake(0, 2);
    gBall.layer.shadowRadius = 4;
    UILabel *bl = [UILabel new];
    bl.text = @"爱";
    bl.textColor = UIColor.whiteColor;
    bl.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    bl.textAlignment = NSTextAlignmentCenter;
    bl.frame = gBall.bounds;
    [gBall addSubview:bl];
    [vc.view addSubview:gBall];
    [gBall addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:gCtrl action:@selector(onTap)]];
    [gBall addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:gCtrl action:@selector(onPan:)]];

    gPanel = [[UIView alloc] initWithFrame:CGRectMake(18, 226, 300, 250)];
    gPanel.backgroundColor = [UIColor colorWithWhite:1 alpha:0.96];
    gPanel.layer.cornerRadius = 14;
    gPanel.layer.shadowColor = UIColor.blackColor.CGColor;
    gPanel.layer.shadowOpacity = 0.2;
    gPanel.layer.shadowOffset = CGSizeMake(0, 4);
    gPanel.layer.shadowRadius = 10;
    gPanel.hidden = YES;
    [vc.view addSubview:gPanel];

    NSBundle *b = [NSBundle mainBundle];
    NSString *info = [NSString stringWithFormat:@"%@  v%@",
                      b.bundleIdentifier ?: @"?",
                      [b objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?"];

    UILabel *title = [UILabel new];
    title.text = @"爱爱内存工坊";
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    title.textColor = [UIColor colorWithWhite:0.15 alpha:1];
    title.frame = CGRectMake(14, 10, 270, 22);
    [gPanel addSubview:title];

    UILabel *sub = [UILabel new];
    sub.text = info;
    sub.font = [UIFont systemFontOfSize:11];
    sub.textColor = [UIColor grayColor];
    sub.frame = CGRectMake(14, 32, 270, 14);
    [gPanel addSubview:sub];

    gField = [[UITextField alloc] initWithFrame:CGRectMake(14, 54, 270, 36)];
    gField.placeholder = @"要搜的数值（十进制）";
    gField.borderStyle = UITextBorderStyleRoundedRect;
    gField.keyboardType = UIKeyboardTypeNumberPad;
    gField.font = [UIFont systemFontOfSize:15];
    [gPanel addSubview:gField];

    UIButton *b1 = makeButton(@"搜索", @"onSearch");
    UIButton *b2 = makeButton(@"筛选", @"onRefine");
    UIButton *b3 = makeButton(@"写入", @"onWrite");
    [gPanel addSubview:b1];
    [gPanel addSubview:b2];
    [gPanel addSubview:b3];
    [NSLayoutConstraint activateConstraints:@[
        [b1.leadingAnchor constraintEqualToAnchor:gPanel.leadingAnchor constant:14],
        [b1.topAnchor constraintEqualToAnchor:gPanel.topAnchor constant:100],
        [b1.heightAnchor constraintEqualToConstant:36],
        [b2.leadingAnchor constraintEqualToAnchor:b1.trailingAnchor constant:8],
        [b2.topAnchor constraintEqualToAnchor:b1.topAnchor],
        [b2.heightAnchor constraintEqualToConstant:36],
        [b3.leadingAnchor constraintEqualToAnchor:b2.trailingAnchor constant:8],
        [b3.topAnchor constraintEqualToAnchor:b1.topAnchor],
        [b3.heightAnchor constraintEqualToConstant:36],
        [b1.widthAnchor constraintEqualToAnchor:b2.widthAnchor],
        [b2.widthAnchor constraintEqualToAnchor:b3.widthAnchor],
        [b3.trailingAnchor constraintEqualToAnchor:gPanel.trailingAnchor constant:-14],
    ]];

    gCountLabel = [UILabel new];
    gCountLabel.text = @"填个数，点搜索";
    gCountLabel.font = [UIFont systemFontOfSize:13];
    gCountLabel.textColor = [UIColor colorWithWhite:0.3 alpha:1];
    gCountLabel.frame = CGRectMake(14, 150, 270, 20);
    [gPanel addSubview:gCountLabel];
}

__attribute__((constructor))
static void aiai_init(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ showUI(); });
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ showUI(); });
    });
}
