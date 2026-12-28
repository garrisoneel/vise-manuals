// VISE Manuals — the native half.
//
// A VISE plugin (ABI 1.6) that puts a detour in front of the game's gearbox
// update and, for the player's gearbox only, clamps the gearbox's own
// "lowest/highest allowed gear" fields to the gear the driver selected for the
// duration of that update. The game's clutch, shift timing, torque cut, limiter
// and engine braking then do the work; nothing is simulated here.
//
// The detour runs on a game thread and is not fault guarded, so it only touches
// atomics and the gearbox. Natives, logging, string building and the event bus
// all happen in the tick, which VISE runs on the script thread.
//
// No clutch. LT stays a brake; reverse stays the game's own path (stop in 1st
// and hold LT to back up).

#include <vise.hpp>

#include "gearbox.hpp"
#include "gearbox_read.hpp"
#include "json_lite.hpp"
#include "manual_logic.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string_view>

#if defined(_MSC_VER)
#include <excpt.h>
#include <windows.h>
#endif

namespace {

// ---------------------------------------------------------------------------
// Build-specific facts (1.0.2.1). Cross-checked before any write.
// ---------------------------------------------------------------------------
constexpr std::uint64_t kGearboxUpdateRva = 0x5199c60ULL;
constexpr std::array<std::uint8_t, 8> kGearboxUpdateStart = {0x41, 0x57, 0x41, 0x56,
                                                              0x41, 0x55, 0x41, 0x54};

// The update's own signature. On Windows x64 the register slot depends on the
// *position* of the argument: rcx/xmm0 is position 0, rdx/xmm1 is position 1,
// r8/xmm2 is position 2, r9/xmm3 is position 3, and everything after is on the
// stack. `gearbox` occupies position 0 (rcx), so the game passes its first
// three floats in xmm1, xmm2 and xmm3 — there is no xmm0 argument. The rest are
// ten stack slots at [rsp+0x28]..[rsp+0x70] on entry:
//
//   rcx              gearbox
//   xmm1             throttle (0..1, lightly smoothed)
//   xmm2             engine idle speed (rad/s)
//   xmm3             engine top speed / redline (rad/s)
//   stack [rsp+0x28] engine speed now (float)
//   stack [rsp+0x30] byte/bool a6 (`mov byte ptr [rsp+0x28], al` at 0x145198B70)
//   stack [rsp+0x38] a7..a14: eight floats (shift timer, clutch, torque cut)
//
// Exactly 14 arguments in total. The extra xmm0/five-float signature used
// earlier shifted the stack by one slot and forwarded a7 through a uint8_t,
// corrupting its upper bytes: automatic transmissions (player and traffic)
// stayed stuck in gear at the limiter. Every parameter must be forwarded with
// the game's true type. The return is a hedge: the caller ignores the result.
using UpdateFn = float(void *gearbox, float throttle, float idle, float top,
                       float engine_speed, std::uint8_t a6, float a7, float a8,
                       float a9, float a10, float a11, float a12, float a13,
                       float a14);

UpdateFn *g_original = nullptr;

constexpr std::uint64_t kPlayerPedId = 0x6471F11FF69D8A77ULL;
constexpr std::uint64_t kIsPedSittingInAnyVehicle = 0x124601077D955A79ULL;
constexpr std::uint64_t kIsPedOnFoot = 0x4C80A64DFE011982ULL;
constexpr std::uint64_t kGetEntitySpeed = 0x5ACC207E04945AEFULL;
constexpr std::uint64_t kGetVehiclePedIsUsing = 0xE5D157829F6B52FEULL;

// 1.0.2.1 game-image functions:
//   0x004372D0: const scrGuid* -> fwExtensibleBase* (CVehicle*/CPed*/...)
//   0x05056860: CVehicleECS_C10 getter (handling component; uint32_t ecs_handle)
// `entity+0x9C` is the vehicle's ECS handle. The gearbox is embedded in C10 at
// `+0x10`: 0x145191270 copies `[vehicle_state+0x20] + 0x10` (C10 from
// 0x1402C6290, which calls 0x145056860) into the drivetrain context's `+0x2A8`,
// and 0x145198890 loads that into rdi and calls the gearbox wrapper with it as
// rcx. C10+0x18 is the handling-data pointer, matching gearbox+0x08.
constexpr std::uint64_t kResolveGuidRva = 0x4372D0ULL;
constexpr std::uint64_t kHandlingComponentRva = 0x5056860ULL;
constexpr std::uintptr_t kEcsHandleOffset = 0x9C;
constexpr std::uintptr_t kGearboxInHandling = 0x10;

constexpr const char *kTelemetryEvent = "vise:manuals.telemetry";
constexpr const char *kInputEvent = "vise:manuals.input";
constexpr const char *kSettingsEvent = "vise:manuals.settings";
constexpr const char *kRawInputEvent = "vise:manuals.raw_input";

constexpr std::uint64_t kGetPauseStateFlags = 0x720E1FEEB8C2F549ULL;

// VISE-verified 1.0.2.1 vehicle natives (sdk/include/vise_natives.hpp and
// profiles/natives.1.0.2.1.json) used by the 2.0 full gauge. In GTA VI
// GET_VEHICLE_ENGINE_HEALTH returns normalized health [0..1] (1 = undamaged);
// _GET_VEHICLE_PETROL_CAPACITY_AND_LEVEL sums the CFuelTank array into two
// out-floats (capacity, level). Both run on the tick thread only.
constexpr std::uint64_t kGetVehicleEngineHealth = 0xBC4DDF7E6F240053ULL;
constexpr std::uint64_t kGetVehiclePetrolCapacityAndLevel = 0x9D3825FF88C2ACF0ULL;

// HUD screen table (1.0.2.1): global pointer to a manager; manager+0x20 is a
// JOAAT-sorted array of 16-byte { u32 hash; u32 pad; void* component } entries
// and manager+0x28 is the u16 count. A screen's state getter (vtable+0x28)
// equals image_base+0x04DF8430, with byte +0x3A == 2 and u16 +0x38 == 0; its
// visibility flags at +0x34 are visible when (vis & 2) || !(vis & 1).
// ShopMenu (0x4CE02008) covers Pay 'n' Spray / auto shop / mod shop menus.
constexpr std::uint64_t kHudScreenTableRva = 0x0999ABD8ULL;
constexpr std::uint64_t kHudScreenStateGetterRva = 0x04DF8430ULL;
constexpr std::uint32_t kShopMenuHash = 0x4CE02008u;
constexpr std::uint32_t kCellphoneHash = 0xC44A10D7u;
constexpr std::uint32_t kCellphoneCameraHash = 0x85F484DEu;
constexpr std::uint32_t kPauseMenuHash = 0x01C46AD2u;
constexpr std::uint32_t kQuickSelectHash = 0x2C790E9Cu;

// Out-of-play flags (1.0.2.1, VISE RE reference 8.3): non-zero means out of
// gameplay. Checked together with the pause-state native and the PauseMenu /
// QuickSelect HUD screens, because the undocumented pause native alone misses
// some pause paths.
constexpr std::uint64_t kFrontEndActiveRva = 0x09848C01ULL;  // u8
constexpr std::uint64_t kUserPauseRva = 0x0ABBE2E0ULL;       // u8
constexpr std::uint64_t kMenuPauseRva = 0x0ABBE2E1ULL;       // u8
constexpr std::uint64_t kSystemPauseRva = 0x07446278ULL;     // u8
constexpr std::uint64_t kExtraPauseRva = 0x07453ED0ULL;      // u32
constexpr std::uint64_t kModalManagerPtrRva = 0x09E24DF8ULL; // ptr + 0x14 u32
constexpr std::size_t kModalShowingOffset = 0x14u;

// Global UI manager (the object behind HUD::_OPEN_LIST_MENU_AT_COORDS and
// friends). Its list-menu rows live at +0x16c (u32 count) / +0x170 (array of
// 24-byte entries); count is 0 while the game's vertical list menu (e.g. the
// service station REFUEL / REPAIR / BACK list) is closed.
constexpr std::uint64_t kUiManagerRva = 0x074F8AE8ULL;
constexpr std::size_t kUiListMenuCountOffset = 0x16Cu;
constexpr std::size_t kUiListMenuItemsOffset = 0x170u;
constexpr std::uint32_t kUiListMenuMaxItems = 64u;

constexpr int kThrottleStaleTicks = 30; // ~0.5 s at 60 Hz
constexpr double kTelemetryInterval = 0.1;
// Full gauge: ~30 Hz telemetry in a vehicle (smooth needle/MPH without a 60 Hz
// event stream), 4 Hz fuel/health, and the heavier automatic-mode UI/link
// checks throttled to 10 Hz / 4 Hz.
constexpr double kFullTelemetryInterval = 0.033;
constexpr double kSensorInterval = 0.25;
constexpr double kAutoUiCheckInterval = 0.1;
constexpr double kAutoLinkCheckInterval = 0.25;
constexpr double kLogInterval = 1.0;

// ---------------------------------------------------------------------------
// Shared state
// ---------------------------------------------------------------------------
struct Shared {
    // Written by the detour, read by the tick.
    std::atomic<std::uintptr_t> candidate{0};
    std::atomic<std::uint64_t> candidate_seen{0};
    std::atomic<std::uint32_t> snap_seq{0};
    vm::Snapshot snapshot{};

    // Written by the tick, read by the detour.
    std::atomic<std::uint64_t> tick{0};
    std::atomic<bool> in_vehicle{false};
    std::atomic<bool> throttle_known{false};
    std::atomic<float> driver_throttle{0.0f};
    std::atomic<float> driver_brake{0.0f};
    std::atomic<bool> enabled{true};
    std::atomic<bool> dry_run{false};
    // True while the Luau pad mapping is pad_shift = "b_x": only then are B/X
    // the mod's shift buttons and masked from the game. With "dpad" or "none"
    // B/X belong to the game (the B+X mode combo still works through the pad).
    std::atomic<bool> pad_shift_bx{true};
    std::atomic<bool> ui_open{false};
    std::atomic<bool> phone_active{false};
    std::atomic<bool> phone_screen_open{false};
    std::atomic<bool> weapon_out{false};
    // True while the script's HUD style is "full": enables live telemetry,
    // the read-only player-gearbox snapshot in automatic, and fuel/engine
    // health sampling. The compact indicator and "off" leave the minimal
    // pass-through path untouched.
    std::atomic<bool> hud_full{false};
    std::atomic<int> mode{static_cast<int>(vm::Mode::Auto)};
    std::atomic<int> selected{vm::kNoGear};
    // True only while the manual selection is initialised, current and safe to
    // clamp. Cleared immediately on phone transitions so the detour never holds
    // a stale gear while manual is being re-inherited from the automatic box.
    std::atomic<bool> manual_ready{false};
    std::atomic<std::uintptr_t> exact_gearbox{0};
    std::atomic<std::uintptr_t> player_vehicle{0};
    std::atomic<std::uintptr_t> snapshot_gearbox{0};

