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
// No clutch. LT stays a brake, and reverse is a gear the driver selects.

#include <vise.hpp>

#include "gearbox.hpp"
#include "gearbox_read.hpp"
#include "json_lite.hpp"
#include "manual_logic.hpp"

#include <array>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string_view>

#if defined(_MSC_VER)
#include <excpt.h>
#endif

namespace {

// ---------------------------------------------------------------------------
// Build-specific facts (1.0.2.1). Cross-checked before any write.
// ---------------------------------------------------------------------------
constexpr std::uint64_t kGearboxUpdateRva = 0x5199c60ULL;
constexpr std::array<std::uint8_t, 8> kGearboxUpdateStart = {0x41, 0x57, 0x41, 0x56,
                                                              0x41, 0x55, 0x41, 0x54};

// The update's own signature: gearbox, an unused float, throttle, idle, top,
// and the engine speed on the stack. Forwarded unchanged; the float return is a
// hedge for a `void` function (callers ignore xmm0) and correct if it returns a
// float.
using UpdateFn = float(void *gearbox, float unused, float throttle, float idle,
                       float top, float engine_speed);

UpdateFn *g_original = nullptr;

constexpr std::uint64_t kPlayerPedId = 0x6471F11FF69D8A77ULL;
constexpr std::uint64_t kIsPedSittingInAnyVehicle = 0x124601077D955A79ULL;
constexpr std::uint64_t kIsPedOnFoot = 0x4C80A64DFE011982ULL;
constexpr std::uint64_t kGetEntitySpeed = 0x5ACC207E04945AEFULL;

constexpr const char *kTelemetryEvent = "vise:manuals.telemetry";
constexpr const char *kInputEvent = "vise:manuals.input";
constexpr const char *kSettingsEvent = "vise:manuals.settings";

constexpr int kThrottleStaleTicks = 30; // ~0.5 s at 60 Hz
constexpr double kTelemetryInterval = 0.1;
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
    std::atomic<bool> enabled{true};
    std::atomic<bool> dry_run{false};
    std::atomic<int> mode{static_cast<int>(vm::Mode::Auto)};
    std::atomic<int> selected{vm::kNoGear};

    // Written by event callbacks, consumed by the tick.
    std::atomic<int> pending_mode{-1};
    std::atomic<int> pending_shift{0};
    std::atomic<bool> reverse_is_gear{true};
    std::atomic<int> over_rev_percent{115};
    std::atomic<std::uint64_t> last_throttle_tick{0};

    // Diagnostics.
    std::atomic<std::uint64_t> calls{0};
    std::atomic<std::uint64_t> writes{0};
    std::atomic<std::uint32_t> faults{0};
    std::atomic<bool> faulted_off{false};
    std::atomic<bool> invalid_snapshot{false};

    // Tick-thread only.
    vm::Selector selector{};
    float player_speed = 0.0f;
    double since_telemetry = 0.0;
    double since_log = 0.0;
    bool last_in_vehicle = false;
    vm::ShiftOutcome refusal = vm::ShiftOutcome::None;
    std::uint32_t last_faults = 0;
    double refusal_age = 1.0;

};

Shared g_shared;
vise::Host g_host(nullptr);
vise_handle_t g_hook{};
vise_handle_t g_tick{};
vise_handle_t g_input_sub{};
vise_handle_t g_settings_sub{};
bool g_started = false;
bool g_logging = false;
bool g_start_manual = false;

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

bool read_snapshot(vm::Snapshot &out) noexcept
{
    auto &seq = g_shared.snap_seq;
    for (int attempt = 0; attempt < 4; ++attempt) {
        const std::uint32_t first = seq.load(std::memory_order_acquire);
        if (first & 1u)
            continue;
        std::memcpy(&out, &g_shared.snapshot, sizeof out);
        std::atomic_thread_fence(std::memory_order_acquire);
        if (seq.load(std::memory_order_acquire) == first)
            return true;
    }
    return false;
}

