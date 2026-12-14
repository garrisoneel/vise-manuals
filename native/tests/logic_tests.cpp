// Host tests for the pure halves of VISE Manuals: the gearbox snapshot check,
// gear selection, stop roll-to-first, the player-gearbox identification and the
// tiny JSON reader. No game, no VISE, no Windows.

#include "../src/gearbox_read.hpp"
#include "../src/json_lite.hpp"
#include "../src/manual_logic.hpp"

#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <limits>
#include <string_view>

namespace {

int g_checks = 0;
int g_failures = 0;
const char *g_current = "";

void check(bool condition, const char *expression, int line)
{
    ++g_checks;
    if (!condition) {
        ++g_failures;
        std::printf("FAIL %s:%d  (in %s)  %s\n", __FILE__, line, g_current, expression);
    }
}

void near(float actual, float expected, float tolerance, const char *expression, int line)
{
    ++g_checks;
    if (!(std::fabs(actual - expected) <= tolerance)) {
        ++g_failures;
        std::printf("FAIL %s:%d  (in %s)  %s: got %.6f, want %.6f\n", __FILE__, line,
                    g_current, expression, static_cast<double>(actual),
                    static_cast<double>(expected));
    }
}

#define CHECK(expr) check((expr), #expr, __LINE__)
#define NEAR(actual, expected, tolerance) near((actual), (expected), (tolerance), #actual, __LINE__)
#define TEST(name) g_current = name

vm::Snapshot car(int count = 7, int reverse = 0, int min_gear = 0, int max_gear = 6,
                 int engaged = 1, int wanted = 1)
{
    vm::Snapshot s;
    s.readable = true;
    s.handling_ok = true;
    s.ratios_ok = true;
    s.count = count;
    s.reverse = reverse;
    s.first = reverse >= 0 ? reverse + 1 : 0;
    s.min_gear = min_gear;
    s.max_gear = max_gear;
    s.engaged = engaged;
    s.wanted = wanted;
    s.limiter = max_gear;
    s.ratios[0] = -3.2f;
    s.ratios[1] = 3.6f;
    s.ratios[2] = 2.4f;
    s.ratios[3] = 1.75f;
    s.ratios[4] = 1.35f;
    s.ratios[5] = 1.10f;
    s.ratios[6] = 0.92f;
    s.ratio_engaged = s.ratios[engaged];
    s.top = 628.3f;        // ~6000 rpm
    s.engine_speed = 314.2f; // ~3000 rpm
    return s;
}

void test_plausible()
{
    TEST("plausible: a normal car");
    CHECK(vm::plausible(car()));

    TEST("plausible: a gearless car is left alone");
    {
        vm::Snapshot s = car(1, -1, 0, 0, 0, 0);
        CHECK(!vm::plausible(s));
    }

    TEST("plausible: a count out of range");
    {
        vm::Snapshot s = car();
        s.count = 40;
        CHECK(!vm::plausible(s));
    }

    TEST("plausible: min above max");
    {
        vm::Snapshot s = car();
        s.min_gear = 5;
        s.max_gear = 2;
        CHECK(!vm::plausible(s));
    }

    TEST("plausible: max past the last gear");
    {
        vm::Snapshot s = car();
        s.max_gear = 9;
        CHECK(!vm::plausible(s));
    }

    TEST("plausible: a zero ratio is tolerated; the over-rev guard ignores it");
    {
        vm::Snapshot s = car(7, 0, 0, 6, 0, 0);
        s.ratios[0] = 0.0f;
        s.ratio_engaged = 0.0f;
        CHECK(vm::plausible(s));
    }

    TEST("plausible: an absurd ratio is tolerated; the over-rev guard ignores it");
    {
        vm::Snapshot s = car();
        s.ratios[1] = 300.0f;
        s.ratio_engaged = 300.0f;
        CHECK(vm::plausible(s));
    }

    TEST("plausible: a missing handling pointer does not stop the clamp");
    {
        vm::Snapshot s = car();
        s.handling_ok = false;
        CHECK(vm::plausible(s));
    }

    TEST("plausible: a wanted sentinel between gears is tolerated");
    {
        vm::Snapshot s = car();
        s.wanted = -1;
        CHECK(vm::plausible(s));
    }

    TEST("plausible: a first-gear index outside the box");
    {
        vm::Snapshot s = car();
        s.first = 99;
        CHECK(!vm::plausible(s));
    }

    TEST("plausible: a mission cap is still plausible");
    {
        vm::Snapshot s = car(7, 0, 0, 3, 2, 2);
        CHECK(vm::plausible(s));
    }
}

void test_clamp_and_lowest()
{
    TEST("clamp: inside, below, above");
    CHECK(vm::clamp_gear(3, 0, 6) == 3);
    CHECK(vm::clamp_gear(-1, 0, 6) == 0);
    CHECK(vm::clamp_gear(9, 0, 6) == 6);
    CHECK(vm::clamp_gear(2, 5, 4) == 5);

    TEST("lowest forward: reverse + 1");
    CHECK(vm::lowest_forward(car()) == 1);

    TEST("lowest forward: no reverse");
    {
        vm::Snapshot s = car(6, -1, 0, 5, 1, 1);
        CHECK(vm::lowest_forward(s) == 0);
    }

    TEST("lowest forward: reverse index missing but min above zero");
    {
        vm::Snapshot s = car(6, -1, 2, 5, 2, 2);
        CHECK(vm::lowest_forward(s) == 2);
    }

    TEST("manual start: a car in reverse starts in first");
    {
        vm::Snapshot s = car(7, 0, 0, 6, 0, 0);
        CHECK(vm::manual_start_gear(s) == 1);
    }

    TEST("manual start: a car in a forward gear keeps it");
    {
        vm::Snapshot s = car(7, 0, 0, 6, 4, 4);
        CHECK(vm::manual_start_gear(s) == 4);
    }

    TEST("manual start: a mission cap still wins");
    {
        vm::Snapshot s = car(7, 0, 2, 3, 0, 0);
        CHECK(vm::manual_start_gear(s) == 2);
    }

    TEST("single gear: reverse + one forward gear is detected");
    {
        vm::Snapshot s = car(2, 0, 0, 1, 1, 1);
        CHECK(vm::has_single_forward_gear(s));
        CHECK(vm::plausible(s)); // count 2 is plausible, but the detour skips single gear
    }

    TEST("single gear: a normal car is not single gear");
    {
        vm::Snapshot s = car(7, 0, 0, 6, 3, 3);
        CHECK(!vm::has_single_forward_gear(s));
    }

    TEST("single gear: one forward gear with no reverse index");
    {
        vm::Snapshot s = car(1, -1, 0, 0, 0, 0);
        CHECK(vm::has_single_forward_gear(s));
        CHECK(!vm::plausible(s)); // count 1 is recognised but never clamped
    }

    TEST("single gear: two forward gears with no reverse is not single gear");
    {
        vm::Snapshot s = car(2, -1, 0, 1, 1, 1);
        CHECK(!vm::has_single_forward_gear(s));
    }

    TEST("single gear: unreadable/malformed snapshots are rejected");
    {
        vm::Snapshot empty;
        CHECK(!vm::has_single_forward_gear(empty));
        vm::Snapshot s = car(2, 0, 0, 1, 1, 1);
        s.first = 5;
        CHECK(!vm::has_single_forward_gear(s));
        s = car(2, 0, 0, 1, 1, 1);
        s.ratios_ok = false;
        CHECK(!vm::has_single_forward_gear(s));
    }
}

void test_over_rev()
{
    TEST("over-rev: a downshift that stays under the redline is allowed");
    {
        vm::Snapshot s = car(7, 0, 0, 6, 4, 4);
        s.engine_speed = 300.0f; // ~2865 rpm in 4th
        // to 3rd: 300 * 1.75 / 1.35 = 388.9 rad/s = 3714 rpm, under 6000
        CHECK(!vm::over_revs(s, 3, 115.0f));
    }

    TEST("over-rev: a downshift past 115% of the redline is refused");
    {
        vm::Snapshot s = car(7, 0, 0, 6, 3, 3);
        s.engine_speed = 600.0f; // ~5730 rpm in 3rd, near the limiter
        // to 2nd: 600 * 2.4 / 1.75 = 823 rad/s = 7857 rpm, way over
        CHECK(vm::over_revs(s, 2, 115.0f));
    }

    TEST("over-rev: exactly 115% is not over");
    {
        vm::Snapshot s = car(7, 0, 0, 6, 2, 2);
        // 2nd -> 1st: ratio 3.6 / 2.4 = 1.5; pick revs so after == 1.15*top
        s.engine_speed = (s.top * 1.15f) * (s.ratios[2] / s.ratios[1]);
        CHECK(!vm::over_revs(s, 1, 115.0f));
        s.engine_speed *= 1.01f;
        CHECK(vm::over_revs(s, 1, 115.0f));
    }

    TEST("over-rev: no ratio means no claim");
    {
        vm::Snapshot s = car();
        s.engine_speed = 0.0f;
        CHECK(!vm::over_revs(s, 3, 115.0f));
        s.engine_speed = 300.0f;
        CHECK(!vm::over_revs(s, 99, 115.0f));
    }

    TEST("rpm conversion");
    NEAR(vm::rpm_from_rads(628.3185f), 6000.0f, 0.5f);
}

void test_selector()
{
    TEST("selector: starts automatic, ignores shifts");
    {
        vm::Selector sel;
        vm::Snapshot s = car();
        CHECK(!sel.has_selection());
        CHECK(!sel.up(s).changed);
        CHECK(!sel.down(s).changed);
        CHECK(sel.applied(s) == vm::kNoGear);
    }

    TEST("selector: entering manual takes the gear in the box");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 3, 3);
        sel.set_mode(vm::Mode::Manual, s);
        CHECK(sel.selected() == 3);
        CHECK(sel.applied(s) == 3);
    }

    TEST("selector: entering manual in reverse starts in first");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 0, 0);
        sel.set_mode(vm::Mode::Manual, s);
        CHECK(sel.selected() == 1);
        CHECK(sel.applied(s) == 1);
    }

    TEST("selector: up and down through the box");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 2, 2);
        sel.set_mode(vm::Mode::Manual, s);
        auto up = sel.up(s);
        CHECK(up.changed);
        CHECK(up.gear == 3);
        CHECK(up.outcome == vm::ShiftOutcome::Ok);
        auto down = sel.down(s);
        CHECK(down.changed);
        CHECK(down.gear == 2);
    }

    TEST("selector: the top gear is the top");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 6, 6);
        sel.set_mode(vm::Mode::Manual, s);
        auto result = sel.up(s);
        CHECK(!result.changed);
        CHECK(result.outcome == vm::ShiftOutcome::RefusedTop);
    }

    TEST("selector: a mission cap wins");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 4, 4);
        sel.set_mode(vm::Mode::Manual, s);
        vm::Snapshot capped = car(7, 0, 0, 3, 3, 3);
        CHECK(sel.applied(capped) == 3);
        auto result = sel.up(capped);
        CHECK(!result.changed);
        CHECK(result.outcome == vm::ShiftOutcome::RefusedTop);
    }

    TEST("selector: a lowered cap pulls the selection down with it");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 5, 5);
        sel.set_mode(vm::Mode::Manual, s);
        vm::Snapshot capped = car(7, 0, 0, 3, 3, 3);
        sel.adopt_if_needed(capped);
        CHECK(sel.selected() == 3);
        CHECK(sel.applied(capped) == 3);
    }

    TEST("selector: down in the lowest forward gear does nothing (reverse is the game's)");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 1, 1);
        sel.set_mode(vm::Mode::Manual, s);
        auto result = sel.down(s);
        CHECK(!result.changed);
        CHECK(result.gear == 1);
        CHECK(result.outcome == vm::ShiftOutcome::None);
        CHECK(sel.applied(s) == 1);
    }

    TEST("selector: downshifts are left to the game's own limiter");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 2, 2);
        s.engine_speed = 620.0f; // near the limiter in 2nd
        sel.set_mode(vm::Mode::Manual, s);
        auto result = sel.down(s);
        CHECK(result.changed);
        CHECK(result.gear == 1);
        CHECK(result.outcome == vm::ShiftOutcome::Ok);
    }

    TEST("selector: back to automatic forgets the gear");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 3, 3);
        sel.set_mode(vm::Mode::Manual, s);
        sel.set_mode(vm::Mode::Auto, s);
        CHECK(!sel.has_selection());
        CHECK(sel.applied(s) == vm::kNoGear);
    }

    TEST("selector: adoption happens once the box is known");
    {
        vm::Selector sel;
        vm::Snapshot empty;
        sel.set_mode(vm::Mode::Manual, empty);
        CHECK(!sel.has_selection());
        vm::Snapshot s = car(7, 0, 0, 6, 4, 4);
        sel.adopt_if_needed(s);
        CHECK(sel.selected() == 4);
    }

    TEST("selector: changing cars resets to the lowest forward gear");
    {
        vm::Selector sel;
        vm::Snapshot old_car = car(7, 0, 0, 6, 5, 5);
        sel.set_mode(vm::Mode::Manual, old_car);
        CHECK(sel.selected() == 5);
        vm::Snapshot new_car = car(7, 0, 0, 6, 3, 3);
        sel.clear_selection();
        sel.reset_to_first(new_car);
        CHECK(sel.selected() == 1);
        CHECK(sel.applied(new_car) == 1);
    }

    TEST("selector: changing cars respects a mission cap");
    {
        vm::Selector sel;
        vm::Snapshot capped = car(7, 0, 2, 4, 3, 3);
        sel.set_mode(vm::Mode::Manual, capped);
        CHECK(sel.selected() == 3);
        sel.reset_to_first(capped);
        CHECK(sel.selected() == 2);
    }

    TEST("selector: changing cars only resets in manual");
    {
        vm::Selector sel;
        vm::Snapshot s = car(7, 0, 0, 6, 3, 3);
        sel.reset_to_first(s);
        CHECK(!sel.has_selection());
        CHECK(sel.applied(s) == vm::kNoGear);
    }
}

