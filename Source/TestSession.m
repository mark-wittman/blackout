#import "Hardware.h"
#import "Session.h"
#include <assert.h>

// Simulate both devices, including independent read and write failures.
static Levels actual;
static BOOL screenOK = YES, keysOK = YES;
static int screenWrites, keyWrites;
static BOOL changeScreen(float value) {
    ++screenWrites;
    if (screenOK)
        actual.screen = value;
    return screenOK;
}
static BOOL changeKeys(float value) {
    ++keyWrites;
    if (keysOK)
        actual.keys = value;
    return keysOK;
}

int main(void) {
    @autoreleasepool {
        Lights lights = {changeScreen, changeKeys};
        __block Levels saved = noLights;
        SaveLevels save = ^(Levels pending) {
            saved = pending;
        };

        actual = (Levels){.63f, .25f};
        screenOK = NO;
        dimLights(actual, lights, save);
        assert(!hasSnapshot(saved) && !keyWrites && actual.keys == .25f);

        screenOK = YES;
        actual.keys = -1;
        dimLights(actual, lights, save);
        assert(actual.screen == 0 && saved.screen == .63f && !keyWrites);
        actual.keys = .3f;
        restoreLights(saved, actual, lights, save);
        assert(actual.screen == .63f && actual.keys == .3f && !keyWrites);

        dimLights(actual, lights, save);
        assert(actual.screen == 0 && actual.keys == 0);
        keysOK = NO;
        restoreLights(saved, actual, lights, save);
        assert(actual.screen == .63f && saved.screen == -1 && saved.keys == .3f);
        int count = screenWrites;
        keysOK = YES;
        restoreLights(unpackLevels(packLevels(saved)), actual, lights, save);
        assert(count == screenWrites && actual.keys == .3f && !hasSnapshot(saved));

        dimLights(actual, lights, save);
        screenOK = NO;
        restoreLights(saved, actual, lights, save);
        assert(actual.keys == .3f && saved.keys == -1 && saved.screen == .63f);
        count = keyWrites;
        screenOK = YES;
        restoreLights(saved, actual, lights, save);
        assert(actual.screen == .63f && count == keyWrites && !hasSnapshot(saved));

        actual = (Levels){.5f, 0};
        dimLights(actual, lights, save);
        restoreLights(saved, actual, lights, save);
        assert(actual.screen == .5f && actual.keys == 0 && !hasSnapshot(saved));

        actual = (Levels){0, 0};
        restoreLights(noLights, actual, lights, save);
        assert(actual.screen == emergencyLevel && actual.keys == emergencyLevel);

        actual = (Levels){.9f, 0};
        Levels before = {.5f, .4f};
        saved = pendingAfterRelaunch(before, actual);
        count = screenWrites;
        restoreLights(saved, actual, lights, save);
        assert(actual.screen == .9f && count == screenWrites && actual.keys == .4f);
        assert(!hasSnapshot(pendingAfterRelaunch(before, actual)));
        assert(hasSnapshot(pendingAfterRelaunch(before, noLights)));
        assert(!hasSnapshot(pendingAfterRelaunch((Levels){.4f, 0}, (Levels){.9f, 0})));
        NSLog(@"Passed simulated blackouts, partial failures, retries and emergency recovery");
    }
}
