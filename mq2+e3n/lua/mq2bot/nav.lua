-- nav.lua
-- Shared movement for combat and corpse looting. MQ2Nav owns a continuous
-- route. MQ2RWarp acts once on the verified current target.

local mq = require('mq')
local T,Areas=mq.TLO,require('areas')

local M = {
    id = 'nav',
    label = 'Navigation',
}

local routeOwner

-- MaxRangeTo is the outer limit of our reach on this NPC. Leave a foot
-- inside the hitbox and never override a closer user setting.
function M.meleeRange(cfg, reported)
    local desired = math.max(5, tonumber(cfg.combat.meleeRange) or 15)
    local reach = tonumber(reported) or 0
    if reach <= 0 then return desired end
    return math.min(desired, math.max(1, reach - 1))
end

-- Nav may initially move sideways or away to go around an obstacle.
-- Keep a limit on circling without getting any closer to the destination.
function M.trackTravel(trip, distance, now, here)
    local me = mq.TLO.Me
    local x = here and here.x or tonumber(me.X())
    local y = here and here.y or tonumber(me.Y())
    local z = here and here.z or tonumber(me.Z())
    if not trip.best or distance < trip.best - 2 then
        trip.best, trip.closer, trip.progress = distance, now, now
    end
    if x and y and z and (not trip.x or (x-trip.x)^2 + (y-trip.y)^2 + (z-trip.z)^2 >= 4) then
        trip.x, trip.y, trip.z = x, y, z
        if now - trip.closer < 60000 then trip.progress = now end
    end
end

local function boolValue(fn, default)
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

function M.isAvailable(useWarp)
    local name = useWarp and 'MQ2RWarp' or 'MQ2Nav'
    return boolValue(function() return mq.TLO.Plugin(name).IsLoaded() end, false)
end

function M.meshLoaded()
    return boolValue(function() return mq.TLO.Navigation.MeshLoaded() end, false)
end

function M.ready(useWarp)
    if not M.isAvailable(useWarp) then
        return false, useWarp and 'MQ2RWarp is not loaded' or 'MQ2Nav is not loaded'
    end
    if not useWarp and not M.meshLoaded() then
        return false, 'Missing zone navigation mesh'
    end
    return true
end

function M.moveToSpawn(spawnId, distance, owner, useWarp)
    local ready, reason = M.ready(useWarp)
    if not ready then return false, reason end
    if routeOwner ~= owner and M.inUse() then return false, 'MQ2Nav is already in use' end
    local id = tonumber(spawnId) or 0
    if id <= 0 then
        return false, 'invalid spawn id'
    end
    if useWarp then
        local target = mq.TLO.Target
        local expected = owner == 'loot' and 'Corpse' or 'NPC'
        if tonumber(target.ID()) ~= id or target.Type() ~= expected
                or (owner == 'combat' and target.Dead() ~= false)
                or (owner == 'loot' and tonumber(mq.TLO.Spawn('npccorpse id ' .. id).ID()) ~= id) then
            return false, 'Warp target changed'
        end
        mq.cmd('/warp target')
        return true
    end

    local stopDistance = math.max(1, math.floor(tonumber(distance) or 5))
    mq.cmdf('/nav id %d distance=%d', id, stopDistance)
    routeOwner = owner
    return true
end

function M.inUse()
    return M.isAvailable(false) and boolValue(function() return mq.TLO.Navigation.Active() end, false)
end

function M.returnToCamp(point, useWarp)
    local ready, reason = M.ready(useWarp)
    if not ready then return false, reason end
    if M.inUse() then return false, 'MQ2Nav is already in use' end
    if useWarp then
        -- EQ locations use Y/X/Z. MQ2Nav's locxyz explicitly uses X/Y/Z.
        mq.cmdf('/warp loc %.2f %.2f %.2f', point.y, point.x, point.z)
    else
        mq.cmdf('/nav locxyz %.2f %.2f %.2f distance=3', point.x, point.y, point.z)
        routeOwner = 'camp'
    end
    return true
end

function M.isActive(owner)
    return routeOwner == owner and M.inUse()
end

function M.stopMovement(owner)
    if not routeOwner or routeOwner ~= owner then return false end
    routeOwner = nil
    if M.isAvailable(false) then mq.cmd('/nav stop') end
    return true
end

