#import "Hardware.h"
#import "Shortcut.h"
#import "Session.h"
#import "Views.h"

static const Lights hardwareLights = {writeScreen, writeKeys};

static const OSType kBlackoutHotKeySignature = 'BKO3';
static const UInt32 kBlackoutToggleHotKeyID = 1;
static const UInt32 kBlackoutRestoreHotKeyID = 2;

typedef NS_ENUM(NSInteger, BlackoutToggleMode) {
    BlackoutToggleModeF3Mapped,
    BlackoutToggleModeF3Direct,
    BlackoutToggleModeFnF3Fallback,
    BlackoutToggleModeUnavailable
};

static OSStatus BlackoutReceiveHotKey(EventHandlerCallRef ref, EventRef event, void *context);

#pragma mark - Main Controller

@interface Blackout : NSObject <NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate> {
    // Status bar & menu
    NSStatusItem *item;
    NSMenuItem *menuStatusItem;
    NSMenuItem *menuDisplayItem;
    NSMenuItem *menuKeyboardItem;
    NSMenuItem *menuRecoveryItem;
    NSMenuItem *menuActionItem;
    NSMenuItem *menuTestItem;
    NSMenuItem *menuSettingsItem;
    NSMenuItem *menuLoginItem;
    NSMenuItem *menuQuitItem;

    // Settings window
    NSWindow *window;
    BlackoutSettingsViewController *settingsVC;
    NSStackView *rootStack;
    BlackoutStatusPill *headerStatusPill;
    BlackoutMetricCard *displayCard;
    BlackoutMetricCard *keyboardCard;

    // Shortcuts card controls
    BlackoutKeycapView *toggleKeycap;
    BlackoutStatusDot *toggleDot;
    NSTextField *toggleStatusLabel;
    BlackoutKeycapView *restoreKeycap;
    BlackoutStatusDot *restoreDot;
    NSTextField *restoreStatusLabel;
    NSView *retryRow;
    NSButton *retryButton;

    // Startup card controls
    NSSwitch *loginSwitch;
    NSView *loginDotHolder;
    BlackoutStatusDot *loginDot;
    NSTextField *loginStatusLabel;
    NSView *loginActionRow;
    NSTextField *loginErrorLabel;
    NSButton *loginSettingsButton;

    // Contextual feedback banner
    BlackoutSurfaceView *bannerView;
    BlackoutStatusDot *bannerDot;
    NSTextField *bannerLabel;

    // Footer buttons
    NSButton *testButton;
    NSButton *powerButton;
    NSButton *quitButton;
    NSButton *doneButton;

    // Hotkeys & runtime state
    EventHotKeyRef toggleKey;
    EventHotKeyRef restoreKey;
    EventHandlerRef handler;
    BOOL ready;
    BOOL restoreAvailable;
    BOOL held;
    BOOL testing;
    BOOL dark;
    BOOL sessionInactive;
    BOOL lastFnState;
    BlackoutToggleMode toggleMode;
    NSString *toggleReason;
    Levels saved;
    NSUInteger testID;
    NSUInteger configureGeneration;

    // Feedback & live refresh
    NSString *bannerText;
    BlackoutTone bannerTone;
    NSString *loginError;
    NSTimer *refreshTimer;
}
- (void)handleHotKey:(UInt32)code down:(BOOL)down;
@end

static OSStatus BlackoutReceiveHotKey(EventHandlerCallRef ref, EventRef event, void *context) {
    EventHotKeyID key;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(key), NULL,
                          &key) != noErr ||
        key.signature != kBlackoutHotKeySignature) {
        return eventNotHandledErr;
    }
    [(__bridge Blackout *)context handleHotKey:key.id down:(GetEventKind(event) == kEventHotKeyPressed)];
    return noErr;
}

@implementation Blackout

#pragma mark - Copy & Formatting Helpers

- (NSString *)plainLoginError:(NSError *)error enabling:(BOOL)enabling {
    if (!error) {
        return enabling
                   ? @"Couldn’t turn on Open at Login. Check System Settings → General → Login Items."
                   : @"Couldn’t turn off Open at Login. Check System Settings → General → Login Items.";
    }
    BOOL isPermError = [error.domain isEqualToString:NSPOSIXErrorDomain] && error.code == EPERM;
    if (isPermError) {
        return enabling ? @"macOS blocked enabling Open at Login. Move Blackout to Applications or allow "
                          @"it in Login Items."
                        : @"macOS blocked updating Login Items. Change Blackout in System Settings → Login "
                          @"Items.";
    }
    return [NSString stringWithFormat:@"Couldn’t %@ Open at Login. %@", enabling ? @"enable" : @"disable",
                                      error.localizedDescription ?: @"Unknown error"];
}

- (NSString *)activeToggleShortcutName {
    switch (toggleMode) {
    case BlackoutToggleModeF3Mapped:
    case BlackoutToggleModeF3Direct:
        return @"F3";
    case BlackoutToggleModeFnF3Fallback:
        return @"Fn + F3";
    case BlackoutToggleModeUnavailable:
        return nil;
    }
}

- (NSString *)restoreInstructionText {
    NSString *toggleName = [self activeToggleShortcutName];
    if (toggleName && restoreAvailable) {
        return [NSString stringWithFormat:@"Press %@ or ⌃⌥⌘L to restore.", toggleName];
    }
    if (toggleName) {
        return [NSString stringWithFormat:@"Press %@ to restore.", toggleName];
    }
    if (restoreAvailable) {
        return @"Press ⌃⌥⌘L or use the menu bar to restore.";
    }
    return @"Use the brightness-up key to brighten the display.";
}

- (void)setBanner:(NSString *)text tone:(BlackoutTone)tone announce:(BOOL)announce {
    bannerText = [text copy];
    bannerTone = tone;
    if (announce && text.length > 0 && window.isVisible) {
        NSDictionary *info = @{
            NSAccessibilityAnnouncementKey : text,
            NSAccessibilityPriorityKey : @(NSAccessibilityPriorityMedium)
        };
        NSAccessibilityPostNotificationWithUserInfo(window,
                                                    NSAccessibilityAnnouncementRequestedNotification, info);
    }
}

#pragma mark - Hotkey Management

- (void)handleHotKey:(UInt32)code down:(BOOL)down {
    if (sessionInactive)
        return;
    if (code == kBlackoutRestoreHotKeyID) {
        if (down)
            [self restore:nil];
        return;
    }
    if (code != kBlackoutToggleHotKeyID)
        return;
    if (!down) {
        held = NO;
        return;
    }
    if (held)
        return;
    held = YES;
    [self toggle:nil];
}

