--!nonstrict
-- The car menu entry for switching manual and automatic.
--
-- The menu this belongs in is the game's vehicle menu: the one that rolls the
-- windows down, opens the trunk and turns the lights on. VISE 0.5.2 has no API
-- for that menu (see docs/car-menu.md for what it does have and the two routes
-- to add one), so this module asks for a bridge and does nothing when there is
-- none. Until then the same switch is in the VISE menu and on M.
--
-- The bridge this expects, once one exists:
--
--   vise.gameui.vehicle_menu.add_action({
--       id = "vise_manuals_toggle",
--       label = "Manual gearbox",
--       on_select = function() ... end,
--   }) -> handle with :remove()
--
-- It is feature-detected by shape, not by version, so a bridge that lands later
-- is picked up without touching this file.

local Carmenu = {}

Carmenu.BRIDGE_ID = "vise_manuals_toggle"
Carmenu.BRIDGE_LABEL = "Manual gearbox"

local function log(message)
    if vise.log then
        pcall(vise.log, message)
    end
end

-- Returns true when the menu bridge was found and the entry is registered.
function Carmenu.attach(on_select)
    if type(on_select) ~= "function" then
        return false
    end

    local gameui = vise.gameui
    if type(gameui) ~= "table" then
        return false
    end

    local menu = gameui.vehicle_menu
    if type(menu) ~= "table" or type(menu.add_action) ~= "function" then
        log("vise-manuals: this VISE has no vehicle menu bridge; use M or the VISE menu")
        return false
    end

    local ok, handle = pcall(menu.add_action, {
        id = Carmenu.BRIDGE_ID,
        label = Carmenu.BRIDGE_LABEL,
        on_select = function()
            on_select()
        end,
    })
    if not ok or handle == nil then
        log("vise-manuals: the vehicle menu refused the manual gearbox entry")
        return false
    end

    Carmenu.handle = handle
    log("vise-manuals: manual gearbox entry added to the vehicle menu")
    return true
end

return Carmenu