// ---------------------------------------------------------------------------
// The detour. Game thread. Atomics and the gearbox only.
// ---------------------------------------------------------------------------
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

float on_gearbox_update(void *gearbox, float unused, float throttle, float idle,
                        float top, float engine_speed)
{
    Shared &shared = g_shared;
    shared.calls.fetch_add(1u, std::memory_order_relaxed);

    if (g_original == nullptr)
        return 0.0f;

    vm::Snapshot snapshot;
    if (!read_gearbox_guarded(gearbox, engine_speed, top, snapshot))
        return g_original(gearbox, unused, throttle, idle, top, engine_speed);
    const std::uint64_t tick = shared.tick.load(std::memory_order_relaxed);
    const std::uintptr_t address = reinterpret_cast<std::uintptr_t>(gearbox);
    const bool is_candidate = shared.candidate.load(std::memory_order_relaxed) == address;

    const vm::IdentityInputs inputs{shared.in_vehicle.load(std::memory_order_relaxed),
                                    shared.throttle_known.load(std::memory_order_relaxed),
                                    shared.driver_throttle.load(std::memory_order_relaxed)};
    const vm::IdentityCall call{throttle, snapshot.engaged, snapshot.wanted, engine_speed, top};
    const vm::IdentityDecision decision = vm::identify(is_candidate, inputs, call);

    if (decision.drop && is_candidate)
        shared.candidate.store(0, std::memory_order_relaxed);

    const bool mine = decision.is_player;
    if (mine) {
        shared.candidate.store(address, std::memory_order_relaxed);
        shared.candidate_seen.store(tick, std::memory_order_relaxed);
        if (snapshot.readable)
            publish_snapshot(snapshot);
    }

    int held = vm::kNoGear;
    if (mine && !shared.faulted_off.load(std::memory_order_relaxed) &&
        shared.enabled.load(std::memory_order_relaxed) &&
        !shared.dry_run.load(std::memory_order_relaxed) && vm::plausible(snapshot) &&
        shared.mode.load(std::memory_order_relaxed) == static_cast<int>(vm::Mode::Manual)) {
        const int selected = shared.selected.load(std::memory_order_relaxed);
        if (selected >= 0)
            held = vm::clamp_gear(selected, snapshot.min_gear, snapshot.max_gear);
    }

    if (held < 0)
        return g_original(gearbox, unused, throttle, idle, top, engine_speed);

    const vm::SavedRange saved = vm::hold_gear(gearbox, held);
    const float result = g_original(gearbox, unused, throttle, idle, top, engine_speed);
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

// ---------------------------------------------------------------------------
// Event bus
// ---------------------------------------------------------------------------
void apply_settings(std::string_view payload) noexcept
{
    bool flag = false;
    double number = 0.0;
    std::string_view text;

    if (vm::jsonlite::get_bool(payload, "enabled", flag))
        g_shared.enabled.store(flag);
    if (vm::jsonlite::get_bool(payload, "dry_run", flag))
        g_shared.dry_run.store(flag);
    if (vm::jsonlite::get_bool(payload, "manual", flag))
        g_shared.pending_mode.store(flag ? 1 : 0);
    if (vm::jsonlite::get_string(payload, "reverse", text))
        g_shared.reverse_is_gear.store(text != "stock");
    if (vm::jsonlite::get_number(payload, "over_rev", number)) {
        if (number < 100.0)
            number = 100.0;
        if (number > 200.0)
            number = 200.0;
        g_shared.over_rev_percent.store(static_cast<int>(number));
    }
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

    std::string_view shift;
    if (vm::jsonlite::get_string(json, "shift", shift)) {
        if (shift == "up")
            g_shared.pending_shift.store(1);
        else if (shift == "down")
            g_shared.pending_shift.store(-1);
    }

    bool flag = false;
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
        return "top";
    case vm::ShiftOutcome::RefusedOverRev:
        return "over_rev";
    case vm::ShiftOutcome::RefusedReverseSpeed:
        return "reverse_speed";
    case vm::ShiftOutcome::RefusedNoReverse:
        return "no_reverse";
    case vm::ShiftOutcome::RefusedLimit:
        return "limit";
    default:
        return "";
    }
}

