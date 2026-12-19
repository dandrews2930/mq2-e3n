-- Fixed hunting area. Only a deliberate Set Camp action moves the center.
local mq = require('mq')
local Nav = require('nav')
local Areas = require('areas')
local T = mq.TLO
local M = {}
local trip
local HOME_DISTANCE = 5

local function position(spawn)
    local x, y, z = tonumber(spawn.X()), tonumber(spawn.Y()), tonumber(spawn.Z())
    if x and y and z then return {x=x, y=y, z=z} end
end

local function distance(a, b)
    if not a or not b then return math.huge end
    return math.sqrt((a.x-b.x)^2 + (a.y-b.y)^2 + (a.z-b.z)^2)
end

function M.stop()
    Nav.stopMovement('camp')
    trip = nil
end

function M.returning()
    return trip ~= nil
end

function M.setHere(state, cfg)
    local me = T.Me
    if T.EverQuest.GameState() ~= 'INGAME' or me.Dead() or me.Hovering() or me.Zoning() then
        return false, 'Enter the zone on a living character to set camp.'
    end
    local point = position(me)
    if not point then return false, 'Cannot read your position.' end
    local blocked=Areas.blocked(cfg,point)
    if blocked then return false,blocked end
    point.zone, point.name = tonumber(T.Zone.ID()), T.Zone.ShortName()
    point.instance = tonumber(me.Instance())
    point.character, point.server = me.Name(), T.EverQuest.Server()
    if not point.zone or point.zone <= 0 or not point.name or not point.instance
            or not point.character or not point.server then
        return false, 'Waiting for zone and character details.'
    end
    M.stop()
    cfg.camp.point, cfg.camp.enabled, cfg.camp.selected = point, true, nil
    state.addLog('info', ('Camp set in %s at Y %.1f, X %.1f, Z %.1f'):format(
        point.name, point.y, point.x, point.z))
    return true
end

function M.check(cfg)
    if not cfg.camp.enabled then return true end
    local p = cfg.camp.point
    if not p or type(p.x) ~= 'number' or type(p.y) ~= 'number' or type(p.z) ~= 'number' then
        return false, 'Set camp here before starting.'
    end
    if p.character ~= T.Me.Name() or p.server ~= T.EverQuest.Server() then
        return false, 'Camp belongs to another character or server.'
    end
    if p.zone ~= tonumber(T.Zone.ID()) or p.instance ~= tonumber(T.Me.Instance()) then
        return false, 'Camp is in another zone or instance.'
    end
    local blocked=Areas.blocked(cfg,p)
    if blocked then return false,'Camp is inside a blacklisted area.' end
    return true
end

local function current(p)
    return p and p.character==T.Me.Name() and p.server==T.EverQuest.Server()
        and p.zone==tonumber(T.Zone.ID()) and p.instance==tonumber(T.Me.Instance())
end

