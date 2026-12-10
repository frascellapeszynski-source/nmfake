// NMFakeApp.m —— 设备指纹伪装 App v0.2
//
// 新增:
//   1. 顶部实时显示出口 IP（可点刷新）
//   2. 一键随机后自动切飞行模式换 IP
//   3. 配置双写：/var/mobile/Library/Preferences + 本 App Documents（沙盒兜底）
//   4. Respring 用 sbreload

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <objc/message.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <string.h>
#include <dlfcn.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

extern char **environ;

#define PREF_PATH @"/var/mobile/Library/Preferences/com.lcs.nmfake.plist"
#define APP_ID @"com.lcs.nmfake.app"

static NSArray<NSDictionary *> *ModelTable(void) {
    return @[
        @{@"c": @"iPhone14,5", @"n": @"iPhone 13",         @"lo": @"15.0", @"hi": @"16.7"},
        @{@"c": @"iPhone14,4", @"n": @"iPhone 13 mini",    @"lo": @"15.0", @"hi": @"16.7"},
        @{@"c": @"iPhone14,2", @"n": @"iPhone 13 Pro",     @"lo": @"15.0", @"hi": @"16.7"},
        @{@"c": @"iPhone14,3", @"n": @"iPhone 13 Pro Max", @"lo": @"15.0", @"hi": @"16.7"},
        @{@"c": @"iPhone14,7", @"n": @"iPhone 14",         @"lo": @"16.0", @"hi": @"17.3"},
        @{@"c": @"iPhone14,8", @"n": @"iPhone 14 Plus",    @"lo": @"16.0", @"hi": @"17.3"},
        @{@"c": @"iPhone13,2", @"n": @"iPhone 12",         @"lo": @"15.0", @"hi": @"16.7"},
        @{@"c": @"iPhone13,3", @"n": @"iPhone 12 Pro",     @"lo": @"15.0", @"hi": @"16.7"},
        @{@"c": @"iPhone13,4", @"n": @"iPhone 12 Pro Max", @"lo": @"15.0", @"hi": @"16.7"},
        @{@"c": @"iPhone13,1", @"n": @"iPhone 12 mini",    @"lo": @"15.0", @"hi": @"15.8"},
    ];
}

static NSArray<NSDictionary *> *CarrierTable(void) {
    return @[
        @{@"mcc": @"234", @"mnc": @"30", @"name": @"EE"},
        @{@"mcc": @"234", @"mnc": @"10", @"name": @"O2-UK"},
        @{@"mcc": @"234", @"mnc": @"15", @"name": @"Vodafone UK"},
        @{@"mcc": @"234", @"mnc": @"20", @"name": @"3"},
        @{@"mcc": @"234", @"mnc": @"33", @"name": @"EE"},
        @{@"mcc": @"234", @"mnc": @"36", @"name": @"Tesco Mobile"},
    ];
}

static NSString *uuid4(void) { return [[NSUUID UUID] UUIDString]; }

static NSString *randomVersion(NSString *lo, NSString *hi) {
    int loMaj = [lo componentsSeparatedByString:@"."].firstObject.intValue;
    int hiMaj = [hi componentsSeparatedByString:@"."].firstObject.intValue;
    int maj = loMaj + arc4random_uniform((uint32_t)(hiMaj - loMaj + 1));
    int pat = [@[@0, @1, @2, @3, @4, @6][arc4random_uniform(6)] intValue];
    return [NSString stringWithFormat:@"%d.%d.%d", maj, arc4random_uniform(8), pat];
}

static NSString *docPath(void) {
    NSString *d = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [d stringByAppendingPathComponent:@"com.lcs.nmfake.plist"];
}

static BOOL saveTo(NSString *path, NSDictionary *cfg) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:cfg
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0 error:nil];
    return data ? [data writeToFile:path atomically:YES] : NO;
}

