#pragma once

/* Pure gear-selection logic. No game, no Windows, no VISE: everything here is a
 * function of the gearbox snapshot the plugin read and the driver's request, so
 * it can be tested on any host.
 *
 * The model is the reference's: the mod never models a clutch or a shift time.
 * It chooses the gear the driver wants, and the game's own update shifts into it
 * using its clutch, timers, torque cut and limiter.
 */

#include <cmath>
#include <cstdint>

namespace vm {

inline constexpr int kMaxGears = 24;
inline constexpr int kNoGear = -1;

// A trigger has to be partly pressed before it identifies a car: at rest and at
// full throttle, traffic matches the pad too.
inline constexpr float kThrottleTolerance = 0.10f;
inline constexpr float kPartThrottleLow = 0.05f;
inline constexpr float kPartThrottleHigh = 0.95f;

// Revs this close to the top mean the game is holding the throttle shut itself.
inline constexpr float kLimiterShare = 0.95f;

// Seconds of physics steps after which a gearbox we stopped seeing is forgotten.
inline constexpr int kStaleTicks = 90;

// Reverse is only selectable with the car all but stopped.
inline constexpr float kReverseMaxSpeedMps = 2.0f;

inline constexpr float kRadToRpm = 9.549296585513721f;

inline float rpm_from_rads(float rads) noexcept { return rads * kRadToRpm; }

// ---------------------------------------------------------------------------
// Snapshot of one gearbox, as read at the entry of the game's gearbox update.
// ---------------------------------------------------------------------------
struct Snapshot {
    bool readable = false;
    bool handling_ok = false;
    bool ratios_ok = false;

    int count = 0;
    int min_gear = 0;
    int max_gear = 0;
    int engaged = 0;
    int wanted = 0;
    int limiter = 0;
    int reverse = kNoGear;
    int first = 0;

    float ratio_engaged = 0.0f;
    float engine_speed = 0.0f; // rad/s
    float top = 0.0f;          // engine top speed, rad/s
    float ratios[kMaxGears] = {};

    bool is_valid_gear(int gear) const noexcept { return gear >= 0 && gear < count; }
};

// A snapshot is only trusted if it looks like a real car gearbox. A wrong offset
// on another build must never be written to, so the check is deliberately
// strict and cheap.
inline bool plausible(const Snapshot &s) noexcept
{
    if (!s.readable || !s.handling_ok || !s.ratios_ok)
        return false;
    if (s.count < 2 || s.count > kMaxGears)
        return false;
    if (s.min_gear < 0 || s.max_gear < s.min_gear || s.max_gear >= s.count)
        return false;
    if (!s.is_valid_gear(s.engaged) || !s.is_valid_gear(s.wanted))
        return false;
    if (s.reverse != kNoGear && !s.is_valid_gear(s.reverse))
        return false;
    if (!std::isfinite(s.ratio_engaged))
        return false;
    const float magnitude = std::fabs(s.ratio_engaged);
    if (magnitude < 0.01f || magnitude > 30.0f)
        return false;
    if (!std::isfinite(s.top) || s.top <= 0.0f || s.top > 4000.0f)
        return false;
    if (!std::isfinite(s.engine_speed) || s.engine_speed < 0.0f ||
        s.engine_speed > 4000.0f)
        return false;
    for (int i = 0; i < s.count; ++i) {
        if (!std::isfinite(s.ratios[i]) || std::fabs(s.ratios[i]) > 30.0f)
            return false;
    }
    return true;
}

// Lowest forward gear: reverse + 1 when there is a reverse, else the lowest
// allowed gear. `first` is not trusted for this; the clamp fields are.
inline int lowest_forward(const Snapshot &s) noexcept
{
    if (s.reverse != kNoGear && s.reverse + 1 > s.min_gear)
        return s.reverse + 1;
    return s.min_gear;
}

inline float ratio_of(const Snapshot &s, int gear) noexcept
{
    if (!s.is_valid_gear(gear))
        return 0.0f;
    return s.ratios[gear];
}

inline int clamp_gear(int gear, int lo, int hi) noexcept
{
    if (hi < lo)
        return lo;
    if (gear < lo)
        return lo;
    if (gear > hi)
        return hi;
    return gear;
}

// Would dropping into `target` take the engine past `percent` of the redline?
// Revs after a shift scale with the ratio.
inline bool over_revs(const Snapshot &s, int target, float percent) noexcept
{
    const float now = ratio_of(s, s.engaged);
    const float next = ratio_of(s, target);
    if (!(s.top > 0.0f) || !(s.engine_speed > 0.0f))
        return false;
    if (!(now != 0.0f) || !(next != 0.0f))
        return false;
    const float after = s.engine_speed * std::fabs(next) / std::fabs(now);
    return after > s.top * (percent / 100.0f);
}

// ---------------------------------------------------------------------------
// Mode and selected gear
// ---------------------------------------------------------------------------
enum class Mode : int { Auto = 0, Manual = 1 };

enum class ShiftOutcome {
    None = 0,
    Ok,
    RefusedTop,
    RefusedOverRev,
    RefusedReverseSpeed,
    RefusedNoReverse,
    RefusedLimit,
};

struct ShiftResult {
    bool changed = false;
    int gear = kNoGear; // the selected gear after the request
    ShiftOutcome outcome = ShiftOutcome::None;
};

class Selector {
  public:
    void reset() noexcept
    {
        mode_ = Mode::Auto;
        selected_ = kNoGear;
    }

    // Forget the held gear but keep the mode: getting out of a car does not
    // change whether the player drives manual.
    void clear_selection() noexcept { selected_ = kNoGear; }

    Mode mode() const noexcept { return mode_; }
    int selected() const noexcept { return selected_; }
    bool has_selection() const noexcept { return selected_ != kNoGear; }

