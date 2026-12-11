// MinimalTest.x —— 最小化测试 tweak
// 目的：验证是不是 NMFake.dylib 的依赖（WebKit/复杂 hook）导致加载失败
// 只做一件事：hook UIDevice.name，写标记文件

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

%hook UIDevice
- (NSString *)name {
    // 写标记：证明这个 hook 被调用过
    [@"HOOK_CALLED" writeToFile:@"/var/mobile/Library/Preferences/com.lcs.minimal.hook"
                    atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return @"iPhone18ProTEST";
}
%end

%ctor {
    %init;
    [@"LOADED" writeToFile:@"/var/mobile/Library/Preferences/com.lcs.minimal.loaded"
                atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
