local mq = require('mq')
local Camp = require('camp')
local Rules = require('loot_rules')
local Areas = require('areas')
local Nav = require('nav')
local T = mq.TLO
local M = {}

function M.allowed(state, cfg, spawn)
    local id = tonumber(spawn.ID()) or 0
    if id <= 0 or spawn.Type() ~= 'NPC' or spawn.Dead() ~= false or spawn.Targetable() == false then
        return false, 'Unavailable target'
    end
    if not Camp.contains(cfg, spawn) then return false, 'Outside camp' end
    local blocked=Areas.destination(cfg,spawn)
    if blocked then return false,blocked end
    local f = cfg.mobs
    local name = spawn.CleanName() or ''
    local skip = state.blocked[id]
    if skip and skip.name == name and skip.untilMs > mq.gettime() then return false, 'Temporarily skipped' end
    state.blocked[id] = nil
    local rule = Rules.action(f, name)
    if rule == 'Ignore' then return false, 'On ignore list' end
    if f.listedOnly and rule ~= 'Keep' then return false, 'Not on hunt list' end
    local level = tonumber(spawn.Level())
    if f.leveling then
        -- Leveling mode: skip mobs too far below us to give XP. No upper limit.
        local mine = tonumber(T.Me.Level())
        if not level or not mine or level < mine - (f.levelingBelow or 6) then
            return false, 'Too low for XP'
        end
    end
    if f.minLevel > 0 and (not level or level < f.minLevel) then return false, 'Below minimum level' end
    if f.maxLevel > 0 and (not level or level > f.maxLevel) then return false, 'Above maximum level' end
    if f.namedOnly and not spawn.Named() then return false, 'Named only' end
    return true
end

-- Limit ordinary searches per tick. Never retain a dynamic Nth-nearest
-- spawn between ticks. Attacker searches stay immediate and independent.
local SCAN_BATCH = 40

-- Count all nearby targetable NPCs, including ones ignored for hunting.
-- MQ's spawn search takes X Y Z after loc and treats zero Z as player Z.
function M.pullScore(cfg,spawn,path)
    local f=cfg.mobs
    if f.pullSight and spawn.LineOfSight()~=true then return nil,'No line of sight' end
    local p=Areas.point(spawn)
    if not p then return nil,'Waiting for NPC position' end
    local radius=math.max(5,math.min(250,f.pullRadius or 40))
    local filter=('npc targetable loc %.2f %.2f %.2f radius %d'):format(p.x,p.y,
        math.abs(p.z)<.01 and .01 or p.z,radius)
    local count=tonumber(T.SpawnCount(filter)())
    if not count or count<1 then return nil,'Cannot verify nearby NPCs' end
    if count-1>(f.pullNeighbors or 0) then return nil,'Nearby NPCs exceed pull limit' end
    local ranged=cfg.rotation.enabled and cfg.rotation.ranged
    local range=ranged and cfg.rotation.range or Nav.meleeRange(cfg,tonumber(spawn.MaxRangeTo()))
    if path and not cfg.nav.useWarp and ((tonumber(spawn.Distance3D()) or math.huge)>range
            or spawn.LineOfSight()==false) then
        if not Nav.ready(false) then return nil,'Navigation unavailable' end
        local ok,exists=pcall(function() return T.Navigation.PathExists('id '..spawn.ID())() end)
        if ok and exists==false then return nil,'No navigation path' end
    end
    return count-1
end

function M.find(state, cfg, adds, scan, skipAttacker)
    local search
    if cfg.camp.enabled then
        search = Camp.search(cfg, adds)
    elseif adds then
        search = 'npc xtarhater targetable'
    else
        search = ('npc radius %d zradius %d targetable'):format(cfg.combat.targetRadius, cfg.combat.targetZRadius)
    end
    if not search then return end
    local smart=not adds and cfg.mobs.smartPull==true
    if not scan or scan.search ~= search or scan.smart~=smart or mq.gettime() - scan.at > 1000 then
        scan = {search=search, total=tonumber(T.SpawnCount(search)()) or 0, index=1,smart=smart}
    end
    M.lastScan = scan
    local last = adds and scan.total or math.min(scan.total, scan.index + SCAN_BATCH - 1)
    local probes=0
    for i=scan.index,last do
        local id = tonumber(T.NearestSpawn(i .. ',' .. search).ID()) or 0
        if id <= 0 then
            -- The list shrank, or SpawnCount included a spawn past 10,000 ft.
            scan.total = i - 1
            break
        end
        local spawn = T.Spawn(id)
        local okSpawn, why = M.allowed(state, cfg, spawn)
        if not okSpawn and not scan.reason then scan.reason = why end
        if okSpawn and smart then
            local score,reason=M.pullScore(cfg,spawn,true)
            probes=probes+1
            if score then
                local named=cfg.mobs.preferNamed and spawn.Named()
                if score==0 and (named or not cfg.mobs.preferNamed) then
                    return id,spawn.CleanName() or 'unknown'
                end
                local rank=score+(cfg.mobs.preferNamed and not named and 100 or 0)
                if not scan.rank or rank<scan.rank then scan.first,scan.rank=id,rank end
            else scan.reason=reason end
            if probes>=6 then last=i break end
        elseif okSpawn and (not adds or id~=skipAttacker) then
            if adds or not cfg.mobs.preferNamed or spawn.Named() then
                return id, spawn.CleanName() or 'unknown'
            end
            scan.first = scan.first or id
        end
    end
    if last < scan.total then
        scan.index, scan.at = last + 1, mq.gettime()
        return nil, nil, scan
    end
    if scan.first then
        -- The nearest ordinary candidate can move or die during a named search.
        local spawn = T.Spawn(scan.first)
        if M.allowed(state, cfg, spawn) and (not smart or M.pullScore(cfg,spawn,true)) and (cfg.camp.enabled or
                ((tonumber(spawn.Distance3D()) or math.huge) <= cfg.combat.targetRadius
                and (tonumber(T.SpawnCount(search .. ' id ' .. scan.first)()) or 0) > 0)) then
            return scan.first, spawn.CleanName() or 'unknown'
        end
    end
end

function M.skip(state, cfg, target, reason)
    local seconds = cfg.mobs.skipSeconds
    state.blocked[target.id] = {name=target.name, untilMs=mq.gettime()+seconds*1000}
    state.stats.skips = state.stats.skips + 1
    state.modules.combat.status = reason
    state.addLog('warn', ('Skipping %s for %ds - %s'):format(target.name, seconds, reason))
end

return M
