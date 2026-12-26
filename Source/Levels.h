#import "Hardware.h"
// Preserve the actual values from the brightness APIs, including an unlit keyboard.
// Only the settings panel rounds them for display. -1 means unavailable.
typedef struct {
    float screen, keys;
} Levels;
static const float emergencyLevel = .75f;

static Levels captureLevels(void) {
    return (Levels){screenLevel(), keyLevel()};
}

static NSDictionary *packLevels(Levels v) {
    return @{@"display" : @(v.screen), @"keyboard" : @(v.keys)};
}
static float unpackLevel(id n) {
    return [n isKindOfClass:NSNumber.class] ? cleanLevel([n floatValue]) : -1.f;
}
static Levels unpackLevels(NSDictionary *record) {
    if (![record isKindOfClass:NSDictionary.class])
        return (Levels){-1, -1};
    return (Levels){unpackLevel(record[@"display"]), unpackLevel(record[@"keyboard"])};
}

// Prefer the saved level, then a light that is already on, then emergencyLevel.
// A saved keyboard level of 0 is a real preference. A saved screen level of 0 is
// not: restoring it would leave the user with a black display.
static Levels restoreTargets(Levels saved, Levels now) {
    float screen = emergencyLevel, keys = emergencyLevel;
    if (usable(saved.screen) && saved.screen > 0)
        screen = saved.screen;
    else if (usable(now.screen) && now.screen > 0)
        screen = now.screen;
    if (usable(saved.keys))
        keys = saved.keys;
    else if (usable(now.keys) && now.keys > 0)
        keys = now.keys;
    return (Levels){screen, keys};
}
