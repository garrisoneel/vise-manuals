-- Runs every pure Luau suite. Needs the standalone Luau CLI: `luau run_all.luau`.
local H = require("./harness")

local suites = {
    "./test_settings",
    "./test_controls",
    "./test_hud",
}

for _, suite in suites do
    local ok, err = pcall(require, suite)
    if not ok then
        print("suite crashed: " .. suite .. "\n     " .. tostring(err))
    end
end

H.report()
