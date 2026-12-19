-- Engage the selected NPC, then optionally rally already-spawned EQEmu bots.
-- Movement and bot orders advance on controller ticks so they can be canceled.

local mq = require('mq')
local Nav = require('nav')
local Camp = require('camp')
local Targets = require('targets')
local Session = require('session')
local Readiness = require('readiness')
local Rotation = require('rotation')

local M = {
    id = 'combat',
    label = 'Combat',
}

local ACQUIRE_INTERVAL = 750
local ASSIST_INTERVAL = 1000
local SUMMON_DELAY_MS = 500
local BOSS_LANDING_MS = 2000
local BOT_DELAY_MS = 500    -- wait between ^summon all and ^attack
local NAV_GRACE_MS = 3000
local RANGE_BUFFER = 2
local NAV_MARGIN = 2

local runtime = {}

local function resetRuntime()
    runtime = {
        attacking = false,
        approach = nil,
        orders = nil,
        ownedTargetId = 0,
        nextAcquireAt = 0,
        nextAssistAt = 0,
        facedTargetId = 0,
        arrived = nil,
        assistTried = false,
        searchStatus = nil,
    }
end

resetRuntime()

local function number(fn, default)
    local ok, value = pcall(fn)
    if not ok or value == nil then
        return default
    end
    local converted, result = pcall(tonumber, value)
    if converted and result then
        return result
    end
    return default
end

local function boolean(fn, default)
    local ok, value = pcall(fn)
    if not ok or value == nil then
        return default
    end
    if type(value) == 'boolean' then
        return value
    end
    local text = tostring(value):lower()
    if text == 'true' or text == '1' then
        return true
    elseif text == 'false' or text == '0' then
        return false
    end
    return default
end

local function stringValue(fn, default)
    local ok, value = pcall(fn)
    if ok and value ~= nil then
        return tostring(value)
    end
    return default
end

local function readTarget()
    local id = number(function() return mq.TLO.Target.ID() end, 0)
    if id <= 0 then
        return nil
    end

    return {
        id = id,
        name = stringValue(function() return mq.TLO.Target.CleanName() end, 'unknown'),
        type = stringValue(function() return mq.TLO.Target.Type() end, ''),
        dead = boolean(function() return mq.TLO.Target.Dead() end, false),
        hp = number(function() return mq.TLO.Target.PctHPs() end, 0),
        distance = number(function() return mq.TLO.Target.Distance3D() end, 9999),
    }
end

local function setAttack(enabled)
    if runtime.attacking == enabled then
        return
    end
    mq.cmd(enabled and '/attack on' or '/attack off')
    runtime.attacking = enabled
end

local function stopApproach()
    Nav.stopMovement('combat')
    runtime.approach = nil
end

local function abandon(state, cfg, target, reason)
    setAttack(false)
    stopApproach()
    runtime.orders, runtime.fight = nil, nil
    runtime.facedTargetId, runtime.ownedTargetId = 0, 0
    Targets.skip(state, cfg, target, reason)
    if tonumber(mq.TLO.Target.ID()) == target.id then mq.cmd('/target clear') end
end

-- Only the controller can move. The chat handlers record a server refusal
-- for the current melee engagement, even if the client reports clear sight.
function M.blockedSwing()
    local fight = runtime.fight
    if fight and runtime.attacking and tonumber(mq.TLO.Target.ID()) == fight.id then
        fight.refused = mq.gettime()
    end
end

local function fallbackDelay(cfg, fight)
    if cfg.nav.warpOnStall and not cfg.nav.useWarp and not fight.ranged
            and not fight.warped and Nav.isAvailable(true) then
        return math.max(3, math.min(60, tonumber(cfg.nav.warpDelay) or 8)) * 1000
    end
end

local function encounter(state,id)
    local boss=state.farm and state.farm.encounter
    if boss and boss.id==id then return boss end
end

