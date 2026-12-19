-- bot.lua
-- Controller: owns module lifecycle and the safety boundary around module code.

local mq = require('mq')

local Combat = require('combat')
local Nav = require('nav')
local Loot = require('loot')
local Camp = require('camp')
local Buffs = require('upkeep')
local Groups = require('roster')
local Raid = require('raid_tools')
local Session = require('session')
local Recovery = require('recovery')
local Readiness = require('readiness')
local Emergency = require('emergency')
local Builder = require('rotation_builder')
local Farm = require('boss_farm')

local M = {}

-- Let loot release its target and path on aggro before combat acts. On quiet
-- ticks it can reserve the interval before combat requests a fresh target.
local modules = { Loot, Buffs, Combat, Nav }
local active = {}

local function deactivate(module, state)
    if not active[module.id] then return end
    active[module.id] = nil
    if module.id == 'loot' then state.lootBusy = false end
    local ok, err = pcall(module.stop, state)
    if not ok then state.addLog('error', module.label .. ' cleanup failed: ' .. tostring(err)) end
end

local function stopModules(state)
    if state.autoMem then state.autoMem=nil Builder.request(state) end
    Readiness.stop(state)
    Session.suspend(state)
    Groups.cancel(state)
    state.maintenance, state.transfer = false, false
    for _, module in ipairs(modules) do deactivate(module, state) end
end

function M.modules()
    return modules
end

local function countEnabled(cfg)
    local count = 0
    for _, module in ipairs(modules) do
        local settings = cfg[module.id]
        if settings and settings.enabled then
            count = count + 1
        end
    end
    return count
end

function M.start(state, cfg)
    if state.engaged then
        return false
    end

    local valid, reason = Camp.check(cfg)
    if not valid then
        state.addLog('warn', reason)
        return false
    end
    local count = countEnabled(cfg)
    if count == 0 then
        state.addLog('warn', 'Enable at least one module before starting.')
        return false
    end

    state.pauseReason, state.death, state.deathEvent = nil,nil,false
    state.engaged = true
    state.refillStopped = false
    state.paused = false
    state.startedAt = mq.gettime()
    state.rosterPoll, state.nextGroupCheck = 0, 0

    local started = 0
    for _, module in ipairs(modules) do
        local settings = cfg[module.id]
        if settings and settings.enabled then
            local ok, err = pcall(module.start, state, cfg)
            if ok then
                active[module.id] = true
                started = started + 1
            else
                state.addLog('error', string.format('%s failed to start: %s', module.label, tostring(err)))
                settings.enabled = false
            end
        end
    end

    if started == 0 then
        state.engaged = false
        state.addLog('warn', 'No modules started.')
        return false
    end

    state.addLog('info', string.format('Bot started with %d module%s.', started, started == 1 and '' or 's'))
    return true
end

function M.pause(state, reason)
    if not state.engaged then
        return false
    end
    if state.paused and (mq.TLO.EverQuest.GameState() ~= 'INGAME' or Recovery.dead()) then return false end
    if state.paused and state.farm and not Farm.resume(state,state.farm.cfg) then return false end
    state.paused = not state.paused
    if state.paused then
        Farm.pause(state)
        stopModules(state)
        state.pauseReason = reason or 'Paused by user'
    else
        Recovery.cancel(state)
        state.pauseReason, state.death, state.deathEvent = nil,nil,false
    end
    state.addLog('info', state.pauseReason or 'Bot resumed.')
    return true
end

function M.stop(state)
    Farm.stop(state)
    Recovery.cancel(state)
    Raid.stopRefill(state)
    Groups.cancel(state)
    state.pauseReason, state.death, state.deathEvent = nil,nil,false
    if not state.engaged then
        return false
    end

    stopModules(state)

    state.engaged = false
    state.paused = false
    state.resetModules()
    state.addLog('info', 'Bot stopped.')
    return true
end

