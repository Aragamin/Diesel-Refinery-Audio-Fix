local config = require("config")
local capture = require("capture")

local source = debug.getinfo(1, "S").source:gsub("\\", "/")
local mod_dir = assert(source:match("^@(.*)/[Ss]cripts/main%.lua$"), "Cannot locate AudioProfiler directory")
local session, next_label, sequence = nil, nil, 0
local clock_api = "/Script/Engine.GameplayStatics:GetAccurateRealTime"
local asset_filter = config.asset_filter:lower()
local owner_filter = config.owner_filter:lower()

local function log(message)
    print("[AudioProfiler] " .. message .. "\n")
end

local function valid(object)
    return object and object:IsValid()
end

local function unwrap(parameter)
    if parameter then return parameter:get() end
end

local function identity(object)
    if valid(object) then
        local class, path = object:GetFullName():match("^(%S+) (.+)$")
        return path, class
    end
end

local function reflected_fields(path)
    local object = StaticFindObject(path)
    assert(valid(object), "Reflection object unavailable: " .. path)
    local fields = {}
    object:ForEachProperty(function(property)
        fields[#fields + 1] = property:GetFName():ToString():lower() .. ":" ..
            property:GetClass():GetFName():ToString()
    end)
    return fields
end

local function check_signature(path, expected)
    local reflected = reflected_fields(path)
    for position, field in pairs(expected) do
        assert(reflected[position] == field, string.format("arg %d expected %s, got %s",
            position, field, tostring(reflected[position])))
    end
end

local function now_ms()
    local library = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    assert(valid(library), "GameplayStatics CDO unavailable")
    local output = {}
    library:GetAccurateRealTime(output, output)
    local seconds, partial = math.tointeger(output.Seconds), output.PartialSeconds
    assert(seconds and seconds >= 0 and type(partial) == "number" and partial >= 0 and partial < 1,
        "GetAccurateRealTime returned invalid output")
    return seconds * 1000.0 + partial * 1000
end

local function sample_time(current)
    local ok, value = pcall(now_ms)
    if not ok or value < current.last_ms then
        capture.count(current, "error.clock", ok and "Monotonic clock moved backwards" or value)
        return nil
    end
    current.last_ms = value
    return value - current.started_ms
end

local hooks = {
    { api = "AudioComponent.Play", path = "/Script/Engine.AudioComponent:Play", component = true,
        expected = { "starttime:FloatProperty" } },
}

local function statics(name, sound_arg, volume_arg, owner_arg, attach_arg)
    local fields = { [sound_arg] = "sound:ObjectProperty", [volume_arg] = "volumemultiplier:FloatProperty" }
    if sound_arg == 2 then fields[1] = "worldcontextobject:ObjectProperty" end
    if owner_arg then fields[owner_arg] = "owningactor:ObjectProperty" end
    if attach_arg then fields[attach_arg] = "attachtocomponent:ObjectProperty" end
    hooks[#hooks + 1] = { api = "GameplayStatics." .. name, path = "/Script/Engine.GameplayStatics:" .. name,
        expected = fields, sound_arg = sound_arg, volume_arg = volume_arg, owner_arg = owner_arg,
        attach_arg = attach_arg }
end

-- Positions are after Context, from the reflected signatures and local dump.
statics("PlaySoundAtLocation", 2, 5, 10)
statics("PlaySound2D", 2, 3, 7)
statics("SpawnSoundAtLocation", 2, 5)
statics("SpawnSound2D", 2, 3)
statics("SpawnSoundAttached", 1, 8, nil, 2)

local function metadata(hook, component, ...)
    if hook.attach_arg then component = unwrap(select(hook.attach_arg, ...)) end
    local owner, volume
    if hook.owner_arg then owner = unwrap(select(hook.owner_arg, ...)) end
    if hook.volume_arg then volume = unwrap(select(hook.volume_arg, ...)) end
    if valid(component) then
        owner = component:GetOwner()
        if hook.component then volume = component.VolumeMultiplier end
    end
    local owner_path, owner_class = identity(owner)
    local component_path = identity(component)
    return volume, component_path, owner_path, owner_class
end

local function matches(path, filter)
    return filter == "" or path and path:lower():find(filter, 1, true) ~= nil
end

local function observe(current, hook, context, ...)
    local elapsed = sample_time(current)
    if not elapsed then return end

    local sound, component
    if hook.component then
        component = unwrap(context)
        if valid(component) then sound = component.Sound end
    else
        sound = unwrap(select(hook.sound_arg, ...))
    end
    local path, class = identity(sound)
    if not path then
        capture.count(current, "missing_sound")
        return
    end
    if not matches(path, asset_filter) then
        capture.count(current, "filtered_asset")
        return
    end
    local ok, volume, component_path, owner, owner_class = pcall(metadata, hook, component, ...)
    if not ok then
        capture.count(current, "error.metadata." .. hook.api, volume)
        volume = nil
    end
    if not matches(owner, owner_filter) then
        capture.count(current, "filtered_owner")
        return
    end
    capture.record(current, elapsed, hook.api, path, class, volume, component_path, owner, owner_class)
end

local function on_call(hook, ...)
    local current = session
    if not current then return end
    current.observed = current.observed + 1
    if current.observed > capture.max_calls then
        capture.count(current, "call_limit")
        return
    end
    if not IsInGameThread() then
        capture.count(current, "off_thread")
        return
    end
    local ok, reason = pcall(observe, current, hook, ...)
    if not ok then capture.count(current, "error.event." .. hook.api, reason) end
end

local function prepare_hooks()
    for _, hook in ipairs(hooks) do
        if not hook.pre then
            local ok, pre, post = pcall(function()
                check_signature(hook.path, hook.expected)
                if hook.component then
                    local fields = reflected_fields("/Script/Engine.AudioComponent")
                    assert(("\n" .. table.concat(fields, "\n") .. "\n"):find("\nsound:ObjectProperty\n", 1, true),
                        "AudioComponent.Sound unavailable")
                end
                return RegisterHook(hook.path, function(...) on_call(hook, ...) end)
            end)
            if ok and type(pre) == "number" and type(post) == "number" then
                hook.pre, hook.post, hook.error = pre, post, nil
            else
                hook.error = ok and "RegisterHook did not return both IDs" or tostring(pre)
            end
        end
        log((hook.pre and "hook OK: " or "hook FAIL: ") .. hook.path .. (hook.error and " | " .. hook.error or ""))
    end
end

local function report_path(current)
    while true do
        sequence = sequence + 1
        current.id = string.format("%s-%03d-%s", current.stamp, sequence, current.label)
        local path = mod_dir .. "/AudioProfiler-" .. current.id .. ".tsv"
        local existing = io.open(path, "rb")
        if not existing then return path end
        existing:close()
    end
end

local function write_report(path, data)
    local temporary = path .. ".tmp"
    local file, reason = io.open(temporary, "wb")
    if not file then return nil, reason end
    local written, write_error = file:write(data)
    local closed, close_error = file:close()
    if not written or not closed then return nil, write_error or close_error end
    return os.rename(temporary, path)
end

local function toggle()
    if not IsInGameThread() then
        log("Capture toggle skipped: game thread unavailable")
        return
    end
    if not session then
        local ok, reason = pcall(check_signature, clock_api, { "seconds:IntProperty", "partialseconds:DoubleProperty" })
        if not ok then
            log("Cannot start capture: " .. tostring(reason))
            return
        end
        prepare_hooks()
        local stamp = os.date("%Y%m%d-%H%M%S")
        local ready, started = pcall(now_ms)
        if not ready then
            log("Cannot start capture: " .. tostring(started))
            return
        end
        session = capture.new(next_label or config.default_label, started)
        session.stamp, next_label = stamp, nil
        log("Capture started | label=" .. session.label)
        return
    end

    local current = session
    session = nil
    local duration = sample_time(current)
    local rows = capture.sorted_rows(current)
    local path = report_path(current)
    local hooks_ok = 0
    for _, hook in ipairs(hooks) do
        if hook.pre then hooks_ok = hooks_ok + 1 end
    end
    log(string.format("%s | duration_ms=%s hooks_ok=%d hooks_failed=%d observed=%d recorded=%d assets=%d",
        current.id, duration and string.format("%.3f", duration) or "unavailable",
        hooks_ok, #hooks - hooks_ok, current.observed, current.recorded, current.asset_count))
    for reason, count in pairs(current.counters) do
        local detail = current.first_error[reason]
        log(string.format("%s=%d%s", reason, count, detail and " | first: " .. detail or ""))
    end
    for i = 1, math.min(20, #rows) do
        local row = rows[i]
        log(string.format("%d | %d calls | %d/100ms | %s | %s", i, row.calls, row.peak, row.api, row.path))
    end
    local ok, reason = write_report(path, capture.report(current, duration, hooks, rows, asset_filter, owner_filter))
    log(ok and "Report: " .. path or "Report write failed: " .. tostring(reason))
end

for _, name in ipairs({ "IsInGameThread", "ExecuteInGameThread", "RegisterHook", "StaticFindObject", "RegisterKeyBind" }) do
    if type(_G[name]) ~= "function" then
        log("Required UE4SS API unavailable: " .. name)
        return
    end
end

local key = assert(Key[config.key], "Unknown AudioProfiler key")
local modifiers = {}
for _, name in ipairs(config.modifiers) do
    modifiers[#modifiers + 1] = assert(ModifierKey[name], "Unknown AudioProfiler modifier: " .. name)
end
assert(config.default_label:match("^[%w_%-]+$") and #config.default_label <= 32, "Invalid default capture label")
-- UE4SS owns these callbacks and releases them on mod uninstall/reload.
RegisterKeyBind(key, modifiers, function() ExecuteInGameThread(toggle) end)
if type(RegisterConsoleCommandHandler) == "function" then
    RegisterConsoleCommandHandler("audioprofiler_label", function(_, parameters, output)
        local label = parameters[1]
        if #parameters == 1 and type(label) == "string" and #label <= 32 and label:match("^[%w_%-]+$") then
            next_label = label
            local message = "Next capture label: " .. label
            log(message)
            output:Log(message)
        else
            output:Log("Usage: audioprofiler_label E1 (1-32 letters, digits, underscores or hyphens)")
        end
        return true
    end)
end
local keys = table.concat(config.modifiers, "+")
log("v0.1.0 loaded. Capture toggle: " .. (keys == "" and config.key or keys .. "+" .. config.key))