void emit_telemetry(const vm::Snapshot &snapshot, bool valid,
                    vm::ShiftOutcome refusal) noexcept
{
    const bool manual = g_shared.mode.load() == static_cast<int>(vm::Mode::Manual);
    const int selected = g_shared.selected.load();
    const int engaged = valid ? snapshot.engaged : -1;
    const int wanted = valid ? snapshot.wanted : -1;
    const int gears = valid ? snapshot.count : 0;
    const int reverse = valid ? snapshot.reverse : -1;
    const double rpm = valid ? static_cast<double>(vm::rpm_from_rads(snapshot.engine_speed)) : 0.0;
    const double redline = valid ? static_cast<double>(vm::rpm_from_rads(snapshot.top)) : 0.0;
    const double ratio = valid ? static_cast<double>(snapshot.ratio_engaged) : 0.0;

    const bool refused = refusal != vm::ShiftOutcome::None && refusal != vm::ShiftOutcome::Ok;
    const char *reason = refused ? refusal_name(refusal) : "";

    char buffer[640];
    std::snprintf(buffer, sizeof buffer,
                  "{\"in_vehicle\":%s,\"identified\":%s,\"valid\":%s,\"manual\":%s,"
                  "\"enabled\":%s,\"dry_run\":%s,\"gear\":%d,\"engaged\":%d,\"wanted\":%d,"
                  "\"gears\":%d,\"reverse\":%d,\"rpm\":%.0f,\"redline\":%.0f,"
                  "\"ratio\":%.3f,\"speed\":%.2f,\"refused\":%s,\"reason\":\"%s\"}",
                  g_shared.in_vehicle.load() ? "true" : "false",
                  g_shared.candidate.load() != 0 ? "true" : "false", valid ? "true" : "false",
                  manual ? "true" : "false", g_shared.enabled.load() ? "true" : "false",
                  g_shared.dry_run.load() ? "true" : "false", selected, engaged, wanted, gears,
                  reverse, rpm, redline, ratio, static_cast<double>(g_shared.player_speed),
                  refused ? "true" : "false", reason);

    g_host.emit_event(kTelemetryEvent, buffer, VISE_EVENT_EMIT_NONE);
}

