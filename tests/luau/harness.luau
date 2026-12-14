-- Tiny test harness for the pure Luau modules (run with the standalone `luau`).
local Harness = { passed = 0, failed = 0, current = "" }

function Harness.test(name, fn)
    Harness.current = name
    local ok, err = pcall(fn)
    if ok then
        Harness.passed += 1
    else
        Harness.failed += 1
        print("FAIL " .. name .. "\n     " .. tostring(err))
    end
end

function Harness.eq(actual, expected, what)
    if actual ~= expected then
        error((what or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

function Harness.ok(value, what)
    if not value then
        error((what or "value") .. " should be truthy", 2)
    end
end

function Harness.not_ok(value, what)
    if value then
        error((what or "value") .. " should be falsy", 2)
    end
end

function Harness.near(actual, expected, tolerance, what)
    if type(actual) ~= "number" or math.abs(actual - expected) > tolerance then
        error((what or "value") .. ": expected ~" .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

function Harness.report()
    print(string.format("%d passed, %d failed", Harness.passed, Harness.failed))
    if Harness.failed > 0 then
        error("tests failed", 0)
    end
end

return Harness