void test_stop_tracker()
{
    TEST("stop tracker: a moving car slowing to near-stop triggers once while braking");
    {
        vm::StopTracker tracker;
        CHECK(!tracker.update(5.0f));
        CHECK(!tracker.update(0.3f)); // between roll and re-arm: no trigger
        CHECK(tracker.update(0.2f));
        CHECK(!tracker.update(0.0f));
    }

    TEST("stop tracker: does not trigger without braking, triggers once braking at a crawl");
    {
        vm::StopTracker tracker;
        CHECK(!tracker.update(5.0f, vm::kRollToFirstSpeedMps, vm::kMovingSpeedMps, false));
        CHECK(!tracker.update(0.2f, vm::kRollToFirstSpeedMps, vm::kMovingSpeedMps, false));
        CHECK(tracker.update(0.2f, vm::kRollToFirstSpeedMps, vm::kMovingSpeedMps, true));
        CHECK(!tracker.update(0.1f, vm::kRollToFirstSpeedMps, vm::kMovingSpeedMps, true));
    }

    TEST("stop tracker: a car already stopped/near-stopped does not trigger");
    {
        vm::StopTracker tracker;
        CHECK(!tracker.update(0.0f));
        CHECK(!tracker.update(0.2f));
        CHECK(!tracker.update(0.0f));
    }

    TEST("stop tracker: no trigger below the moving threshold");
    {
        vm::StopTracker tracker;
        CHECK(!tracker.update(0.3f));
        CHECK(!tracker.update(0.0f));
    }

    TEST("stop tracker: re-arms after driving again");
    {
        vm::StopTracker tracker;
        CHECK(!tracker.update(0.6f));
        CHECK(tracker.update(0.2f));
        CHECK(!tracker.update(0.0f));
        CHECK(!tracker.update(0.6f));
        CHECK(tracker.update(0.1f));
    }

    TEST("stop tracker: reset clears the moving state");
    {
        vm::StopTracker tracker;
        CHECK(!tracker.update(5.0f));
        tracker.reset();
        CHECK(!tracker.update(0.1f));
    }

    TEST("stop tracker: NaN is ignored");
    {
        vm::StopTracker tracker;
        CHECK(!tracker.update(5.0f));
        const float nan = std::numeric_limits<float>::quiet_NaN();
        CHECK(!tracker.update(nan));
        CHECK(tracker.update(0.1f));
    }

    TEST("stop tracker: custom roll and re-arm speeds are respected");
    {
        vm::StopTracker tracker;
        const float roll = 0.67f;   // 1.5 mph
        const float moving = 1.34f; // 3.0 mph
        CHECK(!tracker.update(2.0f, roll, moving));
        CHECK(!tracker.update(1.0f, roll, moving)); // between: no trigger
        CHECK(tracker.update(0.5f, roll, moving));
        CHECK(!tracker.update(0.2f, roll, moving));
    }

    TEST("stop tracker: invalid speed thresholds do not trigger");
    {
        vm::StopTracker tracker;
        CHECK(!tracker.update(5.0f, 2.0f, 2.0f)); // moving must exceed roll
        CHECK(!tracker.update(5.0f, 0.0f, 3.0f)); // roll must be positive
        CHECK(!tracker.update(0.0f, 2.0f, 3.0f));
    }
}

