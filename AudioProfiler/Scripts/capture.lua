local M = { window_ms = 100, max_assets = 1024, max_owners = 2048, max_calls = 20000 }

function M.new(label, started_ms)
    return {
        label = label, started_ms = started_ms, last_ms = started_ms,
        assets = {}, asset_count = 0, owner_count = 0, recorded = 0,
        observed = 0, counters = {}, first_error = {},
    }
end

function M.count(session, reason, detail)
    session.counters[reason] = (session.counters[reason] or 0) + 1
    if detail and not session.first_error[reason] then
        session.first_error[reason] = tostring(detail):sub(1, 512)
    end
end

local function add_sample(row, elapsed_ms, volume)
    local times = row.times
    row.calls = row.calls + 1
    times[row.calls] = elapsed_ms
    while elapsed_ms - times[row.left] >= M.window_ms do
        times[row.left] = nil
        row.left = row.left + 1
    end
    row.first_ms = row.first_ms or elapsed_ms
    row.last_ms = elapsed_ms
    row.peak = math.max(row.peak, row.calls - row.left + 1)
    if type(volume) == "number" and volume == volume and math.abs(volume) < math.huge then
        row.min_volume = math.min(row.min_volume or volume, volume)
        row.max_volume = math.max(row.max_volume or volume, volume)
    end
end

function M.record(session, elapsed_ms, api, sound, class, volume, component, owner, owner_class)
    local asset = session.assets[sound]
    if not asset then
        if session.asset_count == M.max_assets then
            M.count(session, "asset_limit")
            return
        end
        asset = { class = class, apis = {} }
        session.assets[sound] = asset
        session.asset_count = session.asset_count + 1
    end
    local row = asset.apis[api]
    if not row then
        row = { calls = 0, peak = 0, times = {}, left = 1, owners = {} }
        asset.apis[api] = row
    end
    add_sample(row, elapsed_ms, volume)
    session.recorded = session.recorded + 1
    row.component = row.component or component

    if not owner then return end
    local group = row.owners[owner]
    if not group then
        if session.owner_count == M.max_owners then
            M.count(session, "owner_limit")
            return
        end
        group = { class = owner_class, calls = 0, peak = 0, times = {}, left = 1, component = component }
        row.owners[owner] = group
        session.owner_count = session.owner_count + 1
    end
    add_sample(group, elapsed_ms, volume)
end

function M.sorted_rows(session)
    local rows = {}
    for path, asset in pairs(session.assets) do
        for api, row in pairs(asset.apis) do
            row.path, row.api, row.class = path, api, asset.class
            rows[#rows + 1] = row
        end
    end
    table.sort(rows, function(a, b)
        if a.peak ~= b.peak then return a.peak > b.peak end
        if a.calls ~= b.calls then return a.calls > b.calls end
        if a.path ~= b.path then return a.path < b.path end
        return a.api < b.api
    end)
    return rows
end

local function formatted(value)
    if type(value) == "number" then return string.format("%.9g", value) end
    return value or ""
end

local function line(...)
    local fields = {}
    for i = 1, select("#", ...) do
        local value = formatted(select(i, ...))
        if value:find('[\t\r\n"]') then value = '"' .. value:gsub('"', '""') .. '"' end
        fields[i] = value
    end
    return table.concat(fields, "\t") .. "\n"
end

function M.report(session, duration_ms, hooks, rows, asset_filter, owner_filter)
    local lines = {
        line("format", "AudioProfiler", 1),
        line("session", session.id, session.label, duration_ms, "GameplayStatics.GetAccurateRealTime",
            M.window_ms, session.observed, session.recorded, session.asset_count, asset_filter, owner_filter),
    }
    for _, hook in ipairs(hooks) do
        lines[#lines + 1] = line("hook", hook.api, hook.path, hook.pre and "OK" or "FAIL", hook.error)
    end
    local reasons = {}
    for reason in pairs(session.counters) do reasons[#reasons + 1] = reason end
    table.sort(reasons)
    for _, reason in ipairs(reasons) do
        lines[#lines + 1] = line("counter", reason, session.counters[reason], session.first_error[reason])
    end
    for _, row in ipairs(rows) do
        lines[#lines + 1] = line("api", row.path, row.class, row.api, row.calls, row.first_ms, row.last_ms,
            row.peak, row.min_volume, row.max_volume, row.component)
        local owners = {}
        for owner in pairs(row.owners) do owners[#owners + 1] = owner end
        table.sort(owners)
        for _, owner in ipairs(owners) do
            local group = row.owners[owner]
            lines[#lines + 1] = line("owner", row.path, row.api, owner, group.class, group.calls,
                group.first_ms, group.last_ms, group.peak, group.min_volume, group.max_volume, group.component)
        end
    end
    return table.concat(lines)
end

return M
