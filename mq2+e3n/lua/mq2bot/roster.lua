-- Named rosters are independent of EmuBot. Only explicit, validated names
-- leave this module. Spawn and invite are separate, rate-limited steps.
local mq = require('mq')
local T = mq.TLO
local M = {}

local function owner()
    return (T.EverQuest.Server() or '') .. '/' .. (T.Me.Name() or '')
end

function M.save(cfg, title, list)
    title = title:match('^%s*(.-)%s*$')
    if title == '' or #title > 50 then return nil, 'Use a group name of 1 to 50 characters.' end
    local members, used = {}, {}
    for name in list:gmatch('[^,%s]+') do
        local key = name:lower()
        if not name:match('^%a+$') or #name > 64 or key == (T.Me.Name() or ''):lower() then
            return nil, 'Use bot first names only. Check ' .. name
        end
        if not used[key] then
            members[#members+1], used[key] = name, true
        end
    end
    if #members == 0 or #members > 5 then return nil, 'Enter one to five different bot names.' end
    local key = owner() .. '/' .. title:lower()
    cfg.groups.saved[key] = {name=title, owner=owner(), members=members}
    cfg.groups.selected = key
    return key
end

function M.available(cfg)
    local mine, out = owner(), {}
    for key, group in pairs(cfg.groups.saved) do
        if group.owner == mine then out[#out+1] = key end
    end
    table.sort(out)
    return out
end

function M.current(cfg)
    local group = cfg.groups.saved[cfg.groups.selected]
    if group and group.owner == owner() then return group end
end

local function party()
    local names, seen, here = {}, {}, 0
    local n = tonumber(T.Group.Members()) or 0
    for i=1,math.min(5,n) do
        local member = T.Group.Member(i)
        local name = member.Name()
        if name then
            local away = member.OtherZone() and true or false
            seen[name:lower()] = away and 'Other zone' or 'Grouped'
            -- A dead bot stays on the group list but is no longer in the zone.
            -- It must not count toward the size limit or it blocks the refill.
            if not away then here = here + 1 end
            if not member.Mercenary() then names[#names+1] = name end
        end
    end
    return seen, here, names
end

function M.capture()
    local _,_,names = party()
    return table.concat(names, ', ')
end

local function status(name, seen)
    local s = T.Spawn('= ' .. name)
    local found = (tonumber(s.ID()) or 0)>0 and s.Type() ~= 'Corpse' and not s.Dead()
        and (s.CleanName() or ''):lower() == name:lower()
    local label = seen[name:lower()] or (found and 'Spawned' or 'Missing')
    -- Listed in the group but not in the zone: a bot that died. Treat it as
    -- missing so it gets respawned instead of ignored.
    if label == 'Other zone' and not found then label = 'Missing' end
    return {name=name, label=label, hp=found and tonumber(s.PctHPs()) or nil}
end

function M.cancel(state)
    state.groupAction, state.groupJob = nil, nil
    state.nextGroupCheck = mq.gettime() + 5000
    state.groupStatus = 'Idle'
end

function M.tick(state, cfg, now, quiet)
    if cfg.groups.selected == '' and not state.groupAction and not state.groupJob and #state.roster==0 then return false end
    local group = M.current(cfg)
    if not group then
        if state.groupJob or state.groupAction then M.cancel(state) end
        state.roster = {}
        return false
    end
    if state.groupAction == 'cancel' then
        M.cancel(state)
        state.nextGroupCheck = now + 60000
        return false
    end
    if state.groupAction == 'select' then
        M.cancel(state)
        state.nextGroupCheck = 0
    end
    if state.groupJob and state.groupJob.group ~= group then M.cancel(state) end
    if not state.groupAction and not state.groupJob and now < (state.rosterPoll or 0) then return false end
    if state.groupJob and now < state.groupJob.next then return quiet end
    local seen, count = party()
    local rows, missing = {}, false
    for _, name in ipairs(group.members) do
        local row = status(name, seen)
        rows[#rows+1] = row
        if row.label == 'Missing' or row.label == 'Spawned' then missing = true end
    end
    state.roster, state.rosterPoll = rows, now + 1000
    -- A raid bot can remain listed in its group after death. Give the raid
    -- controller sole responsibility for automatic orders in a saved raid.
    local raid=cfg.raid
    local raidRefill=raid and raid.maintain and raid.saved[raid.selected] and T.Raid
        and (tonumber(T.Raid.Members()) or 0)>0 and not state.refillStopped
    local auto = cfg.groups.maintain and cfg.combat.useBots and state.engaged and not raidRefill
    if state.groupAction or (auto and quiet and missing and now >= state.nextGroupCheck) then
        if not state.groupJob then
            state.groupJob = {group=group, i=1, next=0, auto=not state.groupAction}
        end
        state.groupAction = nil
        state.nextGroupCheck = now + 60000
    end
    local job = state.groupJob
    if not job then return false end
    if job.auto and not auto then M.cancel(state) return false end
    if not quiet then
        state.groupStatus = 'Waiting for a quiet moment'
        return false
    end
    local row = rows[job.i]
    if not row or count >= 5 then
        state.groupStatus = not missing and 'Group ready' or (count >= 5 and 'Group full' or 'Some bots unavailable')
        state.groupJob = nil
        -- Look again soon after a complete group so a bot that dies is replaced
        -- on the next quiet moment. Back off when some bots could not be spawned.
        state.nextGroupCheck = now + (missing and 60000 or 3000)
        return false
    end
    local name = row.name
    if not name:match('^%a+$') or name:lower() == (T.Me.Name() or ''):lower() then
        M.cancel(state)
        return false
    end
    job.next = now + 250
    if row.label == 'Grouped' or row.label == 'Other zone' then
        job.i, job.spawnedAt, job.invitedAt = job.i+1, nil, nil
    elseif (job.invitedAt and now-job.invitedAt >= 5000) or
           (not job.invitedAt and job.spawnedAt and now-job.spawnedAt >= 10000) then
        state.addLog('warn','Timed out waiting for ' .. name)
        job.i, job.spawnedAt, job.invitedAt = job.i+1, nil, nil
    elseif row.label == 'Spawned' and not job.invitedAt then
        mq.cmdf('/invite %s', name)
        job.invitedAt, state.groupStatus = now, 'Inviting ' .. name
    elseif row.label == 'Missing' and not job.spawnedAt and not job.invitedAt then
        mq.cmdf('/say ^spawn %s', name)
        job.spawnedAt, state.groupStatus = now, 'Spawning ' .. name
    end
    return true
end

return M