-- Both the approach and the first swings can stall. Keep one allowance
-- across the transition, and verify arrival on subsequent controller ticks.
local function fallback(state, cfg, target, now, reason)
    local t = mq.TLO
    if t.Me.Casting() or t.Window('LootWnd').Open() or t.Window('ConfirmationDialogBox').Open()
            or (tonumber(t.Cursor.ID()) or 0) > 0 or state.transfer
            or (Nav.inUse() and not Nav.isActive('combat')) then
        return false
    end
    if tonumber(t.Target.ID()) ~= target.id or not Targets.allowed(state, cfg, t.Target) then return false end
    Nav.stopMovement('combat')
    -- Let an asynchronous /nav stop finish before issuing /warp.
    if Nav.inUse() then return true end
    runtime.approach = nil
    local ok, err = Nav.moveToSpawn(target.id, 1, 'combat', true)
    if not ok then
        abandon(state, cfg, target, err)
        return true
    end
    local fight = runtime.fight
    local boss = encounter(state,target.id)
    if boss then boss.warpAt=now end
    fight.warped, fight.confirm, fight.refused = true, now + NAV_GRACE_MS, nil
    fight.hp, fight.stepUntil, runtime.facedTargetId = nil, nil, 0
    state.modules.combat.status = 'Checking warp to ' .. target.name
    state.addLog('warn', 'Melee warp to ' .. target.name .. ' - ' .. reason)
    return true
end

local function approach(state, cfg, target, range, now, blocked)
    local warp = cfg.nav.useWarp
    local trip = runtime.approach
    local boss=encounter(state,target.id)
    -- Keep the initial warp in flight until arrival or timeout. A boss that
    -- later moves out of reach can be approached with Nav, never a warp loop.
    if boss and boss.warpAt and not (trip and trip.warp and trip.started) then warp=false end
    if trip and (trip.id ~= target.id or trip.warp ~= warp) then
        stopApproach()
        return
    end
    if not trip then
        trip = {id=target.id, warp=warp, requested=now, tight=blocked}
        runtime.approach = trip
    end
    local delay = fallbackDelay(cfg, runtime.fight)
    if trip.started then
        if warp then
            if now - trip.started >= NAV_GRACE_MS then
                return abandon(state, cfg, target, 'Warp did not reach target')
            end
        else
            -- A long run can take minutes. Only time the lack of progress.
            Nav.trackTravel(trip, target.distance, now)
            local idle = now - trip.progress
            local ended = now - trip.started >= NAV_GRACE_MS and not Nav.isActive('combat')
            local stalled = idle >= cfg.nav.stuckTimeout * 1000
            if delay and idle >= delay and fallback(state, cfg, target, now,
                    blocked and 'Line of sight blocked' or 'Approach stalled') then return end
            if not trip.tight and (blocked or ended or (idle >= 1500 and target.distance <= range + 10)) then
                -- The mesh may have reached its old stop distance on the
                -- wrong side of a tree. Repath once to the NPC itself.
                Nav.stopMovement('combat')
                trip.tight, trip.started = true, nil
            elseif (ended or stalled) and (not delay or idle >= delay) then
                return abandon(state, cfg, target, blocked and 'Line of sight blocked'
                    or (ended and 'Navigation ended out of range' or 'No progress approaching mob'))
            end
        end
    end
    -- A nearby obstructed NPC can still be recovered without a usable
    -- mesh. Never substitute a cross-zone warp for missing navigation.
    local closeFallback = delay and target.distance <= range + 10 and not Nav.ready(false)
    if closeFallback and now - trip.requested >= delay
            and fallback(state, cfg, target, now, 'No local Nav route') then return end
    if not trip.started and now >= (trip.retry or 0) then
        local stop = trip.tight and 1 or math.max(1, range - NAV_MARGIN)
        local ok, err = Nav.moveToSpawn(target.id, stop, 'combat', warp)
        if ok then
            trip.started, trip.error = now, nil
            if boss and warp then boss.warpAt=now end
            if not warp then Nav.trackTravel(trip, target.distance, now) end
        else
            local limit = math.max(5,cfg.nav.stuckTimeout)*1000
            if now - trip.requested >= math.max(limit, closeFallback and delay or 0) then
                return abandon(state, cfg, target, err)
            end
            if trip.error ~= err then state.addLog('warn', err) end
            trip.retry, trip.error = now + 2000, err
        end
    end
    local action = trip.error or (warp and 'Warping' or (blocked and 'Sight blocked, closing in' or 'Approaching'))
    state.modules.combat.status = ('%s - %s (%.1f ft)'):format(target.name, action, target.distance)
