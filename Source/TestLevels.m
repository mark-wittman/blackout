// Hardware-free: uses fake brightness APIs and never calls loadLights, screenLevel
// or writeScreen.
#undef NDEBUG
#pragma clang diagnostic ignored "-Wunused-function"
#import "Hardware.h"
#import "Levels.h"
#include <assert.h>

static const CGDirectDisplayID fakeDisplay = 1;
static float panelValue;
static int panelStatus, panelWrites;
static int fakeRead(CGDirectDisplayID d, float *out) {
    (void)d;
    *out = panelValue;
    return panelStatus;
}
static int fakeSet(CGDirectDisplayID d, float v) {
    (void)d;
    panelWrites++;
    panelValue = v;
    return panelStatus;
}

@interface FakeKeyLight : NSObject <KeyLight>
@property id ids;
@property uint64_t builtIn;
@property float value;
@property BOOL refuses;
@property int writes;
@end
@implementation FakeKeyLight
- (NSArray<NSNumber *> *)copyKeyboardBacklightIDs {
    return self.ids;
}
- (BOOL)isKeyboardBuiltIn:(uint64_t)kid {
    return kid == self.builtIn;
}
- (float)brightnessForKeyboard:(uint64_t)kid {
    assert(kid == self.builtIn);
    return self.value;
}
- (BOOL)setBrightness:(float)v forKeyboard:(uint64_t)kid {
    assert(kid == self.builtIn);
    self.writes++;
    if (self.refuses)
        return NO;
    self.value = v;
    return YES;
}
@end

static Levels viaPlist(Levels v) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:packLevels(v)
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:nil];
    return unpackLevels([NSPropertyListSerialization propertyListWithData:data
                                                                  options:0
                                                                   format:NULL
                                                                    error:nil]);
}

static int testPrecision(void) {
    Levels zero = {0, 0};
    int cases = 0;
    for (int i = 1; i <= 100; i++)
        for (int j = 0; j <= 100; j++) {
            Levels prev = {i / 100.f, j / 100.f};
            Levels restored = restoreTargets(unpackLevels(packLevels(prev)), zero);
            assert(restored.screen == prev.screen && restored.keys == prev.keys);
            ++cases;
        }
    const Levels exact[] = {
        {.33123f, .29293f}, {FLT_MIN, FLT_MIN}, {nextafterf(1, 0), nextafterf(0, 1)}, {1, 1}};
    for (size_t i = 0; i < sizeof exact / sizeof *exact; i++) {
        Levels back = restoreTargets(viaPlist(exact[i]), zero);
        assert(back.screen == exact[i].screen && back.keys == exact[i].keys);
    }
    return cases;
}

static void testRestore(void) {
    Levels zero = {0, 0}, none = {-1, -1};
    Levels r = restoreTargets(unpackLevels(nil), zero);
    assert(r.screen == .75f && r.keys == .75f);
    r = restoreTargets((Levels){.4f, 0}, zero); // keyboard was off: keep it off
    assert(r.screen == .4f && r.keys == 0);
    r = restoreTargets((Levels){0, .2f}, zero); // never restore to a black screen
    assert(r.screen == .75f && r.keys == .2f);
    r = restoreTargets((Levels){0, .2f}, (Levels){.6f, 0});
    assert(r.screen == .6f && r.keys == .2f);
    r = restoreTargets(none, (Levels){.3f, .1f}); // nothing saved: keep what is lit
    assert(r.screen == .3f && r.keys == .1f);
    r = restoreTargets((Levels){.5f, -1}, (Levels){0, .1f}); // each light falls back separately
    assert(r.screen == .5f && r.keys == .1f);
    r = restoreTargets((Levels){NAN, INFINITY}, (Levels){NAN, -INFINITY});
    assert(r.screen == .75f && r.keys == .75f);
}

