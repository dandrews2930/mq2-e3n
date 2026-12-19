-- Deadlines are Unix seconds, like Raid Timers. All observations live only
-- on the running route's private copy of the selected zones and bosses.
local Plan=require('boss_plan')
local Timers=require('raid_timers')
local M={}

-- Link once per catalog, independent of the timer tab's filters and pins.
-- A named can have several NPC IDs in the same zone (e.g. event variants).
local function link(f,catalog)
    local wanted={}
    for _,z in ipairs(f.plan.zones) do
        local names={}
        wanted[z.zone]=names
        for _,b in ipairs(z.bosses) do
            local k=Plan.key(b.name)
            names[k]=names[k] or {}
            b.timerRows=names[k]
        end
    end
    for _,row in ipairs(catalog.rows) do
        local names=wanted[row.zone:lower()]
        local rows=names and names[Plan.key(row.name)]
        if rows then rows[#rows+1]=row end
    end
    f.timerCatalog=catalog
end

local function update(b,feed,wall)
    local earliest,roll
    b.up=false
    for _,row in ipairs(b.timerRows) do
        local key,due,chance=Timers.classify(row,feed,wall)
        if key=='up' and feed.updated>(b.checkedThrough or 0) then b.up=true end
        if due and due>(b.checkedAt or 0) and (not earliest or due<earliest) then
            earliest,roll=due,chance
        end
    end
    -- Keep a confirmed deadline through a sleeping zone or a feed outage.
    -- A new sighting supersedes the old timer if the boss spawned early.
    if earliest or b.up then b.due,b.roll=earliest,roll end
end

function M.sync(f,t,wall)
    if not t or not t.catalog or not Timers.fresh(t.feed,wall) then return end
    if f.timerCatalog==t.catalog and f.timerFeed==t.feed then return end
    if f.timerCatalog~=t.catalog then link(f,t.catalog) end
    f.timerFeed=t.feed
    for _,z in ipairs(f.plan.zones) do
        for _,b in ipairs(z.bosses) do update(b,t.feed,wall) end
    end
end

function M.checked(f,b,wall)
    if not f.plan.repeatRoute or b.checkedLap==f.lap then return end
    b.checkedAt,b.checkedLap=wall,f.lap
    b.checkedThrough=math.max(wall,f.timerFeed and f.timerFeed.updated or 0)
    if b.due and b.due<=wall then b.due=nil end
    -- Consume old sightings and expired rolls, including when several
    -- IDs share a name. An earlier snapshot cannot undo a local kill.
    b.up=false
    if Timers.fresh(f.timerFeed,wall) then update(b,f.timerFeed,wall) end
end

function M.when(f,b,wall)
    if b.up and Timers.fresh(f.timerFeed,wall) then return 0,'Up' end
    if b.due then return b.due,b.roll and 'Next roll' or 'Respawn' end
    if b.checkedAt then return b.checkedAt+60*f.plan.recheckMinutes,'Recheck' end
    return 0,'Unchecked'
end

-- Preserve route order among ready destinations. If none are ready, show
-- the first deadline instead of repeatedly navigating to the porter.
function M.pick(f,start,wall)
    local earliest,nextBoss,nextZone,reason
    for i=start,#f.plan.zones do
        local z=f.plan.zones[i]
        for _,b in ipairs(z.bosses) do
            local at,why=M.when(f,b,wall)
            if at<=wall then return i end
            if not earliest or at<earliest then
                earliest,nextBoss,nextZone,reason=at,b.name,z.zone,why
            end
        end
    end
    if earliest then
        return nil,('%s in %s - %s (%s)'):format(reason,M.remaining(earliest-wall),nextBoss,nextZone)
    end
end

function M.remaining(seconds)
    return ('%02d:%02d:%02d'):format(math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60)
end
return M