- (void)configure {
    if (sessionInactive)
        return;
    ++configureGeneration;
    held = NO;
    toggleReason = nil;

    if (!handler) {
        EventTypeSpec events[] = {{kEventClassKeyboard, kEventHotKeyPressed},
                                  {kEventClassKeyboard, kEventHotKeyReleased}};
        if (InstallApplicationEventHandler(BlackoutReceiveHotKey, 2, events, (__bridge void *)self,
                                           &handler) != noErr) {
            ready = NO;
            restoreAvailable = NO;

            toggleMode = BlackoutToggleModeUnavailable;
            toggleReason = @"macOS couldn’t register global keyboard shortcuts";
            return;
        }
    }

    if (!restoreKey) {
        EventHotKeyID restoreID = {kBlackoutHotKeySignature, kBlackoutRestoreHotKeyID};
        if (RegisterEventHotKey(kVK_ANSI_L, cmdKey | optionKey | controlKey, restoreID,
                                GetApplicationEventTarget(), 0, &restoreKey) != noErr) {
            restoreKey = NULL;
        }
    }
    restoreAvailable = (restoreKey != NULL);

    if (toggleKey) {
        UnregisterEventHotKey(toggleKey);
        toggleKey = NULL;
    }

    const BOOL standard = [prefs() boolForKey:@"com.apple.keyboard.fnState"];
    lastFnState = standard;

    ready = NO;

    EventHotKeyID toggleID = {kBlackoutHotKeySignature, kBlackoutToggleHotKeyID};
    NSString *f19FailureReason = nil;

    if (!standard) {
        if (RegisterEventHotKey(kVK_F19, 0, toggleID, GetApplicationEventTarget(), 0, &toggleKey) ==
            noErr) {
            NSString *why = nil;
            ready = updateMap(YES, &why);
            if (ready) {
                toggleMode = BlackoutToggleModeF3Mapped;
                toggleReason = nil;
            } else {
                UnregisterEventHotKey(toggleKey);
                toggleKey = NULL;
                f19FailureReason = why;
            }
        } else {
            f19FailureReason = @"F19 is in use";
        }
    }

    if (!ready) {
        if (ownsMap())
            updateMap(NO, NULL);
        toggleKey = NULL;

        if (RegisterEventHotKey(kVK_F3, 0, toggleID, GetApplicationEventTarget(), 0, &toggleKey) == noErr) {
            if (standard) {
                ready = YES;
                toggleMode = BlackoutToggleModeF3Direct;
                toggleReason = nil;
            } else {
                toggleMode = BlackoutToggleModeFnF3Fallback;
                toggleReason = f19FailureReason ?: @"F3 could not be remapped";
            }
        } else {
            toggleKey = NULL;
            toggleMode = BlackoutToggleModeUnavailable;
            if (standard) {
                toggleReason = @"F3 is already in use";
            } else if (f19FailureReason) {
                toggleReason =
                    [NSString stringWithFormat:@"%@, and Fn + F3 is also in use", f19FailureReason];
            } else {
                toggleReason = @"F3 is already in use";
            }
        }
    }
}

- (void)scheduleDelayedConfigure {
    NSUInteger gen = ++configureGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (gen != self->configureGeneration)
            return;
        [self configure];
        [self refresh];
    });
}

#pragma mark - Brightness Control

- (void)saveSnapshot:(Levels)pending {
    saved = pending;
    dark = saved.screen > 0;
    if (hasSnapshot(saved)) {
        [prefs() setObject:packLevels(saved) forKey:@"BeforeBlackout"];
    } else {
        [prefs() removeObjectForKey:@"BeforeBlackout"];
    }
}

- (void)dim:(Levels)before {
    NSString *message = dimLights(before, hardwareLights, ^(Levels pending) {
        [self saveSnapshot:pending];
    });
    BlackoutTone tone = BlackoutToneError;
    if (dark) {
        BOOL both = usable(saved.keys);
        tone = both ? BlackoutToneAccent : BlackoutToneWarning;
        message = both ? [self restoreInstructionText]
                       : [NSString stringWithFormat:@"%@ %@", message, [self restoreInstructionText]];
    }
    [self setBanner:message tone:tone announce:(!testing || !dark)];
}

- (void)relight {
    NSString *message = restoreLights(saved, captureLevels(), hardwareLights, ^(Levels pending) {
        [self saveSnapshot:pending];
    });
    BlackoutTone tone =
        dark ? BlackoutToneError : (hasSnapshot(saved) ? BlackoutToneWarning : BlackoutToneSuccess);
    [self setBanner:message tone:tone announce:(!testing || hasSnapshot(saved))];
}

- (void)updateLights {
    [self refresh];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self refresh];
    });
}

#pragma mark - User Actions

- (void)toggle:(id)sender {
    if (sessionInactive)
        return;
    if (testing || hasSnapshot(saved)) {
        [self restore:nil];
        return;
    }
    Levels before = captureLevels();
    if (before.screen == 0.f) {
        [self relight];
    } else if (!toggleKey && !restoreAvailable) {
        [self setBanner:@"Set up a shortcut before turning off the display."
                   tone:BlackoutToneWarning
               announce:YES];
    } else {
        [self dim:before];
    }
    [self updateLights];
}

- (void)restore:(id)sender {
    if (sessionInactive)
        return;
    BOOL wasTesting = testing;
    testing = NO;
    ++testID;

    if (hasSnapshot(saved) || screenLevel() == 0.f) {
        [self relight];
        if (wasTesting && !hasSnapshot(saved)) {
            [self setBanner:@"Test stopped. Brightness restored." tone:BlackoutToneNeutral announce:YES];
        }
    } else if (wasTesting) {
        [self setBanner:@"Test stopped." tone:BlackoutToneNeutral announce:YES];
    } else if (window.isVisible) {
        [self setBanner:@"Brightness is already on." tone:BlackoutToneNeutral announce:YES];
    }
    [self updateLights];
}

- (void)test:(id)sender {
    if (sessionInactive || testing || hasSnapshot(saved))
        return;
    Levels before = captureLevels();
    if (!usable(before.screen) || before.screen <= 0.f) {
        NSString *msg = before.screen < 0.f
                            ? @"Built-in display brightness is unavailable, so the test can’t run."
                            : @"Raise display brightness above 0% before running a test.";
        [self setBanner:msg tone:BlackoutToneWarning announce:YES];
        [self refresh];
        return;
    }

    NSUInteger runID = ++testID;
    testing = YES;
    [self dim:before];
    if (!dark) {
        testing = NO;
        [self refresh];
        return;
    }

    BOOL hadKeys = usable(saved.keys);
    [self setBanner:@"Testing the backlights…" tone:BlackoutToneAccent announce:YES];
    [self refresh];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 550 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (!self->testing || runID != self->testID)
            return;
        Levels dimmed = captureLevels();
        [self relight];
        if (hasSnapshot(self->saved)) {
            // Preserve the failure message and let the next press retry.
            self->testing = NO;
            [self refresh];
            return;
        }
        [self setBanner:@"Restoring brightness…" tone:BlackoutToneAccent announce:NO];
        [self refresh];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (!self->testing || runID != self->testID)
                return;
            Levels after = captureLevels();
            self->testing = NO;

            BOOL screenDimmed = usable(dimmed.screen) && dimmed.screen <= 0.02f;
            BOOL screenRestored =
                usable(after.screen) && after.screen > 0.f && fabsf(before.screen - after.screen) <= .02f;
            BOOL keysDimmed = !hadKeys || (usable(dimmed.keys) && dimmed.keys <= 0.02f);
            BOOL keysRestored = !hadKeys || (usable(after.keys) && fabsf(before.keys - after.keys) <= .02f);

            NSString *displayTrace =
                [NSString stringWithFormat:@"Display %@ → %@ → %@", level(before.screen),
                                           level(dimmed.screen), level(after.screen)];
            NSString *keysTrace = [NSString stringWithFormat:@"Keyboard %@ → %@ → %@", level(before.keys),
                                                             level(dimmed.keys), level(after.keys)];

            if (screenDimmed && screenRestored && hadKeys && keysDimmed && keysRestored) {
                NSString *msg =
                    [NSString stringWithFormat:@"Test passed\n%@   ·   %@", displayTrace, keysTrace];
                [self setBanner:msg tone:BlackoutToneSuccess announce:YES];
            } else if (screenDimmed && screenRestored && !hadKeys) {
                NSString *msg = [NSString
                    stringWithFormat:@"Display test passed (%@ → %@ → %@). Keyboard backlight unavailable.",
                                     level(before.screen), level(dimmed.screen), level(after.screen)];
                [self setBanner:msg tone:BlackoutToneWarning announce:YES];
            } else if (!screenRestored) {
                NSString *msg = [NSString
                    stringWithFormat:@"Brightness changed (%@). Use the brightness-up key if needed.",
                                     displayTrace];
                [self setBanner:msg tone:BlackoutToneError announce:YES];
            } else if (!screenDimmed) {
                NSString *msg =
                    [NSString stringWithFormat:@"The display didn’t reach 0%% (%@).", displayTrace];
                [self setBanner:msg tone:BlackoutToneWarning announce:YES];
            } else {
                NSString *msg = [NSString
                    stringWithFormat:@"Display restored. Check the keyboard brightness (%@).", keysTrace];
                [self setBanner:msg tone:BlackoutToneWarning announce:YES];
            }
            [self refresh];
        });
    });
}

