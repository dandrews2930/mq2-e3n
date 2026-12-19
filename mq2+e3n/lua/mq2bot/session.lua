-- Statistics cover active play since script load or the last manual reset.
local mq = require('mq')
local T = mq.TLO
local Radar = require('radar')
local M = {}

function M.reset(state)
    state.stats = {kills=0, named=0, loots=0, units=0, deaths=0, value=0, skips=0,
        elapsed=0, xp=0, aa=0, cash=0, damage=0, personal=0, nextSample=0, engaged={}, counted={}}
end

local function sample()
    local me = T.Me
    local level, xp = tonumber(me.Level()), tonumber(me.PctExp())
    local spent, points, pct = tonumber(me.AAPointsSpent()), tonumber(me.AAPoints()), tonumber(me.PctAAExp())
    return {
        xp = level and level > 0 and xp and (level * 100 + xp) or nil,
        aa = spent and points and pct and (spent + points + pct / 100) or nil,
        cash = tonumber(me.Cash()),
    }
end

function M.track(state, target, now)
    local recent = state.stats.counted[target.id]
    if recent and recent.name == target.name and recent.untilMs > now then return end
    local tracked = state.stats.engaged
    local entry = tracked[target.id]
    if not entry then
        entry = {name=target.name, named=T.Target.Named() == true}
        tracked[target.id] = entry
    end
    entry.last = now
end

local function kill(state, id, entry)
    local stats = state.stats
    stats.engaged[id] = nil
    -- The chat event can precede the spawn's transition to a corpse.
    stats.counted[id] = {name=entry.name, untilMs=mq.gettime()+4000}
    stats.kills = stats.kills + 1
    Radar.record(state,id,entry.name,entry.named,mq.gettime())
    if entry.named then stats.named = stats.named + 1 end
    state.addLog('info', 'Defeated ' .. entry.name)
end

function M.slain(state, name)
    if not state.engaged or state.paused or not name then return end
    local match
    for id, entry in pairs(state.stats.engaged) do
        if entry.name:lower() == name:lower() then
            if match then return end
            match = id
        end
    end
    if match then kill(state, match, state.stats.engaged[match]) end
end

function M.suspend(state)
    local stats = state.stats
    stats.last, stats.baseline, stats.nextSample, stats.engaged = nil, nil, 0, {}
end

function M.tick(state, now)
    local stats = state.stats
    if stats.last then stats.elapsed = stats.elapsed + math.max(0, now - stats.last) end
    stats.last = now
    if now >= stats.nextSample then
        for id, entry in pairs(stats.counted) do
            if now >= entry.untilMs then stats.counted[id] = nil end
        end
        local current = sample()
        if stats.baseline then
            for key, v in pairs(current) do
                local prev = stats.baseline[key]
                if prev then stats[key] = stats[key] + v - prev end
            end
        end
        stats.baseline, stats.nextSample = current, now + 1000
    end
    -- Only an engaged NPC becoming dead/a corpse, or a matching slain event,
    -- counts. Losing a target, retargeting and opening a corpse don't count.
    for id, entry in pairs(stats.engaged) do
        local spawn = T.Spawn(id)
        local kind = spawn.Type()
        if now - entry.last > 4000 then
            stats.engaged[id] = nil
        elseif kind == 'Corpse' or (kind == 'NPC' and spawn.Dead()) then
            kill(state, id, entry)
        elseif kind and (kind ~= 'NPC' or spawn.CleanName() ~= entry.name) then
            stats.engaged[id] = nil
        end
    end
end

function M.drop(state, item, result)
    local qty = item.received or item.stack or 1
    local value = qty * item.value / 1000
    if result == 'Looted' then
        local stats = state.stats
        stats.loots = stats.loots + 1
        stats.units = stats.units + qty
        stats.value = stats.value + value
        if state.notifications then
            local drops=state.notifications.drops
            if #drops<100 then drops[#drops+1]={name=item.name,qty=qty} end
        end
    end
    table.insert(state.history, 1, {date=os.date('%Y-%m-%d'), time=os.date('%H:%M:%S'), zone=T.Zone.ShortName() or '?',
        name=item.name, qty=qty, result=result, value=value, corpse=item.source or '?'})
    if #state.history > 500 then table.remove(state.history) end
    if state.records then state.records.dirty=true end
end

local function field(text)
    local value = tostring(text):gsub('[\r\n\t]', ' ')
    if value:find('^%s*[=+@%-]') then value = "'" .. value end
    return '"' .. value:gsub('"','""') .. '"'
end

function M.export(state)
    if #state.history == 0 then return false, 'No history to export.' end
    if not mq.configDir then return false, 'Config folder unavailable.' end
    local who = (T.Me.Name() or 'player'):gsub('[^%w_-]', '_')
    local prefix = mq.configDir .. '/mq2bot-loot-' .. who .. os.date('-%Y%m%d-%H%M%S')
    local path = prefix .. '.csv'
    for i=1,100 do
        local existing = io.open(path, 'rb')
        if not existing then break end
        existing:close()
        if i == 100 then return false, 'Please try exporting again in a moment.' end
        path = prefix .. '-' .. i .. '.csv'
    end
    local rows = {'Date,Time,Zone,Corpse,Item,Quantity,BasePP,Result'}
    for i=#state.history,1,-1 do
        local e = state.history[i]
        rows[#rows+1] = table.concat({field(e.date),field(e.time),field(e.zone),field(e.corpse),
            field(e.name),e.qty,('%.3f'):format(e.value),field(e.result)}, ',')
    end
    local file, err = io.open(path, 'wb')
    if not file then return false, tostring(err) end
    local written, writeErr = file:write(table.concat(rows, '\r\n') .. '\r\n')
    local closed, closeErr = file:close()
    if not written or not closed then return false, tostring(writeErr or closeErr) end
    return true, path
end

return M
