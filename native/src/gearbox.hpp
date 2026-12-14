#pragma once

/* The gearbox as the game keeps it on build 1.0.2.1.
 *
 * Offsets only; no game code. Everything is loaded and stored with memcpy so
 * the struct is never aliased as something the compiler may assume. The
 * offsets are 4-byte aligned, which x64 handles without faulting either way.
 */

#include <cstdint>
#include <cstring>

namespace vm {

struct GearboxLayout {
    static constexpr std::uintptr_t handling = 0x08;  // ptr: handling data
    static constexpr std::uintptr_t ratios = 0x28;    // ptr: f32 per gear index
    static constexpr std::uintptr_t engine_speed = 0x84; // f32, rad/s from the last update
    static constexpr std::uintptr_t throttle = 0xc0;  // f32, the gearbox's own smoothed throttle
    static constexpr std::uintptr_t engaged = 0xc4;   // i32
    static constexpr std::uintptr_t wanted = 0xcc;    // i32
    static constexpr std::uintptr_t count = 0xd4;     // i32
    static constexpr std::uintptr_t max_gear = 0xd8;  // i32: highest allowed
    static constexpr std::uintptr_t min_gear = 0xdc;  // i32: lowest allowed
    static constexpr std::uintptr_t limiter = 0xe0;   // i32: highest at this speed
    static constexpr std::uintptr_t reverse = 0xe4;   // i32: -1 when there is none
    static constexpr std::uintptr_t first = 0xe8;     // i32: first forward gear
};

inline std::int32_t load_i32(const void *base, std::uintptr_t offset) noexcept
{
    std::int32_t value = 0;
    std::memcpy(&value, static_cast<const std::uint8_t *>(base) + offset, sizeof value);
    return value;
}

inline void store_i32(void *base, std::uintptr_t offset, std::int32_t value) noexcept
{
    std::memcpy(static_cast<std::uint8_t *>(base) + offset, &value, sizeof value);
}

inline float load_f32(const void *base, std::uintptr_t offset) noexcept
{
    float value = 0.0f;
    std::memcpy(&value, static_cast<const std::uint8_t *>(base) + offset, sizeof value);
    return value;
}

inline std::uintptr_t load_ptr(const void *base, std::uintptr_t offset) noexcept
{
    std::uintptr_t value = 0;
    std::memcpy(&value, static_cast<const std::uint8_t *>(base) + offset, sizeof value);
    return value;
}

inline float load_ratio(const void *ratios, int index) noexcept
{
    float value = 0.0f;
    std::memcpy(&value, static_cast<const float *>(ratios) + index, sizeof value);
    return value;
}

} // namespace vm