void test_braking_for_roll()
{
    TEST("roll brake: LT above threshold with low throttle triggers");
    {
        CHECK(vm::braking_for_roll(0.8f, true, 0.0f));
        CHECK(vm::braking_for_roll(1.0f, true, 0.25f));
        CHECK(!vm::braking_for_roll(0.75f, true, 0.0f)); // must exceed threshold
        CHECK(!vm::braking_for_roll(0.8f, false, 0.0f)); // stale/no pad input
        CHECK(!vm::braking_for_roll(0.8f, true, 0.3f));  // throttle too high
    }

    TEST("roll brake: thresholds are tunable");
    {
        CHECK(vm::braking_for_roll(0.55f, true, 0.1f, 0.5f, 0.25f));
        CHECK(!vm::braking_for_roll(0.45f, true, 0.1f, 0.5f, 0.25f));
        CHECK(vm::braking_for_roll(0.9f, true, 0.4f, 0.5f, 0.5f));
        CHECK(!vm::braking_for_roll(1.0f, true, 0.0f, 1.0f, 0.25f)); // 100% LT disables
    }
}

void test_identity()
{
    const vm::IdentityInputs in_car{true, true, 0.6f};
    const vm::IdentityCall player{0.55f, 2, 2, 300.0f, 628.3f};

    TEST("identify: a partly pressed trigger that matches adopts");
    {
        auto d = vm::identify(false, in_car, player);
        CHECK(d.is_player);
        CHECK(d.strong);
        CHECK(!d.drop);
    }

    TEST("identify: the same car keeps its place");
    {
        auto d = vm::identify(true, in_car, player);
        CHECK(d.is_player);
        CHECK(!d.drop);
    }

    TEST("identify: full throttle is not evidence");
    {
        const vm::IdentityInputs floored{true, true, 1.0f};
        const vm::IdentityCall call{1.0f, 2, 2, 300.0f, 628.3f};
        auto d = vm::identify(false, floored, call);
        CHECK(!d.is_player);
        CHECK(!d.strong);
    }

    TEST("identify: a traffic throttle drops the candidate");
    {
        const vm::IdentityCall traffic{0.0f, 2, 2, 300.0f, 628.3f};
        auto d = vm::identify(true, in_car, traffic);
        CHECK(!d.is_player);
        CHECK(d.drop);
    }

    TEST("identify: the game holding the throttle shut is not a disagreement");
    {
        const vm::IdentityCall shifting{0.0f, 3, 4, 300.0f, 628.3f};
        auto d = vm::identify(true, in_car, shifting);
        CHECK(d.is_player);
        CHECK(!d.drop);
        CHECK(d.held_shut);
    }

    TEST("identify: at the limiter is not a disagreement");
    {
        vm::IdentityCall limiter{0.0f, 2, 2, 620.0f, 628.3f};
        auto d = vm::identify(true, in_car, limiter);
        CHECK(d.is_player);
        CHECK(!d.drop);
        CHECK(d.held_shut);
    }

    TEST("identify: on foot drops everything");
    {
        const vm::IdentityInputs on_foot{false, true, 0.6f};
        auto d = vm::identify(true, on_foot, player);
        CHECK(d.drop);
        CHECK(!d.is_player);
    }

    TEST("identify: no pad reading keeps the candidate");
    {
        const vm::IdentityInputs unknown{true, false, 0.0f};
        auto d = vm::identify(true, unknown, player);
        CHECK(d.is_player);
        CHECK(!d.drop);
        auto fresh = vm::identify(false, unknown, player);
        CHECK(!fresh.is_player); // cannot adopt without a reading
    }

    TEST("identify: within the tolerance counts as a match");
    {
        const vm::IdentityInputs in{true, true, 0.60f};
        const vm::IdentityCall call{0.70f, 2, 2, 300.0f, 628.3f};
        CHECK(vm::identify(false, in, call).is_player);
        const vm::IdentityCall off{0.71f, 2, 2, 300.0f, 628.3f};
        CHECK(!vm::identify(false, in, off).is_player);
    }
}

