#pragma once

/* Reading a gearbox and holding a gear in it.
 *
 * This file is the only place that touches gearbox memory, so the host tests can
 * build a buffer with the documented layout, run the same code the detour runs,
 * and check both the write and the restore.
 */

#include "gearbox.hpp"
#include "manual_logic.hpp"

namespace vm {

inline Snapshot read_snapshot(const void *gearbox, float engine_speed, float top) noexcept
{
    Snapshot snapshot;
    snapshot.engine_speed = engine_speed;
    snapshot.top = top;
    snapshot.readable = gearbox != nullptr;
    if (!snapshot.readable)
        return snapshot;

    snapshot.handling_ok = load_ptr(gearbox, GearboxLayout::handling) != 0;
    const std::uintptr_t ratios = load_ptr(gearbox, GearboxLayout::ratios);
    snapshot.ratios_ok = ratios != 0;

    snapshot.count = load_i32(gearbox, GearboxLayout::count);
    snapshot.min_gear = load_i32(gearbox, GearboxLayout::min_gear);
    snapshot.max_gear = load_i32(gearbox, GearboxLayout::max_gear);
    snapshot.engaged = load_i32(gearbox, GearboxLayout::engaged);
    snapshot.wanted = load_i32(gearbox, GearboxLayout::wanted);
    snapshot.limiter = load_i32(gearbox, GearboxLayout::limiter);
    snapshot.reverse = load_i32(gearbox, GearboxLayout::reverse);
    snapshot.first = load_i32(gearbox, GearboxLayout::first);

    if (snapshot.ratios_ok && snapshot.count >= 2 && snapshot.count <= kMaxGears) {
        for (int index = 0; index < snapshot.count; ++index)
            snapshot.ratios[index] =
                load_ratio(reinterpret_cast<const void *>(ratios), index);
    }
    if (snapshot.engaged >= 0 && snapshot.engaged < kMaxGears)
        snapshot.ratio_engaged = snapshot.ratios[snapshot.engaged];

    return snapshot;
}

// The range as the game had it, so it can be put back exactly.
struct SavedRange {
    int min_gear = 0;
    int max_gear = 0;
};

// Only ever called after plausible(snapshot), with lowest <= highest and both
// inside the game's own allowed range.
inline SavedRange hold_gear(void *gearbox, int highest, int lowest) noexcept
{
    SavedRange saved{load_i32(gearbox, GearboxLayout::min_gear),
                     load_i32(gearbox, GearboxLayout::max_gear)};
    store_i32(gearbox, GearboxLayout::min_gear, lowest);
    store_i32(gearbox, GearboxLayout::max_gear, highest);
    return saved;
}

inline void release_gear(void *gearbox, const SavedRange &saved) noexcept
{
    store_i32(gearbox, GearboxLayout::min_gear, saved.min_gear);
    store_i32(gearbox, GearboxLayout::max_gear, saved.max_gear);
}

} // namespace vm
