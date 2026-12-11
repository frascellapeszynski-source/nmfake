// AntiRASP.x —— 绕过 PayPal 的 RASP（Runtime Application Self-Protection）越狱检测
//
// 思路：PayPal 检测越狱常用的通道有：
//   1. 文件/目录存在性（stat / lstat / access / fopen / opendir）
//   2. dylib 列表（_dyld_image_count / _dyld_get_image_name）
//   3. 进程调试状态（sysctl P_TRACED）
//   4. fork() 返回值
//   5. 环境变量（DYLD_INSERT_LIBRARIES）
//   6. objc 类列表（Cydia 相关类）
//   7. URL scheme（cydia://）
// 这里逐个 hook，全部返回「干净设备」的结果。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/sysctl.h>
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
    "/bin/sh",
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
    "/jb",
    "/private/preboot",
    NULL,
};

static const char *kDylibBlacklist[] = {
    "Substrate", "substrate", "ellekit", "ElleKit", "NMFake",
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

%hookf(int, faccessat, int fd, const char *path, int mode, int flags) {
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
// 记录被隐藏的索引，重映射后续索引
static uint32_t g_hiddenCount = 0;

%hookf(uint32_t, _dyld_image_count) {
    uint32_t real = %orig;
    return real > g_hiddenCount ? real - g_hiddenCount : real;
}

%hookf(const char *, _dyld_get_image_name, uint32_t index) {
    uint32_t real = %orig(index);
    if (nameIsInjected(real)) {
        g_hiddenCount++;
        // 尝试往后找第一个干净的
        uint32_t n = %orig(_dyld_image_count);
        for (uint32_t i = index + 1; i < n; i++) {
            const char *cand = %orig(i);
            if (!nameIsInjected(cand)) return cand;
        }
        return "/usr/lib/libSystem.B.dylib";
    }
    return real;
}

// ---------------- 3. 调试状态检测 ----------------
%hookf(int, sysctl, int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    int ret = %orig;
    // CTL_KERN=1, KERN_PROC=14 ... 检查 P_TRACED 的调用
    if (name && namelen >= 4 && name[0] == 1 && name[1] == 14 && oldp && oldlenp) {
        struct kinfo_proc *kp = (struct kinfo_proc *)oldp;
        if (kp->kp_proc.p_flag & 0x800) {      // P_TRACED
            kp->kp_proc.p_flag &= ~0x800;
        }
    }
    return ret;
}

// ---------------- 4. fork 检测 ----------------
%hookf(int, fork) {
    return -1;   // 越狱设备 fork 成功会被判定；返回 -1 = 正常受限
}

// ---------------- 5. 环境变量检测 ----------------
%hookf(char *, getenv, const char *name) {
    if (name && (strcmp(name, "DYLD_INSERT_LIBRARIES") == 0 ||
                 strcmp(name, "_MSSafeMode") == 0 ||
                 strcmp(name, "DYLD_LIBRARY_PATH") == 0)) {
        return NULL;
    }
    return %orig;
}

// ---------------- 6. URL scheme 检测 ----------------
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
    NSLog(@"[AntiRASP] loaded into %@", [[NSBundle mainBundle] bundleIdentifier]);
}
