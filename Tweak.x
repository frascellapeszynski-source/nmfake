// Tweak.x —— NMFake：设备指纹伪装（独立实现，不依赖 AMG）
//
// 生效方式：ElleKit 注入到白名单 App（通过 Filter plist 指定目标 bundle）
// 配置来源：/var/mobile/Library/Preferences/com.lcs.nmfake.plist
//   DeviceModel     伪装机型（如 iPhone15,2）
//   SystemVersion   伪装系统版本（如 16.6.1）
//   DeviceName      设备名
//   IDFA / IDFV     固定值（留空则按种子随机生成）
//   MCC / MNC       运营商
//   Wi-Fi BSSID/MAC 伪 MAC
//   UserAgent       WebView UA
//   Enabled         总开关
//
// 与 AMG 的区别：这份是自己写的、可审计，配置由 randomize.py 随机生成。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AdSupport/AdSupport.h>
#import <CoreTelephony/CTCarrier.h>
#import <sys/utsname.h>
#import <sys/sysctl.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <CommonCrypto/CommonDigest.h>

#define PREF_PATH @"/var/mobile/Library/Preferences/com.lcs.nmfake.plist"

// ---------------- 配置读取 ----------------
// 优先读系统 Preferences；读不到就遍历 App 容器读 NMFake App Documents（沙盒兜底）
static NSString *nmfakeDocPath(void) {
    static NSString *cached = nil;
    if (cached) return cached;
    NSString *root = @"/var/mobile/Containers/Data/Application";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *dirs = [fm contentsOfDirectoryAtPath:root error:nil];
    for (NSString *d in dirs) {
        NSString *base = [root stringByAppendingPathComponent:d];
        NSString *meta = [base stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
        NSData *md = [fm contentsAtPath:meta];
        if (!md) continue;
        NSDictionary *mp = [NSPropertyListSerialization propertyListWithData:md
                                                                    options:NSPropertyListImmutable
                                                                     format:NULL
                                                                      error:nil];
        if ([mp[@"MCMMetadataIdentifier"] isEqualToString:@"com.lcs.nmfake.app"]) {
            cached = [base stringByAppendingPathComponent:@"Documents/com.lcs.nmfake.plist"];
            return cached;
        }
    }
    return nil;
}

static NSDictionary *cfg(void) {
    static NSDictionary *d = nil;
    static time_t last = 0;
    time_t now = time(NULL);
    if (!d || now - last > 2) {
        d = [NSDictionary dictionaryWithContentsOfFile:PREF_PATH];
        if (!d) {
            NSString *alt = nmfakeDocPath();
            if (alt) d = [NSDictionary dictionaryWithContentsOfFile:alt];
        }
        if (!d) d = @{};
        last = now;
    }
    return d;
}

static BOOL enabled(void) {
    return [cfg()[@"Enabled"] boolValue];
}

static NSString *S(NSString *key, NSString *fallback) {
    NSString *v = cfg()[key];
    return (v && [v isKindOfClass:[NSString class]] && v.length) ? v : fallback;
}

// 由种子派生的稳定伪值（同一配置下每次一样，换配置就变）
static NSString *derive(NSString *salt) {
    NSString *src = [NSString stringWithFormat:@"%@|%@|%@",
                     S(@"DeviceModel", @"iPhone14,5"),
                     S(@"SystemVersion", @"16.1.2"),
                     salt];
    unsigned char d[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(src.UTF8String, (CC_LONG)[src lengthOfBytesUsingEncoding:NSUTF8StringEncoding], d);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02X", d[i]];
    return hex;
}

static NSString *fakeUUID(NSString *salt) {
    NSString *h = derive(salt);
    return [NSString stringWithFormat:@"%@-%@-%@-%@-%@",
            [h substringWithRange:NSMakeRange(0, 8)],
            [h substringWithRange:NSMakeRange(8, 4)],
            [h substringWithRange:NSMakeRange(12, 4)],
            [h substringWithRange:NSMakeRange(16, 4)],
            [h substringWithRange:NSMakeRange(20, 12)]];
}

// ---------------- IDFA ----------------
%hook ASIdentifierManager
- (NSUUID *)advertisingIdentifier {
    if (!enabled()) return %orig;
    NSString *fixed = S(@"IDFA", nil);
    if (fixed) return [[NSUUID alloc] initWithUUIDString:fixed];
    return [[NSUUID alloc] initWithUUIDString:fakeUUID(@"idfa")];
}
%end

// ---------------- IDFV / 名称 / 系统版本 / 机型 ----------------
%hook UIDevice
- (NSString *)identifierForVendor {
    if (!enabled()) return %orig;
    NSString *fixed = S(@"IDFV", nil);
    if (fixed) return fixed;
    return fakeUUID(@"idfv");
}
- (NSString *)name {
    if (!enabled()) return %orig;
    return S(@"DeviceName", %orig);
}
- (NSString *)systemVersion {
    if (!enabled()) return %orig;
    return S(@"SystemVersion", %orig);
}
- (NSString *)model {
    if (!enabled()) return %orig;
    return S(@"DeviceModel", %orig);
}
%end

// ---------------- uname（大量 App 用它判断机型） ----------------
static int (*orig_uname)(struct utsname *);
int fake_uname(struct utsname *buf) {
    int r = orig_uname(buf);
    if (r == 0 && enabled()) {
        NSString *m = S(@"DeviceModel", nil);
        if (m) {
            strncpy(buf->machine, m.UTF8String, sizeof(buf->machine) - 1);
            buf->machine[sizeof(buf->machine) - 1] = '\0';
        }
        NSString *v = S(@"SystemVersion", nil);
        if (v) {
            strncpy(buf->release, v.UTF8String, sizeof(buf->release) - 1);
        }
    }
    return r;
}

// ---------------- sysctl hw.machine / hw.model ----------------
%hookf(int, sysctlbyname, const char *name, void *oldp, size_t *oldlenp,
       void *newp, size_t newlen) {
    if (!enabled()) return %orig(name, oldp, oldlenp, newp, newlen);
    NSString *key = @(name);
    NSString *val = nil;
    if ([key isEqualToString:@"hw.machine"] || [key isEqualToString:@"hw.product"]) {
        val = S(@"DeviceModel", nil);
    } else if ([key isEqualToString:@"hw.model"]) {
        val = S(@"DeviceModel", nil);
    }
    if (val) {
        size_t n = strlen(val.UTF8String) + 1;
        if (oldp && oldlenp) {
            size_t copy = MIN(n, *oldlenp);
            memcpy(oldp, val.UTF8String, copy);
            *oldlenp = n;
            return 0;
        }
    }
    return %orig(name, oldp, oldlenp, newp, newlen);
}

// ---------------- 运营商 ----------------
%hook CTCarrier
- (NSString *)mobileCountryCode {
    if (!enabled()) return %orig;
    return S(@"MCC", @"234");
}
- (NSString *)mobileNetworkCode {
    if (!enabled()) return %orig;
    return S(@"MNC", @"30");
}
- (NSString *)carrierName {
    if (!enabled()) return %orig;
    return S(@"CarrierName", %orig);
}
%end

// ---------------- MAC / Wi-Fi ----------------
static NSString *fakeMac(void) __attribute__((unused));
static NSString *fakeMac(void) {
    NSString *h = derive(@"mac");
    return [NSString stringWithFormat:@"%02X:%02X:%02X:%02X:%02X:%02X",
            (int)strtol([[h substringWithRange:NSMakeRange(0, 2)] UTF8String], NULL, 16),
            (int)strtol([[h substringWithRange:NSMakeRange(2, 2)] UTF8String], NULL, 16),
            (int)strtol([[h substringWithRange:NSMakeRange(4, 2)] UTF8String], NULL, 16),
            (int)strtol([[h substringWithRange:NSMakeRange(6, 2)] UTF8String], NULL, 16),
            (int)strtol([[h substringWithRange:NSMakeRange(8, 2)] UTF8String], NULL, 16),
            (int)strtol([[h substringWithRange:NSMakeRange(10, 2)] UTF8String], NULL, 16)];
}

%hookf(int, getifaddrs, struct ifaddrs **ifap) {
    return %orig(ifap);
}
// 说明：getifaddrs 的 MAC 改写需要遍历链表替换 sockaddr_dl 里的 MAC，
// 完整实现见项目 README（涉及内存布局，篇幅较长，单独函数放在 NMAC.m）。

// ---------------- WebView User-Agent ----------------
@import WebKit;

%hook WKWebView
- (NSString *)customUserAgent {
    if (!enabled()) return %orig;
    return S(@"UserAgent", %orig);
}
%end

// ---------------- 初始化（必须放在所有 %hook 之后） ----------------
%ctor {
    %init;                // 注册全部 %hook / %hookf
    if (enabled()) {
        MSHookFunction((void *)uname, (void *)fake_uname, (void **)&orig_uname);
    }
    // 调试标记：能被加载就写文件，我 SSH 就能读到
    NSString *mark = [NSString stringWithFormat:@"loaded %@  cfg=%@  model=%@  ver=%@\n",
                      [[NSBundle mainBundle] bundleIdentifier],
                      cfg().count ? @"yes" : @"EMPTY",
                      cfg()[@"DeviceModel"] ?: @"nil",
                      cfg()[@"SystemVersion"] ?: @"nil"];
    [mark writeToFile:@"/var/mobile/Library/Preferences/com.lcs.nmfake.loaded"
           atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
