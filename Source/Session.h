#import "Levels.h"

// A snapshot records only the lights that still need restoring. The caller
// persists every change so a failed write can be retried, even after relaunch.
typedef void (^SaveLevels)(Levels pending);
typedef struct {
    BOOL (*screen)(float);
    BOOL (*keyboard)(float);
} Lights;

static const Levels noLights = {-1.f, -1.f};

static BOOL hasSnapshot(Levels saved) {
    return (usable(saved.screen) && saved.screen > 0) || usable(saved.keys);
}

// After a crash, preserve any lights the user has already brought back.
// A missing reading can be temporary, so keep that target for a retry.
static Levels pendingAfterRelaunch(Levels saved, Levels now) {
    if (now.screen > 0 || saved.screen == 0)
        saved.screen = -1;
    if (now.keys > 0 || (now.keys == 0 && saved.keys == 0))
        saved.keys = -1;
    return saved;
}

static NSString *dimLights(Levels before, Lights lights, SaveLevels save) {
    if (!usable(before.screen) || before.screen == 0)
        return @"Built-in display unavailable.";

    save(before);
    // Leave the keyboard alone if we can't dim the display or read the keys.
    if (!lights.screen(0)) {
        save(noLights);
        return @"Couldn’t dim the display. Use the brightness-up key to brighten it.";
    }
    if (!usable(before.keys) || !lights.keyboard(0)) {
        save((Levels){before.screen, -1});
        return @"Display dimmed. Keyboard backlight unavailable.";
    }
    return @"Both lights are off.";
}

static NSString *restoreLights(Levels saved, Levels now, Lights lights, SaveLevels save) {
    Levels target = restoreTargets(saved, now);
    BOOL emergency = !hasSnapshot(saved) && now.screen == 0;
    BOOL restoreScreen = saved.screen > 0 || now.screen == 0;
    BOOL restoreKeys = usable(saved.keys) || (emergency && usable(now.keys));
    Levels pending = noLights;

    if (restoreScreen && !lights.screen(target.screen))
        pending.screen = target.screen;
    if (restoreKeys && !lights.keyboard(target.keys))
        pending.keys = target.keys;
    save(pending);

    if (pending.screen > 0)
        return @"Couldn’t restore the display. Use the brightness-up key or try again.";
    if (usable(pending.keys))
        return @"Couldn’t restore the keyboard backlight. Try Restore again.";
    return @"Brightness restored.";
}