static NSDictionary *makeConfig(NSDictionary *modelRow) {
    NSDictionary *carrier = CarrierTable()[arc4random_uniform((uint32_t)CarrierTable().count)];
    NSString *ver = randomVersion(modelRow[@"lo"], modelRow[@"hi"]);
    NSString *ua = [NSString stringWithFormat:
        @"Mozilla/5.0 (iPhone; CPU iPhone OS %@ like Mac OS X) "
        @"AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
        [ver stringByReplacingOccurrencesOfString:@"." withString:@"_"]];
    uint8_t mac[6];
    for (int i = 0; i < 6; i++) mac[i] = arc4random_uniform(256);
    return @{
        @"Enabled": @YES,
        @"DeviceModel": modelRow[@"c"],
        @"DeviceModelName": modelRow[@"n"],
        @"SystemVersion": ver,
        @"DeviceName": @"iPhone",
        @"IDFA": uuid4(),
        @"IDFV": uuid4(),
        @"MCC": carrier[@"mcc"],
        @"MNC": carrier[@"mnc"],
        @"CarrierName": carrier[@"name"],
        @"UserAgent": ua,
        @"MAC": [NSString stringWithFormat:@"%02X:%02X:%02X:%02X:%02X:%02X",
                 mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]],
        @"Seed": [[[NSUUID UUID] UUIDString] substringToIndex:12],
    };
}

static int spawnCmd(const char *path, char *const argv[]) {
    pid_t pid; int st = 0;
    if (posix_spawn(&pid, path, NULL, NULL, argv, environ) != 0) return -1;
    waitpid(pid, &st, 0);
    return st;
}

static BOOL fileExists(NSString *p) __attribute__((unused));
static BOOL fileExists(NSString *p) {
    return [[NSFileManager defaultManager] fileExistsAtPath:p];
}

static void respring(void) {
    const char *cands[] = {
        "/usr/bin/sbreload", "/var/jb/usr/bin/sbreload",
        "/usr/bin/killall",  "/var/jb/usr/bin/killall",
    };
    for (int i = 0; i < 4; i++) {
        if (access(cands[i], X_OK) != 0) continue;
        if (strstr(cands[i], "killall")) {
            char *a[] = {(char *)cands[i], (char *)"-9", (char *)"SpringBoard", NULL};
            spawnCmd(cands[i], a);
        } else {
            char *a[] = {(char *)cands[i], NULL};
            spawnCmd(cands[i], a);
        }
        return;
    }
}

// 飞行模式：dlopen 私有 RadiosPreferences
typedef id (*RPNewFn)(id, SEL);
typedef void (*RPSetFn)(id, SEL, BOOL);
typedef void (*RPSyncFn)(id, SEL);

static BOOL setAirplaneMode(BOOL on) __attribute__((unused));
static BOOL setAirplaneMode(BOOL on) {
    static Class RP = nil;
    if (!RP) {
        void *h = dlopen("/System/Library/PrivateFrameworks/RadiosPreferences.framework/RadiosPreferences", RTLD_NOW);
        if (!h) return NO;
        RP = NSClassFromString(@"RadiosPreferences");
        if (!RP) return NO;
    }
    id rp = ((RPNewFn)objc_msgSend)((id)RP, @selector(alloc));
    rp = ((RPNewFn)objc_msgSend)(rp, @selector(init));
    if (!rp) return NO;
    ((RPSetFn)objc_msgSend)(rp, @selector(setAirplaneMode:), on);
    ((RPSyncFn)objc_msgSend)(rp, @selector(synchronize));
    return YES;
}

@interface NMFakeViewController : UIViewController <UITableViewDelegate, UITableViewDataSource, WKNavigationDelegate>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSMutableArray<NSString *> *logLines;
@property (nonatomic, strong) NSDictionary *current;
@property (nonatomic, copy) NSString *currentIP;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, strong) WKWebView *ipWebView;
@property (nonatomic, assign) NSInteger ipStage;
@end

@implementation NMFakeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"NMFake";
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.logLines = [NSMutableArray array];
    self.currentIP = @"获取中...";
    self.current = [self loadConfig];

    self.table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.table.delegate = self;
    self.table.dataSource = self;
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.table];

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Respring" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(doRespring)];
    [self refreshIP];
}

- (NSDictionary *)loadConfig {
    NSData *d = [NSData dataWithContentsOfFile:PREF_PATH];
    if (!d) d = [NSData dataWithContentsOfFile:docPath()];
    if (!d) return nil;
    return [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListImmutable format:NULL error:nil];
}