end

-- Never enqueue a timed chat command. Check the same living NPC and the
-- character's actual attack state again before the second command.
-- Only targets picked by our ordinary hunt can become pulls. Stop walking
-- out as soon as the mob appears on extended target, then let it close.
local function clearPull()
    if runtime.pull and runtime.pull.back then Camp.stop() end
    runtime.pull=nil
end

local function pullHome(state,cfg,target,now)
    local p=runtime.pull
    if not p then return end
    local t=mq.TLO.Target
    local aggro=state.addCount>0 and (tonumber(mq.TLO.SpawnCount('npc xtarhater id '..target.id)()) or 0)>0
    if state.addCount>1 or (state.addCount>0 and not aggro) then return clearPull() end
    if not aggro then
        if p.back or (p.tag and now-p.tag>=4000) then return clearPull() end
        local inRange=target.distance<=(cfg.rotation.enabled and cfg.rotation.ranged and cfg.rotation.range
            or Nav.meleeRange(cfg,tonumber(t.MaxRangeTo())))
        if not p.tag and (inRange or now>=(p.check or 0)) then
            local score,reason=Targets.pullScore(cfg,t,false)
            if not score then
                clearPull()
                abandon(state,cfg,target,reason)
                return true
            end
            p.check=now+300
        end
        return
    end
    if not p.home or p.home~=cfg.camp.point or not cfg.mobs.bringHome then return clearPull() end
    if not p.back then
        p.back=now
        setAttack(false)
        stopApproach()
        runtime.fight,runtime.orders,runtime.facedTargetId=nil,nil,0
    end
    local status,failed=Camp.returnHome(state,cfg,now)
    if status then
        if now-p.back>30000 or failed then
            state.addLog('warn','Ending pull - '..status)
            return clearPull()
        end
        state.modules.combat.status='Pulling '..target.name..' - '..status
        return true
    end
    p.wait=p.wait or now
    local reach=cfg.rotation.enabled and cfg.rotation.ranged and cfg.rotation.range
        or Nav.meleeRange(cfg,tonumber(t.MaxRangeTo()))
    if target.distance<=reach or now-p.wait>=10000 then return clearPull() end
    state.modules.combat.status='At camp - waiting for '..target.name
    return true
end

local function summonBots(state,boss,target,now)
    runtime.orders = {id = target.id, attackAt = now + BOT_DELAY_MS}
    if boss then boss.orders=runtime.orders end
    mq.cmd('/say ^summon all')
    state.addLog('info', 'Summoning bots for ' .. target.name)
end

local function orderBots(state, cfg, target, now, ranged)
    local boss=encounter(state,target.id)
    if not cfg.combat.useBots or (not boss and not ranged and not mq.TLO.Me.Combat()) then return end
    local selected = mq.TLO.Target
    if tonumber(selected.ID()) ~= target.id or selected.Type() ~= 'NPC'
            or selected.Dead() ~= false then return end
    if boss and boss.orders then runtime.orders=boss.orders end
    -- After a warp/approach, give the server time to register our new position
    -- before bots are summoned to it.
    local arrived = runtime.arrived
    if not runtime.orders and arrived and arrived.id == target.id
            and now - arrived.at < SUMMON_DELAY_MS then
        return
    end
    if not runtime.orders then
        summonBots(state,boss,target,now)
    elseif runtime.orders.attackAt and now >= runtime.orders.attackAt then
        runtime.orders.attackAt = nil
        mq.cmd('/say ^attack')
        state.addLog('info', 'Ordered bots to attack ' .. target.name)
    end
