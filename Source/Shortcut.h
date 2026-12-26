#import "Hardware.h"
#import <IOKit/hid/IOHIDUsageTables.h>
#import <sys/sysctl.h>

// The Apple top row sends the Mission Control usage on this Mac. Map that
// usage only on the internal keyboard. Keep other owners' HID entries intact.
static NSString *const src = @"HIDKeyboardModifierMappingSrc";
static NSString *const dst = @"HIDKeyboardModifierMappingDst";
static const uint64_t mission = 0xff0100000010ULL, f19 = 0x70000006eULL;

static NSUserDefaults *prefs(void) {
    return NSUserDefaults.standardUserDefaults;
}
static NSDictionary *entry(void) {
    return @{src : @(mission), dst : @(f19)};
}

static BOOL isOurs(id e) {
    return [e isKindOfClass:NSDictionary.class] && [e[src] isEqual:@(mission)] && [e[dst] isEqual:@(f19)];
}
static NSUInteger countOurs(id map) {
    NSUInteger n = 0;
    if ([map isKindOfClass:NSArray.class])
        for (id e in map)
            if (isOurs(e))
                n++;
    return n;
}
static BOOL mapped(id map) {
    return countOurs(map) > 0;
}

// The map to write, or nil if the change is unsafe. "owned" says one matching
// entry is ours, so at most one is removed: a second copy belongs to someone else.
// Adding needs a map we fully understand. Removing keeps unfamiliar entries as they
// are, so that somebody else's bad entry cannot leave F3 remapped.
static NSArray *changedMap(NSArray *old, BOOL add, BOOL owned) {
    if (old && ![old isKindOfClass:NSArray.class])
        return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in old) {
        if (owned && isOurs(e)) {
            owned = NO;
            continue;
        }
        if (add) {
            if (![e isKindOfClass:NSDictionary.class] || ![e[src] isKindOfClass:NSNumber.class] ||
                ![e[dst] isKindOfClass:NSNumber.class])
                return nil;
            if ([e[src] isEqual:@(mission)] || [e[dst] isEqual:@(f19)] || [e[src] isEqual:@(f19)])
                return nil;
        }
        [out addObject:e];
    }
    if (add)
        [out addObject:entry()];
    return out;
}

// Check the result by reading it back. Tolerate reordering and unrelated additions,
// but every entry we meant to keep has to be there.
static BOOL applied(id now, NSArray *wanted, BOOL wrote) {
    if (![now isKindOfClass:NSArray.class])
        return wrote && !now && !wanted.count;
    NSCountedSet *remaining = [[NSCountedSet alloc] initWithArray:now];
    for (id e in wanted) {
        if (![remaining containsObject:e])
            return NO;
        [remaining removeObject:e];
    }
    return countOurs(now) == countOurs(wanted);
}

// HID mappings vanish at restart but preferences do not. Tie the ownership flag to
// the boot session so a claim left by a crash cannot cover someone else's entry later.
static NSString *bootSession(void) {
    char uuid[64] = {0};
    size_t size = sizeof uuid - 1;
    return sysctlbyname("kern.bootsessionuuid", uuid, &size, NULL, 0) == 0 && uuid[0] ? @(uuid) : nil;
}
// Version 1.1 stored no session, so an unstamped claim still counts.
static BOOL claimValid(BOOL claimed, NSString *stamp, NSString *session) {
    return claimed && (!stamp || !session || [stamp isEqual:session]);
}
static BOOL ownsMap(void) {
    return claimValid([prefs() boolForKey:@"OwnF3"], [prefs() stringForKey:@"OwnF3Session"], bootSession());
}
static void recordOwnership(BOOL owned) {
    if (owned) {
        [prefs() setObject:bootSession() forKey:@"OwnF3Session"];
        [prefs() setBool:YES forKey:@"OwnF3"];
    } else {
        [prefs() removeObjectForKey:@"OwnF3"];
        [prefs() removeObjectForKey:@"OwnF3Session"];
    }
}

// Hardware and preferences are passed in so tests can use fake keyboards.
typedef id (^MapReader)(id keyboard);
typedef BOOL (^MapWriter)(id keyboard, NSArray *map);
typedef void (^OwnershipRecorder)(BOOL owned);

static BOOL syncMaps(NSArray *keyboards, BOOL add, BOOL owned, MapReader readMap, MapWriter writeMap,
                     OwnershipRecorder record, NSString **message) {
    __autoreleasing NSString *ignored;
    if (!message)
        message = &ignored;
    if (!keyboards.count) {
        *message = @"No internal keyboard detected";
        return NO;
    }

    // Plan every change before writing, so a conflict leaves all keyboards untouched.
    NSMutableArray *targets = [NSMutableArray array], *plans = [NSMutableArray array];
    BOOL present = NO, conflict = NO;
    for (id k in keyboards) {
        id old = readMap(k);
        BOOL ours = owned && mapped(old);
        if (ours)
            present = YES;
        if (ours == add) {
            // A remapper may have added a conflict since our previous check.
            if (add && !changedMap(old, YES, YES))
                conflict = YES;
            continue;
        }
        NSArray *plan = changedMap(old, add, ours);
        if (!plan) {
            conflict = YES;
            continue;
        }
        [targets addObject:k];
        [plans addObject:plan];
    }

    // Claim before writing: a crash in between leaves a claim that the next call
    // clears, whereas an unclaimed mapping would block F3 until restart.
    if (add && !conflict)
        record(YES);
    else if (!present)
        record(NO);
    if (conflict) {
        *message = @"An existing key mapping uses F3 or F19";
        return NO;
    }

    BOOL success = YES;
    for (NSUInteger i = 0; i < targets.count; i++) {
        BOOL wrote = writeMap(targets[i], plans[i]);
        if (!applied(readMap(targets[i]), plans[i], wrote))
            success = NO;
    }
    // After a failure keep the claim, so updateMap(NO) can clean up whatever was written.
    if (success && !add)
        record(NO);
    if (add)
        *message = success ? @"F3 is ready" : @"macOS did not accept the F3 assignment";
    else
        *message = success ? @"F3 is released" : @"macOS did not release the F3 assignment";
    return success;
}

static BOOL updateMap(BOOL add, NSString **message) {
    IOHIDEventSystemClientRef c = IOHIDEventSystemClientCreateSimpleClient(NULL);
    NSArray *all = c ? CFBridgingRelease(IOHIDEventSystemClientCopyServices(c)) : nil;
    NSMutableArray *keyboards = [NSMutableArray array];
    for (id d in all) {
        IOHIDServiceClientRef k = (__bridge IOHIDServiceClientRef)d;
        if (!IOHIDServiceClientConformsTo(k, kHIDPage_GenericDesktop, kHIDUsage_GD_Keyboard))
            continue;
        id builtIn = property(k, CFSTR("Built-In"));
        if ([builtIn isKindOfClass:NSNumber.class] && [builtIn boolValue])
            [keyboards addObject:d];
    }
    BOOL success = syncMaps(
        keyboards, add, ownsMap(),
        ^id(id k) {
            return property((__bridge IOHIDServiceClientRef)k, CFSTR("UserKeyMapping"));
        },
        ^BOOL(id k, NSArray *map) {
            return IOHIDServiceClientSetProperty((__bridge IOHIDServiceClientRef)k, CFSTR("UserKeyMapping"),
                                                 (__bridge CFTypeRef)map);
        },
        ^(BOOL owned) {
            recordOwnership(owned);
        },
        message);
    if (c)
        CFRelease(c);
    return success;
}
