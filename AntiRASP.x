// AntiRASP.x —— 绕过 PayPal 的 RASP 越狱检测（精简版：去掉高风险 hook）
//
// 版本迭代记录：
//   v1: 全部 hook（stat/lstat/access/fopen/opendir/dyld/sysctl/fork/getenv/canOpenURL）
//       → PayPal 闪退
//   v2: 去掉 sysctl（内存结构处理）和 fork（返回值篡改），保留文件/dyld/getenv/URL 检测
//       保留指纹伪装（TweakHooks.x）

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>

// ---------------- 越狱特征路径 ----------------
static const char *kJailPaths[] = {
    "/Applications/Cydia.app",
    "/Applications/Sileo.app",
    "/Applications/Zebra.app",
    "/Applications/Filza.app",
    "/Applications/TrollStore.app",
    "/var/jb",
    "/.jbroot",
    "/Library/MobileSubstrate",
    "/Library/MobileSubstrate/DynamicLibraries",
    "/usr/sbin/sshd",
    "/usr/bin/ssh",
    "/usr/bin/scp",
    "/bin/bash",
    "/etc/apt",
    "/etc/ssh",
    "/private/var/lib/apt",
    "/private/var/lib/dpkg",
    "/var/cache/apt",
    "/var/lib/dpkg",
    "/usr/lib/libsubstrate.dylib",
    "/usr/lib/libhooker.dylib",
    "/usr/lib/libellekit.dylib",
    "/usr/lib/frida",
    "/usr/bin/frida-server",
    "/var/checkra1n",
    "/var/containers/Bundle/Application/.jbroot",
    "/usr/libexec/cydia",
    "/.installed_unc0ver",
    "/.bootstrapped_electra",
    "/private/preboot",
    NULL,
};

static const char *kDylibBlacklist[] = {
    "Substrate", "substrate", "ellekit", "ElleKit", "NMFake", "AntiRASP",
    "amg", "AMG", "TweakInject", "libhooker", "Cephei", "PreferenceLoader",
    "frida", "Frida", "TrollStore", "Patcher", "rootless",
    NULL,
};

static BOOL pathIsJailbreak(const char *path) {
    if (!path) return NO;
    for (int i = 0; kJailPaths[i]; i++) {
        if (strstr(path, kJailPaths[i])) return YES;
    }
    return NO;
}

static BOOL nameIsInjected(const char *name) {
    if (!name) return NO;
    for (int i = 0; kDylibBlacklist[i]; i++) {
        if (strstr(name, kDylibBlacklist[i])) return YES;
    }
    return NO;
}

// ---------------- 1. 文件系统检测 ----------------
%hookf(int, stat, const char *path, struct stat *buf) {
    if (pathIsJailbreak(path)) return -1;
    return %orig;
}

%hookf(int, lstat, const char *path, struct stat *buf) {
    if (pathIsJailbreak(path)) return -1;
    return %orig;
}

%hookf(int, access, const char *path, int mode) {
    if (pathIsJailbreak(path)) return -1;
    return %orig;
}

%hookf(FILE *, fopen, const char *path, const char *mode) {
    if (pathIsJailbreak(path)) return NULL;
    return %orig;
}

%hookf(DIR *, opendir, const char *path) {
    if (pathIsJailbreak(path)) return NULL;
    return %orig;
}

// ---------------- 2. dylib 列表检测 ----------------
%hookf(const char *, _dyld_get_image_name, uint32_t index) {
    const char *real = %orig(index);
    if (real && nameIsInjected(real)) {
        return "/usr/lib/libSystem.B.dylib";
    }
    return real;
}

// ---------------- 3. 环境变量检测 ----------------
%hookf(char *, getenv, const char *name) {
    if (name && (strcmp(name, "DYLD_INSERT_LIBRARIES") == 0 ||
                 strcmp(name, "_MSSafeMode") == 0)) {
        return NULL;
    }
    return %orig;
}

// ---------------- 4. URL scheme 检测 ----------------
%hook UIApplication
- (BOOL)canOpenURL:(NSURL *)url {
    NSString *s = url.absoluteString.lowercaseString;
    if ([s hasPrefix:@"cydia://"] || [s hasPrefix:@"sileo://"] ||
        [s hasPrefix:@"zbra://"] || [s hasPrefix:@"filza://"]) {
        return NO;
    }
    return %orig;
}
%end

// ---------------- 初始化 ----------------
%ctor {
    %init;   // 注册所有 %hook / %hookf（含 TweakHooks.x 里的指纹 hook）
    [@"loaded" writeToFile:@"/var/mobile/Library/Preferences/com.lcs.antirasp.loaded"
                atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
