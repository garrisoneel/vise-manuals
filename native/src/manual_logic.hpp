#pragma once

/* Pure gear-selection logic. No game, no Windows, no VISE: everything here is a
 * function of the gearbox snapshot the plugin read and the driver's request, so
 * it can be tested on any host.
 *
 * The model is the reference's: the mod never models a clutch or a shift time.
 * It chooses the gear the driver wants, and the game's own update shifts into it
 * using its clutch, timers, torque cut and limiter.
 */

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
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

// Holding 2nd/3rd in manual keeps the engine coupled at low speed and in most
// cars prevents reaching an exact 0 m/s stop. Once a car that has been moving
// above kMovingSpeedMps slows to <= kRollToFirstSpeedMps while the driver is
// braking (LT held without meaningful throttle), roll the selection back to the
// lowest forward gear; 1st then handles the actual stop and the game's own
// brake-to-reverse path (LT in 1st). The hysteresis also stops the roll from
// fighting an upshift while stationary/creeping.
inline constexpr float kRollToFirstSpeedMps = 0.22352f; // 0.5 mph (default)
inline constexpr float kMovingSpeedMps = 0.44704f;      // 1.0 mph (default)

// Near-stop roll brake gate: the driver must be on the brake (LT) without
// meaningful throttle (RT), so coasting or accelerating at low speed never
// drops the selection to 1st.
inline constexpr float kBrakeThreshold = 0.75f;     // LT fraction (default)
inline constexpr float kBrakeThrottleMax = 0.25f;   // RT fraction (default)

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
    float throttle = 0.0f;     // the gearbox's own smoothed throttle, 0..1
    float engine_speed = 0.0f; // rad/s
    float top = 0.0f;          // engine top speed, rad/s
    float ratios[kMaxGears] = {};

    bool is_valid_gear(int gear) const noexcept { return gear >= 0 && gear < count; }
};

// A snapshot is only trusted if it looks like a real car gearbox. A wrong offset
// on another build must never be written to, so the check is deliberately
// strict and cheap.
// The write guard: the reference's `sane` checks, plus a readable ratio table.
// `wanted`, the handling pointer and the engine/ratio values are not part of
// it. They can be sentinels or zero while the game is between gears or a car is
// starting, and rejecting the box for them left real cars unheld.
inline bool plausible(const Snapshot &s) noexcept
{
    if (!s.readable || !s.ratios_ok)
        return false;
    if (s.count < 2 || s.count > kMaxGears)
        return false;
    if (s.min_gear < 0 || s.max_gear < s.min_gear || s.max_gear >= s.count)
        return false;
    if (!s.is_valid_gear(s.engaged))
        return false;
    if (!s.is_valid_gear(s.first))
        return false;
    if (s.reverse != kNoGear && !s.is_valid_gear(s.reverse))
        return false;
    return true;
}

// A car with only one forward gear (count - first <= 1) has nothing to shift:
// treat it as stock automatic (no clamp, no B/X capture, HUD hidden). This is
// intentionally looser than plausible() so a one-gear layout (even count == 1
// with no reverse) can still be recognised as the player's gearbox for that
// decision, even though it is never written to.
inline bool has_single_forward_gear(const Snapshot &s) noexcept
{
    if (!s.readable || !s.ratios_ok)
        return false;
    if (s.count < 1 || s.count > kMaxGears)
        return false;
    if (s.first < 0 || s.first >= s.count)
        return false;
    if (s.reverse != kNoGear && !s.is_valid_gear(s.reverse))
        return false;
    return s.count - s.first <= 1;
}

