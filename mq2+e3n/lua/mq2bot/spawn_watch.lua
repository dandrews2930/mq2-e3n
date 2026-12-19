-- A single zone census catches new IDs even beyond the radar marker limit.
-- Keep only plain values between polls. A missing NPC is never a kill.
local mq=require('mq')
local Radar=require('radar')
local M={}
local function close(a,b)
    return (a.x-b.x)^2+(a.y-b.y)^2<=60^2 and math.abs(a.z-b.z)<=30
end
local function learn(s,name,seconds)
    local zone=tostring(mq.TLO.Zone.ID())
    local db=s.records.learned
    db[zone]=db[zone] or {}
    local key=name:lower()
    local e=db[zone][key] or {name=name,times={}}
    db[zone][key]=e
    local times=e.times
    times[#times+1]=seconds
    if #times>7 then table.remove(times,1) end
    local sorted={}
    for _,v in ipairs(times) do sorted[#sorted+1]=v end
    table.sort(sorted)
    local mid=sorted[math.ceil(#sorted/2)]
    local sum,n=0,0
    for _,v in ipairs(sorted) do
        if math.abs(mid-v)<=math.max(6,mid*.1) then n=n+1 sum=sum+v end
    end
    e.seconds=n>=2 and n>#times/2 and math.floor(sum/n+.5) or nil
    e.matches=n
    s.records.dirty=true
end
local function returned(s,w,new,now)
    local candidates={}
    for _,e in ipairs(s.radarDeaths) do
        if e.zone==w.zone and e.origin and not e.returned and e.at>=w.start and now>e.at then
            local key=e.name:lower()
            for _,p in ipairs(new[key] or {}) do
                if close(e.origin,p) then
                    e.matches=(e.matches or 0)+1
                    p.matches=(p.matches or 0)+1
                    candidates[#candidates+1]={death=e,spawn=p}
                end
            end
        end
    end
    for _,pair in ipairs(candidates) do
        local e=pair.death
        e.returned=true
        local seconds=math.floor((now-e.at)/1000+.5)
        if e.matches==1 and pair.spawn.matches==1 and seconds>=10 and seconds<=86400 then
            learn(s,e.name,seconds)
        end
    end
end
local function pos(spawn)
    local x,y,z=tonumber(spawn.X()),tonumber(spawn.Y()),tonumber(spawn.Z())
    if x and y and z then return {x=x,y=y,z=z} end
end
local function announce(s,cfg,names,now)
    table.sort(names)
    local text='Named in range: '..table.concat(names,', ',1,math.min(3,#names))
    if #names>3 then text=text..' +'..(#names-3) end
    s.watch.notice,s.watch.untilMs=text,now+12000
    s.addLog('info',text)
    if mq.printf then mq.printf('[MQ2Bot] %s',text) end
    if cfg.monitor.sound and now>=(s.watch.beep or 0) then
        s.watch.beep=now+5000
        mq.cmd('/beep SystemAsterisk')
    end
    s.notifications.named=text
end
function M.tick(s,cfg,now)
    local alerts=cfg.monitor.named
    local active=cfg.radar.learn and ((s.engaged and not s.paused) or s.radarSeen)
    if not s.zoneKey or not (active or alerts) or not mq.getAllSpawns then s.watch=nil return end
    local w=s.watch
    if not w or w.zone~=s.zoneKey or now-w.last>15000 then
        w={zone=s.zoneKey,start=now,last=now,next=0,live={}}
        s.watch=w
    end
    if now<w.next then return end
    w.next=now+2500
    local here=pos(mq.TLO.Me)
    if not here then return end
    local center=cfg.camp.enabled and cfg.camp.point or here
    local radius=cfg.camp.enabled and cfg.camp.radius or cfg.combat.targetRadius
    local height=cfg.camp.enabled and cfg.camp.height or cfg.combat.targetZRadius
    local live,new,names={}, {}, {}
    for _,spawn in ipairs(mq.getAllSpawns()) do
        local id=tonumber(spawn.ID())
        local kind=spawn.Type()
        local old=w.live[id]
        if id and id>0 and kind=='NPC' and spawn.Dead()==false then
            local name=spawn.CleanName()
            if name and name~='' then
                local p=old and old.name==name and old or nil
                if not p then
                    p=pos(spawn)
                    if p then
                        p.name,p.named=name,spawn.Named()==true
                        local key=name:lower()
                        new[key]=new[key] or {}
                        new[key][#new[key]+1]=p
                    end
                end
                if p then
                    live[id]=p
                    if alerts and p.named and not p.alerted and spawn.Targetable()~=false then
                        local d=tonumber(spawn.Distance3D())
                        if d and d<=cfg.monitor.radius then
                            names[#names+1]=('%s (%d ft)'):format(name,d)
                            p.alerted=true
                        end
                    end
                end
            end
        elseif kind=='Corpse' and old and active and math.abs(old.z-center.z)<=height
                and (old.x-center.x)^2+(old.y-center.y)^2<=radius^2 then
            local name=(spawn.CleanName() or ''):lower():gsub("['`]s corpse%d*$","")
            if name==old.name:lower() then Radar.record(s,id,old.name,old.named,now) end
        end
    end
    if active and w.last~=now then returned(s,w,new,now) end
    w.live,w.last=live,now
    if #names>0 then announce(s,cfg,names,now) end
end
return M