void test_finder()
{
    TEST("finder: a partly pressed trigger adopts the player, not an AI car");
    {
        vm::Finder finder;
        bool player = false;
        for (int i = 0; i < vm::Finder::needed; ++i) {
            const std::uint64_t tick = static_cast<std::uint64_t>(i + 1);
            const float rt = 0.4f;
            player = finder.see(0x1000, rt - 0.03f, rt, true, false, tick);
            CHECK(!finder.see(0x2000, 1.0f, rt, true, false, tick));
        }
        CHECK(player);
        CHECK(finder.player == 0x1000);
    }

    TEST("finder: a throttle disagreement does not drop a found player");
    {
        vm::Finder finder;
        std::uint64_t tick = 0;
        for (int i = 0; i < vm::Finder::needed; ++i) {
            ++tick;
            (void)finder.see(0x1000, 0.4f, 0.4f, true, false, tick);
        }
        CHECK(finder.player == 0x1000);
        for (int i = 0; i < 50; ++i) {
            ++tick;
            (void)finder.see(0x1000, 1.0f, 0.4f, true, false, tick);
        }
        CHECK(finder.player == 0x1000);
    }

    TEST("finder: a sustained disagreement forgets the car");
    {
        vm::Finder finder;
        std::uint64_t tick = 0;
        for (int i = 0; i < vm::Finder::needed; ++i) {
            ++tick;
            (void)finder.see(0x1000, 0.4f, 0.4f, true, false, tick);
        }
        CHECK(finder.player == 0x1000);
        for (int i = 0; i < vm::Finder::bad_ticks; ++i) {
            ++tick;
            (void)finder.see(0x1000, 1.0f, 0.4f, true, false, tick);
        }
        CHECK(finder.player == 0);
    }

    TEST("finder: full throttle and released still find the player");
    {
        vm::Finder finder;
        std::uint64_t tick = 0;
        const auto one = [&](float rt, float mine, float other) {
            ++tick;
            const bool player = finder.see(0x1000, mine, rt, true, false, tick);
            const bool parked = finder.see(0x2000, 0.0f, rt, true, false, tick);
            const bool ai = finder.see(0x3000, other, rt, true, false, tick);
            return std::array<bool, 3>{player, parked, ai};
        };
        for (int i = 0; i < 10; ++i)
            (void)one(1.0f, 1.0f, 1.0f);
        for (int i = 0; i < 30; ++i)
            (void)one(0.0f, 0.0f, 1.0f);
        const auto found = one(0.0f, 0.0f, 1.0f);
        CHECK(found[0]);
        CHECK(!found[1]);
        CHECK(!found[2]);

        // A red light: everyone at rest for a long time; still the player.
        for (int i = 0; i < 200; ++i)
            (void)one(0.0f, 0.0f, 0.0f);
        const auto still = one(1.0f, 1.0f, 0.0f);
        CHECK(still[0]);
        CHECK(!still[1]);
        CHECK(!still[2]);
    }

    TEST("finder: a shift or the limiter shutting the throttle keeps the player");
    {
        vm::Finder finder;
        std::uint64_t tick = 0;
        for (int i = 0; i < vm::Finder::needed; ++i) {
            ++tick;
            (void)finder.see(0x1000, 0.5f, 0.5f, true, false, tick);
        }
        CHECK(finder.player == 0x1000);
        for (int i = 0; i < 50; ++i) {
            ++tick;
            CHECK(finder.see(0x1000, 0.0f, 1.0f, true, true, tick));
            CHECK(!finder.see(0x2000, 1.0f, 1.0f, true, true, tick));
        }
        for (int i = 0; i < 50; ++i) {
            ++tick;
            CHECK(finder.see(0x1000, 1.0f, 1.0f, true, false, tick));
            CHECK(!finder.see(0x2000, 1.0f, 1.0f, true, false, tick));
        }
    }

    TEST("finder: no pad reading keeps the player but does not adopt");
    {
        vm::Finder finder;
        CHECK(!finder.see(0x1000, 0.0f, 0.0f, false, false, 1));
        for (int i = 0; i < vm::Finder::needed; ++i)
            (void)finder.see(0x1000, 0.5f, 0.5f, true, false,
                             static_cast<std::uint64_t>(i + 2));
        CHECK(finder.player == 0x1000);
        CHECK(finder.see(0x1000, 0.0f, 0.0f, false, false, 100));
    }
}

