-- Nonblocking NPC corpse sweeps. Combat interrupts by default.
local mq = require('mq')
local Nav = require('nav')
local Camp = require('camp')
local Areas = require('areas')
local Items = require('loot_items')
local T = mq.TLO
local M = { id = 'loot', label = 'Looting' }
local RANGE = 12
local BOSS_OPEN_ATTEMPTS = 3
local BOSS_LANDING_MS = 1000
local RETRY_MS = 60000
local JOB_TIMEOUT_MS = 45000     -- hard cap for one corpse, whatever it is waiting on
local STUCK_WINDOW_MS = 10000    -- loot window, dialog or cursor item left with no job
local run

local function position(spawn)
    local x, y, z = tonumber(spawn.X()), tonumber(spawn.Y()), tonumber(spawn.Z())
    if x and y and z then return {x=x, y=y, z=z} end
end

local function distance(a, b)
    if not a or not b then return math.huge end
    return math.sqrt((a.x-b.x)^2 + (a.y-b.y)^2 + (a.z-b.z)^2)
end

local function targetId()
    return tonumber(T.Target.ID()) or 0
end

local function ownWindow(job)
    return (job.requested or job.attempts) and T.Window('LootWnd').Open()
        and tonumber(T.Corpse.ID()) == job.id
end

-- Close whatever loot UI is open so a stuck corpse cannot freeze the bot.
local function closeWindows()
    if T.Window('ConfirmationDialogBox').Open() then
        mq.cmd('/nomodkey /notify ConfirmationDialogBox No_Button leftmouseup')
    end
    if T.Window('LootWnd').Open() then
        mq.cmd('/nomodkey /notify LootWnd LW_DoneButton leftmouseup')
    end
end

local function release(job)
    Nav.stopMovement('loot')
    if not job then return end
    if ownWindow(job) and not job.closing then
        mq.cmd('/nomodkey /notify LootWnd LW_DoneButton leftmouseup')
        job.closing = true
    end
    if job.targeted and targetId() == job.id and T.Target.Type() == 'Corpse' then
        mq.cmd('/target clear')
    end
end

local function interrupt(state)
    state.transfer = false
    release(run.job)
    run.job, run.queue, run.origin = nil, nil, nil
    run.nextScan = 0
    state.lootBusy = false
    state.lootCorpse = nil
end

local function finish(state, now, err)
    state.transfer = false
    local job = run.job
    release(job)
    if job.boss then job.boss.finished,job.boss.error=true,err end
    state.lootCorpse = nil
    run.visited[job.id] = err and now + RETRY_MS or math.huge
    if err then state.addLog('warn', 'Corpse ' .. job.id .. ' - ' .. err) end
    run.job = nil
    run.waitUntil = now + 250
    state.modules.loot.status = err or 'Checking remaining corpses'
end