- (void)retryShortcuts:(id)sender {
    [self configure];
    if (ready && restoreAvailable) {
        [self setBanner:@"F3 and ⌃⌥⌘L shortcuts are ready." tone:BlackoutToneSuccess announce:YES];
    } else if (toggleMode == BlackoutToggleModeFnF3Fallback) {
        [self setBanner:@"F3 is still unavailable. Use Fn + F3." tone:BlackoutToneWarning announce:YES];
    } else if (!restoreAvailable && ready) {
        [self setBanner:@"F3 is active, but ⌃⌥⌘L is still used by another app."
                   tone:BlackoutToneWarning
               announce:YES];
    } else {
        [self setBanner:@"Shortcuts are still unavailable." tone:BlackoutToneError announce:YES];
    }
    [self refresh];
}

- (void)applyLoginEnabled:(BOOL)wantEnabled {
    SMAppService *service = SMAppService.mainAppService;
    NSError *error = nil;
    BOOL ok =
        wantEnabled ? [service registerAndReturnError:&error] : [service unregisterAndReturnError:&error];
    SMAppServiceStatus status = service.status;

    if (wantEnabled &&
        (status == SMAppServiceStatusEnabled || status == SMAppServiceStatusRequiresApproval)) {
        loginError = nil;
    } else if (!wantEnabled && status != SMAppServiceStatusEnabled &&
               status != SMAppServiceStatusRequiresApproval) {
        loginError = nil;
    } else if (!ok || error) {
        loginError = [self plainLoginError:error enabling:wantEnabled];
    } else {
        loginError = nil;
    }

    if (loginError && window.isVisible) {
        NSDictionary *info = @{
            NSAccessibilityAnnouncementKey : loginError,
            NSAccessibilityPriorityKey : @(NSAccessibilityPriorityHigh)
        };
        NSAccessibilityPostNotificationWithUserInfo(window,
                                                    NSAccessibilityAnnouncementRequestedNotification, info);
    }
    [self refresh];
}

- (void)loginSwitchChanged:(NSSwitch *)sender {
    [self applyLoginEnabled:(sender.state == NSControlStateValueOn)];
}

- (void)loginMenuAction:(id)sender {
    SMAppServiceStatus status = SMAppService.mainAppService.status;
    if (status == SMAppServiceStatusRequiresApproval) {
        [self openLoginItems:sender];
        return;
    }
    if (status == SMAppServiceStatusNotFound) {
        [self show:sender];
        return;
    }
    BOOL wantEnabled = (status != SMAppServiceStatusEnabled);
    [self applyLoginEnabled:wantEnabled];
    if (loginError || SMAppService.mainAppService.status == SMAppServiceStatusRequiresApproval) {
        [self show:nil];
    }
}

- (void)openLoginItems:(id)sender {
    [SMAppService openSystemSettingsLoginItems];
}

- (void)hidePanel:(id)sender {
    [self stopRefreshTimer];
    [window orderOut:nil];
}

- (void)quit:(id)sender {
    [NSApp terminate:nil];
}

#pragma mark - Live Refresh & System Notifications

- (void)startRefreshTimer {
    if (refreshTimer)
        return;
    __weak typeof(self) weakSelf = self;
    refreshTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                   repeats:YES
                                                     block:^(NSTimer *timer) {
                                                         [weakSelf refresh];
                                                     }];
    refreshTimer.tolerance = 0.25;
}

- (void)stopRefreshTimer {
    [refreshTimer invalidate];
    refreshTimer = nil;
}

- (void)wake:(NSNotification *)note {
    held = NO;
    if ([note.name isEqualToString:NSWorkspaceSessionDidBecomeActiveNotification]) {
        sessionInactive = NO;
        if (window.isVisible)
            [self startRefreshTimer];
    }
    if (!sessionInactive)
        [self scheduleDelayedConfigure];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    BOOL currentFnState = [prefs() boolForKey:@"com.apple.keyboard.fnState"];
    if (currentFnState != lastFnState) {
        [self configure];
    }
    if (SMAppService.mainAppService.status == SMAppServiceStatusEnabled) {
        loginError = nil;
    }
    [self refresh];
}

- (void)windowWillClose:(NSNotification *)notification {
    [self stopRefreshTimer];
}

#pragma mark - Menu Bar & Refresh

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [self refresh];
}

- (NSMenuItem *)addMenuItem:(NSMenu *)menu
                      title:(NSString *)title
                     action:(SEL)selector
              keyEquivalent:(NSString *)key {
    NSMenuItem *menuItem = [menu addItemWithTitle:title action:selector keyEquivalent:(key ?: @"")];
    menuItem.target = self;
    return menuItem;
}

- (void)buildApplicationMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@""];

    NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"Blackout" action:NULL keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Blackout"];
    [self addMenuItem:appMenu title:@"Settings…" action:@selector(show:) keyEquivalent:@","];
    [appMenu addItem:NSMenuItem.separatorItem];
    [self addMenuItem:appMenu title:@"Quit Blackout" action:@selector(quit:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];

    NSMenuItem *windowItem = [[NSMenuItem alloc] initWithTitle:@"Window" action:NULL keyEquivalent:@""];
    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    NSMenuItem *closeItem = [windowMenu addItemWithTitle:@"Close Window"
                                                  action:@selector(performClose:)
                                           keyEquivalent:@"w"];
    closeItem.target = nil;
    windowItem.submenu = windowMenu;
    [mainMenu addItem:windowItem];

    NSApp.mainMenu = mainMenu;
}

- (void)fitWindowHeight {
    if (!window || !rootStack)
        return;
    [window.contentView layoutSubtreeIfNeeded];
    NSSize fit = [window.contentView fittingSize];
    if (fit.height < 120.0)
        return;
    NSRect contentRect = NSMakeRect(0, 0, kBlackoutWindowWidth, ceil(fit.height));
    NSRect targetFrame = [window frameRectForContentRect:contentRect];
    NSRect currentFrame = window.frame;
    if (fabs(currentFrame.size.height - targetFrame.size.height) < 1.0 &&
        fabs(currentFrame.size.width - targetFrame.size.width) < 1.0) {
        return;
    }
    CGFloat topY = NSMaxY(currentFrame);
    NSRect newFrame = NSMakeRect(currentFrame.origin.x, topY - targetFrame.size.height,
                                 targetFrame.size.width, targetFrame.size.height);
    [window setFrame:newFrame display:YES animate:NO];
}