static void testBadRecords(void) {
    for (id bad in @[ @"0.5", NSNull.null, @(NAN), @(INFINITY), @-0.1, @1.5, @1e300, @[] ]) {
        Levels v = unpackLevels(@{@"display" : bad, @"keyboard" : @.5f});
        assert(v.screen == -1 && v.keys == .5f);
    }
    for (id bad in @[ @[], @"text", @1 ]) {
        Levels v = unpackLevels(bad);
        assert(v.screen == -1 && v.keys == -1);
    }
    Levels v = unpackLevels(@{@"display" : @1.0005}); // as version 1.1 could save it
    assert(v.screen == 1 && v.keys == -1);
}

static void testReadings(void) {
    assert(cleanLevel(0) == 0 && cleanLevel(.123f) == .123f && cleanLevel(1) == 1);
    assert(cleanLevel(1.0005f) == 1 && cleanLevel(1.01f) == -1 && cleanLevel(-.01f) == -1);
    assert(cleanLevel(NAN) == -1 && cleanLevel(INFINITY) == -1);
    assert(!usable(NAN) && !usable(-1) && !usable(1.0005f) && usable(0) && usable(1));
    assert([level(-1) isEqual:@"Unavailable"] && [level(NAN) isEqual:@"Unavailable"]);
    assert([level(0) isEqual:@"0%"] && [level(.756f) isEqual:@"76%"] && [level(1) isEqual:@"100%"]);
}

static void testPanel(void) {
    readPanel = NULL;
    setPanel = NULL; // private symbols missing
    assert(panelLevel(fakeDisplay) == -1 && !writePanel(fakeDisplay, .5f));
    readPanel = fakeRead;
    setPanel = fakeSet;
    panelValue = .4f;
    assert(panelLevel(fakeDisplay) == .4f && panelLevel(0) == -1 && !writePanel(0, .5f));
    panelValue = 1.0005f; // must stay restorable
    assert(usable(panelLevel(fakeDisplay)));
    assert(!writePanel(fakeDisplay, NAN) && !writePanel(fakeDisplay, -1) &&
           !writePanel(fakeDisplay, 1.1f) && !panelWrites);
    assert(writePanel(fakeDisplay, 0) && panelLevel(fakeDisplay) == 0 && panelWrites == 1);
    panelStatus = -1;
    assert(panelLevel(fakeDisplay) == -1 && !writePanel(fakeDisplay, .5f));
    readPanel = NULL;
    setPanel = NULL;
}

static void testKeyboard(void) {
    assert(!supportedKeyLight(nil) && !supportedKeyLight([NSObject new]));
    kb = nil;
    assert(keyLevel() == -1 && !writeKeys(.5f));

    FakeKeyLight *f = [FakeKeyLight new];
    assert(supportedKeyLight(f) == f);
    kb = f;
    f.builtIn = 7;
    f.value = .3f;
    for (id ids in @[ NSNull.null, @{}, @[], @[ @"7" ], @[ @3 ] ]) { // malformed list, or external only
        f.ids = ids;
        assert(keyLevel() == -1 && !writeKeys(.5f));
    }
    f.ids = nil;
    assert(keyLevel() == -1 && !f.writes);
    f.ids = @[ @"x", @3, @7 ];
    assert(keyLevel() == .3f && writeKeys(0) && keyLevel() == 0 && f.writes == 1);
    assert(!writeKeys(NAN) && !writeKeys(-1) && !writeKeys(2) && f.writes == 1);
    f.refuses = YES;
    assert(!writeKeys(.5f) && f.value == 0);
    f.value = NAN;
    assert(keyLevel() == -1);
    kb = nil;
}

int main(void) {
    @autoreleasepool {
        int cases = testPrecision();
        testRestore();
        testBadRecords();
        testReadings();
        testPanel();
        testKeyboard();
        NSLog(@"Passed %d independent pairs, full precision, fallbacks, bad records and missing APIs",
              cases);
    }
}