    // Written by event callbacks, consumed by the tick.
    std::atomic<int> pending_mode{-1};
    std::atomic<int> pending_shift{0};
    std::atomic<bool> pending_forget{false};
    std::atomic<int> over_rev_percent{115}; // legacy, ignored by Selector
    std::atomic<std::uint64_t> last_throttle_tick{0};

    // Tunable near-stop roll behavior (written by settings events).
    std::atomic<float> roll_speed_mps{vm::kRollToFirstSpeedMps};
    std::atomic<float> moving_speed_mps{vm::kMovingSpeedMps};
    std::atomic<float> brake_threshold{vm::kBrakeThreshold};
    std::atomic<float> brake_throttle_max{vm::kBrakeThrottleMax};

    // Diagnostics.
    std::atomic<float> player_throttle{0.0f};
    std::atomic<std::uint64_t> calls{0};
    std::atomic<std::uint64_t> writes{0};
    std::atomic<std::uint32_t> faults{0};
    std::atomic<bool> faulted_off{false};
    std::atomic<bool> invalid_snapshot{false};

    // The scored finder is written by the detour under finder_busy. The tick
    // never touches it.
    vm::Finder finder{};
    std::atomic<bool> finder_busy{false};

    // Tick-thread only.
    vm::Selector selector{};
    float player_speed = 0.0f;
    float vehicle_fuel = -1.0f;     // normalized 0..1, -1 unknown
    float engine_health = -1.0f;    // normalized 0..1, -1 unknown
    double since_sensors = 0.0;
    bool sensors_valid = false;
    double auto_ui_accum = 0.0;
    bool auto_ui_valid = false;
    bool auto_ui_blocked = false;
    double auto_link_accum = 0.0;
    double since_telemetry = 0.0;
    double since_log = 0.0;
    bool last_in_vehicle = false;
    bool last_ui_blocked = false;
    bool last_shift_masked = false;
    bool last_stock_auto = false;
    bool last_single_gear = false;
    bool raw_b = false;
    bool raw_x = false;
    bool raw_initialized = false;
    bool last_reported_in_vehicle = false;
    std::uint64_t last_vehicle_lo = 0;
    std::uint64_t last_vehicle_hi = 0;
    std::uintptr_t last_exact = 0;
    std::uintptr_t last_car_exact = 0;
    bool force_first_gear = false;
    bool manual_init_pending = false;
    // Set when automatic -> manual is requested: the first manual in-vehicle
    // tick adopts the gear that is in the box instead of treating the freshly
    // linked gearbox as a new car and forcing 1st.
    bool manual_entry_adopt = false;
    // One-shot exact-link retry requested by "Re-identify car".
    bool relink_after_forget = false;
    std::uint32_t manual_init_seq = 0;
    vm::StopTracker stop_tracker{};
    std::uint64_t last_exact_log = 0;
    vm::ShiftOutcome refusal = vm::ShiftOutcome::None;
    std::uint32_t last_faults = 0;
    double refusal_age = 1.0;

};

Shared g_shared;
vise::Host g_host(nullptr);
std::uintptr_t g_image_base = 0;
vise_handle_t g_hook{};
vise_handle_t g_tick{};
vise_handle_t g_input_sub{};
vise_handle_t g_settings_sub{};
bool g_started = false;
bool g_logging = false;
bool g_start_manual = false;

// VISE's xinput1_4 proxy can hide buttons from the game. It is what vise-menu
// uses while its overlay is open; the exports are also available to plugins.
using GetRawStateFn = std::uint32_t (*)(std::uint32_t, void *);
GetRawStateFn g_get_raw_state = nullptr;
bool g_has_events = false;

#if defined(_MSC_VER)
using SetSuppressMaskFn = void(WINAPI *)(std::uint16_t);
using GetSuppressMaskFn = std::uint32_t(__cdecl *)(void);
SetSuppressMaskFn g_set_suppress = nullptr;
GetSuppressMaskFn g_get_suppress = nullptr;
std::uint32_t g_suppress_added = 0;

void attach_input_suppress() noexcept
{
    HMODULE proxy = GetModuleHandleW(L"xinput1_4.dll");
    if (proxy == nullptr)
        return;
    g_set_suppress = reinterpret_cast<SetSuppressMaskFn>(
        GetProcAddress(proxy, "vise_xinput_set_suppress_mask"));
    g_get_suppress = reinterpret_cast<GetSuppressMaskFn>(
        GetProcAddress(proxy, "vise_xinput_get_suppress_mask"));
    g_get_raw_state = reinterpret_cast<GetRawStateFn>(
        GetProcAddress(proxy, "vise_xinput_get_raw_state"));
    if (g_set_suppress == nullptr || g_get_suppress == nullptr ||
        g_get_raw_state == nullptr) {
        g_set_suppress = nullptr;
        g_get_suppress = nullptr;
        g_get_raw_state = nullptr;
    }
}

// B and X are the mod's shift buttons, but the game's own car actions use them
// too. Hide them from the game while manual driving; leave every other bit
// (including the menu's own suppress mask) alone.
void update_input_suppress(bool hide) noexcept
{
    if (g_set_suppress == nullptr || g_get_suppress == nullptr)
        return;
    constexpr std::uint32_t kShiftButtons = 0x2000u | 0x4000u; // XInput B, X
    const std::uint32_t current = g_get_suppress();
    if (hide) {
        const std::uint32_t add = kShiftButtons & ~current;
        if (add != 0) {
            g_set_suppress(static_cast<std::uint16_t>(current | add));
            g_suppress_added |= add;
        }
    } else if (g_suppress_added != 0) {
        const std::uint32_t remove = g_suppress_added & current;
        if (remove != 0)
            g_set_suppress(static_cast<std::uint16_t>(current & ~remove));
        g_suppress_added = 0;
    }
}
#else
void attach_input_suppress() noexcept {}
void update_input_suppress(bool) noexcept {}
#endif

// ---------------------------------------------------------------------------
// Snapshot publishing (single writer: the detour)
// ---------------------------------------------------------------------------
void publish_snapshot(const vm::Snapshot &snapshot) noexcept
{
    auto &seq = g_shared.snap_seq;
    seq.store(seq.load(std::memory_order_relaxed) + 1u, std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    std::memcpy(&g_shared.snapshot, &snapshot, sizeof snapshot);
    seq.store(seq.load(std::memory_order_relaxed) + 1u, std::memory_order_release);
}

bool read_snapshot(vm::Snapshot &out, std::uint32_t *out_seq = nullptr) noexcept
{
    auto &seq = g_shared.snap_seq;
    for (int attempt = 0; attempt < 4; ++attempt) {
        const std::uint32_t first = seq.load(std::memory_order_acquire);
        if (first & 1u)
            continue;
        std::memcpy(&out, &g_shared.snapshot, sizeof out);
        std::atomic_thread_fence(std::memory_order_acquire);
        if (seq.load(std::memory_order_acquire) == first) {
            if (out_seq != nullptr)
                *out_seq = first;
            return true;
        }
    }
    return false;
}

// ---------------------------------------------------------------------------
// The detour. Game thread. Atomics and the gearbox only.
// ---------------------------------------------------------------------------
bool readable_memory(const void *address, std::size_t size) noexcept
{
#if defined(_MSC_VER)
    if (address == nullptr || size == 0)
        return false;
    std::uintptr_t at = reinterpret_cast<std::uintptr_t>(address);
    const std::uintptr_t end = at + size;
    while (at < end) {
        MEMORY_BASIC_INFORMATION info{};
        if (VirtualQuery(reinterpret_cast<const void *>(at), &info, sizeof info) == 0)
            return false;
        if (info.State != MEM_COMMIT || (info.Protect & (PAGE_NOACCESS | PAGE_GUARD)) != 0)
            return false;
        const std::uintptr_t region = reinterpret_cast<std::uintptr_t>(info.BaseAddress);
        at = region + info.RegionSize;
    }
    return true;
#else
    (void)address;
    (void)size;
    return false;
#endif
}

template <typename T>
T read_raw(std::uintptr_t address) noexcept
{
    T value{};
    std::memcpy(&value, reinterpret_cast<const void *>(address), sizeof value);
    return value;
}

// Called only inside the SEH-guarded wrappers below; reads are direct (no
// VirtualQuery per pointer) so the per-tick screen checks stay cheap.
std::uintptr_t hud_screen_component_impl(std::uint32_t hash) noexcept
{
    if (g_image_base == 0)
        return 0;
    const std::uintptr_t manager = read_raw<std::uintptr_t>(g_image_base + kHudScreenTableRva);
    if (manager == 0)
        return 0;

    const std::uintptr_t entries = read_raw<std::uintptr_t>(manager + 0x20);
    const std::uint16_t count = read_raw<std::uint16_t>(manager + 0x28);
    if (entries == 0 || count == 0 || count > 4096)
        return 0;

    // Lower-bound binary search, same order the game's lookup uses.
    std::size_t low = 0;
    std::size_t high = count;
    while (low < high) {
        const std::size_t mid = low + (high - low) / 2;
        const std::uint32_t entry_hash = read_raw<std::uint32_t>(entries + mid * 16u);
        if (entry_hash >= hash)
            high = mid;
        else
            low = mid + 1;
    }
    if (low >= count)
        return 0;

    const std::uintptr_t entry = entries + low * 16u;
    const std::uint32_t found_hash = read_raw<std::uint32_t>(entry);
    const std::uintptr_t component = read_raw<std::uintptr_t>(entry + 8);
    if (found_hash != hash || component == 0)
        return 0;

    const std::uintptr_t vtable = read_raw<std::uintptr_t>(component);
    if (vtable == 0)
        return 0;
    const std::uintptr_t state_getter = read_raw<std::uintptr_t>(vtable + 0x28);
    if (state_getter != g_image_base + kHudScreenStateGetterRva)
        return 0;
    return component;
}

// Match the game's ShopMenu/cellphone helper (0x6E5D0 -> 0x555BDF0): the
// component is active when its state byte is 2 (or 3 while closing).
bool hud_screen_open_impl(std::uint32_t hash) noexcept
{
    const std::uintptr_t component = hud_screen_component_impl(hash);
    if (component == 0)
        return false;
    const std::uint8_t state = read_raw<std::uint8_t>(component + 0x3A);
    return state == 2 || state == 3;
}

// The game's own visibility rule (helper 0x052295A0): state byte 2, reserved
// word +0x38 == 0, and visibility bits +0x34 with (vis & 2) || !(vis & 1).
// Used for the pause/quick-select screens so a registered but hidden screen
// never hides the HUD or releases B/X.
bool hud_screen_visible_impl(std::uint32_t hash) noexcept
{
    const std::uintptr_t component = hud_screen_component_impl(hash);
    if (component == 0)
        return false;
    const std::uint8_t state = read_raw<std::uint8_t>(component + 0x3A);
    const std::uint16_t reserved = read_raw<std::uint16_t>(component + 0x38);
    const std::uint32_t visibility = read_raw<std::uint32_t>(component + 0x34);
    if (state != 2 || reserved != 0)
        return false;
    return (visibility & 2u) != 0u || (visibility & 1u) == 0u;
}

bool hud_screen_open(std::uint32_t hash) noexcept
{
#if defined(_MSC_VER)
    __try {
        return hud_screen_open_impl(hash);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
#else
    (void)hash;
    return false;
#endif
}

bool hud_screen_visible(std::uint32_t hash) noexcept
{
#if defined(_MSC_VER)
    __try {
        return hud_screen_visible_impl(hash);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
#else
    (void)hash;
    return false;
#endif
}

// Out-of-play flags (VISE RE reference 8.3): front end active, user/menu/
// system/extra pause and the modal/alert screen. One guarded pass of plain
// reads; non-zero means out of gameplay, so the HUD hides and B/X go back to
// the game.
bool game_out_of_play_impl() noexcept
{
    if (g_image_base == 0)
        return false;
    if (read_raw<std::uint8_t>(g_image_base + kFrontEndActiveRva) != 0)
        return true;
    if (read_raw<std::uint8_t>(g_image_base + kUserPauseRva) != 0)
        return true;
    if (read_raw<std::uint8_t>(g_image_base + kMenuPauseRva) != 0)
        return true;
    if (read_raw<std::uint8_t>(g_image_base + kSystemPauseRva) != 0)
        return true;
    if (read_raw<std::uint32_t>(g_image_base + kExtraPauseRva) != 0)
        return true;
    const std::uintptr_t modal = read_raw<std::uintptr_t>(g_image_base + kModalManagerPtrRva);
    if (modal != 0 && read_raw<std::uint32_t>(modal + kModalShowingOffset) != 0)
        return true;
    return false;
}

bool game_out_of_play() noexcept
{
#if defined(_MSC_VER)
    __try {
        return game_out_of_play_impl();
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
#else
    return false;
#endif
}

// The game's vertical list menu (REFUEL / REPAIR / BACK etc.) is not in the
// HUD screen table; it is tracked by the global UI manager's list-menu rows.
bool ui_list_menu_open_impl() noexcept
{
    if (g_image_base == 0)
        return false;
    const std::uintptr_t manager = read_raw<std::uintptr_t>(g_image_base + kUiManagerRva);
    if (manager == 0)
        return false;
    const std::uint32_t count = read_raw<std::uint32_t>(manager + kUiListMenuCountOffset);
    if (count == 0 || count > kUiListMenuMaxItems)
        return false;
    return read_raw<std::uintptr_t>(manager + kUiListMenuItemsOffset) != 0;
}

bool ui_list_menu_open() noexcept
{
#if defined(_MSC_VER)
    __try {
        return ui_list_menu_open_impl();
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return false;
    }
#else
    return false;
#endif
}

// A gearbox pointer comes from the game and should be valid, but a wrong offset
// on a build that happens to share the prologue must not take the game down from
// a physics thread. The first reads are guarded; a fault disables the mod.
bool read_gearbox_guarded(const void *gearbox, float engine_speed, float top,
                          vm::Snapshot &out) noexcept
{
#if defined(_MSC_VER)
    __try {
        out = vm::read_snapshot(gearbox, engine_speed, top);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        g_shared.faults.fetch_add(1u, std::memory_order_relaxed);
        if (g_shared.faults.load(std::memory_order_relaxed) >= 8u)
            g_shared.faulted_off.store(true, std::memory_order_relaxed);
        out = vm::Snapshot{};
        return false;
    }
    return true;
#else
    out = vm::read_snapshot(gearbox, engine_speed, top);
    return true;
#endif
}

float on_gearbox_update(void *gearbox, float throttle, float idle, float top,
                        float engine_speed, std::uint8_t a6, float a7, float a8,
                        float a9, float a10, float a11, float a12, float a13,
                        float a14)
{
    Shared &shared = g_shared;
    shared.calls.fetch_add(1u, std::memory_order_relaxed);

    if (g_original == nullptr)
        return 0.0f;

    const auto call_original = [&]() noexcept {
        return g_original(gearbox, throttle, idle, top, engine_speed, a6, a7, a8,
                          a9, a10, a11, a12, a13, a14);
    };

    // Disabled, faulted off, on the phone/call or with a weapon out: touch
    // nothing, read nothing, just run the game's own transmission. This also
    // keeps every traffic car on the stock path at all times.
    if (!shared.enabled.load(std::memory_order_relaxed) ||
        shared.faulted_off.load(std::memory_order_relaxed) ||
        shared.phone_active.load(std::memory_order_relaxed) ||
        shared.phone_screen_open.load(std::memory_order_relaxed) ||
        shared.weapon_out.load(std::memory_order_relaxed))
        return call_original();

    // Automatic: pure pass-through. With the 2.0 full gauge active, the
    // player's exact, already-linked gearbox is read once per update (read-only,
    // never clamped) so the tachometer and gear indicator stay live in
    // automatic; every other gearbox is untouched.
    if (shared.mode.load(std::memory_order_relaxed) != static_cast<int>(vm::Mode::Manual)) {
        if (!shared.hud_full.load(std::memory_order_relaxed))
            return call_original();
        const std::uintptr_t exact_auto =
            shared.exact_gearbox.load(std::memory_order_relaxed);
        if (exact_auto == 0 || reinterpret_cast<std::uintptr_t>(gearbox) != exact_auto)
            return call_original();
        vm::Snapshot auto_snapshot;
        if (read_gearbox_guarded(gearbox, engine_speed, top, auto_snapshot) &&
            auto_snapshot.readable) {
            publish_snapshot(auto_snapshot);
            shared.snapshot_gearbox.store(exact_auto, std::memory_order_relaxed);
        }
        return call_original();
    }

    const std::uintptr_t address = reinterpret_cast<std::uintptr_t>(gearbox);
    const std::uintptr_t exact = shared.exact_gearbox.load(std::memory_order_relaxed);
    if (exact != 0) {
        // Every traffic gearbox calls this update every physics step. With an
        // exact link only the player's gearbox needs a snapshot read.
        if (address != exact)
            return call_original();
    } else if (!shared.in_vehicle.load(std::memory_order_relaxed)) {
        // On foot with no exact link there is nothing to clamp or find: drop
        // any stale candidate/finder without touching gearbox memory.
        const bool is_candidate =
            shared.candidate.load(std::memory_order_relaxed) == address;
        if (is_candidate)
            shared.candidate.store(0, std::memory_order_relaxed);
        bool expected = false;
        if (shared.finder_busy.compare_exchange_strong(expected, true,
                                                       std::memory_order_acquire)) {
            shared.finder.reset();
            shared.finder_busy.store(false, std::memory_order_release);
        }
        return call_original();
    }

    vm::Snapshot snapshot;
    if (!read_gearbox_guarded(gearbox, engine_speed, top, snapshot))
        return call_original();
    const std::uint64_t tick = shared.tick.load(std::memory_order_relaxed);
    bool mine = false;
    if (exact != 0) {
        mine = true; // address == exact was checked above
        shared.candidate.store(address, std::memory_order_relaxed);
    } else {
        // Exact link unavailable while in a vehicle: scored finder fallback.
        const bool is_candidate =
            shared.candidate.load(std::memory_order_relaxed) == address;
        mine = is_candidate;
        bool expected = false;
        if (shared.finder_busy.compare_exchange_strong(expected, true,
                                                       std::memory_order_acquire)) {
            const bool throttle_known = shared.throttle_known.load(std::memory_order_relaxed);
            const float rt = shared.driver_throttle.load(std::memory_order_relaxed);
            const bool cut = snapshot.engaged != snapshot.wanted ||
                             (top > 0.0f && engine_speed >= vm::kLimiterShare * top);
            mine = shared.finder.see(address, throttle, rt, throttle_known, cut, tick);
            shared.finder_busy.store(false, std::memory_order_release);
            shared.candidate.store(mine ? address : 0, std::memory_order_relaxed);
        }
    }

    if (mine) {
        shared.candidate_seen.store(tick, std::memory_order_relaxed);
        shared.player_throttle.store(throttle, std::memory_order_relaxed);
        if (snapshot.readable) {
            publish_snapshot(snapshot);
            shared.snapshot_gearbox.store(address, std::memory_order_relaxed);
        }
    }

    int held = vm::kNoGear;
    int lowest = vm::kNoGear;
    if (mine && shared.manual_ready.load(std::memory_order_relaxed) &&
        !shared.faulted_off.load(std::memory_order_relaxed) &&
        shared.enabled.load(std::memory_order_relaxed) &&
        !shared.dry_run.load(std::memory_order_relaxed) && vm::plausible(snapshot) &&
        !vm::has_single_forward_gear(snapshot) &&
        shared.mode.load(std::memory_order_relaxed) == static_cast<int>(vm::Mode::Manual)) {
        const int selected = shared.selected.load(std::memory_order_relaxed);
        if (selected >= 0) {
            held = vm::clamp_gear(selected, snapshot.min_gear, snapshot.max_gear);
            lowest = held;
            // The game's stock reverse path needs the lowest allowed gear to
            // stay at reverse while the car is in first (stop, hold LT, back up).
            if (held == snapshot.first && snapshot.reverse >= 0 &&
                snapshot.reverse < snapshot.first)
                lowest = snapshot.reverse;
        }
    }

    if (held < 0)
        return call_original();

    const vm::SavedRange saved = vm::hold_gear(gearbox, held, lowest);
    const float result = call_original();
    vm::release_gear(gearbox, saved);
    shared.writes.fetch_add(1u, std::memory_order_relaxed);
    return result;
}

// ---------------------------------------------------------------------------
// Natives (tick only)
// ---------------------------------------------------------------------------
bool query_player(vise::NativeHandle &ped) noexcept
{
    if (!g_host.has_natives())
        return false;
    vise::NativeCall call;
    if (g_host.invoke_native(kPlayerPedId, call) != VISE_OK || call.ctx.return_count < 2u)
        return false;
    ped.lo = call.ctx.returns[0];
    ped.hi = call.ctx.returns[1];
    return ped.valid();
}

bool query_bool(std::uint64_t native_hash, const vise::NativeHandle &ped) noexcept
{
    vise::NativeCall call;
    if (!call.push_handle(ped))
        return false;
    if (g_host.invoke_native(native_hash, call) != VISE_OK || call.ctx.return_count < 1u)
        return false;
    return call.ctx.returns[0] != 0u;
}

bool query_bool0(std::uint64_t native_hash) noexcept
{
    vise::NativeCall call;
    if (g_host.invoke_native(native_hash, call) != VISE_OK || call.ctx.return_count < 1u)
        return false;
    return call.ctx.returns[0] != 0u;
}

// One pause/out-of-play test for both tick paths. The undocumented
// pause-state native alone is true only on some pause paths; the game's own
// out-of-play flags and the PauseMenu / QuickSelect HUD screens cover the rest.
bool game_paused_now() noexcept
{
    if (g_host.has_natives() && query_bool0(kGetPauseStateFlags))
        return true;
    return game_out_of_play() || hud_screen_visible(kPauseMenuHash) ||
           hud_screen_visible(kQuickSelectHash);
}

float query_speed(const vise::NativeHandle &entity) noexcept
{
    vise::NativeCall call;
    if (!call.push_handle(entity))
        return 0.0f;
    if (g_host.invoke_native(kGetEntitySpeed, call) != VISE_OK || call.ctx.return_count < 1u)
        return 0.0f;
    const std::uint32_t bits = static_cast<std::uint32_t>(call.ctx.returns[0]);
    float speed = 0.0f;
    std::memcpy(&speed, &bits, sizeof speed);
    return speed;
}

bool query_vehicle(const vise::NativeHandle &ped, vise::NativeHandle &vehicle) noexcept
{
    vise::NativeCall call;
    if (!call.push_handle(ped) || !call.push_i32(0))
        return false;
    if (g_host.invoke_native(kGetVehiclePedIsUsing, call) != VISE_OK ||
        call.ctx.return_count < 2u)
        return false;
    vehicle.lo = call.ctx.returns[0];
    vehicle.hi = call.ctx.returns[1];
    return vehicle.valid();
}

bool query_native_f32(std::uint64_t native_hash, const vise::NativeHandle &handle,
                      float &out) noexcept
{
    vise::NativeCall call;
    if (!call.push_handle(handle))
        return false;
    if (g_host.invoke_native(native_hash, call) != VISE_OK || call.ctx.return_count < 1u)
        return false;
    const std::uint32_t bits = static_cast<std::uint32_t>(call.ctx.returns[0]);
    float value = 0.0f;
    std::memcpy(&value, &bits, sizeof value);
    if (!std::isfinite(value))
        return false;
    out = value;
    return true;
}

// VEHICLE::GET_VEHICLE_ENGINE_HEALTH -> normalized [0..1] in GTA VI 1.0.2.1.
bool query_engine_health(const vise::NativeHandle &vehicle, float &out) noexcept
{
    float health = 0.0f;
    if (!query_native_f32(kGetVehicleEngineHealth, vehicle, health))
        return false;
    out = std::clamp(health, 0.0f, 1.0f);
    return true;
}

// VEHICLE::_GET_VEHICLE_PETROL_CAPACITY_AND_LEVEL(vehicle, &capacity, &level)
// sums the vehicle's fuel tanks. Returns level / capacity clamped to [0..1].
bool query_petrol_fraction(const vise::NativeHandle &vehicle, float &out) noexcept
{
    float capacity = 0.0f;
    float level = 0.0f;
    vise::NativeCall call;
    if (!call.push_handle(vehicle) ||
        !call.push_u64(static_cast<std::uint64_t>(
            reinterpret_cast<std::uintptr_t>(&capacity))) ||
        !call.push_u64(static_cast<std::uint64_t>(
            reinterpret_cast<std::uintptr_t>(&level))))
        return false;
    if (g_host.invoke_native(kGetVehiclePetrolCapacityAndLevel, call) != VISE_OK)
        return false;
    if (!std::isfinite(capacity) || !std::isfinite(level) || capacity <= 0.0f)
        return false;
    out = std::clamp(level / capacity, 0.0f, 1.0f);
    return true;
}

void reset_cluster_sensors(Shared &shared) noexcept
{
    shared.vehicle_fuel = -1.0f;
    shared.engine_health = -1.0f;
    shared.since_sensors = 0.0;
    shared.sensors_valid = false;
}

// Fuel and engine condition change slowly, so they are sampled at 4 Hz while
// the full gauge is active and the player is in a vehicle.
void update_cluster_sensors(Shared &shared, const vise::NativeHandle &ped,
                            bool in_vehicle, double dt_seconds) noexcept
{
    if (!in_vehicle || !ped.valid()) {
        reset_cluster_sensors(shared);
        return;
    }
    shared.since_sensors += dt_seconds;
    if (shared.sensors_valid && shared.since_sensors < kSensorInterval)
        return;
    shared.since_sensors = 0.0;
    shared.sensors_valid = true;
    vise::NativeHandle vehicle{};
    if (!query_vehicle(ped, vehicle)) {
        shared.vehicle_fuel = -1.0f;
        shared.engine_health = -1.0f;
        return;
    }
    float fuel = -1.0f;
    shared.vehicle_fuel = query_petrol_fraction(vehicle, fuel) ? fuel : -1.0f;
    float health = -1.0f;
    shared.engine_health = query_engine_health(vehicle, health) ? health : -1.0f;
}

// Exact player-vehicle -> gearbox mapping. `vehicle+0x9C` is the vehicle's ECS
// handle; the `CVehicleECS_C10` handling-component getter (RVA 0x5056860)
// returns the component, and the gearbox is embedded at `C10 + 0x10`. That is
// the pointer the drivetrain update loads into rdi and passes as rcx to the
// gearbox wrapper. If any link is missing or does not look like a gearbox,
// exact mode is off and the scored finder remains the fallback.
void update_exact_gearbox(const vise::NativeHandle &ped, bool in_vehicle) noexcept
{
    Shared &shared = g_shared;
    const auto log_once = [&](const char *stage, std::uintptr_t a, std::uintptr_t b,
                              std::uintptr_t c, std::uintptr_t d) {
        const std::uint64_t now = shared.tick.load(std::memory_order_relaxed);
        if (now - shared.last_exact_log < 60)
            return;
        shared.last_exact_log = now;
        char line[320];
        std::snprintf(line, sizeof line,
                      "vise-manuals: exact %s base=0x%llx a=0x%llx b=0x%llx c=0x%llx "
                      "d=0x%llx",
                      stage, static_cast<unsigned long long>(g_image_base),
                      static_cast<unsigned long long>(a),
                      static_cast<unsigned long long>(b),
                      static_cast<unsigned long long>(c),
                      static_cast<unsigned long long>(d));
        g_host.log(VISE_LOG_WARN, line);
    };

    if (!in_vehicle || !ped.valid() || g_image_base == 0 || !g_host.has_natives()) {
        if (shared.exact_gearbox.exchange(0) != 0)
            g_host.log(VISE_LOG_INFO, "vise-manuals: exact gearbox cleared");
        shared.candidate.store(0, std::memory_order_relaxed);
        shared.player_vehicle.store(0);
        shared.last_vehicle_lo = 0;
        shared.last_vehicle_hi = 0;
        shared.last_exact = 0;
        return;
    }

    vise::NativeHandle vehicle_handle{};
    if (!query_vehicle(ped, vehicle_handle)) {
        shared.exact_gearbox.store(0);
        shared.player_vehicle.store(0);
        shared.last_vehicle_lo = 0;
        shared.last_vehicle_hi = 0;
        shared.last_exact = 0;
        log_once("no-handle", ped.lo, ped.hi, 0, 0);
        return;
    }

    const std::uintptr_t exact = shared.exact_gearbox.load(std::memory_order_relaxed);
    if (exact != 0 && vehicle_handle.lo == shared.last_vehicle_lo &&
        vehicle_handle.hi == shared.last_vehicle_hi)
        return;

    using ResolveGuidFn = void *(*)(const void *);
    using GetHandlingFn = void *(*)(std::uint32_t);

    auto resolve = reinterpret_cast<ResolveGuidFn>(g_image_base + kResolveGuidRva);
    void *vehicle = resolve(&vehicle_handle);

    std::uint32_t ecs = 0;
    if (vehicle != nullptr && readable_memory(vehicle, kEcsHandleOffset + sizeof ecs))
        std::memcpy(&ecs, static_cast<const std::uint8_t *>(vehicle) + kEcsHandleOffset,
                    sizeof ecs);

    void *handling = nullptr;
    if (ecs != 0) {
        auto get_handling = reinterpret_cast<GetHandlingFn>(
            g_image_base + kHandlingComponentRva);
        handling = get_handling(ecs);
    }
    const std::uintptr_t gearbox =
        handling != nullptr ? reinterpret_cast<std::uintptr_t>(handling) + kGearboxInHandling
                            : 0;

    vm::Snapshot snapshot;
    const bool gearbox_readable =
        gearbox != 0 && readable_memory(reinterpret_cast<void *>(gearbox), 0x100);
    const bool snapshot_ok =
        gearbox_readable &&
        read_gearbox_guarded(reinterpret_cast<void *>(gearbox), 0.0f, 0.0f, snapshot);
    // A one-gear car is still linked so the tick can hide the HUD and release
    // B/X for it; it is never clamped (plausible() rejects count < 2 and the
    // detour skips has_single_forward_gear anyway).
    const bool valid =
        snapshot_ok &&
        (vm::plausible(snapshot) || vm::has_single_forward_gear(snapshot));

    if (!valid) {
        const std::uint64_t now = shared.tick.load(std::memory_order_relaxed);
        if (now - shared.last_exact_log >= 60) {
            shared.last_exact_log = now;
            char line[560];
            std::snprintf(
                line, sizeof line,
                "vise-manuals: exact fail veh=0x%llx ecs=0x%x handling=0x%llx "
                "gearbox=0x%llx rd=%d ok=%d cnt=%d min=%d max=%d eng=%d want=%d "
                "first=%d rev=%d h=%d r=%d",
                static_cast<unsigned long long>(
                    reinterpret_cast<std::uintptr_t>(vehicle)),
                static_cast<unsigned int>(ecs),
                static_cast<unsigned long long>(
                    reinterpret_cast<std::uintptr_t>(handling)),
                static_cast<unsigned long long>(gearbox), gearbox_readable ? 1 : 0,
                snapshot_ok ? 1 : 0, snapshot.count, snapshot.min_gear, snapshot.max_gear,
                snapshot.engaged, snapshot.wanted, snapshot.first, snapshot.reverse,
                snapshot.handling_ok ? 1 : 0, snapshot.ratios_ok ? 1 : 0);
            g_host.log(VISE_LOG_WARN, line);
        }
    }

    if (valid) {
        if (shared.exact_gearbox.exchange(gearbox) != gearbox) {
            char line[256];
            std::snprintf(line, sizeof line,
                          "vise-manuals: exact gearbox 0x%llx (C10 0x%llx + 0x10) from "
                          "the player's vehicle 0x%llx",
                          static_cast<unsigned long long>(gearbox),
                          static_cast<unsigned long long>(
                              reinterpret_cast<std::uintptr_t>(handling)),
                          static_cast<unsigned long long>(
                              reinterpret_cast<std::uintptr_t>(vehicle)));
            g_host.log(VISE_LOG_INFO, line);
            bool expected = false;
            if (shared.finder_busy.compare_exchange_strong(expected, true,
                                                           std::memory_order_acquire)) {
                shared.finder.reset();
                shared.finder_busy.store(false, std::memory_order_release);
            }
        }
        shared.player_vehicle.store(reinterpret_cast<std::uintptr_t>(vehicle));
        shared.candidate.store(gearbox);
        shared.candidate_seen.store(shared.tick.load(std::memory_order_relaxed));
        shared.last_exact = gearbox;
    } else {
        if (shared.exact_gearbox.exchange(0) != 0)
            g_host.log(VISE_LOG_WARN,
                       "vise-manuals: exact gearbox unavailable; using the scored finder");
        shared.player_vehicle.store(0);
        shared.last_exact = 0;
    }
    shared.last_vehicle_lo = vehicle_handle.lo;
    shared.last_vehicle_hi = vehicle_handle.hi;
}

// ---------------------------------------------------------------------------
// Event bus
// ---------------------------------------------------------------------------
void apply_settings(std::string_view payload) noexcept
{
    bool flag = false;
    double number = 0.0;

    if (vm::jsonlite::get_bool(payload, "enabled", flag))
        g_shared.enabled.store(flag);
    if (vm::jsonlite::get_bool(payload, "dry_run", flag))
        g_shared.dry_run.store(flag);
    if (vm::jsonlite::get_bool(payload, "manual", flag))
        g_shared.pending_mode.store(flag ? 1 : 0);
    if (vm::jsonlite::get_number(payload, "over_rev", number)) {
        if (number < 100.0)
            number = 100.0;
        if (number > 200.0)
            number = 200.0;
        g_shared.over_rev_percent.store(static_cast<int>(number));
    }
    const auto clamp_number = [&](const char *key, double low, double high, float scale,
                                  std::atomic<float> &target) {
        if (vm::jsonlite::get_number(payload, key, number)) {
            if (number < low)
                number = low;
            if (number > high)
                number = high;
            target.store(static_cast<float>(number) * scale, std::memory_order_relaxed);
        }
    };
    clamp_number("roll_speed_mps", 0.1, 15.0, 1.0f, g_shared.roll_speed_mps);
    clamp_number("moving_speed_mps", 0.2, 25.0, 1.0f, g_shared.moving_speed_mps);
    clamp_number("brake_threshold_percent", 0.0, 100.0, 0.01f, g_shared.brake_threshold);
    clamp_number("brake_throttle_percent", 0.0, 100.0, 0.01f, g_shared.brake_throttle_max);
    std::string_view hud_style;
    if (vm::jsonlite::get_string(payload, "hud_style", hud_style))
        g_shared.hud_full.store(hud_style == "full", std::memory_order_relaxed);
    std::string_view pad_shift;
    if (vm::jsonlite::get_string(payload, "pad_shift", pad_shift))
        g_shared.pad_shift_bx.store(pad_shift == "b_x", std::memory_order_relaxed);
}

void VISE_CALL on_settings(void *, vise_str_view_t, vise_str_view_t payload) noexcept
{
    apply_settings(std::string_view(payload.data, payload.len));
}

void VISE_CALL on_input(void *, vise_str_view_t, vise_str_view_t payload) noexcept
{
    const std::string_view json(payload.data, payload.len);
    double throttle = 0.0;
    if (vm::jsonlite::get_number(json, "throttle", throttle)) {
        if (throttle < 0.0)
            throttle = 0.0;
        if (throttle > 1.0)
            throttle = 1.0;
        g_shared.driver_throttle.store(static_cast<float>(throttle));
        g_shared.throttle_known.store(true);
        g_shared.last_throttle_tick.store(g_shared.tick.load(std::memory_order_relaxed));
    }
    double brake = 0.0;
    if (vm::jsonlite::get_number(json, "brake", brake)) {
        if (brake < 0.0)
            brake = 0.0;
        if (brake > 1.0)
            brake = 1.0;
        g_shared.driver_brake.store(static_cast<float>(brake));
        g_shared.throttle_known.store(true);
        g_shared.last_throttle_tick.store(g_shared.tick.load(std::memory_order_relaxed));
    }

    std::string_view shift;
    if (vm::jsonlite::get_string(json, "shift", shift)) {
        if (shift == "up")
            g_shared.pending_shift.store(1);
        else if (shift == "down")
            g_shared.pending_shift.store(-1);
    }

    bool flag = false;
    if (vm::jsonlite::get_bool(json, "ui_open", flag))
        g_shared.ui_open.store(flag);
    if (vm::jsonlite::get_bool(json, "phone_active", flag)) {
        // Disarm before releasing the phone gate on the way out, so a physics
        // thread can never clamp the old manual gear between the two stores.
        if (!flag)
            g_shared.manual_ready.store(false, std::memory_order_release);
        g_shared.phone_active.store(flag, std::memory_order_release);
        g_shared.manual_ready.store(false, std::memory_order_release);
    }
    if (vm::jsonlite::get_bool(json, "weapon_out", flag)) {
        // Same contract as the phone gate: weapon out (gunfight) temporarily
        // falls back to stock automatic and resumes manual in the current gear.
        if (!flag)
            g_shared.manual_ready.store(false, std::memory_order_release);
        g_shared.weapon_out.store(flag, std::memory_order_release);
        g_shared.manual_ready.store(false, std::memory_order_release);
    }
    if (vm::jsonlite::get_bool(json, "forget_car", flag))
        g_shared.pending_forget.store(flag);
    if (vm::jsonlite::get_bool(json, "manual", flag))
        g_shared.pending_mode.store(flag ? 1 : 0);
}

// ---------------------------------------------------------------------------
// Telemetry
// ---------------------------------------------------------------------------
const char *refusal_name(vm::ShiftOutcome outcome) noexcept
{
    switch (outcome) {
    case vm::ShiftOutcome::RefusedTop:
        return "top"; // upshift at the top allowed gear; the only possible refusal
    default:
        return "";
    }
}

void emit_telemetry(const vm::Snapshot &snapshot, bool valid,
                    vm::ShiftOutcome refusal, bool ui_blocked, bool single_gear,
                    bool masked) noexcept
{
    const bool manual = g_shared.mode.load() == static_cast<int>(vm::Mode::Manual);
    const int selected = g_shared.selected.load();
    const bool readable = snapshot.readable;
    const int engaged = readable ? snapshot.engaged : -1;
    const int wanted = readable ? snapshot.wanted : -1;
    const int gears = readable ? snapshot.count : 0;
    const int reverse = readable ? snapshot.reverse : -1;
    const int min_gear = readable ? snapshot.min_gear : -1;
    const int max_gear = readable ? snapshot.max_gear : -1;
    const int first = readable ? snapshot.first : -1;
    const double rpm = readable ? static_cast<double>(vm::rpm_from_rads(snapshot.engine_speed)) : 0.0;
    const double redline = readable ? static_cast<double>(vm::rpm_from_rads(snapshot.top)) : 0.0;
    const double ratio = readable ? static_cast<double>(snapshot.ratio_engaged) : 0.0;

    const bool refused = refusal != vm::ShiftOutcome::None && refusal != vm::ShiftOutcome::Ok;
    const char *reason = refused ? refusal_name(refusal) : "";

    char buffer[1024];
    std::snprintf(buffer, sizeof buffer,
                  "{\"in_vehicle\":%s,\"identified\":%s,\"valid\":%s,\"readable\":%s,"
                  "\"manual\":%s,\"enabled\":%s,\"dry_run\":%s,\"ui_blocked\":%s,"
                  "\"weapon_out\":%s,\"phone_active\":%s,\"phone_screen\":%s,"
                  "\"single_gear\":%s,\"masked\":%s,\"gear\":%d,"
                  "\"engaged\":%d,\"wanted\":%d,\"gears\":%d,\"reverse\":%d,"
                  "\"min\":%d,\"max\":%d,\"first\":%d,\"rpm\":%.0f,"
                  "\"redline\":%.0f,"
                  "\"ratio\":%.3f,\"speed\":%.2f,\"fuel\":%.3f,\"engine_health\":%.3f,"
                  "\"throttle\":%.2f,\"brake\":%.2f,"
                  "\"call_throttle\":%.2f,\"throttle_known\":%s,"
                  "\"refused\":%s,\"reason\":\"%s\"}",
                  g_shared.in_vehicle.load() ? "true" : "false",
                  g_shared.candidate.load() != 0 ? "true" : "false", valid ? "true" : "false",
                  readable ? "true" : "false", manual ? "true" : "false",
                  g_shared.enabled.load() ? "true" : "false",
                  g_shared.dry_run.load() ? "true" : "false",
                  ui_blocked ? "true" : "false",
                  g_shared.weapon_out.load() ? "true" : "false",
                  g_shared.phone_active.load() ? "true" : "false",
                  g_shared.phone_screen_open.load() ? "true" : "false",
                  single_gear ? "true" : "false",
                  masked ? "true" : "false",
                  selected, engaged, wanted, gears,
                  reverse, min_gear, max_gear, first, rpm, redline, ratio,
                  static_cast<double>(g_shared.player_speed),
                  static_cast<double>(g_shared.vehicle_fuel),
                  static_cast<double>(g_shared.engine_health),
                  static_cast<double>(g_shared.driver_throttle.load()),
                  static_cast<double>(g_shared.driver_brake.load()),
                  static_cast<double>(g_shared.player_throttle.load()),
                  g_shared.throttle_known.load() ? "true" : "false",
                  refused ? "true" : "false", reason);

    g_host.emit_event(kTelemetryEvent, buffer, VISE_EVENT_EMIT_NONE);
}

// ---------------------------------------------------------------------------
// Tick
// ---------------------------------------------------------------------------
void emit_raw_shift_input(bool active) noexcept
{
    Shared &shared = g_shared;
    if (!active) {
        // B/X are not masked, so the script reads the normal pad API. Do not
        // poll XInput or emit raw events at all (auto, on foot, menus).
        shared.raw_initialized = false;
        shared.raw_b = false;
        shared.raw_x = false;
        return;
    }
    if (g_get_raw_state == nullptr || !g_has_events)
        return;
    struct RawState {
        std::uint32_t packet;
        std::uint16_t buttons;
        std::uint8_t left_trigger;
        std::uint8_t right_trigger;
        std::int16_t left_x;
        std::int16_t left_y;
        std::int16_t right_x;
        std::int16_t right_y;
    } state{};
    if (g_get_raw_state(0, &state) != 0)
        return;
    const bool b = (state.buttons & 0x2000u) != 0;
    const bool x = (state.buttons & 0x4000u) != 0;
    const bool first = !shared.raw_initialized;
    // Only send B/X state changes instead of a 60 Hz event stream. The script
    // keeps the last payload, so b_down/x_down stay accurate while masking.
    if (!first && b == shared.raw_b && x == shared.raw_x)
        return;
    const bool b_just = !first && b && !shared.raw_b;
    const bool x_just = !first && x && !shared.raw_x;
    shared.raw_initialized = true;
    shared.raw_b = b;
    shared.raw_x = x;
    char buffer[96];
    std::snprintf(buffer, sizeof buffer,
                  "{\"b_down\":%s,\"b_just\":%s,\"x_down\":%s,\"x_just\":%s}",
                  b ? "true" : "false", b_just ? "true" : "false",
                  x ? "true" : "false", x_just ? "true" : "false");
    g_host.emit_event(kRawInputEvent, buffer, VISE_EVENT_EMIT_NONE);
}

// VISE_MANUALS_LOG=1: one summary line a second, on every tick path (manual
// in a vehicle, automatic with or without the full gauge, and on foot) so a
// dry run or a mode switch can be followed from the log.
void log_tick_summary(Shared &shared, bool in_vehicle, double dt_seconds,
                      const vm::Snapshot *snapshot, bool valid) noexcept
{
    if (!g_logging)
        return;
    shared.since_log += dt_seconds;
    if (shared.since_log < kLogInterval)
        return;
    shared.since_log = 0.0;
    const bool readable = valid && snapshot != nullptr;
    const void *candidate = reinterpret_cast<const void *>(
        shared.candidate.load(std::memory_order_relaxed));
    char line[320];
    std::snprintf(line, sizeof line,
                  "vise-manuals: car=%s gearbox=%p gear=%d engaged=%d wanted=%d "
                  "rpm=%.0f throttle=%.2f%s mode=%s writes=%llu",
                  in_vehicle ? "yes" : "no", candidate,
                  shared.selected.load(std::memory_order_relaxed),
                  readable ? snapshot->engaged : -1, readable ? snapshot->wanted : -1,
                  readable ? static_cast<double>(vm::rpm_from_rads(snapshot->engine_speed))
                           : 0.0,
                  static_cast<double>(shared.driver_throttle.load()),
                  shared.throttle_known.load() ? "" : " (unknown)",
                  shared.mode.load() == static_cast<int>(vm::Mode::Manual) ? "manual"
                                                                           : "auto",
                  static_cast<unsigned long long>(shared.writes.load()));
    g_host.log(VISE_LOG_INFO, line);
}

void handle_pending_forget(Shared &shared) noexcept
{
    if (!shared.pending_forget.exchange(false, std::memory_order_relaxed))
        return;
    shared.candidate.store(0, std::memory_order_relaxed);
    shared.candidate_seen.store(0, std::memory_order_relaxed);
    shared.selector.clear_selection();
    shared.selected.store(vm::kNoGear, std::memory_order_relaxed);
    shared.manual_ready.store(false, std::memory_order_release);
    shared.stop_tracker.reset();
    // Drop the exact vehicle -> gearbox link too: update_exact_gearbox would
    // otherwise early-return on the cached vehicle handle and the car would
    // never be looked up again. The one-shot retry lets the minimal automatic
    // path (indicator/off) link it again without paying for it every tick.
    if (shared.exact_gearbox.exchange(0, std::memory_order_relaxed) != 0)
        g_host.log(VISE_LOG_INFO, "vise-manuals: exact gearbox cleared (re-identify car)");
    shared.player_vehicle.store(0, std::memory_order_relaxed);
    shared.snapshot_gearbox.store(0, std::memory_order_relaxed);
    shared.last_vehicle_lo = 0;
    shared.last_vehicle_hi = 0;
    shared.last_exact = 0;
    shared.relink_after_forget = true;
    bool expected = false;
    if (shared.finder_busy.compare_exchange_strong(expected, true,
                                                   std::memory_order_acquire)) {
        shared.finder.reset();
        shared.finder_busy.store(false, std::memory_order_release);
    } else {
        shared.pending_forget.store(true, std::memory_order_relaxed);
    }
}

void log_fault_change(Shared &shared) noexcept
{
    const std::uint32_t faults = shared.faults.load(std::memory_order_relaxed);
    if (faults == shared.last_faults)
        return;
    shared.last_faults = faults;
    char line[192];
    std::snprintf(line, sizeof line,
                  "vise-manuals: gearbox read faulted (%u); %s", faults,
                  shared.faulted_off.load() ? "the mod is off for this session"
                                            : "still trying");
    g_host.log(VISE_LOG_WARN, line);
}

void VISE_CALL on_tick(void *, double dt_seconds)
{
    Shared &shared = g_shared;
    const std::uint64_t tick = shared.tick.fetch_add(1u, std::memory_order_relaxed) + 1u;

    // Mode switches are processed first so automatic ticks can take a minimal
    // pass-through path, and the tick a switch to manual arrives runs the full
    // manual path immediately.
    const int requested_mode = shared.pending_mode.exchange(-1);
    if (requested_mode >= 0) {
        const bool want_manual = requested_mode != 0;
        const vm::Mode wanted = want_manual ? vm::Mode::Manual : vm::Mode::Auto;
        // The script re-sends its settings every few seconds; only a real
        // change may reset the selection or wait for a fresh snapshot.
        if (shared.selector.mode() != wanted) {
            // Automatic bypasses the detour, so any snapshot we still hold is
            // from the last manual session. Wait for a snapshot published after
            // this mode switch before choosing the gear.
            shared.selector.set_mode(wanted, vm::Snapshot{});
            shared.force_first_gear = false;
            shared.manual_init_pending = want_manual;
            // Manual entry adopts the gear that is in the box right now; only a
            // car change while already in manual forces the lowest forward gear.
            shared.manual_entry_adopt = want_manual;
            shared.manual_ready.store(false, std::memory_order_release);
            if (want_manual)
                shared.manual_init_seq = shared.snap_seq.load(std::memory_order_acquire);
            g_host.log(VISE_LOG_INFO, want_manual
                                          ? "vise-manuals: manual mode"
                                          : "vise-manuals: automatic mode (pass-through)");
        }
    }

    // Automatic mode is a pure pass-through: no player/gearbox resolution, no
    // pause/shop/list/phone screen checks, no raw XInput poll, no snapshot
    // read. Only a 10 Hz telemetry heartbeat (with a low-rate in-vehicle query
    // for the script) and the cheap event/forget handling run here.
    //
    // With the 2.0 full gauge active the tick keeps live speed, a read-only
    // snapshot of the player's exact gearbox (for tach/gear in automatic),
    // fuel/engine health and the same UI gate running while in a vehicle; on
    // foot it still only runs the 10 Hz heartbeat. The detour never clamps in
    // automatic.
    if (shared.selector.mode() != vm::Mode::Manual) {
        if (shared.phone_screen_open.load(std::memory_order_relaxed)) {
            shared.manual_ready.store(false, std::memory_order_release);
            shared.phone_screen_open.store(false, std::memory_order_release);
        }
        shared.mode.store(static_cast<int>(vm::Mode::Auto), std::memory_order_relaxed);
        shared.selected.store(vm::kNoGear, std::memory_order_relaxed);
        shared.manual_ready.store(false, std::memory_order_release);
        shared.stop_tracker.reset();
        shared.pending_shift.exchange(0, std::memory_order_relaxed);
        handle_pending_forget(shared);
        if (shared.last_shift_masked) {
            shared.last_shift_masked = false;
            shared.since_telemetry = kTelemetryInterval;
        }
        update_input_suppress(false);
        emit_raw_shift_input(false);
        const bool full_gauge = shared.hud_full.load(std::memory_order_relaxed);
        if (full_gauge && shared.in_vehicle.load(std::memory_order_relaxed)) {
            vise::NativeHandle ped{};
            bool in_vehicle = false;
            float speed = 0.0f;
            if (query_player(ped)) {
                const bool sitting = query_bool(kIsPedSittingInAnyVehicle, ped);
                const bool on_foot = query_bool(kIsPedOnFoot, ped);
                in_vehicle = sitting && !on_foot;
                if (in_vehicle)
                    speed = query_speed(ped);
            }
            const bool was_in_vehicle = shared.in_vehicle.load(std::memory_order_relaxed);
            const bool vehicle_changed = in_vehicle != was_in_vehicle;
            shared.in_vehicle.store(in_vehicle);
            shared.player_speed = speed;
            if (in_vehicle != shared.last_reported_in_vehicle) {
                shared.last_reported_in_vehicle = in_vehicle;
                shared.since_telemetry = kTelemetryInterval;
            }
            shared.auto_link_accum += dt_seconds;
            if (vehicle_changed || !in_vehicle ||
                shared.auto_link_accum >= kAutoLinkCheckInterval) {
                shared.auto_link_accum = 0.0;
                update_exact_gearbox(ped, in_vehicle);
                shared.relink_after_forget = false;
            }
            update_cluster_sensors(shared, ped, in_vehicle, dt_seconds);
            shared.auto_ui_accum += dt_seconds;
            if (!shared.auto_ui_valid || !in_vehicle ||
                shared.auto_ui_accum >= kAutoUiCheckInterval) {
                shared.auto_ui_accum = 0.0;
                shared.auto_ui_valid = in_vehicle;
                const bool phone_screen_open =
                    in_vehicle && (hud_screen_open(kCellphoneHash) ||
                                   hud_screen_open(kCellphoneCameraHash));
                // Also published in telemetry (phone_screen) so a stuck phone
                // gate can be told apart from VISE's phone_active flag.
                shared.phone_screen_open.store(phone_screen_open, std::memory_order_release);
                const bool shop_menu_open = in_vehicle && hud_screen_open(kShopMenuHash);
                const bool list_menu_open = in_vehicle && ui_list_menu_open();
                shared.auto_ui_blocked =
                    phone_screen_open || shop_menu_open || list_menu_open;
            }
            // Pause is cheap (the native plus a few plain reads) and runs every
            // tick so the gauge hides the moment the pause menu opens instead of
            // waiting for the next 10 Hz screen check.
            const bool paused = in_vehicle && game_paused_now();
            const bool phone_active = shared.phone_active.load(std::memory_order_relaxed);
            const bool weapon_out = shared.weapon_out.load(std::memory_order_relaxed);
            const bool ui_blocked =
                paused || shared.auto_ui_blocked ||
                shared.ui_open.load(std::memory_order_relaxed) || phone_active ||
                weapon_out || g_host.is_menu_open();
            if (ui_blocked != shared.last_ui_blocked) {
                shared.last_ui_blocked = ui_blocked;
                shared.since_telemetry = kFullTelemetryInterval; // hide/show at once
            }
            shared.last_in_vehicle = in_vehicle;
            shared.last_single_gear = false;
            shared.last_stock_auto = phone_active || weapon_out;
            shared.since_telemetry += dt_seconds;
            if (shared.since_telemetry >= kFullTelemetryInterval) {
                shared.since_telemetry = 0.0;
                vm::Snapshot snapshot;
                std::uint32_t snapshot_seq = 0;
                bool valid = false;
                const std::uintptr_t exact_now =
                    shared.exact_gearbox.load(std::memory_order_relaxed);
                if (in_vehicle && exact_now != 0 &&
                    shared.snapshot_gearbox.load(std::memory_order_relaxed) == exact_now)
                    valid = read_snapshot(snapshot, &snapshot_seq) && vm::plausible(snapshot);
                emit_telemetry(snapshot, valid, vm::ShiftOutcome::None, ui_blocked, false, false);
            }
            log_fault_change(shared);
            log_tick_summary(shared, in_vehicle, dt_seconds, nullptr, false);
            return;
        }
        shared.auto_ui_valid = false;
        shared.auto_ui_accum = 0.0;
        shared.auto_ui_blocked = false;
        shared.auto_link_accum = 0.0;
        if (!full_gauge)
            reset_cluster_sensors(shared);
        shared.since_telemetry += dt_seconds;
        if (shared.since_telemetry >= kTelemetryInterval) {
            shared.since_telemetry = 0.0;
            vise::NativeHandle ped{};
            bool in_vehicle = false;
            float speed = 0.0f;
            if (query_player(ped)) {
                const bool sitting = query_bool(kIsPedSittingInAnyVehicle, ped);
                const bool on_foot = query_bool(kIsPedOnFoot, ped);
                in_vehicle = sitting && !on_foot;
                if (in_vehicle)
                    speed = query_speed(ped);
            }
            shared.in_vehicle.store(in_vehicle);
            shared.player_speed = speed;
            shared.last_reported_in_vehicle = in_vehicle;
            shared.last_in_vehicle = in_vehicle;
            if (full_gauge) {
                update_exact_gearbox(ped, in_vehicle);
                update_cluster_sensors(shared, ped, in_vehicle, dt_seconds);
            } else if (shared.relink_after_forget && in_vehicle) {
                // "Re-identify car" in the minimal automatic path: one-shot
                // link so telemetry `identified` and the next manual entry
                // see the car again, without adding work to every auto tick.
                shared.relink_after_forget = false;
                update_exact_gearbox(ped, in_vehicle);
            }
            vm::Snapshot snapshot;
            std::uint32_t snapshot_seq = 0;
            const bool valid = read_snapshot(snapshot, &snapshot_seq) && vm::plausible(snapshot);
            const bool phone_active = shared.phone_active.load(std::memory_order_relaxed);
            const bool weapon_out = shared.weapon_out.load(std::memory_order_relaxed);
            const bool ui_blocked = shared.ui_open.load(std::memory_order_relaxed) ||
                                    phone_active || weapon_out || g_host.is_menu_open();
            shared.last_ui_blocked = ui_blocked;
            shared.last_single_gear = false;
            shared.last_stock_auto = phone_active || weapon_out;
            emit_telemetry(snapshot, valid, vm::ShiftOutcome::None, ui_blocked, false, false);
        }
        log_fault_change(shared);
        log_tick_summary(shared, shared.in_vehicle.load(std::memory_order_relaxed), dt_seconds,
                         nullptr, false);
        return;
    }

    // Where the player is, by the game's own word.
    vise::NativeHandle ped{};
    bool in_vehicle = false;
    float speed = 0.0f;
    if (query_player(ped)) {
        const bool sitting = query_bool(kIsPedSittingInAnyVehicle, ped);
        const bool on_foot = query_bool(kIsPedOnFoot, ped);
        in_vehicle = sitting && !on_foot;
        if (in_vehicle)
            speed = query_speed(ped);
    }
    shared.in_vehicle.store(in_vehicle);
    shared.player_speed = speed;
    if (in_vehicle != shared.last_reported_in_vehicle) {
        shared.last_reported_in_vehicle = in_vehicle;
        shared.since_telemetry = kTelemetryInterval; // tell the script at once
    }
    update_exact_gearbox(ped, in_vehicle);
    if (in_vehicle)
        shared.relink_after_forget = false;

    // Manual on foot: no clamping, B/X masking, HUD card or menu checks apply.
    // Skip the HUD screen table, pause native, list-menu reads, snapshot read
    // and raw input poll; keep only player detection, stale-input bookkeeping
    // and the 10 Hz telemetry heartbeat.
    if (!in_vehicle) {
        if (shared.last_in_vehicle) {
            shared.selector.clear_selection();
            shared.selected.store(vm::kNoGear, std::memory_order_relaxed);
            shared.candidate.store(0, std::memory_order_relaxed);
            shared.force_first_gear = false;
            shared.manual_init_pending = false;
            shared.stop_tracker.reset();
            shared.manual_ready.store(false, std::memory_order_release);
        }
        // On foot nothing is adopted: entering a car in manual is a new car
        // (lowest forward gear even if the mode was switched on foot).
        shared.manual_entry_adopt = false;
        shared.last_car_exact = 0;
        shared.last_in_vehicle = false;
        if (shared.throttle_known.load(std::memory_order_relaxed) &&
            tick - shared.last_throttle_tick.load(std::memory_order_relaxed) >
                kThrottleStaleTicks)
            shared.throttle_known.store(false, std::memory_order_relaxed);
        shared.pending_shift.exchange(0, std::memory_order_relaxed);
        handle_pending_forget(shared);
        if (shared.phone_screen_open.load(std::memory_order_relaxed)) {
            shared.manual_ready.store(false, std::memory_order_release);
            shared.phone_screen_open.store(false, std::memory_order_release);
        }
        shared.mode.store(static_cast<int>(vm::Mode::Manual), std::memory_order_relaxed);
        shared.selected.store(vm::kNoGear, std::memory_order_relaxed);
        shared.manual_ready.store(false, std::memory_order_release);
        shared.stop_tracker.reset();
        if (shared.last_shift_masked) {
            shared.last_shift_masked = false;
            shared.since_telemetry = kTelemetryInterval;
        }
        update_input_suppress(false);
        emit_raw_shift_input(false);
        const bool phone_active = shared.phone_active.load(std::memory_order_relaxed);
        const bool weapon_out = shared.weapon_out.load(std::memory_order_relaxed);
        const bool ui_blocked = shared.ui_open.load(std::memory_order_relaxed) ||
                                phone_active || weapon_out || g_host.is_menu_open();
        shared.last_stock_auto = phone_active || weapon_out;
        if (ui_blocked != shared.last_ui_blocked) {
            shared.last_ui_blocked = ui_blocked;
            shared.since_telemetry = kTelemetryInterval;
        }
        if (shared.last_single_gear) {
            shared.last_single_gear = false;
            shared.since_telemetry = kTelemetryInterval;
        }
        reset_cluster_sensors(shared);
        shared.since_telemetry += dt_seconds;
        if (shared.since_telemetry >= kTelemetryInterval) {
            shared.since_telemetry = 0.0;
            vm::Snapshot snapshot;
            std::uint32_t snapshot_seq = 0;
            const bool valid = read_snapshot(snapshot, &snapshot_seq) && vm::plausible(snapshot);
            emit_telemetry(snapshot, valid, shared.refusal, ui_blocked, false, false);
        }
        log_fault_change(shared);
        log_tick_summary(shared, false, dt_seconds, nullptr, false);
        return;
    }

    // In vehicle manual path. Pause and menu checks only run here.
    shared.auto_ui_valid = false;
    shared.auto_ui_accum = 0.0;
    shared.auto_ui_blocked = false;
    shared.auto_link_accum = 0.0;
    const bool paused = game_paused_now();

    // The phone can also open directly into an app (e.g. a text prompt) without
    // registering VISE's phone-home object, so watch the cellphone HUD screen as
    // well. Disarm manual_ready before clearing on the way out so the detour
    // never clamps between the two stores.
    const bool phone_screen_open =
        in_vehicle && (hud_screen_open(kCellphoneHash) ||
                       hud_screen_open(kCellphoneCameraHash));
    if (phone_screen_open != shared.phone_screen_open.load(std::memory_order_relaxed)) {
        if (!phone_screen_open)
            shared.manual_ready.store(false, std::memory_order_release);
        shared.phone_screen_open.store(phone_screen_open, std::memory_order_release);
        shared.manual_ready.store(false, std::memory_order_release);
    }

    const bool phone_active = shared.phone_active.load(std::memory_order_relaxed);
    const bool weapon_out = shared.weapon_out.load(std::memory_order_relaxed);
    // Temporary stock-auto states: phone/call (including direct phone screens),
    // weapon out (gunfight). Both bypass clamping, release B/X and hide the HUD,
    // then resume manual in the car's current gear when they end.
    const bool stock_auto = phone_active || phone_screen_open || weapon_out;
    const bool shop_menu_open = in_vehicle && hud_screen_open(kShopMenuHash);
    const bool list_menu_open = in_vehicle && ui_list_menu_open();
    // One UI-blocking criterion shared by B/X passthrough and the HUD: pause
    // (pause native plus out-of-play flags and PauseMenu / QuickSelect screens),
    // map, phone/call/direct phone screens, weapon out, VISE overlay menu, shop
    // menus (Pay 'n' Spray / auto shop / mod shop) and the game's list menu
    // (service station REFUEL / REPAIR / BACK etc.).
    const bool ui_blocked =
        paused || shared.ui_open.load(std::memory_order_relaxed) || stock_auto ||
        g_host.is_menu_open() || shop_menu_open || list_menu_open;

    if (!in_vehicle && shared.last_in_vehicle) {
        shared.selector.clear_selection();
        shared.selected.store(vm::kNoGear);
        shared.candidate.store(0);
        shared.force_first_gear = false;
        shared.manual_init_pending = false;
        shared.stop_tracker.reset();
        shared.manual_ready.store(false, std::memory_order_release);
    }
    shared.last_in_vehicle = in_vehicle;

    // A camera or a menu with the pad held still is not a claim about the car.
    if (shared.throttle_known.load() &&
        tick - shared.last_throttle_tick.load(std::memory_order_relaxed) > kThrottleStaleTicks)
        shared.throttle_known.store(false);

    if (shared.candidate.load(std::memory_order_relaxed) != 0 &&
        tick - shared.candidate_seen.load(std::memory_order_relaxed) > vm::kStaleTicks)
        shared.candidate.store(0);

    handle_pending_forget(shared);

    vm::Snapshot snapshot;
    std::uint32_t snapshot_seq = 0;
    const bool valid = read_snapshot(snapshot, &snapshot_seq) && vm::plausible(snapshot);
    const std::uintptr_t exact_now = shared.exact_gearbox.load(std::memory_order_relaxed);
    const std::uintptr_t published_now =
        shared.snapshot_gearbox.load(std::memory_order_relaxed);
    const bool single_gear =
        snapshot.readable && vm::has_single_forward_gear(snapshot) &&
        (exact_now == 0 || published_now == exact_now);

    // A new car always starts from the lowest forward gear in manual, never
    // from whatever gear the previous car (or the new car's automatic box)
    // happened to be in. Wait for a snapshot published by that car's gearbox.
    // Switching automatic -> manual is not a car change: the gearbox is linked
    // for the first time on the first manual tick (or was linked read-only in
    // automatic), and manual entry adopts the car's current forward gear, so
    // `manual_entry_adopt` skips the force-first rule for that link.
    if (exact_now != shared.last_car_exact) {
        shared.last_car_exact = exact_now;
        if (exact_now != 0 && shared.selector.mode() == vm::Mode::Manual) {
            if (!shared.manual_entry_adopt) {
                shared.selector.clear_selection();
                shared.force_first_gear = true;
                shared.manual_init_pending = true;
                shared.manual_ready.store(false, std::memory_order_release);
                shared.manual_init_seq = shared.snap_seq.load(std::memory_order_acquire);
            }
        } else if (shared.selector.mode() != vm::Mode::Manual) {
            shared.force_first_gear = false;
            shared.manual_init_pending = false;
        }
    }

    // On the phone/call or with a weapon out the transmission runs stock
    // automatic (the detour bypasses while stock_auto is true). When it ends,
    // manual resumes in whatever gear the car is in now: wait for a fresh
    // snapshot, then adopt its engaged gear instead of jumping back to the old
    // selection.
    if (shared.last_stock_auto && !stock_auto) {
        if (shared.selector.mode() == vm::Mode::Manual && in_vehicle) {
            shared.selector.clear_selection();
            shared.manual_ready.store(false, std::memory_order_release);
            shared.manual_init_pending = true;
            shared.manual_init_seq = shared.snap_seq.load(std::memory_order_acquire);
            // If a car change happened while temporarily automatic, keep its
            // force-first rule.
            g_host.log(VISE_LOG_INFO,
                       "vise-manuals: phone/call/weapon ended; resuming manual in the current gear");
        }
    }
    shared.last_stock_auto = stock_auto;

    if (in_vehicle && !stock_auto) {
        if (shared.manual_init_pending) {
            const std::uintptr_t published =
                shared.snapshot_gearbox.load(std::memory_order_relaxed);
            const bool fresh = valid && published != 0 &&
                               (exact_now == 0 || published == exact_now) &&
                               snapshot_seq > shared.manual_init_seq;
            if (fresh) {
                if (shared.force_first_gear)
                    shared.selector.reset_to_first(snapshot);
                else
                    shared.selector.adopt_if_needed(snapshot);
                shared.manual_init_pending = false;
                shared.force_first_gear = false;
                shared.manual_entry_adopt = false;
            }
        } else {
            shared.selector.adopt_if_needed(snapshot);
        }
    }

    // Near-stop roll to 1st: once the car has been moving above the re-arm
    // speed and then slows to the roll speed while braking (LT held without
    // meaningful throttle), roll straight to the lowest forward gear so the car
    // reaches a real stop and the stock LT brake-to-reverse path works. Only
    // fires while braking; coasting or low-speed launches leave the gear alone.
    if (!in_vehicle || stock_auto || single_gear ||
        shared.selector.mode() != vm::Mode::Manual || shared.manual_init_pending || !valid) {
        shared.stop_tracker.reset();
    } else {
        const bool inputs_known = shared.throttle_known.load(std::memory_order_relaxed);
        const float brake = shared.driver_brake.load(std::memory_order_relaxed);
        const float driver_throttle = shared.driver_throttle.load(std::memory_order_relaxed);
        const float brake_threshold = shared.brake_threshold.load(std::memory_order_relaxed);
        const float brake_throttle_max =
            shared.brake_throttle_max.load(std::memory_order_relaxed);
        const bool braking = vm::braking_for_roll(brake, inputs_known, driver_throttle,
                                                  brake_threshold, brake_throttle_max);
        float roll_speed = shared.roll_speed_mps.load(std::memory_order_relaxed);
        float moving_speed = shared.moving_speed_mps.load(std::memory_order_relaxed);
        if (!(moving_speed > roll_speed + 0.05f))
            moving_speed = roll_speed + 0.05f;
        if (shared.stop_tracker.update(speed, roll_speed, moving_speed, braking)) {
            if (shared.selector.selected() > vm::lowest_forward(snapshot))
                shared.selector.reset_to_first(snapshot);
        }
    }

    const int shift = shared.pending_shift.exchange(0);
    vm::ShiftResult result;
    vm::ShiftOutcome outcome = vm::ShiftOutcome::None;
    if (shift != 0 && valid && in_vehicle && !stock_auto && !single_gear) {
        result = shift > 0 ? shared.selector.up(snapshot) : shared.selector.down(snapshot);
        outcome = result.outcome;
    }

    shared.mode.store(static_cast<int>(shared.selector.mode()));
    shared.selected.store(shared.selector.selected());
    shared.manual_ready.store(in_vehicle && !stock_auto && !single_gear &&
                                  shared.selector.mode() == vm::Mode::Manual &&
                                  !shared.manual_init_pending &&
                                  shared.selector.selected() >= 0,
                              std::memory_order_release);
    // One-gear cars behave as automatic: no HUD card, no B/X capture and no
    // clamping; the stock transmission drives them. With pad_shift = "dpad" or
    // "none" B/X are not the shift buttons, so they stay with the game (the
    // script reads the normal pad API for the B+X mode combo).
    const bool suppress_shift_buttons =
        in_vehicle &&
        shared.mode.load(std::memory_order_relaxed) == static_cast<int>(vm::Mode::Manual) &&
        shared.manual_ready.load(std::memory_order_relaxed) &&
        shared.enabled.load(std::memory_order_relaxed) &&
        shared.pad_shift_bx.load(std::memory_order_relaxed) &&
        !shared.faulted_off.load(std::memory_order_relaxed) && !ui_blocked &&
        g_has_events;
    update_input_suppress(suppress_shift_buttons);
    emit_raw_shift_input(suppress_shift_buttons);
    if (suppress_shift_buttons != shared.last_shift_masked) {
        shared.last_shift_masked = suppress_shift_buttons;
        shared.since_telemetry = kTelemetryInterval;
    }

    if (outcome != vm::ShiftOutcome::None && outcome != vm::ShiftOutcome::Ok) {
        shared.refusal = outcome;
        shared.refusal_age = 0.0;
        shared.since_telemetry = kTelemetryInterval; // tell the HUD at once
    } else {
        shared.refusal_age += dt_seconds;
        if (shared.refusal_age >= 0.9)
            shared.refusal = vm::ShiftOutcome::None;
    }

    if (ui_blocked != shared.last_ui_blocked) {
        shared.last_ui_blocked = ui_blocked;
        shared.since_telemetry = kTelemetryInterval; // hide/show the HUD at once
    }
    if (single_gear != shared.last_single_gear) {
        shared.last_single_gear = single_gear;
        shared.since_telemetry = kTelemetryInterval; // hide/show the HUD at once
    }

    const bool full_gauge = shared.hud_full.load(std::memory_order_relaxed);
    if (full_gauge)
        update_cluster_sensors(shared, ped, true, dt_seconds);
    else
        reset_cluster_sensors(shared);

    shared.since_telemetry += dt_seconds;
    const double telemetry_interval =
        full_gauge ? kFullTelemetryInterval : kTelemetryInterval;
    if (shared.since_telemetry >= telemetry_interval) {
        shared.since_telemetry = 0.0;
        emit_telemetry(snapshot, valid, shared.refusal, ui_blocked, single_gear,
                       suppress_shift_buttons);
    }

    log_fault_change(shared);
    log_tick_summary(shared, in_vehicle, dt_seconds, &snapshot, valid);
}

// ---------------------------------------------------------------------------
// Init
// ---------------------------------------------------------------------------
const char *why(vise_status_t status) noexcept
{
    switch (status) {
    case VISE_ERR_NOT_FOUND:
        return "not game build 1.0.2.1 (the gearbox update starts with other bytes)";
    case VISE_ERR_NOT_SUPPORTED:
        return "VISE cannot hook this function (the log says why)";
    case VISE_ERR_ALREADY_REGISTERED:
        return "another plugin already hooks the gearbox update";
    case VISE_ERR_UNAVAILABLE:
        return "the function is in use right now";
    case VISE_ERR_OUT_OF_MEMORY:
        return "no free hook";
    default:
        return "see the VISE log";
    }
}

// The header is ABI 1.6, but every call into the host is slot-checked, so an
// older host can load the plugin, be told there are no hooks and stay harmless.
// Only the parts this plugin actually needs are required up front.
vise_status_t accept_host(const vise_host_api_v1 *host) noexcept
{
    if (host == nullptr)
        return VISE_ERR_INVALID_ARG;
    if (host->abi_major != VISE_ABI_MAJOR)
        return VISE_ERR_ABI_MISMATCH;
    if (host->size < offsetof(vise_host_api_v1, invoke_native) +
                         sizeof(host->invoke_native))
        return VISE_ERR_ABI_MISMATCH;
    return VISE_OK;
}

} // namespace

VISE_PLUGIN_ENTRY(const vise_host_api_v1 *host, vise_plugin_info_v1 *info)
{
    const vise::Host api(host);
    if (const auto status = accept_host(host); status != VISE_OK)
        return status;
    if (g_started)
        return VISE_ERR_ALREADY_REGISTERED;
    // Keep in step with packages/vise_manuals/vise.mod.json.
    if (const auto status = vise::fill_info(info, "vise-manuals", "2.0.0", "gneel");
        status != VISE_OK)
        return status;

    // We need 1.1 (natives). Declaring that instead of the header's 1.6 is what
    // lets a 1.5 host accept the plugin and run it as a no-op.
    info->abi_minor = 1;

    g_host = api;
    g_has_events = api.has_events();
    vise_target_image_info_v1 image{};
    image.size = sizeof image;
    if (api.target_image(&image) == VISE_OK)
        g_image_base = static_cast<std::uintptr_t>(image.base_address);
    attach_input_suppress();

    if (const char *value = std::getenv("VISE_MANUALS_LOG"))
        g_logging = value[0] == '1';
    if (const char *value = std::getenv("VISE_MANUALS_DRY_RUN"))
        g_shared.dry_run.store(value[0] == '1');
    if (const char *value = std::getenv("VISE_MANUALS_START_MANUAL"))
        g_start_manual = value[0] == '1';

    g_shared.mode.store(static_cast<int>(g_start_manual ? vm::Mode::Manual : vm::Mode::Auto));
    g_shared.selector.set_mode(g_start_manual ? vm::Mode::Manual : vm::Mode::Auto,
                               vm::Snapshot{});

    // The offline SDK host, the Linux build and VISE before ABI 1.6 have no
    // hooks. Stay loaded and say so.
    if (!api.has_hooks()) {
        api.log(VISE_LOG_INFO, "vise-manuals: this host has no function hooks; nothing to do");
        g_started = true;
        return VISE_OK;
    }

    if (api.has_events()) {
        (void)api.subscribe_event(kInputEvent, &on_input, nullptr, &g_input_sub);
        (void)api.subscribe_event(kSettingsEvent, &on_settings, nullptr, &g_settings_sub);
    }

    const auto status = api.register_hook(kGearboxUpdateRva, &on_gearbox_update, &g_original,
                                          &g_hook, kGearboxUpdateStart);
    if (status != VISE_OK) {
        char line[192];
        std::snprintf(line, sizeof line, "vise-manuals: no gearbox hook, %s", why(status));
        api.log(VISE_LOG_WARN, line);
        g_started = true;
        return VISE_OK; // stay loaded, do nothing
    }

    (void)api.register_tick(&on_tick, nullptr, &g_tick);

    char line[256];
    std::snprintf(line, sizeof line,
                  "vise-manuals: hooked the gearbox update (rva 0x%llx); %s%s",
                  static_cast<unsigned long long>(kGearboxUpdateRva),
                  g_start_manual ? "starting in manual" : "starting in automatic",
                  g_shared.dry_run.load() ? ", dry run" : "");
    api.log(VISE_LOG_INFO, line);
    g_started = true;
    return VISE_OK;
}

VISE_PLUGIN_SHUTDOWN(const vise_host_api_v1 *host)
{
    if (g_host.get() != host)
        return;
    // VISE removed the hook before calling this. A call already inside the
    // detour still finishes there, so the state stays alive; it only uses
    // atomics and g_original, both valid for the life of the process.
    update_input_suppress(false);
    (void)g_host.unregister_tick(g_tick);
    if (vise_handle_valid(g_settings_sub))
        (void)g_host.unsubscribe_event(g_settings_sub);
    if (vise_handle_valid(g_input_sub))
        (void)g_host.unsubscribe_event(g_input_sub);
    g_host.log(VISE_LOG_INFO, "vise-manuals: shutdown");
    g_tick = {};
    g_hook = {};
    g_input_sub = {};
    g_settings_sub = {};
    g_started = false;
}