    // Switching to manual takes the gear that is in the box right now. Switching
    // to automatic forgets the selection, so going back to manual adopts again.
    void set_mode(Mode mode, const Snapshot &s) noexcept
    {
        mode_ = mode;
        if (mode_ == Mode::Auto) {
            selected_ = kNoGear;
            return;
        }
        if (selected_ == kNoGear && plausible(s))
            selected_ = clamp_gear(s.engaged, s.min_gear, s.max_gear);
    }

    // The game may have allowed a different range since we last looked (a mission
    // cap, a script). Follow the range when the held gear is no longer inside it,
    // so the HUD and the held gear never disagree with what the game permits.
    void adopt_if_needed(const Snapshot &s) noexcept
    {
        if (mode_ != Mode::Manual || !plausible(s))
            return;
        if (selected_ == kNoGear) {
            selected_ = clamp_gear(s.engaged, s.min_gear, s.max_gear);
            return;
        }
        if (selected_ < s.min_gear || selected_ > s.max_gear)
            selected_ = clamp_gear(selected_, s.min_gear, s.max_gear);
    }

    ShiftResult up(const Snapshot &s) noexcept
    {
        ShiftResult result;
        if (mode_ != Mode::Manual || selected_ == kNoGear || !plausible(s))
            return result;

        const int low = lowest_forward(s);
        const int next = selected_ < low ? low : selected_ + 1;
        result.gear = selected_;
        if (next > s.max_gear) {
            result.outcome = ShiftOutcome::RefusedTop;
            return result;
        }
        selected_ = next;
        result.changed = true;
        result.gear = selected_;
        result.outcome = ShiftOutcome::Ok;
        return result;
    }

    ShiftResult down(const Snapshot &s, float speed_mps, bool reverse_is_gear,
                     float over_rev_percent) noexcept
    {
        ShiftResult result;
        if (mode_ != Mode::Manual || selected_ == kNoGear || !plausible(s))
            return result;

        const int low = lowest_forward(s);
        result.gear = selected_;

        if (selected_ <= s.reverse && s.reverse != kNoGear) {
            // Already in reverse; there is nothing below it.
            result.outcome = ShiftOutcome::None;
            return result;
        }

        if (selected_ > low) {
            const int target = selected_ - 1;
            if (over_revs(s, target, over_rev_percent)) {
                result.outcome = ShiftOutcome::RefusedOverRev;
                return result;
            }
            if (target < s.min_gear) {
                result.outcome = ShiftOutcome::RefusedLimit;
                return result;
            }
            selected_ = target;
            result.changed = true;
            result.gear = selected_;
            result.outcome = ShiftOutcome::Ok;
            return result;
        }

        // In the lowest forward gear: reverse is the next one down.
        if (!reverse_is_gear) {
            // The game keeps its own reverse path (stopping in 1st and holding the
            // brake); the mod does not select it, and a tap here is not an error.
            result.outcome = ShiftOutcome::None;
            return result;
        }
        if (s.reverse == kNoGear) {
            result.outcome = ShiftOutcome::RefusedNoReverse;
            return result;
        }
        if (speed_mps > kReverseMaxSpeedMps) {
            result.outcome = ShiftOutcome::RefusedReverseSpeed;
            return result;
        }
        if (s.reverse < s.min_gear) {
            result.outcome = ShiftOutcome::RefusedLimit;
            return result;
        }
        selected_ = s.reverse;
        result.changed = true;
        result.gear = selected_;
        result.outcome = ShiftOutcome::Ok;
        return result;
    }

    // The gear the plugin should hold this physics step.
    int applied(const Snapshot &s) const noexcept
    {
        if (mode_ != Mode::Manual || selected_ == kNoGear)
            return kNoGear;
        return clamp_gear(selected_, s.min_gear, s.max_gear);
    }

  private:
    Mode mode_ = Mode::Auto;
    int selected_ = kNoGear;
};

// ---------------------------------------------------------------------------
// Which gearbox is the player's
// ---------------------------------------------------------------------------
struct IdentityInputs {
    bool in_vehicle = false;
    bool throttle_known = false;
    float driver_throttle = 0.0f; // 0..1 from the pad
};

struct IdentityCall {
    float throttle = 0.0f; // xmm1 of the update
    int engaged = 0;
    int wanted = 0;
    float engine_speed = 0.0f;
    float top = 0.0f;
};

struct IdentityDecision {
    bool is_player = false; // this call is the player's gearbox
    bool drop = false;      // forget the current candidate
    bool strong = false;    // the throttle matches a partly pressed trigger
    bool disagree = false;  // the throttle says this is not the driver
    bool held_shut = false; // the game is holding the throttle itself
};

inline IdentityDecision identify(bool is_candidate, const IdentityInputs &in,
                                 const IdentityCall &call,
                                 float tolerance = kThrottleTolerance) noexcept
{
    IdentityDecision out;
    if (!in.in_vehicle) {
        out.drop = true;
        return out;
    }

    out.held_shut = call.engaged != call.wanted ||
                    (call.top > 0.0f && call.engine_speed >= kLimiterShare * call.top);

    if (in.throttle_known) {
        const float diff = std::fabs(call.throttle - in.driver_throttle);
        const bool part = in.driver_throttle > kPartThrottleLow &&
                          in.driver_throttle < kPartThrottleHigh;
        out.strong = part && diff <= tolerance;
        out.disagree = diff > tolerance && !out.held_shut;
    }

    if (is_candidate) {
        if (out.disagree) {
            out.drop = true;
            return out;
        }
        out.is_player = true;
        return out;
    }

    if (out.strong) {
        out.is_player = true;
        return out;
    }
    return out;
}

} // namespace vm