end

local function engageTarget(state, cfg, target, now)
    local ranged = cfg.rotation.enabled and cfg.rotation.ranged
    local maxRange = number(function() return mq.TLO.Target.MaxRangeTo() end, 0)
    local range = ranged and cfg.rotation.range or Nav.meleeRange(cfg, maxRange)
    local distance = target.distance
    local fight = runtime.fight
    if not fight or fight.id ~= target.id or fight.name ~= target.name or fight.ranged ~= ranged then
        stopApproach()
        fight = {id=target.id, name=target.name, ranged=ranged}
        runtime.fight, runtime.facedTargetId, runtime.arrived = fight, 0, nil
    end
    local boss=encounter(state,target.id)
    -- Large models can push the player outside the preferred stop distance
    -- while still in genuine melee reach. Allow the rally to finish there.
    if boss and not ranged and cfg.nav.useWarp and (boss.warpAt or fight.hp) and maxRange>range then
        range=math.max(range,maxRange-0.1)
    end
    local near = distance <= range + RANGE_BUFFER
    local blocked = not ranged and near and boolean(function() return mq.TLO.Target.LineOfSight() end, true)==false
    if fight.confirm then
        if blocked or distance > math.min(3, range) then
            if now >= fight.confirm then
                abandon(state, cfg, target, 'Melee warp did not reach a clear position')
            end
            return
        end
        fight.confirm = nil
        runtime.arrived = {id=target.id, at=now}
    end

    -- Keep the small movement buffer only inside the NPC's actual reach.
    local hold = near and runtime.attacking and fight.hp and (maxRange <= 0 or distance < maxRange)
    if blocked or (distance > range and not hold) then
        if boss and cfg.nav.useWarp and fight.hp then
            fight.outSince=fight.outSince or now
            if now-fight.outSince<2000 then
                state.modules.combat.status='Checking reach on '..target.name
                return
            end
        end
        if fight.stepUntil then stopApproach() end
        fight.hp, fight.stepUntil, fight.refused = nil, nil, nil
        setAttack(false)
        if mq.TLO.Me.Casting() then
            state.modules.combat.status = 'Finishing cast'
        else
            approach(state, cfg, target, range, now, blocked)
        end
        return
    end

    fight.outSince=nil
    if runtime.approach then
        runtime.arrived = {id=target.id, at=now}
        stopApproach()
        runtime.facedTargetId = 0
    end
    -- Start the delay on confirmed arrival, not the /warp command. The
    -- route handles target clear and reacquisition before the next tick
    -- can start melee, rotation, damage timeout or the bot attack order.
    if boss and boss.warpAt and not boss.orders then
        boss.summonAt=boss.summonAt or now+BOSS_LANDING_MS
        if now<boss.summonAt or mq.TLO.Me.Moving() or mq.TLO.Me.Casting() then
            state.modules.combat.status='Waiting to summon at '..target.name
            return
        end
        summonBots(state,boss,target,now)
        boss.clearAt=now+BOT_DELAY_MS
        state.modules.combat.status='Summoning bots for '..target.name
        return
    end
    Session.track(state, target, now)
    local hp = fight.hp
    local refused = fight.refused and now - fight.refused < 3000
    if not hp or (target.hp < hp.best and not refused) then
        hp = {best=target.hp, since=now}
        fight.hp = hp
        if fight.stepUntil then fight.stepUntil = now end
    end
    local idle = now - hp.since
    local delay = fallbackDelay(cfg, fight)
    if delay and idle >= delay and fallback(state, cfg, target, now, 'No melee progress') then return end
    local timeout = cfg.mobs.noDamageSeconds
    if timeout > 0 and idle >= timeout * 1000 and (not delay or idle >= delay) then
        return abandon(state, cfg, target, 'No decrease in target HP')
    end

    -- Attack being on does not guarantee the server accepts our swings.
    -- Re-face and briefly step closer once, preserving pending bot orders.
    if not ranged and not cfg.nav.useWarp and not fight.stepped and not fight.warped
            and (refused or idle >= 2500) and not mq.TLO.Me.Casting() then
        fight.stepped, runtime.facedTargetId = true, 0
        if distance > 3 and Nav.moveToSpawn(target.id, 1, 'combat', false) then
            fight.stepUntil = now + 2000
        end
    end
    if fight.stepUntil and (distance <= 3 or now >= fight.stepUntil or cfg.nav.useWarp) then
        stopApproach()
        fight.stepUntil, runtime.facedTargetId = nil, 0
    end
    -- EQ can switch attack off itself when the previous add dies.
    if not ranged and runtime.attacking and mq.TLO.Me.Combat()==false
            and now >= (fight.retryAttack or 0) then
        runtime.attacking = false
        fight.retryAttack = now + 2000
    end
    setAttack(not ranged)
    if runtime.facedTargetId ~= target.id then
        mq.cmd('/face')
        runtime.facedTargetId = target.id
    end
    if fight.stepUntil then
        state.modules.combat.status = 'Closing in on ' .. target.name
        return
    end
    local pull=runtime.pull
    if pull then pull.tag=pull.tag or now end
    if not pull or not pull.home then orderBots(state, cfg, target, now, ranged) end
    Rotation.tick(state,cfg,target,now)
    state.modules.combat.status = string.format('%s %d%% (%.1f)', target.name, target.hp, distance)