- (void)refreshIP {
    // 用 WKWebView 取 IP：WebContent 进程有独立网络栈，绕开 App 自身沙盒
    if (!self.ipWebView) {
        WKWebViewConfiguration *conf = [[WKWebViewConfiguration alloc] init];
        self.ipWebView = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 1, 1) configuration:conf];
        self.ipWebView.navigationDelegate = self;
        self.ipWebView.hidden = YES;
        [self.view addSubview:self.ipWebView];
    }
    self.ipStage = 0;
    [self loadIPSource];
}

- (void)loadIPSource {
    NSArray *sources = @[@"https://ipinfo.io/ip", @"https://api.ipify.org", @"https://api.ip.sb/ip"];
    if (self.ipStage >= (NSInteger)sources.count) {
        self.currentIP = @"获取失败";
        [self.table reloadData];
        NSLog(@"[NMFake] IP all sources failed (WKWebView)");
        return;
    }
    NSString *u = sources[self.ipStage];
    NSLog(@"[NMFake] loading IP from %@", u);
    [self.ipWebView loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:u]
                                                cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                            timeoutInterval:10]];
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    __weak typeof(self) weakSelf = self;
    [webView evaluateJavaScript:@"document.body.innerText" completionHandler:^(id result, NSError *error) {
        NSString *text = [result isKindOfClass:[NSString class]] ? result : nil;
        NSString *ip = nil;
        if (text) {
            NSArray *toks = [text componentsSeparatedByCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            for (NSString *t in toks) {
                if (t.length >= 7 && [t componentsSeparatedByString:@"."].count == 4) {
                    ip = t;
                    break;
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ip) {
                weakSelf.currentIP = ip;
                [weakSelf log:[NSString stringWithFormat:@"IP: %@", ip]];
                [weakSelf.table reloadData];
                NSLog(@"[NMFake] IP OK %@", ip);
            } else {
                NSLog(@"[NMFake] IP parse fail, retry next source");
                weakSelf.ipStage++;
                [weakSelf loadIPSource];
            }
        });
    }];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    NSLog(@"[NMFake] WKWebView fail %@", error.localizedDescription);
    self.ipStage++;
    [self loadIPSource];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    NSLog(@"[NMFake] WKWebView provisional fail %@", error.localizedDescription);
    self.ipStage++;
    [self loadIPSource];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"当前指纹", @"操作", @"日志"][section];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 7;
    if (section == 1) return 4;
    return self.logLines.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if (indexPath.section == 0) {
        NSArray *keys = @[@"CurrentIP", @"DeviceModel", @"SystemVersion", @"IDFA", @"IDFV",
                          @"CarrierName", @"MAC"];
        NSString *k = keys[indexPath.row];
        cell.textLabel.text = [k isEqualToString:@"CurrentIP"] ? @"出口 IP" : k;
        cell.textLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        if ([k isEqualToString:@"CurrentIP"]) {
            cell.detailTextLabel.text = self.currentIP;
            cell.detailTextLabel.textColor = [UIColor systemGreenColor];
        } else {
            cell.detailTextLabel.text = self.current[k] ?: @"(未设置)";
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        }
        cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
        cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
    } else if (indexPath.section == 1) {
        NSArray *titles = @[@"🎲 一键随机 + 换 IP（推荐）",
                            @"🔄 只换 IDFA/IDFV",
                            @"🌐 只换 IP（飞行模式 5 秒）",
                            @"🗑 清除伪装"];
        cell.textLabel.text = titles[indexPath.row];
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        if (self.busy) {
            cell.textLabel.textColor = [UIColor tertiaryLabelColor];
        }
    } else {
        cell.textLabel.text = self.logLines[indexPath.row];
        cell.textLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
        cell.textLabel.numberOfLines = 2;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1 || self.busy) return;

    NSInteger row = indexPath.row;
    if (row == 0) {
        [self doRandomFull];
    } else if (row == 1) {
        NSMutableDictionary *cfg = [self.current mutableCopy] ?: [NSMutableDictionary dictionary];
        cfg[@"Enabled"] = @YES;
        cfg[@"IDFA"] = uuid4();
        cfg[@"IDFV"] = uuid4();
        [self persist:cfg];
        self.current = cfg;
        [self log:@"已重置 IDFA / IDFV"];
    } else if (row == 2) {
        [self doChangeIP];
    } else {
        [[NSFileManager defaultManager] removeItemAtPath:PREF_PATH error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:docPath() error:nil];
        self.current = nil;
        [self log:@"已清除，恢复真实设备"];
    }
    [self.table reloadData];
}

