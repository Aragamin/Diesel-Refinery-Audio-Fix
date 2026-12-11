local config = require("config")
local hook_path = "/Script/Engine.GameplayStatics:PlaySoundAtLocation"
local target = "SoundCue /Game/Audio/SFX/World/Systems/Sys_Creators/" ..
    "CUE_Sys_Creator_Oil_Work_Purge.CUE_Sys_Creator_Oil_Work_Purge"
local version = "1.0.0"
local gain, hook_ready, reported = config.gain, false, false

local function log(message)
    print("[DieselRefineryAudioFix] " .. message .. "\n")
end

local function valid_gain(value)
    return type(value) == "number" and value >= 0 and value <= 1
end

local function apply_gain(sound_param, volume_param)
    local sound = sound_param:get()
    if not sound or not sound:IsValid() or sound:GetFullName() ~= target then return end

    local original = volume_param:get()
    assert(type(original) == "number" and math.abs(original) < math.huge, "Invalid VolumeMultiplier")
    volume_param:set(original * gain)
    if not reported then
        reported = true
        log(string.format("Oil_Work_Purge VolumeMultiplier: %.6g -> %.6g", original, volume_param:get()))
    end
end

local function on_play(_, _, sound, _, _, volume)
    if gain == 1 or not IsInGameThread() then return end
    local ok, reason = pcall(apply_gain, sound, volume)
    if not ok then
        gain = 1
        log("Attenuation disabled after error: " .. tostring(reason))
    end
end

local function install_hook()
    assert(IsInGameThread(), "Game thread unavailable")
    local fn = StaticFindObject(hook_path)
    assert(fn and fn:IsValid(), "PlaySoundAtLocation is unavailable")
    local fields = {}
    fn:ForEachProperty(function(property)
        fields[#fields + 1] = property:GetFName():ToString():lower() .. ":" ..
            property:GetClass():GetFName():ToString()
    end)
    assert(fields[1] == "worldcontextobject:ObjectProperty" and fields[2] == "sound:ObjectProperty"
        and fields[5] == "volumemultiplier:FloatProperty", "Unexpected PlaySoundAtLocation signature")
    local pre, post = RegisterHook(hook_path, on_play)
    assert(type(pre) == "number" and type(post) == "number", "Missing hook IDs")
end

if not valid_gain(gain) then
    log("Invalid gain in config.lua. Expected a number from 0 to 1.")
    return
end

for _, name in ipairs({ "IsInGameThread", "StaticFindObject", "RegisterHook", "ExecuteInGameThread" }) do
    if type(_G[name]) ~= "function" then
        log("Required UE4SS API unavailable: " .. name)
        return
    end
end

ExecuteInGameThread(function()
    local ok, reason = pcall(install_hook)
    if not ok then
        log("Could not install audio hook: " .. tostring(reason))
        return
    end
    hook_ready = true
    log(string.format("v%s ready. Oil_Work_Purge gain=%.6g", version, gain))
end)

if type(RegisterConsoleCommandHandler) == "function" then
    RegisterConsoleCommandHandler("diesel_refinery_gain", function(_, args, output)
        if #args == 0 then
            output:Log(string.format("Diesel refinery gain=%.6g, hook=%s", gain, hook_ready and "OK" or "unavailable"))
            return true
        end
        local value = tonumber(args[1])
        if #args ~= 1 or not valid_gain(value) then
            output:Log("Usage: diesel_refinery_gain <0-1>, e.g. diesel_refinery_gain 0.1")
            return true
        end
        if not hook_ready then
            output:Log("Diesel refinery audio hook unavailable. See UE4SS.log for details.")
            return true
        end
        ExecuteInGameThread(function()
            gain, reported = value, false
            log(string.format("Oil_Work_Purge session gain=%.6g", gain))
        end)
        output:Log(string.format("Diesel refinery gain set to %.6g for this session.", value))
        return true
    end)
end