function M.available(cfg)
    local keys={}
    for k,c in pairs(cfg.camp.saved) do
        if current(c.point) then keys[#keys+1]=k end
    end
    table.sort(keys)
    return keys
end

local function copy(p)
    local out={}
    for k,v in pairs(p) do out[k]=v end
    return out
end

function M.remember(cfg,name,replace)
    name=(name or ''):match('^%s*(.-)%s*$')
    if name=='' or #name>48 or name:find('[%c#]') then return false,'Choose a camp name of 1 to 48 characters without #.' end
    local c=cfg.camp
    if not current(c.point) then return false,'Set a camp in this zone and instance first.' end
    local key=('%d/%d/%s'):format(c.point.zone,c.point.instance,name:lower())
    if c.saved[key] and not replace then return false,'Camp name already exists. Use Update to replace it.',key end
    c.saved[key]={name=name,point=copy(c.point),radius=c.radius,height=c.height}
    c.selected=key
    return true,'Saved '..name
end

function M.use(cfg,key)
    local c=cfg.camp
    local saved=c.saved[key]
    if not saved or not current(saved.point) then return false,'Camp is unavailable in this zone or instance.' end
    if Areas.blocked(cfg,saved.point) then return false,'Camp is inside a blacklisted area.' end
    M.stop()
    c.point,c.radius,c.height=copy(saved.point),saved.radius,saved.height
    c.enabled,c.selected=true,key
    return true,'Selected '..saved.name
end

function M.forget(cfg,key)
    local c=cfg.camp
    if not c.saved[key] or not current(c.saved[key].point) then return false,'Camp unavailable.' end
    if c.selected==key then c.selected=nil end
    c.saved[key]=nil
    return true,'Saved camp removed. Your active location is unchanged.'
end

function M.distance(cfg)
    return distance(cfg.camp.point, position(T.Me))
end

-- Horizontal distance and height are independent, both measured from camp.
function M.contains(cfg, spawn)
    local camp = cfg.camp
    if not camp.enabled then return true end
    local p, s = camp.point, position(spawn)
    if not p or not s then return false end
    return (s.x-p.x)^2 + (s.y-p.y)^2 <= camp.radius^2 and math.abs(s.z-p.z) <= camp.height
end

function M.search(cfg, hostilesOnly)
    local p, here = cfg.camp.point, position(T.Me)
    if not here or not p then return end
    -- MQ's initial search is player-relative. Include the far side of camp,
    -- then reject candidates outside the fixed circle, including nearer ones.
    local offset = math.sqrt((here.x-p.x)^2 + (here.y-p.y)^2)
    local height = math.abs(here.z-p.z) + cfg.camp.height
    local reach = math.sqrt((offset + cfg.camp.radius)^2 + height^2)
    local search = ('npc targetable%s radius %d zradius %d'):format(
        hostilesOnly and ' xtarhater' or '', math.ceil(reach + 1), math.ceil(height + 1))
    return search
end

local function failed(state, reason)
    Nav.stopMovement('camp')
    trip.error = reason .. ' - pause and resume to retry'
    state.addLog('warn', trip.error)
    return trip.error
end

-- A non-nil result holds ordinary pulls. A failed return never changes camp
-- or silently starts a fresh hunt at the failure location.
function M.returnHome(state, cfg, now)
    local point, warp = cfg.camp.point, cfg.nav.useWarp
    local here = position(T.Me)
    if not here then return 'Waiting for position' end
    local dist = distance(point, here)
    if dist <= HOME_DISTANCE then
        M.stop()
        return nil
    end
    local blocked=Areas.blocked(cfg,point,here)
    if blocked then M.stop() return 'Camp route blocked - '..blocked,true end
    if trip and (trip.point ~= point or trip.warp ~= warp) then
        M.stop()
        return 'Updating return to camp'
    end
    if trip and trip.error then return trip.error,true end
    if not trip then
        if T.Me.Casting() or T.Window('LootWnd').Open() or T.Window('ConfirmationDialogBox').Open()
                or (tonumber(T.Cursor.ID()) or 0) > 0 or T.Me.Moving() or Nav.inUse() then
            return 'Waiting to return to camp'
        end
        local ok, reason = Nav.returnToCamp(point, warp)
        if not ok then return 'Return to camp - ' .. reason,true end
        trip = {point=point, warp=warp, start=now}
        Nav.trackTravel(trip, dist, now, here)
    elseif warp then
        if now - trip.start > 3000 then return failed(state, 'Camp warp failed'),true end
    elseif now - trip.start > 1200 and not Nav.isActive('camp') then
        return failed(state, 'Camp route ended early'),true
    else
        Nav.trackTravel(trip, dist, now, here)
        if now - trip.progress > cfg.nav.stuckTimeout * 1000 then
            return failed(state, 'Stuck returning to camp'),true
        end
    end
    return ('Returning to camp (%.1f ft)'):format(dist)
end

return M
