// AirplaneTweak.x —— 注入 SpringBoard，按文件指令切换飞行模式
//
// 为什么这样做：
//   App 进程被 roothide 按 app 沙盒限制，看不到 /System 框架，也没有网络/漫游权限；
//   SpringBoard 是系统进程，RadiosPreferences 可用，能真正切飞行模式。
//
// 协议：App 在自己的 Documents 写指令文件
//   Documents/com.lcs.nmfake.airplane      内容 "1" → 切换（开 6 秒后关）
//   Documents/com.lcs.nmfake.airplane.done 由本 tweak 写回，App 轮询它判断完成

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <unistd.h>

#define APP_BUNDLE @"com.lcs.nmfake.app"

typedef id (*MsgSendId)(id, SEL);
typedef void (*MsgSendBool)(id, SEL, BOOL);
typedef void (*MsgSendVoid)(id, SEL);

static id gRadiosPrefs = nil;
static BOOL gInProgress = NO;
static NSString *gAppDocs = nil;

static NSString *appDocuments(void) {
    if (gAppDocs && [[NSFileManager defaultManager] fileExistsAtPath:gAppDocs]) return gAppDocs;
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
        if ([mp[@"MCMMetadataIdentifier"] isEqualToString:APP_BUNDLE]) {
            gAppDocs = [base stringByAppendingPathComponent:@"Documents"];
            return gAppDocs;
        }
    }
    return nil;
}

static id getRadios(void) {
    static Class RP = nil;
    if (!RP) {
        RP = NSClassFromString(@"RadiosPreferences");
        if (!RP) {
            dlopen("/System/Library/PrivateFrameworks/RadiosPreferences.framework/RadiosPreferences", RTLD_NOW);
            RP = NSClassFromString(@"RadiosPreferences");
        }
    }
    if (!RP) return nil;
    if (!gRadiosPrefs) {
        gRadiosPrefs = ((MsgSendId)objc_msgSend)((id)RP, @selector(alloc));
        gRadiosPrefs = ((MsgSendId)objc_msgSend)(gRadiosPrefs, @selector(init));
    }
    return gRadiosPrefs;
}

static BOOL setAirplane(BOOL on) {
    id rp = getRadios();
    if (!rp) {
        NSLog(@"[NMFakeAirplane] RadiosPreferences 不可用");
        return NO;
    }
    ((MsgSendBool)objc_msgSend)(rp, @selector(setAirplaneMode:), on);
    if ([rp respondsToSelector:@selector(synchronize)]) {
        ((MsgSendVoid)objc_msgSend)(rp, @selector(synchronize));
    }
    NSLog(@"[NMFakeAirplane] setAirplaneMode(%d)", on);
    return YES;
}

static void handleCommand(void) {
    if (gInProgress) return;
    NSString *docs = appDocuments();
    if (!docs) return;

    NSString *cmdPath = [docs stringByAppendingPathComponent:@"com.lcs.nmfake.airplane"];
    NSData *d = [NSData dataWithContentsOfFile:cmdPath];
    if (!d || d.length == 0) return;

    NSString *cmd = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    cmd = [cmd stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [[NSFileManager defaultManager] removeItemAtPath:cmdPath error:nil];

    NSString *donePath = [docs stringByAppendingPathComponent:@"com.lcs.nmfake.airplane.done"];

    if ([cmd isEqualToString:@"1"]) {
        gInProgress = YES;
        NSLog(@"[NMFakeAirplane] 收到换 IP 指令");
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            BOOL ok = setAirplane(YES);
            sleep(6);
            setAirplane(NO);
            sleep(20);
            NSString *mark = ok ? @"done" : @"fail";
            [mark writeToFile:donePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            NSLog(@"[NMFakeAirplane] 流程结束: %@", mark);
            gInProgress = NO;
        });
    } else if ([cmd isEqualToString:@"0"]) {
        setAirplane(NO);
        [@"done" writeToFile:donePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

%ctor {
    NSLog(@"[NMFakeAirplane] loaded into SpringBoard");
    dispatch_queue_t q = dispatch_queue_create("com.lcs.nmfake.airplane", NULL);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                              2 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{
        @autoreleasepool { handleCommand(); }
    });
    dispatch_resume(timer);
}
