-- Blacklists are shared by all camps and instances of one zone in this profile.
local T=require('mq').TLO
local M={}
function M.point(unit)
    local x,y,z=tonumber(unit.X()),tonumber(unit.Y()),tonumber(unit.Z())
    if x and y and z then return {x=x,y=y,z=z} end
end
function M.zone()
    local id=tonumber(T.Zone.ID())
    if id and id>0 and T.EverQuest.GameState()=='INGAME' and not T.Me.Zoning() then return tostring(id) end
end
function M.list(cfg)
    if cfg.areas and next(cfg.areas) then return cfg.areas[M.zone()] end
end
function M.inside(a,p)
    return math.abs(p.z-a.z)<=a.height and (p.x-a.x)^2+(p.y-a.y)^2<=a.radius^2
end
-- Clip the straight segment to the area's height band, then test the
-- nearest point on the remaining horizontal segment. Always allow an exit.
local function crosses(a,p,q)
    if M.inside(a,p) then return true end
    if not q or M.inside(a,q) then return false end
    local dx,dy,dz=p.x-q.x,p.y-q.y,p.z-q.z
    local lo,hi=0,1
    if dz==0 then
        if math.abs(q.z-a.z)>a.height then return false end
    else
        local t1,t2=(a.z-a.height-q.z)/dz,(a.z+a.height-q.z)/dz
        lo,hi=math.max(0,math.min(t1,t2)),math.min(1,math.max(t1,t2))
        if lo>hi then return false end
    end
    local length=dx*dx+dy*dy
    local t=length>0 and ((a.x-q.x)*dx+(a.y-q.y)*dy)/length or 0
    t=math.max(lo,math.min(hi,t))
    return (q.x+t*dx-a.x)^2+(q.y+t*dy-a.y)^2<=a.radius^2
end
function M.blocked(cfg,p,from)
    local list=M.list(cfg)
    if not list or not next(list) then return end
    if not p then return 'Unknown destination' end
    for _,a in ipairs(list) do
        if a.enabled~=false and crosses(a,p,from) then return 'Blacklisted - '..a.name end
    end
end
function M.destination(cfg,unit)
    if M.list(cfg) then return M.blocked(cfg,M.point(unit),M.point(T.Me)) end
end
function M.add(cfg,zone,p,name,radius,height)
    if not zone or M.zone()~=zone or not p or not p.x or not p.y or not p.z then
        return false,'Choose a position in the current zone.'
    end
    name=(name or ''):match('^%s*(.-)%s*$')
    if #name>48 or name:find('[%c#]') then return false,'Use up to 48 characters without #.' end
    local list=cfg.areas[zone] or {}
    local a={x=p.x,y=p.y,z=p.z,radius=math.max(5,math.min(2000,math.floor(radius))),
        height=math.max(1,math.min(1000,math.floor(height))),enabled=true,
        name=name~='' and name or ('Y %.0f X %.0f'):format(p.y,p.x)}
    local c=cfg.camp
    if c.enabled and c.point and tostring(c.point.zone)==zone and M.inside(a,c.point) then
        return false,'This area would cover your active camp.'
    end
    for _,v in ipairs(list) do
        if (v.x-a.x)^2+(v.y-a.y)^2+(v.z-a.z)^2<1 and v.radius==a.radius and v.height==a.height then
            return false,'That area is already listed.'
        end
    end
    list[#list+1]=a
    cfg.areas[zone]=list
    return true,'Blacklisted '..a.name
end
return M
