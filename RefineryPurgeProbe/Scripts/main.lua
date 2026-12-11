local target = "SoundCue /Game/Audio/SFX/World/Systems/Sys_Creators/" ..
    "CUE_Sys_Creator_Oil_Work_Purge.CUE_Sys_Creator_Oil_Work_Purge"
local hook_path = "/Script/Engine.GameplayStatics:PlaySoundAtLocation"
local armed, installed = false, false

local function log(message)
    print("[RefineryPurgeProbe] " .. message .. "\n")
end

local function mute_if_match(sound_param, volume_param)
    local sound = sound_param:get()
    if not sound or not sound:IsValid() or sound:GetFullName() ~= target then return end

    armed = false
    local previous = volume_param:get()
    assert(type(previous) == "number" and previous == previous, "VolumeMultiplier is unavailable")
    if previous == 0 then
        log("Matching call already had VolumeMultiplier=0. Test inconclusive. Probe disarmed.")
        return
    end
    volume_param:set(0.0)
    assert(volume_param:get() == 0, "Could not verify the new per-call VolumeMultiplier")
    log(string.format("Muted one Oil_Work_Purge call: %.6g -> 0. Probe disarmed.", previous))
end

local function on_play(_, _, sound, _, _, volume)
    if not armed or not IsInGameThread() then return end
    local ok, reason = pcall(mute_if_match, sound, volume)
    if not ok then
        armed = false
        log("Probe disarmed after error: " .. tostring(reason))
    end
end

local function install_hook()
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

local function toggle()
    if not IsInGameThread() then return end
    if not installed then
        local ok, reason = pcall(install_hook)
        if not ok then
            log("Cannot arm probe: " .. tostring(reason))
            return
        end
        installed = true
    end
    armed = not armed
    log(armed and "Armed for the next Oil_Work_Purge call." or "Probe cancelled.")
end

RegisterKeyBind(Key.F9, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
    ExecuteInGameThread(toggle)
end)
log("Loaded. Ctrl+Shift+F9 toggles a one-call mute test. Probe disarmed.")