local follow,nextWarp
function M.following(cfg)
    return cfg.nav.enabled==true
end

local function friendly(unit)
    local kind=unit.Type()
    return (kind=='PC' or kind=='Bot') and unit.Dead()==false and
        (tonumber(unit.ID()) or 0)>0 and unit.ID()~=T.Me.ID()
end

function M.setLeader(cfg,name)
    if (name or ''):lower()=='off' then
        cfg.nav.enabled=false
        return true,'Follow off'
    end
    if (name or ''):lower()=='target' then
        if not friendly(T.Target) then return false,'Target a living player or bot first.' end
        name=T.Target.CleanName()
    end
    if not name or not name:match('^%a+$') or #name>63 or name:lower()==(T.Me.Name() or ''):lower() then
        return false,'Use /mq2bot follow Name, target or off.'
    end
    cfg.nav.enabled,cfg.nav.followName=true,name
    return true,'Follow '..name..' while running'
end

local function release()
    M.stopMovement('follow')
    follow=nil
end

function M.yieldFollow(state,cfg)
    if follow and (not M.following(cfg) or follow.name~=cfg.nav.followName or follow.warp~=cfg.nav.useWarp) then release() end
    if state.addCount>0 or T.Me.Combat() or T.Me.CombatState()=='COMBAT'
            or (cfg.combat.enabled and T.Target.Type()=='NPC') or state.hold or state.maintenance
            or T.Me.Casting() or T.Window('LootWnd').Open() or T.Window('ConfirmationDialogBox').Open()
            or (tonumber(T.Cursor.ID()) or 0)>0 then release() return true end
end

local function advance(state,cfg)
    local n=cfg.nav
    if not M.following(cfg) or (cfg.nav.followName or '')=='' then return 'Choose a leader' end
    if M.yieldFollow(state,cfg) then return state.hold or 'Follow on hold' end
    local Camp=require('camp')
    if Camp.returning() or state.lootBusy or state.lootCorpse or state.buffWork or state.autoMem then
        return 'Waiting for other tasks'
    end
    local name=n.followName
    if not name:match('^%a+$') or #name>63 then return 'Enter a character name' end
    local unit=T.Spawn('= '..name)
    if not friendly(unit) or (unit.CleanName() or ''):lower()~=name:lower() then return 'Waiting for '..name end
    local id,distance=tonumber(unit.ID()),tonumber(unit.Distance3D())
    if not distance or not Areas.point(unit) then return 'Waiting for position' end
    if not Camp.contains(cfg,unit) then return name..' outside camp radius' end
    local blocked=Areas.destination(cfg,unit)
    if blocked then return blocked end
    local radius=math.max(5,math.min(100,n.followDistance or 20))
    if follow and (follow.id~=id or follow.radius~=radius) then release() end
    local now=mq.gettime()
    if distance<=radius or (not M.isActive('follow') and distance<=radius+3) then
        return ('Near %s (%.0f ft)'):format(name,distance)
    end
    if not follow then
        follow={id=id,name=name,warp=n.useWarp,radius=radius,retry=0}
    end
    if now<follow.retry then return 'Follow stalled - retrying shortly',true end
    M.trackTravel(follow,distance,now)
    if now-follow.progress>n.stuckTimeout*1000 then
        M.stopMovement('follow')
        follow.retry,follow.best=now+5000,nil
        return 'Follow stalled - retrying shortly',true
    end
    if not M.isActive('follow') and now>=(follow.nextMove or 0) then
        local ok,reason
        if n.useWarp then
            if now<(nextWarp or 0) then return 'Waiting for follow warp',true end
            ok,reason=M.returnToCamp(Areas.point(unit),true)
            if ok then nextWarp=now+3000 end
        else
            ok,reason=M.moveToSpawn(id,radius,'follow',false)
        end
        if not ok then return reason end
        follow.nextMove=now+(n.useWarp and 3000 or 1500)
    end
    return ('Following %s (%.0f ft)'):format(name,distance),true
end

function M.start(state, cfg)
    state.modules.nav.status = 'Ready'
end

function M.tick(state, cfg)
    local status,keep=advance(state,cfg)
    state.modules.nav.status=status
    if not keep then release() end
end

function M.stop(state)
    release()
    nextWarp=nil
    state.modules.nav.status = 'Idle'
end

return M