struct FakeGearbox {
    alignas(8) std::uint8_t bytes[0x100] = {};
    float ratios[8] = {-3.2f, 3.6f, 2.4f, 1.75f, 1.35f, 1.10f, 0.92f, 0.0f};

    FakeGearbox()
    {
        std::uintptr_t handling = 0x1000;
        std::uintptr_t table = reinterpret_cast<std::uintptr_t>(ratios);
        std::memcpy(bytes + vm::GearboxLayout::handling, &handling, sizeof handling);
        std::memcpy(bytes + vm::GearboxLayout::ratios, &table, sizeof table);
        set(vm::GearboxLayout::engaged, 2);
        set(vm::GearboxLayout::wanted, 2);
        set(vm::GearboxLayout::count, 7);
        set(vm::GearboxLayout::min_gear, 0);
        set(vm::GearboxLayout::max_gear, 6);
        set(vm::GearboxLayout::limiter, 6);
        set(vm::GearboxLayout::reverse, 0);
        set(vm::GearboxLayout::first, 1);
        const float engine = 300.0f;
        std::memcpy(bytes + vm::GearboxLayout::engine_speed, &engine, sizeof engine);
    }

    void set(std::uintptr_t offset, int value)
    {
        std::memcpy(bytes + offset, &value, sizeof value);
    }
    int get(std::uintptr_t offset) const
    {
        int value = 0;
        std::memcpy(&value, bytes + offset, sizeof value);
        return value;
    }
};