end

function M.start(state, cfg)
    resetRuntime()
    local ok, err = Nav.ready(cfg.nav.useWarp)
    if not ok then state.addLog('warn', err .. '. In-range combat remains available.') end

    if cfg.combat.assistName ~= '' then
        state.modules.combat.status = 'Ready to assist ' .. cfg.combat.assistName
    elseif cfg.combat.autoTarget then
        state.modules.combat.status = 'Ready (auto-target)'
    else
        state.modules.combat.status = 'Ready (manual target)'
    end
end

function M.tick(state, cfg)
    local now = mq.gettime()
    local following=Nav.following(cfg)
    local camping = cfg.camp.enabled and not following
    local ranged=cfg.rotation.enabled and cfg.rotation.ranged
    if not camping and Camp.returning() then Camp.stop() end
    if ranged and not Rotation.hasActions(cfg.rotation,state) then
        clearPull()
        runtime.orders,runtime.fight=nil,nil
        setAttack(false)
        stopApproach()
        Camp.stop()
        state.rotationStatus=cfg.rotation.auto and not state.autoPlan and state.buildStatus
            or (cfg.rotation.auto and 'No regular ranged attack. Check spellbook suggestions or turn off ranged combat.'
                or 'Enable at least one action for ranged combat')
        state.modules.combat.status=state.rotationStatus
        return
    end
    if state.lootBusy or state.maintenance then
        clearPull()
        runtime.orders, runtime.fight = nil, nil
        setAttack(false)
        stopApproach()
        state.modules.combat.status = state.autoMem and state.buildStatus
            or (state.maintenance and 'Preparing group or buffs' or 'Waiting for looting')
        return
    end
    -- The looter owns this corpse. Clearing or retargeting it here would close
    -- its loot window and leave the looter waiting on a target that never returns.
    if state.lootCorpse and tonumber(mq.TLO.Target.ID()) == state.lootCorpse then
        state.modules.combat.status = 'Waiting for looting'
        return
    end
    local target = readTarget()
    if runtime.pull and (not target or target.dead or target.id~=runtime.pull.id or target.type~='NPC'
            or not cfg.mobs.smartPull or not cfg.combat.autoTarget or following or cfg.combat.assistName~=''
            or (runtime.pull.home and not camping)) then clearPull() end
    if not target or target.dead or target.type~='NPC' then
        state.rotationStatus=cfg.rotation.enabled and 'Waiting for target' or 'Off'
    end
    local adds = state.addCount > 0 and (cfg.mobs.manageAdds or state.atLimit)
    if target or adds or not cfg.combat.autoTarget then runtime.scan = nil end
    local auto = cfg.combat.autoTarget and cfg.combat.assistName == ''
    if following then
        runtime.scan,runtime.searchStatus=nil,nil
        if target and target.type~='NPC' and not target.dead and ((adds and auto)
                or (cfg.combat.assistName~='' and target.name:lower()==cfg.nav.followName:lower())) then target=nil end
    end
    if target and not target.dead and target.type == 'NPC' then
        local ok, reason = Targets.allowed(state, cfg, mq.TLO.Target)
        -- A hold also covers /assist results and a pull already in transit.
        local established=runtime.facedTargetId==target.id and
            (runtime.attacking or (ranged and runtime.fight and runtime.fight.hp and runtime.fight.id==target.id))
        if following and target.id==runtime.ownedTargetId and not established and state.addCount==0 then
            ok,reason=false,'Following '..cfg.nav.followName
        end
        if ok and state.hold and not established then
            local attacker=state.addCount>0 and
                (tonumber(mq.TLO.SpawnCount('npc xtarhater id '..target.id)()) or 0)>0
            if not attacker then ok,reason=false,state.hold end
        end
        if not ok then
            clearPull()
            setAttack(false)
            stopApproach()
            runtime.fight, runtime.orders = nil, nil
            if runtime.ownedTargetId == target.id or runtime.facedTargetId == target.id
                    or cfg.combat.assistName ~= '' or auto then
                mq.cmd('/target clear')
                runtime.ownedTargetId, runtime.facedTargetId = 0, 0
            end
            state.modules.combat.status = reason
            target = nil
        elseif adds and auto and not established then
            -- An incoming attacker supersedes a pull in progress. Finish an
            -- established fight before picking the next attacker.
            local id, name = Targets.find(state,cfg,true)
            if not id or id ~= target.id then
                clearPull()
                stopApproach()
                runtime.orders, runtime.fight = nil, nil
                setAttack(false)
                if id then
                    mq.cmdf('/target id %d', id)
                    runtime.ownedTargetId = id
                    state.modules.combat.status = 'Defending - ' .. name
                else
                    state.modules.combat.status = 'Holding for excluded attacker'
                end
                return
            end
        end
    end
    if not target or target.dead or target.type ~= 'NPC' then runtime.fight = nil end
    if runtime.orders and (not cfg.combat.useBots or not target or target.dead
            or target.type ~= 'NPC' or target.id ~= runtime.orders.id) then
        runtime.orders = nil
    end

    if target and (target.dead or target.type:upper() == 'CORPSE') then
        setAttack(false)
        stopApproach()

        if runtime.ownedTargetId == target.id or runtime.facedTargetId == target.id
                or cfg.combat.assistName ~= '' then
            mq.cmd('/target clear')
            runtime.ownedTargetId = 0
            runtime.facedTargetId = 0
            state.modules.combat.status = 'Target down'
        else
            state.modules.combat.status = 'Target is dead'
        end
        if not camping then return end
        target = nil
    end

    if target and string.upper(target.type) ~= 'NPC' then
        setAttack(false)
        stopApproach()
        state.modules.combat.status = 'Target is not an NPC'
        if not camping then return end
        local status = Camp.returnHome(state, cfg, now)
        if status then state.modules.combat.status = status end
        return
    end

    if target then
        if pullHome(state,cfg,target,now) then return end
        if camping then Camp.stop() end
        runtime.assistTried, runtime.searchStatus = false, nil
        engageTarget(state, cfg, target, now)
        return
    end

    local disengaging = runtime.attacking or runtime.approach
    setAttack(false)
    stopApproach()
    if disengaging then return end

    if adds and auto and now >= runtime.nextAcquireAt then
        local id, name = Targets.find(state, cfg, true)
        if id then
            Camp.stop()
            runtime.nextAcquireAt = now + ACQUIRE_INTERVAL
            runtime.ownedTargetId = id
            mq.cmdf('/target id %d', id)
            state.modules.combat.status = 'Defending - ' .. name
            return
        end
    end
    if camping then
        local status = Camp.returnHome(state, cfg, now)
        if status then
            state.modules.combat.status = status
            return
        end
    end
    if Readiness.wait(state,cfg,now) then return end
    if adds and cfg.combat.assistName == '' then
        state.modules.combat.status = 'Holding for attackers'
        return
    end

    if cfg.combat.assistName ~= '' and now >= runtime.nextAssistAt then
        if runtime.assistTried and cfg.combat.autoTarget and not following then
            -- The last /assist produced no target (tank has nothing, or is
            -- dead/away). Fall through and hunt in the radius instead.
            runtime.assistTried = false
            runtime.nextAssistAt = now + ASSIST_INTERVAL
        else
            mq.cmdf('/assist %s', cfg.combat.assistName)
            runtime.nextAssistAt = now + ASSIST_INTERVAL
            runtime.assistTried = true
            state.modules.combat.status = 'Assisting ' .. cfg.combat.assistName
            return
        end
    end

    if following then
        state.modules.combat.status='Following '..cfg.nav.followName..' - no new pulls'
        return
    end
    local mayHunt = cfg.combat.assistName == '' or not runtime.assistTried
    if mayHunt and cfg.combat.autoTarget and now >= runtime.nextAcquireAt then
        runtime.nextAcquireAt = now + ACQUIRE_INTERVAL
        local id, name, pending = Targets.find(state, cfg, false, runtime.scan)
        runtime.scan = pending
        if pending then
            runtime.nextAcquireAt = now
            state.modules.combat.status = ('Checking NPCs %d / %d'):format(pending.index-1, pending.total)
        elseif id then
            if cfg.mobs.smartPull then
                runtime.pull={id=id,home=camping and cfg.mobs.bringHome and cfg.camp.point or nil}
            end
            mq.cmdf('/target id %d', id)
            runtime.ownedTargetId = id
            state.modules.combat.status = 'Targeting ' .. name
        else
            local scan = Targets.lastScan or {total = 0}
            local why
            if scan.total == 0 then
                why = ('no NPCs within %d ft (Z %d)'):format(camping and cfg.camp.radius or cfg.combat.targetRadius,
                    camping and cfg.camp.height or cfg.combat.targetZRadius)
            else
                why = ('%d NPC(s) nearby, all filtered: %s'):format(scan.total, scan.reason or 'unknown')
            end
            runtime.searchStatus = (camping and 'At camp - ' or 'Searching - ') .. why
            state.modules.combat.status = runtime.searchStatus
        end
        return
    end

    if runtime.searchStatus and cfg.combat.autoTarget and mayHunt then
        state.modules.combat.status = runtime.searchStatus
    elseif camping and cfg.combat.autoTarget and mayHunt then
        state.modules.combat.status = 'At camp - waiting for respawns'
    else
        state.modules.combat.status = camping and 'At camp - waiting for target' or 'Waiting for target'
    end
end

-- Suspend our actions if EQ selected something else. Retain the original
-- encounter and any orders already sent while the route reacquires it.
function M.releaseTarget()
    setAttack(false)
    stopApproach()
    runtime.facedTargetId = 0
end

function M.stop(state)
    clearPull()
    state.rotationStatus='Idle'
    Camp.stop()
    runtime.orders, runtime.fight = nil, nil
    M.releaseTarget()
    runtime.ownedTargetId = 0
    state.modules.combat.status = 'Idle'
end

return M
