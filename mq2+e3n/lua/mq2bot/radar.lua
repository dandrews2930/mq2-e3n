-- The controller samples the world. The renderer only consumes plain Lua data.
local mq=require('mq')
local Camp=require('camp')
local T=mq.TLO
local M={}
local floor,min,max,sqrt=math.floor,math.min,math.max,math.sqrt
local function position(unit)
    local x,y,z=tonumber(unit.X()),tonumber(unit.Y()),tonumber(unit.Z())
    if x and y and z then return {x=x,y=y,z=z} end
end
local function distance(a,b)
    return sqrt((a.x-b.x)^2+(a.y-b.y)^2)
end

-- A zone's configured estimate is independent of the combat or loot timers.
function M.interval(cfg,zone)
    return max(0,min(86400,floor(tonumber(cfg.radar.seconds[zone]) or 400)))
end
function M.record(state,id,name,named,now)
    if not state.zoneKey or not name or name=='' then return end
    local events=state.radarDeaths
    for _,e in ipairs(events) do
        if now-e.at>5000 then break end
        if e.id==id and e.zone==state.zoneKey then return end
    end
    local w=state.watch
    local p=w and w.zone==state.zoneKey and w.live[id]
    table.insert(events,1,{zone=state.zoneKey,id=id,name=name,at=now,named=named,
        origin=p and p.name==name and {x=p.x,y=p.y,z=p.z} or nil})
    if #events>128 then table.remove(events) end
end
function M.timers(state,cfg,now)
    local list={}
    local r=state.radar
    if not r or not r.zone or r.key~=state.zoneKey then return list end
    local ms=M.interval(cfg,r.zone)*1000
    if ms==0 then return list end
    for i=#state.radarDeaths,1,-1 do
        local e=state.radarDeaths[i]
        local learned=cfg.radar.learn and state.records and state.records.learned[r.zone]
        local data=learned and learned[e.name:lower()]
        local duration=data and data.seconds or ms/1000
        local left=e.at+duration*1000-now
        if e.zone==r.key and not e.returned and left>0 then
            list[#list+1]={name=e.name,named=e.named,id=e.id,seconds=math.ceil(left/1000),
                interval=duration,learned=data and data.seconds}
        end
    end
    return list
end
-- X grows west and Y grows north. Heading.Degrees runs clockwise from north.
function M.offset(point,center,scale)
    return (center.x-point.x)*scale,(center.y-point.y)*scale
end
function M.direction(degrees)
    local a=math.rad(degrees)
    return math.sin(a),-math.cos(a)
end
local function scan(r,center,now)
    -- NearestSpawn searches from the player. Include the far edge, even
    -- while returning from outside the circle, then filter against camp.
    local reach=math.ceil(sqrt((r.range+distance(r.me,center))^2+
        (r.height+math.abs(r.me.z-center.z))^2))+1
    local bounds=(' radius %d zradius %d'):format(reach,math.ceil(r.height+math.abs(r.me.z-center.z))+1)
    local job={at=now,center=center,found={},byId={},groups={},index=1,step=1}
    for i,kind in ipairs({'npc','npccorpse'}) do
        local filter=kind..bounds
        local total=tonumber(T.SpawnCount(filter)()) or 0
        local limit=i==1 and 96 or 40
        if total>limit then job.limited=true end
        job.groups[i]={filter=filter,count=min(limit,total)}
    end
    r.job=job