- (void)refresh {
    if (sessionInactive)
        return;
    const float screenVal = screenLevel();
    const float keyVal = keyLevel();
    const BOOL screenAvailable = isfinite(screenVal) && screenVal >= 0.f;
    const BOOL keyAvailable = isfinite(keyVal) && keyVal >= 0.f;
    const BOOL needsRestore = hasSnapshot(saved) || screenVal == 0.f;
    const BOOL canTest = !testing && !needsRestore && setPanel && screenAvailable;
    const BOOL canDim = canTest && (toggleKey || restoreAvailable);

    NSString *displayText = level(screenVal);
    NSString *keyboardText = level(keyVal);
    NSString *toggleName = [self activeToggleShortcutName];

    SMAppServiceStatus loginStatus = SMAppService.mainAppService.status;
    BOOL loginOn = (loginStatus == SMAppServiceStatusEnabled);
    BOOL loginNeedsApproval = (loginStatus == SMAppServiceStatusRequiresApproval);
    BOOL loginNotFound = (loginStatus == SMAppServiceStatusNotFound);

    // 1. Status bar button appearance & tooltip
    NSString *symbolName = testing ? @"moon.stars.fill" : (dark ? @"moon.fill" : @"circle.lefthalf.filled");
    NSString *iconA11y = testing ? @"Blackout, testing" : (dark ? @"Blackout, lights dimmed" : @"Blackout");
    NSImage *statusImage = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:iconA11y];
    if (!statusImage) {
        statusImage = [NSImage imageWithSystemSymbolName:(dark ? @"moon.fill" : @"circle.lefthalf.filled")
                                accessibilityDescription:iconA11y];
    }
    statusImage.template = YES;
    item.button.image = statusImage;

    NSString *shortState = nil;
    if (testing) {
        shortState = @"Testing";
    } else if (!dark && hasSnapshot(saved)) {
        shortState = @"Retry Restore";
    } else if (dark) {
        shortState = @"Dimmed";
    } else if (ready) {
        shortState = @"F3 Ready";
    } else if (toggleMode == BlackoutToggleModeFnF3Fallback) {
        shortState = @"Fn + F3 Fallback";
    } else {
        shortState = @"Shortcut Unavailable";
    }
    item.button.toolTip = [NSString
        stringWithFormat:@"Blackout — %@ · Display %@, Keyboard %@", shortState, displayText, keyboardText];

    // 2. Menu bar items
    if (testing) {
        menuStatusItem.title = @"Testing Blackout…";
    } else if (!dark && hasSnapshot(saved)) {
        menuStatusItem.title = @"Keyboard restore pending";
    } else if (dark) {
        menuStatusItem.title = toggleName
                                   ? [NSString stringWithFormat:@"Dimmed · Press %@ to Restore", toggleName]
                                   : @"Dimmed";
    } else if (ready) {
        menuStatusItem.title = @"Blackout   ·   F3";
    } else if (toggleMode == BlackoutToggleModeFnF3Fallback) {
        menuStatusItem.title = @"Blackout   ·   Fn + F3";
    } else {
        menuStatusItem.title = @"Shortcut Unavailable";
    }

    if (usable(saved.screen) && saved.screen > 0.f) {
        menuDisplayItem.title =
            [NSString stringWithFormat:@"Display: %@ (Restores to %@)", displayText, level(saved.screen)];
    } else {
        menuDisplayItem.title = [NSString stringWithFormat:@"Display: %@", displayText];
    }

    if (usable(saved.keys)) {
        menuKeyboardItem.title =
            [NSString stringWithFormat:@"Keyboard: %@ (Restores to %@)", keyboardText, level(saved.keys)];
    } else if (keyAvailable && keyVal <= 0.001f) {
        menuKeyboardItem.title = @"Keyboard: 0% (Off)";
    } else {
        menuKeyboardItem.title = [NSString stringWithFormat:@"Keyboard: %@", keyboardText];
    }

    menuRecoveryItem.title = restoreAvailable ? @"Restore   ·   ⌃⌥⌘L" : @"⌃⌥⌘L unavailable";

    if (needsRestore) {
        menuActionItem.title = @"Restore Brightness";
        menuActionItem.enabled = YES;
        if (restoreAvailable) {
            menuActionItem.keyEquivalent = @"l";
            menuActionItem.keyEquivalentModifierMask =
                NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand;
        } else {
            menuActionItem.keyEquivalent = @"";
            menuActionItem.keyEquivalentModifierMask = 0;
        }
    } else {
        menuActionItem.title = @"Black Out";
        menuActionItem.enabled = canDim;
        if (ready) {
            unichar f3 = NSF3FunctionKey;
            menuActionItem.keyEquivalent = [NSString stringWithCharacters:&f3 length:1];
            menuActionItem.keyEquivalentModifierMask = 0;
        } else {
            menuActionItem.keyEquivalent = @"";
            menuActionItem.keyEquivalentModifierMask = 0;
        }
    }

    menuTestItem.title = testing ? @"Testing Blackout…" : @"Test Blackout";
    menuTestItem.enabled = canTest;

    if (loginNeedsApproval) {
        menuLoginItem.title = @"Approve Open at Login…";
        menuLoginItem.state = NSControlStateValueOff;
        menuLoginItem.image =
            BlackoutSymbolImage(@"exclamationmark.triangle", 12.0, NSFontWeightMedium, nil);
    } else if (loginNotFound) {
        menuLoginItem.title = @"Open at Login (Unavailable)";
        menuLoginItem.state = NSControlStateValueOff;
        menuLoginItem.image = nil;
    } else {
        menuLoginItem.title = @"Open at Login";
        menuLoginItem.state = loginOn ? NSControlStateValueOn : NSControlStateValueOff;
        menuLoginItem.image = nil;
    }

    // 3. Settings window (skip if not yet created)
    if (!window)
        return;

    // Header pill
    if (testing) {
        [headerStatusPill setTitle:@"Testing" tone:BlackoutToneAccent];
    } else if (!dark && hasSnapshot(saved)) {
        [headerStatusPill setTitle:@"Retry Restore" tone:BlackoutToneWarning];
    } else if (!screenAvailable || !setPanel) {
        [headerStatusPill setTitle:@"No Display" tone:BlackoutToneWarning];
    } else if (dark) {
        [headerStatusPill setTitle:@"Dimmed" tone:BlackoutToneAccent];
    } else if (ready) {
        if (restoreAvailable && !loginNeedsApproval && !loginError) {
            [headerStatusPill setTitle:@"Ready" tone:BlackoutToneSuccess];
        } else {
            [headerStatusPill setTitle:@"Attention" tone:BlackoutToneWarning];
        }
    } else if (toggleMode == BlackoutToggleModeFnF3Fallback) {
        [headerStatusPill setTitle:@"Fallback" tone:BlackoutToneWarning];
    } else {
        [headerStatusPill setTitle:@"Action Needed" tone:BlackoutToneError];
    }

    // Distinct Display & Keyboard cards
    BOOL showCaptions = needsRestore || !screenAvailable || !keyAvailable;
    BOOL displayPending = usable(saved.screen) && saved.screen > 0.f;
    NSString *displayCaption = nil;
    if (displayPending) {
        displayCaption = [NSString stringWithFormat:@"Restores to %@", level(saved.screen)];
    } else if (!screenAvailable) {
        displayCaption = @"Lid closed or unsupported";
    } else if (screenVal <= 0.001f) {
        displayCaption = @"Currently off";
    } else {
        displayCaption = @"Active";
    }
    [displayCard updateWithLevel:screenVal
                         caption:(showCaptions ? displayCaption : nil)dimmed:displayPending];

    BOOL keyboardPending = usable(saved.keys);
    NSString *keyboardCaption = nil;
    if (keyboardPending) {
        keyboardCaption = (saved.keys <= 0.001f)
                              ? @"Stays off"
                              : [NSString stringWithFormat:@"Restores to %@", level(saved.keys)];
    } else if (!keyAvailable) {
        keyboardCaption = @"Not detected";
    } else if (keyVal <= 0.001f) {
        keyboardCaption = @"Backlight off";
    } else {
        keyboardCaption = @"Active";
    }
    [keyboardCard updateWithLevel:keyVal
                          caption:(showCaptions ? keyboardCaption : nil)dimmed:keyboardPending];

    // Toggle shortcut row
    switch (toggleMode) {
    case BlackoutToggleModeF3Mapped:
    case BlackoutToggleModeF3Direct:
        [toggleKeycap setKeyTitle:@"F3" available:YES accessibilityLabel:@"F3 key"];
        toggleDot.dotColor = BlackoutToneColor(BlackoutToneSuccess);
        toggleStatusLabel.stringValue = @"Press once to turn off both lights. Press again to restore them.";
        break;
    case BlackoutToggleModeFnF3Fallback:
        [toggleKeycap setKeyTitle:@"Fn + F3" available:YES accessibilityLabel:@"Function plus F3"];
        toggleDot.dotColor = BlackoutToneColor(BlackoutToneWarning);
        toggleStatusLabel.stringValue =
            [NSString stringWithFormat:@"Use Fn + F3. %@.", toggleReason ?: @"F3 could not be remapped"];
        break;
    case BlackoutToggleModeUnavailable:
        [toggleKeycap setKeyTitle:@"Unavailable"
                        available:NO
               accessibilityLabel:@"Toggle shortcut unavailable"];
        toggleDot.dotColor = BlackoutToneColor(BlackoutToneError);
        toggleStatusLabel.stringValue =
            [NSString stringWithFormat:@"%@.", toggleReason ?: @"Could not register a shortcut"];
        break;
    }

    // Recovery hotkey row
    if (restoreAvailable) {
        [restoreKeycap setKeyTitle:@"⌃⌥⌘L" available:YES accessibilityLabel:@"Control Option Command L"];
        restoreDot.dotColor = BlackoutToneColor(BlackoutToneSuccess);
        restoreStatusLabel.stringValue = @"Restore the previous levels if the screen stays dark.";
    } else {
        [restoreKeycap setKeyTitle:@"Unavailable"
                         available:NO
                accessibilityLabel:@"Recovery shortcut unavailable"];
        restoreDot.dotColor = BlackoutToneColor(BlackoutToneWarning);
        restoreStatusLabel.stringValue = @"⌃⌥⌘L is unavailable. Use the brightness-up key to recover.";
    }

    BOOL showRetry = (!ready || !restoreAvailable);
    retryRow.hidden = !showRetry;
    retryButton.title = (!ready && restoreAvailable) ? @"Retry F3" : @"Retry Shortcuts";

    // Startup / Open at Login card
    loginSwitch.enabled = !loginNotFound;
    loginSwitch.state = (loginOn || loginNeedsApproval) ? NSControlStateValueOn : NSControlStateValueOff;
    if (loginOn) {
        loginDotHolder.hidden = NO;
        loginDot.dotColor = BlackoutToneColor(BlackoutToneSuccess);
        loginStatusLabel.stringValue = @"Blackout starts automatically when you sign in.";
    } else if (loginNeedsApproval) {
        loginDotHolder.hidden = NO;
        loginDot.dotColor = BlackoutToneColor(BlackoutToneWarning);
        loginStatusLabel.stringValue = @"Allow Blackout in System Settings → General → Login Items.";
    } else if (loginNotFound) {
        loginDotHolder.hidden = NO;
        loginDot.dotColor = BlackoutToneColor(BlackoutToneWarning);
        loginStatusLabel.stringValue = @"Move Blackout to Applications to enable Open at Login.";
    } else {
        loginDotHolder.hidden = YES;
        loginStatusLabel.stringValue = @"Start Blackout automatically when you sign in.";
    }

    BOOL hasLoginError = (loginError.length > 0);
    BOOL showLoginSettingsButton = (loginNeedsApproval || hasLoginError);
    loginErrorLabel.hidden = !hasLoginError;
    loginErrorLabel.stringValue = loginError ?: @"";
    loginSettingsButton.hidden = !showLoginSettingsButton;
    loginActionRow.hidden = !(hasLoginError || showLoginSettingsButton);

    // Contextual feedback banner
    BOOL showBanner = (bannerText.length > 0);
    bannerView.hidden = !showBanner;
    if (showBanner) {
        bannerView.fillColor = BlackoutToneFillColor(bannerTone);
        bannerView.borderColor = BlackoutToneBorderColor(bannerTone);
        bannerDot.dotColor = BlackoutToneColor(bannerTone);
        bannerLabel.stringValue = bannerText;
    }

    // Footer buttons & contextual tooltips / accessibility help
    testButton.title = testing ? @"Testing…" : @"Test Blackout";
    testButton.enabled = canTest;
    NSString *testHelp = nil;
    if (testing) {
        testHelp = @"Blackout test is currently running.";
    } else if (hasSnapshot(saved)) {
        testHelp = @"Restore brightness before running a test.";
    } else if (!screenAvailable || !setPanel) {
        testHelp = @"Built-in display brightness is unavailable.";
    } else if (screenVal <= 0.f) {
        testHelp = @"Raise display brightness above 0% to run a test.";
    } else {
        testHelp =
            @"Briefly turns off your display and keyboard backlight for half a second, then restores them.";
    }
    testButton.toolTip = testHelp;
    testButton.accessibilityHelp = testHelp;

    powerButton.title = needsRestore ? @"Restore Lights" : @"Black Out";
    powerButton.enabled = needsRestore || canDim;
    powerButton.toolTip = !needsRestore && !toggleKey && !restoreAvailable
                              ? @"A working shortcut is required to bring the lights back."
                              : nil;
    powerButton.accessibilityHelp = needsRestore ? @"Restore display and keyboard backlight brightness."
                                                 : @"Turn off the built-in display and keyboard backlight.";

    [self fitWindowHeight];
}

