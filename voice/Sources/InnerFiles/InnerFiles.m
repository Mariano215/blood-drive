#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// The speech library looks for its pronunciation lists beside Contents, where a signed app may not have files, and
// then in the build folder, which only the Mac that built it has. Without them it ends the whole program. In the
// downloaded app they are in Contents/Resources, so this one name is looked for there first.
@implementation NSBundle (InnerFiles)

+ (void)load {
    method_exchangeImplementations(class_getInstanceMethod(self, @selector(initWithPath:)), class_getInstanceMethod(self, @selector(inner_initWithPath:)));
}

- (nullable instancetype)inner_initWithPath:(NSString *)path __attribute__((objc_method_family(init))) {
    if ([path.lastPathComponent isEqualToString:@"Qwen3Speech_KokoroTTS.bundle"]) {
        NSString *inner = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:path.lastPathComponent];
        if (inner && [NSFileManager.defaultManager fileExistsAtPath:inner]) { path = inner; }
    }
    return [self inner_initWithPath:path];
}

@end