// 一键随机（换指纹 + 通过 SpringBoard tweak 换 IP）
- (void)doRandomFull {
    self.busy = YES;
    [self.table reloadData];
    NSDictionary *row = ModelTable()[arc4random_uniform((uint32_t)ModelTable().count)];
    NSDictionary *cfg = makeConfig(row);
    [self persist:cfg];
    self.current = cfg;
    [self log:[NSString stringWithFormat:@"随机: %@ / iOS %@", cfg[@"DeviceModelName"], cfg[@"SystemVersion"]]];

    [self requestAirplaneViaTweak];
}

// 让 SpringBoard 里的 NMFakeAirplane tweak 执行飞行模式切换
- (void)requestAirplaneViaTweak {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *cmdPath = [docs stringByAppendingPathComponent:@"com.lcs.nmfake.airplane"];
    NSString *donePath = [docs stringByAppendingPathComponent:@"com.lcs.nmfake.airplane.done"];

    [[NSFileManager defaultManager] removeItemAtPath:donePath error:nil];
    BOOL wrote = [@"1" writeToFile:cmdPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [self log:wrote ? @"已通知 SpringBoard 切换飞行模式..." : @"指令写入失败"];
    if (!wrote) { self.busy = NO; return; }

    __weak typeof(self) weakSelf = self;
    __block NSInteger waited = 0;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), 2 * NSEC_PER_SEC, 0);
    dispatch_source_set_event_handler(timer, ^{
        waited += 2;
        NSData *done = [NSData dataWithContentsOfFile:donePath];
        if (done) {
            NSString *mark = [[NSString alloc] initWithData:done encoding:NSUTF8StringEncoding];
            dispatch_source_cancel(timer);
            weakSelf.busy = NO;
            [weakSelf log:[mark containsString:@"done"] ? @"换 IP 完成，请下拉刷新" : @"SpringBoard 切换失败"];
            [[NSFileManager defaultManager] removeItemAtPath:donePath error:nil];
            [weakSelf refreshIP];
            [weakSelf.table reloadData];
            return;
        }
        if (waited >= 40) {
            dispatch_source_cancel(timer);
            weakSelf.busy = NO;
            [weakSelf log:@"等待超时：SpringBoard 未响应（确认 tweak 已加载）"];
            [weakSelf.table reloadData];
        } else {
            [weakSelf log:[NSString stringWithFormat:@"等待 SpringBoard ... %lds", (long)waited]];
        }
    });
    dispatch_resume(timer);
}

- (void)doChangeIP {
    self.busy = YES;
    [self requestAirplaneViaTweak];
}

// 双写：系统 Preferences + App Documents
- (void)persist:(NSDictionary *)cfg {
    BOOL a = saveTo(PREF_PATH, cfg);
    BOOL b = saveTo(docPath(), cfg);
    if (a) {
        [self log:@"配置已写入系统 Preferences"];
    } else if (b) {
        [self log:@"系统路径被拦，已写入 App 容器（tweak 会读这里）"];
    } else {
        [self log:@"写入失败：两个路径都不可写"];
    }
}

- (void)doRespring {
    [self log:@"Respring ..."];
    respring();
}

- (void)log:(NSString *)s {
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.dateFormat = @"HH:mm:ss";
    [self.logLines insertObject:[NSString stringWithFormat:@"%@  %@", [f stringFromDate:[NSDate date]], s] atIndex:0];
    if (self.logLines.count > 12) [self.logLines removeLastObject];
    [self.table reloadData];
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[NMFakeViewController new]];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