void test_gearbox_memory()
{
    TEST("gearbox: the snapshot reads the documented layout");
    {
        FakeGearbox box;
        const vm::Snapshot s = vm::read_snapshot(box.bytes, 300.0f, 628.3f);
        CHECK(vm::plausible(s));
        CHECK(s.count == 7);
        CHECK(s.min_gear == 0);
        CHECK(s.max_gear == 6);
        CHECK(s.engaged == 2);
        CHECK(s.wanted == 2);
        CHECK(s.reverse == 0);
        CHECK(s.first == 1);
        NEAR(s.ratio_engaged, 2.4f, 0.0001f);
        NEAR(s.engine_speed, 300.0f, 0.0001f);
    }

    TEST("gearbox: a null pointer is not a gearbox");
    {
        const vm::Snapshot s = vm::read_snapshot(nullptr, 0.0f, 0.0f);
        CHECK(!s.readable);
        CHECK(!vm::plausible(s));
    }

    TEST("gearbox: holding a gear writes both limits and only them");
    {
        FakeGearbox box;
        const vm::Snapshot s = vm::read_snapshot(box.bytes, 300.0f, 628.3f);
        CHECK(vm::plausible(s));

        std::uint8_t before[sizeof box.bytes];
        std::memcpy(before, box.bytes, sizeof before);

        const vm::SavedRange saved = vm::hold_gear(box.bytes, 4, 4);
        CHECK(box.get(vm::GearboxLayout::min_gear) == 4);
        CHECK(box.get(vm::GearboxLayout::max_gear) == 4);
        CHECK(saved.min_gear == 0);
        CHECK(saved.max_gear == 6);

        vm::release_gear(box.bytes, saved);
        CHECK(std::memcmp(before, box.bytes, sizeof before) == 0);
    }

    TEST("gearbox: what the game's own update would see is the held gear");
    {
        FakeGearbox box;
        const vm::SavedRange saved = vm::hold_gear(box.bytes, 5, 5);

        // A stand-in for the update's own clamp.
        const int wanted = 1;
        const int lo = box.get(vm::GearboxLayout::min_gear);
        const int hi = box.get(vm::GearboxLayout::max_gear);
        CHECK(vm::clamp_gear(wanted, lo, hi) == 5);

        vm::release_gear(box.bytes, saved);
        CHECK(vm::clamp_gear(wanted, box.get(vm::GearboxLayout::min_gear),
                             box.get(vm::GearboxLayout::max_gear)) == 1);
    }
}