// Lowest forward gear: reverse + 1 when there is a reverse, else the lowest
// allowed gear. `first` is not trusted for this; the clamp fields are.
inline int lowest_forward(const Snapshot &s) noexcept
{
    int low = (s.reverse != kNoGear) ? s.reverse + 1 : s.first;
    if (low < s.min_gear)
        low = s.min_gear;
    if (low > s.max_gear)
        low = s.max_gear;
    return low;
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

// Manual mode starts from the gear in the box, but never from reverse or a
// neutral index below first: a car at rest is put in its lowest forward gear.
// Reverse is never selected by the mod; the game's own path handles it.
inline int manual_start_gear(const Snapshot &s) noexcept
{
    const int low = lowest_forward(s);
    int gear = s.engaged;
    if (gear < low)
        gear = low;
    return clamp_gear(gear, s.min_gear, s.max_gear);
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
    RefusedTop, // upshift requested at the top allowed gear (only refusal)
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
            selected_ = manual_start_gear(s);
    }

    // A new car starts in its lowest forward gear (normally 1st), never in the
    // gear the old car or the new car's own automatic happened to be in.
    void reset_to_first(const Snapshot &s) noexcept
    {
        if (mode_ != Mode::Manual || !plausible(s))
            return;
        selected_ = lowest_forward(s);
    }

    // The game may have allowed a different range since we last looked (a mission
    // cap, a script). Follow the range when the held gear is no longer inside it,
    // so the HUD and the held gear never disagree with what the game permits.
    void adopt_if_needed(const Snapshot &s) noexcept
    {
        if (mode_ != Mode::Manual || !plausible(s))
            return;
        if (selected_ == kNoGear) {
            selected_ = manual_start_gear(s);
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

    ShiftResult down(const Snapshot &s) noexcept
    {
        ShiftResult result;
        if (mode_ != Mode::Manual || selected_ == kNoGear || !plausible(s))
            return result;

        const int low = lowest_forward(s);
        result.gear = selected_;

        // Reverse is never selected by the mod: the game's own path (stop in 1st
        // and hold LT) stays in charge, so a downshift at the lowest forward gear
        // is not an error and does nothing. `low` is already clamped to
        // [min_gear, max_gear], so any downshift above it lands inside the
        // allowed range: the only shift the mod ever refuses is an upshift at
        // the top allowed gear.
        if (selected_ <= low) {
            result.outcome = ShiftOutcome::None;
            return result;
        }

        selected_ = selected_ - 1;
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

// The near-stop roll's brake condition: LT held past the threshold while RT is
// at or below the throttle limit. Requires live pad input (`inputs_known`) so a
// stale brake value is never used.
inline bool braking_for_roll(float brake, bool inputs_known, float throttle,
                             float brake_threshold = kBrakeThreshold,
                             float throttle_max = kBrakeThrottleMax) noexcept
{
    return inputs_known && brake > brake_threshold && throttle <= throttle_max;
}

// Edge detector for "a moving car is back at near-stop speed while braking".
// update() returns true only on the tick where a car that has been moving
// (> kMovingSpeedMps) is at/below kRollToFirstSpeedMps with `braking` true,
// then re-arms once it moves again. Slowing below the roll speed without
// braking leaves the tracker armed, so pressing the brake at a crawl rolls to
// 1st too.
struct StopTracker {
    bool moving = false;

    bool update(float speed_mps, float roll_speed_mps = kRollToFirstSpeedMps,
                float moving_speed_mps = kMovingSpeedMps, bool braking = true) noexcept
    {
        if (!(speed_mps == speed_mps)) // NaN: no state change
            return false;
        if (!(rolling_speed_valid(roll_speed_mps, moving_speed_mps)))
            return false;
        if (speed_mps > moving_speed_mps) {
            moving = true;
            return false;
        }
        if (speed_mps <= roll_speed_mps && braking) {
            if (moving) {
                moving = false;
                return true;
            }
        }
        return false;
    }

    void reset() noexcept { moving = false; }

  private:
    static bool rolling_speed_valid(float roll, float moving) noexcept
    {
        return roll > 0.0f && moving > roll;
    }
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

// ---------------------------------------------------------------------------
// Scored player finder (the Manual-6 model)
// ---------------------------------------------------------------------------
// The simple `identify` above needs a partly pressed trigger to adopt at all.
// That is too strict in a real session: the player may be at rest, full
// throttle, or the game's smoothed throttle may sit just outside 0.1. This
// finder scores every gearbox over several updates, keeps the player's place
// through a shift or the limiter, and adopts only after enough evidence.
struct FinderCandidate {
    std::uintptr_t address = 0;
    int score = 0;
    std::uint64_t seen = 0;
};

struct Finder {
    static constexpr int needed = 20;
    static constexpr int max_score = needed * 4;
    static constexpr std::size_t max_candidates = 32;
    static constexpr std::uint64_t stale_ticks = 120; // ~2 s at 60 Hz
    static constexpr int bad_ticks = 120;             // sustained disagreement before a re-look

    std::array<FinderCandidate, max_candidates> candidates{};
    std::uintptr_t player = 0;
    int player_bad = 0;

    void reset() noexcept
    {
        candidates.fill(FinderCandidate{});
        player = 0;
        player_bad = 0;
    }

    // `throttle` is the update's xmm1, `rt` the pad's right trigger,
    // `throttle_known` false while no pad reading has arrived, `cut` true
    // while the game itself may hold the throttle shut. Returns whether this
    // gearbox is the player's.
    bool see(std::uintptr_t address, float throttle, float rt, bool throttle_known,
             bool cut, std::uint64_t tick) noexcept
    {
        for (auto &candidate : candidates) {
            if (candidate.address != 0 && tick - candidate.seen > stale_ticks) {
                if (candidate.address == player) {
                    player = 0;
                    player_bad = 0;
                }
                candidate = FinderCandidate{};
            }
        }

        if (!throttle_known)
            return address == player;

        int gain = 0;
        if (rt > kPartThrottleLow && rt < kPartThrottleHigh) {
            gain = std::fabs(throttle - rt) < kThrottleTolerance ? 3 : -1;
        } else if (rt <= kPartThrottleLow) {
            if (throttle < 0.05f)
                gain = 1;
            else if (throttle > 0.3f)
                gain = -1;
        } else {
            gain = throttle > 0.9f ? 1 : -1;
        }
        // A shut throttle under a pressed trigger is the game's doing while it
        // shifts or limits; do not count it against the player.
        if (gain < 0 && cut && throttle < 0.05f)
            gain = 0;

        FinderCandidate *slot = nullptr;
        for (auto &candidate : candidates) {
            if (candidate.address == address) {
                slot = &candidate;
                break;
            }
        }
        if (slot == nullptr) {
            for (auto &candidate : candidates) {
                if (candidate.address == 0) {
                    candidate = FinderCandidate{address, 0, tick};
                    slot = &candidate;
                    break;
                }
            }
        }
        if (slot == nullptr) {
            FinderCandidate *worst = nullptr;
            for (auto &candidate : candidates) {
                if (candidate.address != player &&
                    (worst == nullptr || candidate.score < worst->score))
                    worst = &candidate;
            }
            if (worst == nullptr)
                return address == player;
            *worst = FinderCandidate{address, 0, tick};
            slot = worst;
        }

        slot->seen = tick;
        if (player == address) {
            if (gain < 0)
                ++player_bad;
            else if (gain > 0)
                player_bad = 0;
            if (player_bad >= bad_ticks) {
                player = 0;
                player_bad = 0;
                slot->score = 0;
            }
        }

        const int cost = (player == address) ? 4 : needed;
        if (gain > 0)
            slot->score = std::min(slot->score + gain, max_score);
        else if (gain < 0)
            slot->score = std::max(slot->score - cost, 0);

        // Once the player's gearbox is found, keep it until it is not seen for
        // the stale window or the player leaves the vehicle. A throttle
        // disagreement can be the game smoothing the trigger or holding it shut
        // during a shift; dropping the player there lets the stock automatic
        // take over for a moment and upshift under the driver.
        if (player == 0 && slot->score >= needed) {
            int best = 0;
            for (const auto &candidate : candidates)
                best = std::max(best, candidate.score);
            if (slot->score >= best) {
                player = address;
                player_bad = 0;
            }
        }
        return player == address;
    }
};

} // namespace vm