end
local function sample(r,job)
    local group=job.groups[job.step]
    local query=job.index..','..group.filter
    job.index=job.index+1
    -- Resolve only once. Never retain a dynamic Nth-nearest TLO.
    local id=tonumber(T.NearestSpawn(query).ID()) or 0
    if id<=0 or job.byId[id] then return end
    local corpse=job.step==2
    local spawn=T.Spawn(corpse and ('npccorpse id '..id) or id)
    if corpse then
        if spawn.Type()~='Corpse' then return end
    elseif spawn.Type()~='NPC' or spawn.Dead()~=false then return end
    local p=position(spawn)
    if not p or math.abs(p.z-job.center.z)>r.height or distance(p,job.center)>r.range then return end
    local name=spawn.CleanName()
    if not name or name=='' or name=='NULL' then return end
    p.name,p.id,p.corpse=name,id,corpse
    p.level=tonumber(spawn.Level())
    p.named=not corpse and spawn.Named()==true
    p.hp=not corpse and tonumber(spawn.PctHPs()) or nil
    p.targetable=not corpse and spawn.Targetable()~=false
    job.byId[id]=p
    job.found[#job.found+1]=p
end
local function publish(state,r,job,now)
    for _,p in ipairs(job.found) do
        local old=r.byId[p.id]
        -- A missing spawn, a previously unknown corpse, or an ordinary
        -- retarget cannot start a timer. Require a live-to-corpse transition.
        if old and not old.corpse and p.corpse and now-r.at<2000 then
            local name=p.name:lower():gsub("['`]s corpse%d*$","")
            if name==old.name:lower() then M.record(state,p.id,old.name,old.named,now) end
        end
        if old and old.name==p.name and old.corpse==p.corpse then
            p.fromX,p.fromY=old.x,old.y
        end
        p.distance=distance(p,r.me)
    end
    table.sort(job.found,function(a,b)
        if a.distance==b.distance then return a.id<b.id end
        return a.distance<b.distance
    end)
    r.list,r.byId,r.at,r.limited=job.found,job.byId,now,job.limited
    r.job=nil
    r.nextScan=max(now+50,job.at+350)
end
local function tick(state,cfg,now)
    if state.radarKey~=state.zoneKey then
        state.radar=nil
        state.radarKey=state.zoneKey
        for i=#state.radarDeaths,1,-1 do
            if state.radarDeaths[i].zone~=state.zoneKey then table.remove(state.radarDeaths,i) end
        end
    end
    if not state.radarSeen or now-state.radarSeen>300 or not state.uiOpen then
        state.radar=nil
        state.radarSeen=nil
        return
    end
    if not state.zoneKey or T.EverQuest.GameState()~='INGAME' or T.Me.Zoning() then
        state.radar=nil
        return
    end
    local valid,why=Camp.check(cfg)
    local here=position(T.Me)
    if not valid or not here then
        state.radar={error=why or 'Waiting for your location'}
        return
    end
    local camp=cfg.camp
    local radius=camp.enabled and camp.radius or cfg.combat.targetRadius
    local height=camp.enabled and camp.height or cfg.combat.targetZRadius
    local anchor=camp.enabled and camp.point or nil
    local r=state.radar
    if not r or r.key~=state.zoneKey or r.anchor~=anchor or r.radius~=radius or r.height~=height then
        r={key=state.zoneKey,zone=tostring(T.Zone.ID()),title=T.Zone.Name and T.Zone.Name() or T.Zone.ShortName() or 'Zone',
            anchor=anchor,radius=radius,range=radius*1.25,height=height,list={},byId={},trail={},nextScan=0,at=0}
        state.radar=r
    end
    r.me,r.center=here,anchor or here
    r.heading=T.Me.Heading and tonumber(T.Me.Heading.Degrees()) or nil
    r.target=tonumber(T.Target.ID()) or 0
    r.offset=distance(here,r.center)
    local trail=r.trail
    here.at=now
    if #trail==0 or distance(trail[#trail],here)>=math.max(1,r.radius/65) then
        trail[#trail+1]=here
    end
    while #trail>48 or (#trail>0 and now-trail[1].at>9000) do table.remove(trail,1) end
    if now<r.nextScan then return end
    if not r.job then scan(r,r.center,now) end
    local job=r.job
    -- Bound expensive TLO queries per controller pass in crowded zones.
    local budget=16
    while job.step<=2 do
        if job.index>job.groups[job.step].count then
            job.step,job.index=job.step+1,1
        elseif budget==0 then return
        else
            sample(r,job)
            budget=budget-1
        end
    end
    publish(state,r,job,now)
end
function M.tick(state,cfg)
    local now=mq.gettime()
    if now<(state.radarRetry or 0) then return end
    -- A transient TLO failure must never pause combat or change movement.
    local ok,err=pcall(tick,state,cfg,now)
    if not ok then
        state.radar={error='Radar unavailable. Retrying...'}
        if state.radarRetry==nil then state.addLog('warn','Radar - '..tostring(err)) end
        state.radarRetry=now+1500
    else state.radarRetry=nil end
end
return M