void test_json()
{
    using namespace vm::jsonlite;
    const std::string_view payload =
        R"({"throttle":0.42,"shift":"down","manual":true,"enabled":false,"extra":[1,2]})";

    TEST("json: numbers");
    {
        double value = 0.0;
        CHECK(get_number(payload, "throttle", value));
        NEAR(static_cast<float>(value), 0.42f, 0.0001f);
    }

    TEST("json: strings");
    {
        std::string_view text;
        CHECK(get_string(payload, "shift", text));
        CHECK(text == "down");
    }

    TEST("json: booleans");
    {
        bool flag = true;
        CHECK(get_bool(payload, "manual", flag));
        CHECK(flag);
        CHECK(get_bool(payload, "enabled", flag));
        CHECK(!flag);
    }

    TEST("json: a missing key");
    {
        double value = 0.0;
        CHECK(!get_number(payload, "nope", value));
        bool flag = false;
        CHECK(!get_bool(payload, "throttle", flag));
    }

    TEST("json: a value that looks like a key");
    {
        const std::string_view tricky = R"({"note":"throttle","throttle":0.9})";
        double value = 0.0;
        CHECK(get_number(tricky, "throttle", value));
        NEAR(static_cast<float>(value), 0.9f, 0.0001f);
    }

    TEST("json: whitespace and an empty object");
    {
        double value = 0.0;
        CHECK(get_number("  {  \"a\" : 1.5  }  ", "a", value));
        NEAR(static_cast<float>(value), 1.5f, 0.0001f);
        CHECK(!get_number("{}", "a", value));
    }

    TEST("json: malformed input is not trusted");
    {
        double value = 0.0;
        CHECK(!get_number("{\"a\":}", "a", value));
        CHECK(!get_number("{\"a\" 1}", "a", value));
        CHECK(!get_number("not json", "a", value));
        CHECK(!get_number("{\"a\":1e999}", "a", value));
    }
}

} // namespace

int main()
{
    test_plausible();
    test_clamp_and_lowest();
    test_over_rev();
    test_selector();
    test_stop_tracker();
    test_braking_for_roll();
    test_identity();
    test_finder();
    test_gearbox_memory();
    test_json();

    std::printf("%d checks, %d failed\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