#pragma mark - Settings Window Construction

- (NSView *)buildHeaderSection {
    NSImageView *appIcon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    appIcon.translatesAutoresizingMaskIntoConstraints = NO;
    appIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
    appIcon.image = NSApp.applicationIconImage
                        ?: BlackoutSymbolImage(@"circle.lefthalf.filled", 24.0, NSFontWeightSemibold, nil);
    appIcon.accessibilityElement = NO;
    [NSLayoutConstraint activateConstraints:@[
        [appIcon.widthAnchor constraintEqualToConstant:36.0],
        [appIcon.heightAnchor constraintEqualToConstant:36.0]
    ]];

    NSTextField *titleLabel =
        BlackoutMakeLabel(@"Blackout", 16.0, NSFontWeightSemibold, NSColor.labelColor);
    titleLabel.maximumNumberOfLines = 1;

    NSTextField *subtitleLabel = BlackoutMakeLabel(@"Display and keyboard brightness", 11.5,
                                                   NSFontWeightRegular, NSColor.secondaryLabelColor);
    subtitleLabel.maximumNumberOfLines = 1;
    subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    NSStackView *textStack = [NSStackView stackViewWithViews:@[ titleLabel, subtitleLabel ]];
    textStack.translatesAutoresizingMaskIntoConstraints = NO;
    textStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    textStack.alignment = NSLayoutAttributeLeading;
    textStack.spacing = 1.0;

    headerStatusPill = [[BlackoutStatusPill alloc] initWithFrame:NSZeroRect];

    NSStackView *row =
        [NSStackView stackViewWithViews:@[ appIcon, textStack, [NSView new], headerStatusPill ]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 10.0;
    [textStack setContentHuggingPriority:NSLayoutPriorityDefaultLow
                          forOrientation:NSLayoutConstraintOrientationHorizontal];
    return row;
}

- (NSView *)buildLightsSection {
    displayCard = [[BlackoutMetricCard alloc] initWithTitle:@"Built-in Display"
                                                 symbolName:@"laptopcomputer"];
    keyboardCard = [[BlackoutMetricCard alloc] initWithTitle:@"Keyboard Backlight" symbolName:@"keyboard"];

    NSStackView *row = [NSStackView stackViewWithViews:@[ displayCard, keyboardCard ]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.distribution = NSStackViewDistributionFillEqually;
    row.alignment = NSLayoutAttributeTop;
    row.spacing = 10.0;
    return row;
}

- (NSView *)buildStatusDetailRowWithDot:(BlackoutStatusDot *)dot
                                  label:(NSTextField *)label
                              holderOut:(NSView **)holderOut {
    NSView *dotHolder = [[NSView alloc] initWithFrame:NSZeroRect];
    dotHolder.translatesAutoresizingMaskIntoConstraints = NO;
    dotHolder.accessibilityElement = NO;
    [dotHolder setContentHuggingPriority:NSLayoutPriorityRequired
                          forOrientation:NSLayoutConstraintOrientationHorizontal];
    [dotHolder setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
    [dotHolder addSubview:dot];
    [NSLayoutConstraint activateConstraints:@[
        [dot.leadingAnchor constraintEqualToAnchor:dotHolder.leadingAnchor],
        [dot.trailingAnchor constraintEqualToAnchor:dotHolder.trailingAnchor],
        [dot.topAnchor constraintEqualToAnchor:dotHolder.topAnchor constant:4.0],
        [dot.bottomAnchor constraintLessThanOrEqualToAnchor:dotHolder.bottomAnchor]
    ]];
    if (holderOut)
        *holderOut = dotHolder;

    NSStackView *row = [NSStackView stackViewWithViews:@[ dotHolder, label ]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeTop;
    row.spacing = 6.0;
    return row;
}

- (NSView *)buildShortcutsCard {
    BlackoutSurfaceView *card = [[BlackoutSurfaceView alloc] initWithFrame:NSZeroRect];

    // Row 1: Toggle Blackout
    NSTextField *toggleTitle =
        BlackoutMakeLabel(@"Toggle Blackout", 13.0, NSFontWeightMedium, NSColor.labelColor);
    toggleTitle.maximumNumberOfLines = 1;
    toggleKeycap = [[BlackoutKeycapView alloc] initWithFrame:NSZeroRect];

    NSStackView *toggleTop = [NSStackView stackViewWithViews:@[ toggleTitle, [NSView new], toggleKeycap ]];
    toggleTop.translatesAutoresizingMaskIntoConstraints = NO;
    toggleTop.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    toggleTop.alignment = NSLayoutAttributeCenterY;
    toggleTop.spacing = 8.0;
    [toggleTitle setContentHuggingPriority:NSLayoutPriorityDefaultLow
                            forOrientation:NSLayoutConstraintOrientationHorizontal];

    toggleDot = [[BlackoutStatusDot alloc] initWithFrame:NSZeroRect];
    toggleStatusLabel = BlackoutMakeLabel(@"", 11.5, NSFontWeightRegular, NSColor.secondaryLabelColor);
    NSView *toggleDetailRow = [self buildStatusDetailRowWithDot:toggleDot
                                                          label:toggleStatusLabel
                                                      holderOut:NULL];

    NSStackView *toggleBlock = [NSStackView stackViewWithViews:@[ toggleTop, toggleDetailRow ]];
    toggleBlock.translatesAutoresizingMaskIntoConstraints = NO;
    toggleBlock.orientation = NSUserInterfaceLayoutOrientationVertical;
    toggleBlock.alignment = NSLayoutAttributeLeading;
    toggleBlock.spacing = 4.0;

    // Separator
    NSView *sep = BlackoutMakeSeparator();

    // Row 2: Recovery Shortcut
    NSTextField *restoreTitle =
        BlackoutMakeLabel(@"Emergency Restore", 13.0, NSFontWeightMedium, NSColor.labelColor);
    restoreTitle.maximumNumberOfLines = 1;
    restoreKeycap = [[BlackoutKeycapView alloc] initWithFrame:NSZeroRect];

    NSStackView *restoreTop =
        [NSStackView stackViewWithViews:@[ restoreTitle, [NSView new], restoreKeycap ]];
    restoreTop.translatesAutoresizingMaskIntoConstraints = NO;
    restoreTop.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    restoreTop.alignment = NSLayoutAttributeCenterY;
    restoreTop.spacing = 8.0;
    [restoreTitle setContentHuggingPriority:NSLayoutPriorityDefaultLow
                             forOrientation:NSLayoutConstraintOrientationHorizontal];

    restoreDot = [[BlackoutStatusDot alloc] initWithFrame:NSZeroRect];
    restoreStatusLabel = BlackoutMakeLabel(@"", 11.5, NSFontWeightRegular, NSColor.secondaryLabelColor);
    NSView *restoreDetailRow = [self buildStatusDetailRowWithDot:restoreDot
                                                           label:restoreStatusLabel
                                                       holderOut:NULL];

    NSStackView *restoreBlock = [NSStackView stackViewWithViews:@[ restoreTop, restoreDetailRow ]];
    restoreBlock.translatesAutoresizingMaskIntoConstraints = NO;
    restoreBlock.orientation = NSUserInterfaceLayoutOrientationVertical;
    restoreBlock.alignment = NSLayoutAttributeLeading;
    restoreBlock.spacing = 4.0;

    // Contextual Retry Row
    retryButton = [NSButton buttonWithTitle:@"Retry Shortcuts"
                                     target:self
                                     action:@selector(retryShortcuts:)];
    retryButton.translatesAutoresizingMaskIntoConstraints = NO;
    retryButton.controlSize = NSControlSizeSmall;
    retryButton.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    retryButton.accessibilityHelp = @"Try registering the F3 and recovery keyboard shortcuts again.";

    NSView *retrySpacer = [[NSView alloc] initWithFrame:NSZeroRect];
    retrySpacer.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *retryStack = [NSStackView stackViewWithViews:@[ retryButton, retrySpacer ]];
    retryStack.translatesAutoresizingMaskIntoConstraints = NO;
    retryStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    retryStack.alignment = NSLayoutAttributeCenterY;
    retryRow = retryStack;
    retryRow.hidden = YES;

    NSStackView *cardStack = [NSStackView stackViewWithViews:@[ toggleBlock, sep, restoreBlock, retryRow ]];
    cardStack.translatesAutoresizingMaskIntoConstraints = NO;
    cardStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    cardStack.alignment = NSLayoutAttributeLeading;
    cardStack.spacing = 10.0;
    [card addSubview:cardStack];

    [NSLayoutConstraint activateConstraints:@[
        [cardStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
        [cardStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12.0],
        [cardStack.topAnchor constraintEqualToAnchor:card.topAnchor constant:10.0],
        [cardStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
        [toggleBlock.widthAnchor constraintEqualToConstant:kBlackoutCardInnerWidth],
        [toggleTop.widthAnchor constraintEqualToAnchor:toggleBlock.widthAnchor],
        [toggleDetailRow.widthAnchor constraintEqualToAnchor:toggleBlock.widthAnchor],
        [sep.widthAnchor constraintEqualToConstant:kBlackoutCardInnerWidth],
        [restoreBlock.widthAnchor constraintEqualToConstant:kBlackoutCardInnerWidth],
        [restoreTop.widthAnchor constraintEqualToAnchor:restoreBlock.widthAnchor],
        [restoreDetailRow.widthAnchor constraintEqualToAnchor:restoreBlock.widthAnchor],
        [retryRow.widthAnchor constraintEqualToConstant:kBlackoutCardInnerWidth]
    ]];
    return card;
}

- (NSView *)buildStartupCard {
    BlackoutSurfaceView *card = [[BlackoutSurfaceView alloc] initWithFrame:NSZeroRect];

    NSTextField *title = BlackoutMakeLabel(@"Open at Login", 13.0, NSFontWeightMedium, NSColor.labelColor);
    title.maximumNumberOfLines = 1;

    loginSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    loginSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    loginSwitch.controlSize = NSControlSizeSmall;
    loginSwitch.target = self;
    loginSwitch.action = @selector(loginSwitchChanged:);
    loginSwitch.accessibilityLabel = @"Open at Login";
    loginSwitch.accessibilityHelp = @"Automatically start Blackout when you sign in to your Mac.";

    NSStackView *topRow = [NSStackView stackViewWithViews:@[ title, [NSView new], loginSwitch ]];
    topRow.translatesAutoresizingMaskIntoConstraints = NO;
    topRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    topRow.alignment = NSLayoutAttributeCenterY;
    topRow.spacing = 8.0;
    [title setContentHuggingPriority:NSLayoutPriorityDefaultLow
                      forOrientation:NSLayoutConstraintOrientationHorizontal];

    loginDot = [[BlackoutStatusDot alloc] initWithFrame:NSZeroRect];
    loginStatusLabel = BlackoutMakeLabel(@"", 11.5, NSFontWeightRegular, NSColor.secondaryLabelColor);
    NSView *dotHolder = nil;
    NSView *statusRow = [self buildStatusDetailRowWithDot:loginDot
                                                    label:loginStatusLabel
                                                holderOut:&dotHolder];
    loginDotHolder = dotHolder;

    loginErrorLabel = BlackoutMakeLabel(@"", 11.5, NSFontWeightRegular, NSColor.systemRedColor);
    loginErrorLabel.hidden = YES;

    loginSettingsButton = [NSButton buttonWithTitle:@"Open Login Items…"
                                             target:self
                                             action:@selector(openLoginItems:)];
    loginSettingsButton.translatesAutoresizingMaskIntoConstraints = NO;
    loginSettingsButton.controlSize = NSControlSizeSmall;
    loginSettingsButton.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    loginSettingsButton.accessibilityHelp =
        @"Open Login Items in System Settings to approve or manage Blackout.";
    loginSettingsButton.hidden = YES;

    NSStackView *actionStack = [NSStackView stackViewWithViews:@[ loginErrorLabel, loginSettingsButton ]];
    actionStack.translatesAutoresizingMaskIntoConstraints = NO;
    actionStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    actionStack.alignment = NSLayoutAttributeLeading;
    actionStack.spacing = 6.0;
    loginActionRow = actionStack;
    loginActionRow.hidden = YES;

    NSStackView *cardStack = [NSStackView stackViewWithViews:@[ topRow, statusRow, loginActionRow ]];
    cardStack.translatesAutoresizingMaskIntoConstraints = NO;
    cardStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    cardStack.alignment = NSLayoutAttributeLeading;
    cardStack.spacing = 4.0;
    [cardStack setCustomSpacing:8.0 afterView:statusRow];
    [card addSubview:cardStack];

    [NSLayoutConstraint activateConstraints:@[
        [cardStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
        [cardStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12.0],
        [cardStack.topAnchor constraintEqualToAnchor:card.topAnchor constant:10.0],
        [cardStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
        [topRow.widthAnchor constraintEqualToConstant:kBlackoutCardInnerWidth],
        [statusRow.widthAnchor constraintEqualToConstant:kBlackoutCardInnerWidth],
        [loginActionRow.widthAnchor constraintEqualToConstant:kBlackoutCardInnerWidth],
        [loginErrorLabel.widthAnchor constraintEqualToConstant:kBlackoutCardInnerWidth]
    ]];
    return card;
}

- (NSView *)buildBannerSection {
    bannerView = [[BlackoutSurfaceView alloc] initWithFrame:NSZeroRect];
    bannerView.cornerRadius = 8.0;
    bannerView.hidden = YES;

    bannerDot = [[BlackoutStatusDot alloc] initWithFrame:NSZeroRect];
    bannerLabel = BlackoutMakeLabel(@"", 11.5, NSFontWeightMedium, NSColor.labelColor);
    NSView *row = [self buildStatusDetailRowWithDot:bannerDot label:bannerLabel holderOut:NULL];
    [bannerView addSubview:row];

    [NSLayoutConstraint activateConstraints:@[
        [bannerView.widthAnchor constraintEqualToConstant:kBlackoutContentWidth],
        [row.leadingAnchor constraintEqualToAnchor:bannerView.leadingAnchor constant:10.0],
        [row.trailingAnchor constraintEqualToAnchor:bannerView.trailingAnchor constant:-10.0],
        [row.topAnchor constraintEqualToAnchor:bannerView.topAnchor constant:8.0],
        [row.bottomAnchor constraintEqualToAnchor:bannerView.bottomAnchor constant:-8.0]
    ]];
    return bannerView;
}

- (NSView *)buildFooterSection {
    testButton = [NSButton buttonWithTitle:@"Test Blackout" target:self action:@selector(test:)];
    testButton.translatesAutoresizingMaskIntoConstraints = NO;

    powerButton = [NSButton buttonWithTitle:@"Black Out" target:self action:@selector(toggle:)];
    powerButton.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *spacer = [[NSView alloc] initWithFrame:NSZeroRect];
    spacer.translatesAutoresizingMaskIntoConstraints = NO;
    [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow
                       forOrientation:NSLayoutConstraintOrientationHorizontal];

    quitButton = [NSButton buttonWithTitle:@"Quit" target:self action:@selector(quit:)];
    quitButton.translatesAutoresizingMaskIntoConstraints = NO;
    quitButton.accessibilityLabel = @"Quit Blackout";
    quitButton.accessibilityHelp = @"Restore brightness if needed and quit Blackout.";

    doneButton = [NSButton buttonWithTitle:@"Done" target:self action:@selector(hidePanel:)];
    doneButton.translatesAutoresizingMaskIntoConstraints = NO;
    doneButton.keyEquivalent = @"\r";
    doneButton.accessibilityHelp =
        @"Close the Blackout settings window while keeping Blackout running in the menu bar.";

    NSStackView *row =
        [NSStackView stackViewWithViews:@[ testButton, powerButton, spacer, quitButton, doneButton ]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 8.0;
    return row;
}

- (void)buildSettingsWindow {
    settingsVC = [[BlackoutSettingsViewController alloc] init];
    __weak typeof(self) weakSelf = self;
    settingsVC.onCancel = ^{
        [weakSelf hidePanel:nil];
    };

    window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kBlackoutWindowWidth, 360)
                                         styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                           backing:NSBackingStoreBuffered
                                             defer:NO];
    window.title = @"Settings";
    window.releasedWhenClosed = NO;
    window.tabbingMode = NSWindowTabbingModeDisallowed;
    window.delegate = self;
    window.contentViewController = settingsVC;

    NSView *header = [self buildHeaderSection];
    NSView *lights = [self buildLightsSection];
    NSView *shortcuts = [self buildShortcutsCard];
    NSView *startup = [self buildStartupCard];
    NSView *banner = [self buildBannerSection];
    NSView *footerSep = BlackoutMakeSeparator();
    NSView *footer = [self buildFooterSection];

    rootStack =
        [NSStackView stackViewWithViews:@[ header, lights, shortcuts, startup, banner, footerSep, footer ]];
    rootStack.translatesAutoresizingMaskIntoConstraints = NO;
    rootStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    rootStack.alignment = NSLayoutAttributeLeading;
    rootStack.spacing = 11.0;
    [rootStack setCustomSpacing:12.0 afterView:header];
    [rootStack setCustomSpacing:10.0 afterView:footerSep];

    NSView *content = settingsVC.view;
    [content addSubview:rootStack];

    [NSLayoutConstraint activateConstraints:@[
        [content.widthAnchor constraintEqualToConstant:kBlackoutWindowWidth],
        [rootStack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18.0],
        [rootStack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18.0],
        [rootStack.topAnchor constraintEqualToAnchor:content.topAnchor constant:16.0],
        [rootStack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-16.0],
        [header.widthAnchor constraintEqualToConstant:kBlackoutContentWidth],
        [lights.widthAnchor constraintEqualToConstant:kBlackoutContentWidth],
        [shortcuts.widthAnchor constraintEqualToConstant:kBlackoutContentWidth],
        [startup.widthAnchor constraintEqualToConstant:kBlackoutContentWidth],
        [footerSep.widthAnchor constraintEqualToConstant:kBlackoutContentWidth],
        [footer.widthAnchor constraintEqualToConstant:kBlackoutContentWidth]
    ]];

    [self refresh];
    [window center];
}

- (void)show:(id)sender {
    if (!window) {
        [self buildSettingsWindow];
    } else {
        [self refresh];
    }
    [self startRefreshTimer];
    [window makeKeyAndOrderFront:nil];
    BlackoutActivateApp();
}

#pragma mark - NSApplicationDelegate

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    [self show:nil];
    return YES;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    loadLights();
    saved = unpackLevels([prefs() dictionaryForKey:@"BeforeBlackout"]);
    if (hasSnapshot(saved)) {
        [self saveSnapshot:pendingAfterRelaunch(saved, captureLevels())];
        if (hasSnapshot(saved))
            [self relight];
    }

    [self buildApplicationMainMenu];

    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Blackout"];
    menu.delegate = self;
    menu.autoenablesItems = NO;

    menuStatusItem = [self addMenuItem:menu title:@"Blackout" action:NULL keyEquivalent:@""];
    menuStatusItem.enabled = NO;

    menuDisplayItem = [self addMenuItem:menu title:@"Display: —" action:NULL keyEquivalent:@""];
    menuDisplayItem.enabled = NO;
    menuDisplayItem.image = BlackoutSymbolImage(@"laptopcomputer", 12.0, NSFontWeightRegular, nil);

    menuKeyboardItem = [self addMenuItem:menu title:@"Keyboard: —" action:NULL keyEquivalent:@""];
    menuKeyboardItem.enabled = NO;
    menuKeyboardItem.image = BlackoutSymbolImage(@"keyboard", 12.0, NSFontWeightRegular, nil);

    menuRecoveryItem = [self addMenuItem:menu title:@"Recovery: ⌃⌥⌘L" action:NULL keyEquivalent:@""];
    menuRecoveryItem.enabled = NO;

    [menu addItem:NSMenuItem.separatorItem];
    menuActionItem = [self addMenuItem:menu title:@"Black Out" action:@selector(toggle:) keyEquivalent:@""];
    menuTestItem = [self addMenuItem:menu title:@"Test Blackout" action:@selector(test:) keyEquivalent:@""];

    [menu addItem:NSMenuItem.separatorItem];
    menuSettingsItem = [self addMenuItem:menu
                                   title:@"Settings…"
                                  action:@selector(show:)
                           keyEquivalent:@","];
    menuLoginItem = [self addMenuItem:menu
                                title:@"Open at Login"
                               action:@selector(loginMenuAction:)
                        keyEquivalent:@""];

    [menu addItem:NSMenuItem.separatorItem];
    menuQuitItem = [self addMenuItem:menu
                               title:@"Quit Blackout"
                              action:@selector(quit:)
                       keyEquivalent:@"q"];

    item.menu = menu;

    [self configure];
    [self refresh];

    NSNotificationCenter *wc = NSWorkspace.sharedWorkspace.notificationCenter;
    [wc addObserver:self
           selector:@selector(endSession:)
               name:NSWorkspaceSessionDidResignActiveNotification
             object:nil];
    for (NSString *name in
         @[ NSWorkspaceDidWakeNotification, NSWorkspaceSessionDidBecomeActiveNotification ]) {
        [wc addObserver:self selector:@selector(wake:) name:name object:nil];
    }

    SMAppServiceStatus loginStatus = SMAppService.mainAppService.status;
    if (hasSnapshot(saved) || !ready || !restoreAvailable || loginStatus != SMAppServiceStatusEnabled) {
        [self show:nil];
    }
    if (!ready || !restoreAvailable) {
        [self scheduleDelayedConfigure];
    }
}

- (void)applicationWillTerminate:(NSNotification *)note {
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    if (!sessionInactive)
        [self endSession:note];
}

// The HID mapping is device-wide. Release it before another user takes over.
- (void)endSession:(NSNotification *)note {
    sessionInactive = YES;
    [self stopRefreshTimer];
    testing = NO;
    ++testID;
    ++configureGeneration;

    if (hasSnapshot(saved))
        [self relight];
    if (ownsMap())
        updateMap(NO, NULL);
    if (toggleKey) {
        UnregisterEventHotKey(toggleKey);
        toggleKey = NULL;
    }
    if (restoreKey) {
        UnregisterEventHotKey(restoreKey);
        restoreKey = NULL;
    }
    ready = restoreAvailable = NO;
    toggleMode = BlackoutToggleModeUnavailable;
    if (handler) {
        RemoveEventHandler(handler);
        handler = NULL;
    }
}

@end

int main(void) {
    @autoreleasepool {
        NSApplication *application = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) Blackout *delegate = [Blackout new];
        application.delegate = delegate;
        [application run];
        (void)delegate;
    }
    return 0;
}
