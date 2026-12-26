// Hardware-free: uses fake keyboards and never calls updateMap or touches preferences.
#undef NDEBUG
#pragma clang diagnostic ignored "-Wunused-function"
#import "Hardware.h"
#import "Shortcut.h"
#include <assert.h>

@interface FakeKeyboard : NSObject
@property id map;
@property BOOL ignoresWrites, dropsOthers, reorders, emptyReadsNil;
@property int writes;
@end
@implementation FakeKeyboard
@end

static FakeKeyboard *fake(id map) {
    FakeKeyboard *k = [FakeKeyboard new];
    k.map = map;
    return k;
}

static BOOL claim;          // stands in for the OwnF3 preference
static BOOL claimedAtWrite; // the claim as it was when a map was written
static NSString *said;

static BOOL update(NSArray *keyboards, BOOL add) {
    NSString *text = nil;
    BOOL ok = syncMaps(
        keyboards, add, claim,
        ^id(FakeKeyboard *k) {
            return k.emptyReadsNil && [k.map isEqual:@[]] ? nil : k.map;
        },
        ^BOOL(FakeKeyboard *k, NSArray *map) {
            k.writes++;
            claimedAtWrite = claim;
            if (k.ignoresWrites)
                return NO;
            if (k.dropsOthers)
                map = [map filteredArrayUsingPredicate:[NSPredicate
                                                           predicateWithBlock:^BOOL(id e, NSDictionary *b) {
                                                               (void)b;
                                                               return isOurs(e);
                                                           }]];
            k.map = k.reorders ? map.reverseObjectEnumerator.allObjects : map;
            return YES;
        },
        ^(BOOL owned) {
            claim = owned;
        },
        &text);
    assert(text.length);
    said = text;
    return ok;
}

static NSDictionary *pair(id from, id to) {
    return @{src : from, dst : to};
}

static void testChangedMap(void) {
    NSArray *other = @[ pair(@0x700000039, @0x700000029) ];
    NSArray *a = changedMap(other, YES, NO);
    assert(a.count == 2 && mapped(a));
    assert([a[0] isEqual:other[0]]);
    assert([changedMap(a, YES, YES) isEqual:a]);
    assert([changedMap(a, NO, YES) isEqual:other]);
    assert([changedMap(a, NO, NO) isEqual:a]);
    assert(mapped(changedMap(nil, YES, NO)));
    assert([changedMap(nil, NO, YES) isEqual:@[]]);

    // Conflicts: F3 already mapped, F19 already produced, or F19 itself remapped.
    assert(!changedMap(a, YES, NO));
    assert(!changedMap(@[ pair(@(mission), @1) ], YES, NO));
    assert(!changedMap(@[ pair(@1, @(f19)) ], YES, NO));
    assert(!changedMap(@[ pair(@(f19), @1) ], YES, NO));

    // Someone else's identical entry survives removal of ours.
    NSArray *twice = @[ entry(), other[0], entry() ];
    assert([changedMap(twice, NO, YES) isEqual:(@[ other[0], entry() ])]);
    assert(!changedMap(twice, YES, YES));
}

static void testMalformed(void) {
    NSArray *bad =
        @[ @{}, @"text", NSNull.null,
           @{src : @1},
           @{dst : @1}, pair(@"1", @2), pair(@1, NSNull.null) ];
    for (id e in bad) {
        assert(!changedMap(@[ e ], YES, NO));
        assert(!mapped(@[ e ]));
        // It must not trap our own entry in the map, nor be altered.
        assert([changedMap((@[ e, entry() ]), NO, YES) isEqual:@[ e ]]);
    }
    for (id notArray in @[ @{}, @"text", @1 ]) {
        assert(!changedMap(notArray, YES, NO) && !changedMap(notArray, NO, YES) && !mapped(notArray));
        FakeKeyboard *k = fake(notArray);
        claim = NO;
        assert(!update(@[ k ], YES) && !k.writes && !claim);
    }
    assert(!mapped(nil));
}

static void testRoundTrip(void) {
    NSArray *other = @[ pair(@0x700000039, @0x700000029), pair(@0x700000064, @0x700000035) ];
    FakeKeyboard *k = fake(other);
    claim = NO;
    assert(update(@[ k ], YES) && claim && claimedAtWrite && mapped(k.map) && k.writes == 1);
    assert([said isEqual:@"F3 is ready"]);
    assert(update(@[ k ], YES) && k.writes == 1); // already set: no rewrite
    assert(update(@[ k ], NO) && !claim && [k.map isEqual:other] && k.writes == 2);
    assert(update(@[ k ], NO) && k.writes == 2);

    // A driver may reorder entries or report an empty map as missing.
    k = fake(other);
    k.reorders = YES;
    assert(update(@[ k ], YES) && update(@[ k ], NO) &&
           [[NSSet setWithArray:k.map] isEqual:[NSSet setWithArray:other]]);
    k = fake(@[]);
    k.emptyReadsNil = YES;
    assert(update(@[ k ], YES) && update(@[ k ], NO) && !claim);
}