// ---------------------------------------------------------------------------
// Tick
// ---------------------------------------------------------------------------
void VISE_CALL on_tick(void *, double dt_seconds)
{
    Shared &shared = g_shared;
    const std::uint64_t tick = shared.tick.fetch_add(1u, std::memory_order_relaxed) + 1u;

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

    if (!in_vehicle && shared.last_in_vehicle) {
        shared.selector.clear_selection();
        shared.selected.store(vm::kNoGear);
        shared.candidate.store(0);
    }
    shared.last_in_vehicle = in_vehicle;

    // A camera or a menu with the pad held still is not a claim about the car.
    if (shared.throttle_known.load() &&
        tick - shared.last_throttle_tick.load(std::memory_order_relaxed) > kThrottleStaleTicks)
        shared.throttle_known.store(false);

    if (shared.candidate.load(std::memory_order_relaxed) != 0 &&
        tick - shared.candidate_seen.load(std::memory_order_relaxed) > vm::kStaleTicks)
        shared.candidate.store(0);

    vm::Snapshot snapshot;
    const bool valid = read_snapshot(snapshot) && vm::plausible(snapshot);

    const int requested_mode = shared.pending_mode.exchange(-1);
    if (requested_mode >= 0) {
        shared.selector.set_mode(
            requested_mode != 0 ? vm::Mode::Manual : vm::Mode::Auto, snapshot);
    }
    if (in_vehicle)
        shared.selector.adopt_if_needed(snapshot);

    const int shift = shared.pending_shift.exchange(0);
    vm::ShiftResult result;
    vm::ShiftOutcome outcome = vm::ShiftOutcome::None;
    if (shift != 0 && valid && in_vehicle) {
        const bool reverse = shared.reverse_is_gear.load();
        const int percent = shared.over_rev_percent.load();
        result = shift > 0 ? shared.selector.up(snapshot)
                           : shared.selector.down(snapshot, speed, reverse,
                                                  static_cast<float>(percent));
        outcome = result.outcome;
    }

    shared.mode.store(static_cast<int>(shared.selector.mode()));
    shared.selected.store(shared.selector.selected());

    if (outcome != vm::ShiftOutcome::None && outcome != vm::ShiftOutcome::Ok) {
        shared.refusal = outcome;
        shared.refusal_age = 0.0;
        shared.since_telemetry = kTelemetryInterval; // tell the HUD at once
    } else {
        shared.refusal_age += dt_seconds;
        if (shared.refusal_age >= 0.9)
            shared.refusal = vm::ShiftOutcome::None;
    }

    shared.since_telemetry += dt_seconds;
    if (shared.since_telemetry >= kTelemetryInterval) {
        shared.since_telemetry = 0.0;
        emit_telemetry(snapshot, valid, shared.refusal);
    }

    const std::uint32_t faults = shared.faults.load(std::memory_order_relaxed);
    if (faults != shared.last_faults) {
        shared.last_faults = faults;
        char line[192];
        std::snprintf(line, sizeof line,
                      "vise-manuals: gearbox read faulted (%u); %s", faults,
                      shared.faulted_off.load() ? "the mod is off for this session"
                                                : "still trying");
        g_host.log(VISE_LOG_WARN, line);
    }

    if (g_logging) {
        shared.since_log += dt_seconds;
        if (shared.since_log >= kLogInterval) {
            shared.since_log = 0.0;
            const void *candidate = reinterpret_cast<const void *>(
                shared.candidate.load(std::memory_order_relaxed));
            char line[320];
            std::snprintf(line, sizeof line,
                          "vise-manuals: car=%s gearbox=%p gear=%d engaged=%d wanted=%d "
                          "rpm=%.0f throttle=%.2f%s mode=%s writes=%llu",
                          in_vehicle ? "yes" : "no", candidate,
                          shared.selected.load(std::memory_order_relaxed),
                          valid ? snapshot.engaged : -1, valid ? snapshot.wanted : -1,
                          valid ? static_cast<double>(vm::rpm_from_rads(snapshot.engine_speed))
                                : 0.0,
                          static_cast<double>(shared.driver_throttle.load()),
                          shared.throttle_known.load() ? "" : " (unknown)",
                          shared.mode.load() == static_cast<int>(vm::Mode::Manual) ? "manual"
                                                                                  : "auto",
                          static_cast<unsigned long long>(shared.writes.load()));
            g_host.log(VISE_LOG_INFO, line);
        }
    }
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
    if (const auto status = vise::fill_info(info, "vise-manuals", "0.1.0", "gneel");
        status != VISE_OK)
        return status;

    // We need 1.1 (natives). Declaring that instead of the header's 1.6 is what
    // lets a 1.5 host accept the plugin and run it as a no-op.
    info->abi_minor = 1;

    g_host = api;

    if (const char *value = std::getenv("VISE_MANUALS_LOG"))
        g_logging = value[0] == '1';
    if (const char *value = std::getenv("VISE_MANUALS_DRY_RUN"))
        g_shared.dry_run.store(value[0] == '1');
    if (const char *value = std::getenv("VISE_MANUALS_START_MANUAL"))
        g_start_manual = value[0] == '1';
    if (const char *value = std::getenv("VISE_MANUALS_REVERSE"))
        g_shared.reverse_is_gear.store(std::strcmp(value, "stock") != 0);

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