-- Called once per controller tick. Synchronizes module lifecycle with the
-- enabled flags, then lets active modules run.
local function tick(state, cfg)
    local T, now = mq.TLO, mq.gettime()
    local me = T.Me
    if state.farm and not cfg.farm.enabled then M.stop(state) return end
    if T.EverQuest.GameState() ~= 'INGAME' or (tonumber(me.ID()) or 0) <= 0 or me.Zoning() then
        if state.farm and state.farm.phase~='arrive' and not state.paused then M.pause(state,'Unexpected zoning during route.') end
        if state.death and state.death.alive then Recovery.cancel(state,'Zone changed') end
        if state.engaged or state.groupJob then stopModules(state) end
        state.zoneKey = nil
        return
    end
    local zone = tostring(T.Zone.ID()) .. '/' .. tostring(me.Instance())
    if zone ~= state.zoneKey then
        if state.zoneKey then stopModules(state) end
        state.zoneKey, state.blocked, state.stats.counted = zone, {}, {}
        state.rotation=nil
        Builder.reset(state)
    end
    if (not state.paused and (state.engaged or state.groupJob or state.groupAction)) or now >= state.nextVitals then
        state.freeSlots = tonumber(me.FreeInventory())
        state.addCount = tonumber(T.SpawnCount('npc xtarhater')()) or 0
        state.nextVitals = now + 750
    end
    if state.deathEvent or Recovery.dead() then
        state.deathEvent = false
        if state.engaged and not state.paused then
            M.pause(state, 'Death detected. Resume manually when ready.')
            state.stats.deaths = state.stats.deaths + 1
            Recovery.arm(state,state.farm and state.farm.cfg or cfg,now)
        elseif not state.engaged then
            Groups.cancel(state)
        end
        Recovery.tick(state,cfg,now)
        return
    end
    Builder.tick(state,cfg,now)
    if state.farmList then require('boss_plan').catalog(state) end
    if state.paused then
        Recovery.tick(state,cfg,now)
        return
    end
    if state.farm then
        Session.tick(state,now)
        local reason=Farm.tick(state,cfg,now)
        if reason then M.pause(state,reason)
        elseif state.farm.complete then M.stop(state) end
        return
    end
    if not state.engaged and not state.groupAction and not state.groupJob and cfg.groups.selected == '' then
        return
    end
    if state.engaged then
        local valid, reason = Camp.check(cfg)
        if not valid then M.pause(state, reason) return end
        Session.tick(state,now)
    end
    local peaceful = state.addCount == 0 and not me.Combat() and me.CombatState() ~= 'COMBAT'
    local lootDuringCombat = cfg.loot.enabled and cfg.loot.lootCorpses and cfg.loot.ignoreCombat
    if state.engaged and cfg.loot.pauseLow and state.freeSlots and state.freeSlots <= cfg.loot.reserve
            and (peaceful or lootDuringCombat) and not state.transfer then
        M.pause(state, ('Inventory low - %d free slots. Free space and resume.'):format(state.freeSlots))
        return
    end
    local quiet = peaceful and not Camp.returning() and not me.Moving()
        and not me.Casting() and not T.Window('LootWnd').Open() and not T.Window('ConfirmationDialogBox').Open()
        and (tonumber(T.Cursor.ID()) or 0) == 0
    state.quiet = quiet and (tonumber(T.Target.ID()) or 0) == 0
    state.maintenance = Groups.tick(state,cfg,now,quiet and T.Target.Type() ~= 'NPC'
        and not state.buffWork and not state.lootBusy and not state.autoMem)
    if not state.engaged then return end
    Readiness.tick(state,cfg,now,peaceful)
    if peaceful and Raid.holding(state,cfg,now) then
        state.hold='Refilling saved raid'
        if state.raidJob and not state.lootBusy and not state.lootCorpse and not state.transfer then
            state.maintenance=true
        end
    end
    local pause=Emergency.tick(state,cfg,now,peaceful)
    if pause then M.pause(state,pause) return end
    if cfg.rotation.enabled and cfg.rotation.auto and cfg.combat.enabled and peaceful
            and (not state.autoPlan or (cfg.rotation.fillEmpty and state.buildJob
            and state.autoPlan.signature~=state.buildJob.signature)) then
        state.hold=state.hold or state.buildStatus
    end

    if active.nav then Nav.yieldFollow(state,cfg) end
    for _, module in ipairs(modules) do
        local settings = cfg[module.id]
        local enabled = settings and settings.enabled

        if enabled and not active[module.id] then
            local ok, err = pcall(module.start, state, cfg)
            if ok then
                active[module.id] = true
                state.addLog('info', module.label .. ' started.')
            else
                state.addLog('error', string.format('%s failed to start: %s', module.label, tostring(err)))
                settings.enabled = false
            end
        elseif not enabled and active[module.id] then
            deactivate(module, state)
            state.addLog('info', module.label .. ' stopped.')
        end

        if active[module.id] then
            if module==Combat then Builder.prepare(state,cfg,now) end
            local ok, err = pcall(module.tick, state, cfg)
            if not ok then
                state.addLog('error', string.format('%s error: %s', module.label, tostring(err)))
                deactivate(module, state)
                if settings then
                    settings.enabled = false
                end
                state.addLog('warn', module.label .. ' disabled after an error.')
            end
        end
    end
end

function M.tick(state, cfg)
    local ok, err = pcall(tick, state, cfg)
    if not ok then
        Recovery.cancel(state)
        if state.engaged and not state.paused then M.pause(state,'Controller error') end
        Groups.cancel(state)
        local message = 'Controller error - ' .. tostring(err)
        if message ~= state.lastFailure then state.addLog('error', message) end
        state.lastFailure = message
    end
end

return M
