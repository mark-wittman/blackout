#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <ServiceManagement/ServiceManagement.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#import <dlfcn.h>

// Brightness access uses private frameworks. Everything here must degrade to
// "unavailable" (-1 or NO) when a symbol, class, method or device is missing.
// Only declare KeyLight methods that supportedKeyLight() checks for.
@protocol KeyLight <NSObject>
- (NSArray<NSNumber *> *)copyKeyboardBacklightIDs;
- (BOOL)isKeyboardBuiltIn:(uint64_t)kid;
- (float)brightnessForKeyboard:(uint64_t)kid;
- (BOOL)setBrightness:(float)level forKeyboard:(uint64_t)kid;
@end
static id<KeyLight> kb;
static int (*readPanel)(CGDirectDisplayID, float *);
static int (*setPanel)(CGDirectDisplayID, float);

static id<KeyLight> supportedKeyLight(id client) {
    const SEL needed[] = {
        @selector(copyKeyboardBacklightIDs),
        @selector(isKeyboardBuiltIn:),
        @selector(brightnessForKeyboard:),
        @selector(setBrightness:forKeyboard:)
    };
    for (size_t i = 0; i < sizeof needed / sizeof *needed; i++)
        if (![client respondsToSelector:needed[i]])
            return nil;
    return client;
}
static void loadLights(void) {
    void *lib =
        dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY);
    if (lib) {
        readPanel = dlsym(lib, "DisplayServicesGetBrightness");
        setPanel = dlsym(lib, "DisplayServicesSetBrightness");
    }
    dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY);
    kb = supportedKeyLight([[NSClassFromString(@"KeyboardBrightnessClient") alloc] init]);
}
static id property(IOHIDServiceClientRef device, CFStringRef key) {
    return CFBridgingRelease(IOHIDServiceClientCopyProperty(device, key));
}

// Full brightness can read back slightly above 1. Clamp it, because a level over
// 1 can be neither saved nor written back. Anything else out of range is -1.
static float cleanLevel(float value) {
    return isfinite(value) && value >= 0 && value <= 1.001f ? fminf(value, 1) : -1;
}
static BOOL usable(float v) {
    return v >= 0 && v <= 1;
} // false for NaN

// Online rather than active displays, so the panel is still found while mirroring.
static CGDirectDisplayID panel(void) {
    CGDirectDisplayID ids[32];
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(32, ids, &count) == kCGErrorSuccess)
        for (uint32_t i = 0; i < count; i++)
            if (CGDisplayIsBuiltin(ids[i]))
                return ids[i];
    return 0;
}
static float panelLevel(CGDirectDisplayID d) {
    float value = -1;
    return d && readPanel && readPanel(d, &value) == 0 ? cleanLevel(value) : -1;
}
static BOOL writePanel(CGDirectDisplayID d, float value) {
    return d && setPanel && usable(value) && setPanel(d, value) == 0;
}
static float screenLevel(void) {
    return panelLevel(panel());
}
static BOOL writeScreen(float value) {
    return writePanel(panel(), value);
}

static NSNumber *keyboard(void) {
    NSArray *ids = [kb copyKeyboardBacklightIDs];
    if (![ids isKindOfClass:NSArray.class])
        return nil;
    for (NSNumber *n in ids)
        if ([n isKindOfClass:NSNumber.class] && [kb isKeyboardBuiltIn:n.unsignedLongLongValue])
            return n;
    return nil;
}
static float keyLevel(void) {
    NSNumber *n = keyboard();
    return n ? cleanLevel([kb brightnessForKeyboard:n.unsignedLongLongValue]) : -1;
}
static BOOL writeKeys(float value) {
    NSNumber *n = keyboard();
    return n && usable(value) && [kb setBrightness:value forKeyboard:n.unsignedLongLongValue];
}

static NSString *level(float value) {
    return value >= 0 ? [NSString stringWithFormat:@"%.0f%%", 100.0 * value] : @"Unavailable";
}