-- Capture IDs, never the dynamic Nth-nearest query. Keep the original
-- center until the character moves independently or another fight ends.
local function scan(cfg, now)
    local here = position(T.Me)
    if not here then return {} end
    if distance(here, run.lastStop) > 5 then run.origin = here end
    run.origin = run.origin or here
    run.lastStop = here
    local radius = cfg.loot.radius
    local reach = math.ceil(radius + distance(here, run.origin))
    local filter = ('npccorpse radius %d zradius %d'):format(reach, reach)
    local count = tonumber(T.SpawnCount(filter)()) or 0
    local ids, seen = {}, {}
    for i = 1, count do
        local spawn = T.NearestSpawn(i .. ',' .. filter)
        local id = tonumber(spawn.ID()) or 0
        if id > 0 and not seen[id] and distance(position(spawn), run.origin) <= radius
                and Camp.contains(cfg, spawn) and not Areas.destination(cfg,spawn) then
            seen[id] = true
            if (run.visited[id] or 0) <= now then ids[#ids+1] = id end
        end
    end
    for id in pairs(run.visited) do
        if not seen[id] and T.Spawn(id).Type() ~= 'Corpse' then run.visited[id] = nil end
    end
    return ids
end

local function walkToCorpse(state, cfg, job, now, dist)
    if not job.moving then
        local ok, err = Nav.moveToSpawn(job.id, 6, 'loot', false)
        if not ok then return finish(state, now, err) end
        job.moving = true
        job.started, job.progress, job.lastPos = now, now, position(T.Me)
    elseif now - job.started > 30000 or (now - job.started > 1000 and not Nav.isActive('loot')) then
        return finish(state, now, 'Navigation did not reach corpse')
    elseif distance(job.lastPos, position(T.Me)) >= 2 then
        job.progress, job.lastPos = now, position(T.Me)
    elseif now - job.progress >= (tonumber(cfg.nav.stuckTimeout) or 5) * 1000 then
        return finish(state, now, 'Navigation stalled')
    end
    state.modules.loot.status = ('Moving to corpse %d (%.0f ft)'):format(job.id, dist)
end

local function step(state, cfg, now)
    local job = run.job
    if job.retryAfter and now < job.retryAfter then
        state.modules.loot.status = 'Waiting to retry corpse after position fix'
        return
    end
    job.retryAfter = nil
    local window = ownWindow(job)
    if T.Window('LootWnd').Open() and not window then
        if not job.requested or (tonumber(T.Corpse.ID()) or 0) > 0 or now >= job.deadline then
            return finish(state, now, 'Another loot window is open')
        end
        return
    end
    if not job.pending and ((tonumber(T.Cursor.ID()) or 0) > 0 or T.Window('ConfirmationDialogBox').Open()) then
        return finish(state, now, 'Cursor or dialog in use')
    end
    if cfg.camp.enabled and not job.pending and (not job.items or window)
            and not Camp.contains(cfg, T.Spawn(job.id)) then
        return finish(state, now, 'Outside camp')
    end
    if not job.pending and Areas.destination(cfg,T.Spawn(job.id)) then
        return finish(state,now,'Blacklisted corpse or route')
    end
    if job.items then
        local done, err = Items.tick(state, cfg.loot, job, now, window)
        if done then finish(state, now, err) end
        return
    end
    if job.requested or window then
        if window then
            job.items = true
            job.readyAt, job.deadline = now + 350, now + 1600
            state.modules.loot.status = 'Checking drops'
        elseif now >= job.deadline then
            if job.boss and job.attempts<BOSS_OPEN_ATTEMPTS then
                -- Return through the NPC corpse and range checks. A late
                -- matching window can still be accepted before we retry.
                job.requested,job.targeted=nil,nil
                state.modules.loot.status='Retrying boss loot window'
            else
                if job.boss then job.boss.retryOpen=true end
                finish(state, now, job.boss and 'Loot window did not open after three attempts' or 'Loot window did not open')
            end
        end
        return
    end

    -- Revalidate the ID against an NPC-only search before targeting/opening.
    local corpse = T.Spawn('npccorpse id ' .. job.id)
    if tonumber(corpse.ID()) ~= job.id or corpse.Type() ~= 'Corpse' then
        return finish(state, now, 'Corpse no longer available')
    end
    job.name = job.name or corpse.CleanName()
    if distance(position(corpse), run.origin) > cfg.loot.radius then
        return finish(state, now, 'Outside loot radius')
    end
    -- Turn off auto-attack only after finding a valid corpse to loot.
    if cfg.loot.ignoreCombat and T.Me.Combat() then
        if not job.attackDeadline then
            job.attackDeadline = now + 2000
            mq.cmd('/attack off')
        elseif now >= job.attackDeadline then
            return finish(state, now, 'Could not turn off auto-attack')
        end
        state.modules.loot.status = 'Waiting for auto-attack to stop'
        return
    end
    job.attackDeadline = nil
    local dist = tonumber(corpse.Distance3D()) or math.huge
    if dist > RANGE and not cfg.nav.useWarp then
        job.warpAt = nil
        return walkToCorpse(state, cfg, job, now, dist)
    end
    if job.moving then
        Nav.stopMovement('loot')
        job.moving = false
        job.deadline = now + 2000
    end
    -- Unlike /nav id, /warp target requires the client to finish selecting
    -- this exact corpse. Confirm arrival separately before issuing /loot.
    if not job.targeted then
        job.targeted, job.deadline = true, now + 2000
        if targetId() ~= job.id then mq.cmdf('/target id %d', job.id) end
        state.modules.loot.status = 'Targeting corpse ' .. job.id
    elseif targetId() ~= job.id or T.Target.Type() ~= 'Corpse' or T.Me.Moving() then
        if now >= job.deadline then
            finish(state, now, 'Could not target corpse or stop moving')
        elseif cfg.loot.ignoreCombat and T.Target.Type() == 'NPC' and not job.retargeted then
            -- An incoming hit may auto-target the attacker. Retry once,
            -- retaining the original timeout and the NPC corpse ID check.
            job.retargeted = true
            mq.cmdf('/target id %d', job.id)
        end
    elseif dist > RANGE or (job.boss and cfg.nav.useWarp and not job.warpAt) then
        if not job.warpAt then
            local ok, err = Nav.moveToSpawn(job.id, 6, 'loot', true)
            if not ok then return finish(state, now, err) end
            job.warpAt, job.deadline = now, now + 3000
            state.modules.loot.status = 'Warping to corpse ' .. job.id
        elseif now >= job.deadline then
            finish(state, now, 'Warp did not reach corpse')
        end
    elseif job.boss and job.warpAt and now<(job.landedAt or now)+BOSS_LANDING_MS then
        job.landedAt=job.landedAt or now
        state.modules.loot.status='Waiting at the boss corpse'
    else
        if job.boss then job.attempts=(job.attempts or 0)+1 end
        job.requested, job.deadline = true, now + 3500
        mq.cmd('/loot')
        state.modules.loot.status = 'Opening corpse ' .. job.id ..
            (job.boss and (' (%d/%d)'):format(job.attempts,BOSS_OPEN_ATTEMPTS) or '')
    end
end

-- A warp can leave the server's corpse position stale for the first loot
-- request. Fix only the corpse owned by this active, warped loot job, then
-- let the normal targeting and range checks issue one fresh request.
function M.corpseTooFar(state)
    local job = run and run.job
    if not job or not job.warpAt or not job.requested or job.corpseFixUsed
            or job.items or targetId() ~= job.id then
        return false
    end
    job.corpseFixUsed = true
    job.requested, job.targeted, job.warpAt, job.landedAt = nil, nil, nil, nil
    job.retryAfter = mq.gettime() + 500
    job.deadline = job.retryAfter + 5000
    mq.cmd('#corpsefix')
    state.modules.loot.status = 'Fixing corpse position before retry'
    state.addLog('warn', 'Corpse ' .. job.id .. ' was out of loot range after warp; trying #corpsefix')
    return true
end

function M.start(state)
    run = { visited = {}, nextScan = 0, waitUntil = 0, zone = T.Zone.ID() }
    state.lootBusy = false
    state.lootCorpse = nil
    state.modules.loot.status = 'Ready'
end

-- One exact NPC corpse, no proximity sweep and no looting through combat.
function M.boss(state,cfg,batch,now)
    if not batch.started then
        M.start(state)
        run.origin=position(T.Me)
        run.job={id=batch.id,boss=batch,startedAt=now}
        state.lootCorpse,state.lootBusy=batch.id,true
        batch.started=now
    end
    if batch.finished then return end
    if now-batch.started>120000 then return finish(state,now,'Boss corpse timed out') end
    step(state,cfg,now)
end

-- Finish accounting for an issued click without starting a new one. The
-- route owns the receipts and reopens this corpse with fresh slot numbers.
function M.suspendBoss(state,cfg,batch,now)
    if not batch or not batch.started then return true end
    local job=run.job
    if not job or job.boss~=batch then return false,'Lost the current boss loot job.' end
    -- /loot may still be on the wire. Release its matching window if it
    -- opens late, rather than leaving it to block the next approach.
    if job.requested and not job.items and not ownWindow(job) and now<job.deadline then return false end
    if job.pending then
        local _,err=Items.tick(state,cfg.loot,job,now,ownWindow(job),true)
        if err or job.pending then return false,err end
    end
    interrupt(state)
    batch.started=nil
    return true
end

function M.tick(state, cfg)
    local now = mq.gettime()
    local status = state.modules.loot
    local zone = T.Zone.ID()
    if not zone or zone ~= run.zone then
        interrupt(state)
        M.start(state)
        return
    end
    if not cfg.loot.lootCorpses then
        interrupt(state)
        status.status = 'Corpse looting off'
        return
    end

    local fighting = T.Me.Combat() or T.Me.CombatState() == 'COMBAT'
    local liveTarget = T.Target.Type() == 'NPC' and not T.Target.Dead()
    local aggro = state.addCount > 0
    if not cfg.loot.ignoreCombat and (fighting or liveTarget or aggro) then
        interrupt(state)
        -- While the last attack winds down, let combat switch attack off
        -- without immediately pulling the next unrelated NPC.
        state.lootBusy = not liveTarget and not aggro
        run.waitUntil = now + 850
        status.status = 'Waiting for combat to end'
        return
    end

    if state.buffWork or state.maintenance or state.autoMem then
        state.lootBusy = false
        status.status = 'Waiting for preparation'
        return
    end
    if not run.job and Nav.isActive('follow') then
        state.lootBusy = false
        status.status = 'Waiting for follow to stop'
        return
    end
    if Camp.returning() then
        state.lootBusy = false
        status.status = 'Waiting for camp return'
        return
    end
    state.lootBusy = true
    if now < run.waitUntil then
        status.status = 'Waiting for area to settle'
        return
    end
    if run.job then
        if now - (run.job.startedAt or now) > JOB_TIMEOUT_MS then
            -- Nothing above ever gives up forever on its own (a dialog, a
            -- window that never fills, a corpse that will not open). Close
            -- the UI, skip this corpse and retry it later.
            closeWindows()
            return finish(state, now, ('Timed out after %d seconds'):format(JOB_TIMEOUT_MS / 1000))
        end
        return step(state, cfg, now)
    end
    if state.lootRescan then
        run.visited, run.queue, run.nextScan = {}, nil, 0
        state.lootRescan = false
    end
    local blocked = T.Window('LootWnd').Open() or T.Window('ConfirmationDialogBox').Open()
        or (tonumber(T.Cursor.ID()) or 0) > 0
    if blocked then
        -- No job is active, so nothing here should be open. If it stays that
        -- way, clear it instead of waiting forever.
        run.stuckSince = run.stuckSince or now
        if now - run.stuckSince >= STUCK_WINDOW_MS then
            run.stuckSince = now
            if T.Window('LootWnd').Open() or T.Window('ConfirmationDialogBox').Open() then
                closeWindows()
                state.addLog('warn', 'Closed a loot window that was stuck open')
            else
                mq.cmd('/autoinv')
                state.addLog('warn', 'Moved a stuck cursor item to your inventory')
            end
        end
        status.status = 'Waiting for window, cursor or cast'
        return
    end
    run.stuckSince = nil
    if T.Me.Casting() then
        if cfg.loot.ignoreCombat and liveTarget then state.lootBusy = false end
        status.status = 'Waiting for cast to finish'
        return
    end
    if T.Me.Moving() or Nav.inUse() then
        -- Let an existing combat approach finish before the next scan.
        if cfg.loot.ignoreCombat and Nav.isActive('combat') then state.lootBusy = false end
        status.status = 'Waiting for movement to stop'
        return
    end
    if not run.queue and now >= run.nextScan then
        run.queue = scan(cfg, now)
    end
    if run.queue then
        local nextId = table.remove(run.queue, 1)
        if nextId then
            run.job = {id = nextId, startedAt = now}
            state.lootCorpse = nextId
            -- Give the combat module one tick to release its own attack.
            if cfg.loot.ignoreCombat and cfg.combat.enabled and T.Me.Combat() then return end
            return step(state, cfg, now)
        end
        run.lastStop = position(T.Me)
        run.queue, run.nextScan = nil, now + 1500
    end
    state.lootBusy = false
    status.status = 'No pending corpses'
end

function M.stop(state)
    if run then interrupt(state) end
    state.modules.loot.status = 'Idle'
end

return M
