#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <stdbool.h>
#import "../../Glint/Sources/App/Glint-Bridging-Header.h"
static void show(const char *when) {
    NSArray *map = CFBridgingRelease(GlintCopyKeyMap());
    IOHIDEventSystemClientRef c = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    NSArray *s = CFBridgingRelease(IOHIDEventSystemClientCopyServices(c)); int with = 0;
    for (id x in s) { CFTypeRef v = IOHIDServiceClientCopyProperty((__bridge IOHIDServiceClientRef)x, CFSTR("UserKeyMapping")); if (v) { if ([(__bridge id)v count]) with++; CFRelease(v); } }
    NSArray *ids = CFBridgingRelease(GlintCopyKeyboardIDs());
    printf("%s: client read %s count=%lu, services %lu with map %d, keyboards %s\n", when, map ? class_getName([(id)map class]) : "nil", [map isKindOfClass:NSArray.class] ? map.count : 0, s.count, with, [[ids componentsJoinedByString:@","] UTF8String]);
}
int main(void) { @autoreleasepool {
    show("before");
    NSArray *m = @[@{@"HIDKeyboardModifierMappingSrc": @0xC000000E9ULL, @"HIDKeyboardModifierMappingDst": @0x70000006FULL}];
    printf("set=%d\n", GlintSetKeyMap((__bridge CFArrayRef)m)); show("after set"); sleep(1); show("1 s later"); show("again");
    printf("clear=%d\n", GlintSetKeyMap((__bridge CFArrayRef)@[])); sleep(1); show("cleared");
} }