static void testOwnership(void) {
    // An identical mapping we did not make is never adopted or removed.
    FakeKeyboard *k = fake(@[ entry() ]);
    claim = NO;
    assert(!update(@[ k ], YES) && !claim && !k.writes);
    assert(update(@[ k ], NO) && [k.map isEqual:@[ entry() ]] && !k.writes);

    // A claim with no mapping behind it is dropped, so it cannot match a later entry.
    k = fake(@[]);
    claim = YES;
    assert(update(@[ k ], NO) && !claim && !k.writes);
    k = fake(@[ pair(@(mission), @1) ]);
    claim = YES;
    assert(!update(@[ k ], YES) && !claim && !k.writes);

    // No keyboard means nothing is known, so the claim stays.
    claim = YES;
    assert(!update(@[], NO) && claim && !update(@[], YES) && claim);
    assert(!syncMaps(nil, YES, NO, nil, nil, nil, NULL));

    // Claims do not outlive a restart. Unstamped ones come from version 1.1.
    assert(claimValid(YES, @"A", @"A") && !claimValid(YES, @"A", @"B"));
    assert(claimValid(YES, nil, @"B") && claimValid(YES, @"A", nil) && !claimValid(NO, @"A", @"A"));
    assert(bootSession().length && [bootSession() isEqual:bootSession()]);
}

static void testFailures(void) {
    // Refused add: reported, and the follow-up removal clears the claim.
    FakeKeyboard *k = fake(@[]);
    k.ignoresWrites = YES;
    claim = NO;
    assert(!update(@[ k ], YES) && [said isEqual:@"macOS did not accept the F3 assignment"]);
    assert(update(@[ k ], NO) && !claim);

    // Refused removal: not reported as success, and still claimed for a retry.
    k = fake(@[ entry() ]);
    k.ignoresWrites = YES;
    claim = YES;
    assert(!update(@[ k ], NO) && claim && mapped(k.map));
    k.ignoresWrites = NO;
    assert(update(@[ k ], NO) && !claim && !mapped(k.map));

    // Our entry landed but another was lost: not success, and still ours to remove.
    k = fake(@[ pair(@1, @2) ]);
    k.dropsOthers = YES;
    claim = NO;
    assert(!update(@[ k ], YES) && claim && update(@[ k ], NO) && !mapped(k.map));

    // A missing read-back only passes for a write that succeeded and left nothing.
    assert(applied(nil, @[], YES) && !applied(nil, @[], NO) && !applied(nil, @[ entry() ], YES));
    // An unrelated entry added meanwhile is fine; a removal that did nothing is not.
    assert(applied((@[ entry(), pair(@1, @2) ]), @[ entry() ], YES));
    assert(!applied((@[ entry(), entry() ]), @[ entry() ], YES));
    NSDictionary *other = pair(@1, @2);
    assert(!applied(@[ other ], (@[ other, other ]), YES));
    k = fake(@[ entry(), pair(@1, @(f19)) ]);
    claim = YES;
    assert(!update(@[ k ], YES) && claim && !k.writes);
    assert(update(@[ k ], NO) && [k.map isEqual:@[ pair(@1, @(f19)) ]]);
}

static void testSeveralKeyboards(void) {
    // One conflict leaves every keyboard untouched.
    FakeKeyboard *a = fake(@[]), *b = fake(@[ pair(@(mission), @1) ]);
    claim = NO;
    assert(!update(@[ a, b ], YES) && !a.writes && !b.writes && !claim);
    // Removal reaches our mapping wherever it is in the list.
    a = fake(@[]);
    b = fake(@[ entry() ]);
    claim = YES;
    assert(update(@[ a, b ], NO) && !a.writes && !mapped(b.map) && !claim);
    // One stubborn keyboard keeps the claim alive.
    a = fake(@[ entry() ]);
    b = fake(@[ entry() ]);
    b.ignoresWrites = YES;
    claim = YES;
    assert(!update(@[ a, b ], NO) && claim && !mapped(a.map));
}

int main(void) {
    @autoreleasepool {
        testChangedMap();
        testMalformed();
        testRoundTrip();
        testOwnership();
        testFailures();
        testSeveralKeyboards();
        NSLog(@"Key mapping checks passed");
    }
}
