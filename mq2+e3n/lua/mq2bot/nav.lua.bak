-- nav.lua
-- Shared movement for combat and corpse looting. MQ2Nav owns a continuous
-- route. MQ2RWarp acts once on the verified current target.

local mq = require('mq')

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

local function statusForConfig(cfg)
    local ok, err = M.ready(cfg.nav.useWarp)
    if not ok then return err end
    if cfg.nav.useWarp then return 'MQ2RWarp ready' end
    if cfg.nav.waypointFile == '' then
        return 'Ready (no waypoint file)'
    end
    return 'Ready'
end

function M.start(state, cfg)
    state.modules.nav.status = statusForConfig(cfg)
end

function M.tick(state, cfg)
    -- TODO: load waypoints and advance them with MQ2Nav.
    -- TODO: detect stuck states using cfg.nav.stuckTimeout and recover.
    -- TODO: expose travel and follow modes through the controller.
    state.modules.nav.status = statusForConfig(cfg)
end

function M.stop(state)
    state.modules.nav.status = 'Idle'
    -- Combat and loot manage their own movement even with waypoints disabled.
end

return M
