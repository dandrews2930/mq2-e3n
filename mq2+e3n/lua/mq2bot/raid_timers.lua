-- The timer tab and running repeat routes share one read-only Deletar feed.
-- A new snapshot replaces the last one only after validation.
local mq=require('mq')
local JSON=require('timer_json')
local Drops=require('raid_drops')
local M={}
local root='https://deletar.duckdns.org/raid-'
local ttl=75
local order={up=1,due=2,respawning=3,down=4,unconfirmed=5,encounter=6,instance=7,unavailable=8,unknown=9}
M.labels={up='Up now',due='Due now',respawning='Respawning',down='Not up',unconfirmed='Zone asleep',
    encounter='Event',instance='Instanced',unavailable='Locked',unknown='Unknown'}
M.notes={up='Seen alive on the last server check.',due='The timer ended. Waiting for the server to confirm a spawn.',
    respawning='Server respawn timer.',down='Zone active. No timer reported. A placeholder may be up.',
    unconfirmed='Zone inactive. The boss may spawn when the zone starts.',encounter='Triggered by an event or a quest.',
    instance='Access depends on instance lockouts.',unavailable='Restricted on this server.',unknown='No fresh server confirmation.'}
local function clean(v)
    if type(v)~='string' or #v>180 then return '' end
    return (v:gsub('[%c#]',' '):match('^%s*(.-)%s*$'))
end
local function list(set)
    local a={}
    for k in pairs(set) do a[#a+1]=k end
    table.sort(a)
    return a
end
local function invalid() error('Unrecognized Deletar feed. Retrying later.',0) end
local function validID(id)
    return type(id)=='number' and id>0 and id<2147483648 and id%1==0
end
local function catalog(d,checkpoint)
    if type(d.bosses)~='table' or #d.bosses==0 or #d.bosses>12000 then invalid() end
    local rows,ids,expansions,zones={},{},{},{}
    for i,b in ipairs(d.bosses) do
        if i%128==0 then checkpoint() end
        if type(b)~='table' or not validID(b.id) or ids[b.id] or type(b.boss)~='boolean'
                or type(b.available)~='boolean' or type(b.instance)~='boolean' then invalid() end
        ids[b.id]=true
        b.id=tostring(b.id)
        b.name,b.zone,b.zone_name,b.expansion=clean(b.name),clean(b.zone),clean(b.zone_name),clean(b.expansion)
        if b.name=='' then b.name='Unnamed NPC '..b.id end
        if b.zone=='' then invalid() end
        if b.zone_name=='' then b.zone_name=b.zone end
        if b.expansion=='' then b.expansion='Unlisted' end
        if not validID(b.level) then b.level='?' end
        b.search=table.concat({b.name,b.zone,b.zone_name,b.expansion,b.id},' '):lower()
        b.sort=b.name:lower()..'/'..b.zone..'/'..b.id
        expansions[b.expansion],zones[b.zone]=true,true
        rows[i]=b
    end
    table.sort(rows,function(a,b) return a.sort<b.sort end)
    return {rows=rows,zones=list(zones),expansions=list(expansions)}
end
local function status(d,checkpoint)
    if type(d.updated)~='number' or d.updated<1000000000 or d.updated>4102444800
            or type(d.states)~='table' or not next(d.states) or type(d.zone_checks)~='boolean' then invalid() end
    local count=0
    for id,r in pairs(d.states) do
        count=count+1
        if count%128==0 then checkpoint() end
        if count>12000 or type(id)~='string' or not id:match('^%d+$') or type(r)~='table'
                or type(r.status)~='string' then invalid() end
        if r.status=='respawning' and (type(r.due)~='number' or r.due<1 or r.due>4102444800
                or (r.roll~=nil and type(r.roll)~='boolean')) then invalid() end
    end
    return d
end
function M.parse(kind,bytes,checkpoint)
    checkpoint=checkpoint or function() end
    local data=JSON.decode(bytes,checkpoint)
    if type(data)~='table' then invalid() end
    if kind=='catalog' then return catalog(data,checkpoint) end
    return status(data,checkpoint)
end
function M.fresh(feed,now)
    return feed~=nil and feed.updated<=now+15 and now-feed.updated<=ttl
end
function M.classify(b,feed,now)
    if not b.available then return 'unavailable' end
    if b.instance then return 'instance' end
    if not M.fresh(feed,now) then return 'unknown' end
    local r=feed.states[b.id]
    if not r then return 'unknown' end
    if r.status=='respawning' then return r.due>now and 'respawning' or 'due',r.due,r.roll==true end
    if r.status=='unconfirmed' and not feed.zone_checks then return 'unknown' end
    -- "due" is derived locally from a validated respawn time.
    return r.status~='due' and order[r.status] and r.status or 'unknown'
end

function M.new()
    return {text='',mode='All',zone='',expansion='',allNPCs=false,page=1,dirty=true,
        nextFetch=0,refreshAt=0,failures=0}
end
function M.change(t)
    t.dirty,t.page=true,1
end
local function earlier(a,b)
    if a.due==b.due then return a.b.sort<b.b.sort end
    return a.due<b.due
end
-- Catalog order is stable. Only the small set of active timers needs sorting.
function M.index(t,watch,now)
    local v={rows={},up=0,timers=0,asleep=0,watch=0,total=0,other=0,live=M.fresh(t.feed,now)}
    local buckets={{},{},{},{},{},{},{},{},{}}
    local q=clean(t.text):lower()
    for _,b in ipairs(t.catalog.rows) do
        local pinned=watch[b.id]==true
        if (b.boss or t.allNPCs or (t.mode=='Watching' and pinned))
                and (t.zone=='' or t.zone==b.zone) and (t.expansion=='' or t.expansion==b.expansion)
                and (q=='' or b.search:find(q,1,true)) then
            local key,due,roll=M.classify(b,t.feed,now)
            local row={b=b,key=key,due=due,roll=roll}
            local group
            if key=='up' then group='Up now' v.up=v.up+1
            elseif key=='respawning' or key=='due' then
                group='Timers'
                v.timers=v.timers+1
                if key=='respawning' and (not v.soon or earlier(row,v.soon)) then v.soon=row end
            elseif key=='unconfirmed' then group='Asleep' v.asleep=v.asleep+1
            else group='Other' v.other=v.other+1 end
            v.total=v.total+1
            if pinned then v.watch=v.watch+1 end
            if t.mode=='All' or t.mode==group or (t.mode=='Watching' and pinned) then
                local a=buckets[order[key]]
                a[#a+1]=row
            end
        end
    end
    table.sort(buckets[2],earlier)
    table.sort(buckets[3],earlier)
    for _,a in ipairs(buckets) do for _,row in ipairs(a) do v.rows[#v.rows+1]=row end end
    t.view,t.dirty=v,false
end

local function close(t)
    if t.request then
        local r=t.request
        t.request=nil
        t.win.endRequest(r)
    end
end
local function cancelProfile(t)
    local d=t.loading
    if not d then return end
    close(d)
    d.task,t.loading=nil,nil
end
function M.showLoot(t,b)
    t.detail=b and {b=b,query='',page=1} or nil
end
function M.stop(s)
    local t=s.timers
    if not t then return end
    cancelProfile(t)
    if t.detail then t.detail.pending=nil end
    if t.task then t.nextFetch=math.max(t.nextFetch,t.refreshAt) end
    close(t)
    t.task,t.seen,t.kind=nil,nil,nil
end
local function fetch(t,kind,zone)
    t.win=t.win or require('update_win')
    t.kind=kind
    if zone and (#zone>40 or not zone:match('^[%w_]+$')) then error('Invalid zone',0) end
    local file=zone and ('profiles/'..zone) or kind
    t.request=t.win.getJSON(root..file..'.json')
    local started=mq.gettime()
    local bytes
    repeat
        coroutine.yield()
        if mq.gettime()-started>22000 then error('Request timed out',0) end
        bytes=t.win.pollJSON(t.request,kind=='status' and 1048576 or 2097152)
    until bytes
    close(t)
    coroutine.yield()
    local at=mq.gettime()
    local function checkpoint()
        if mq.gettime()-at>=4 then coroutine.yield() at=mq.gettime() end
    end
    if zone then return Drops.parse(bytes,checkpoint) end
    return M.parse(kind,bytes,checkpoint)
end
-- Keep this request separate so a slow zone never blocks status checks.
local function profileTick(s,t,now)
    local d=t.detail
    if t.loading~=d then cancelProfile(t) end
    if not d then return end
    if d.pending then
        local item=d.pending
        d.pending=nil
        d.success,d.note=Drops.inspect(s,item)
        d.selected=item
    end
    if d.rows or d.error then return end
    local zone=d.b.zone
    t.cache=t.cache or {}
    local profiles
    if not d.task then
        for i=#t.cache,1,-1 do
            local c=t.cache[i]
            if now-c.at>600000 or (c.zone==zone and d.retry) then table.remove(t.cache,i)
            elseif c.zone==zone then profiles=c.profiles end
        end
        if not profiles then
            d.win,t.loading=t.win,d
            d.task=coroutine.create(fetch)
        end
    end
    if d.task then
        local ok,result=coroutine.resume(d.task,d,'profiles',zone)
        if ok and coroutine.status(d.task)~='dead' then return end
        cancelProfile(t)
        if not ok then
            d.error='Could not load this zone from Deletar. Try again shortly.'
            return
        end
        profiles=result
        table.insert(t.cache,1,{zone=zone,at=now,profiles=profiles})
        t.cache[4]=nil
    end
    d.rows,d.error=Drops.rows(profiles,d.b.id)
    if d.rows then Drops.filter(d) end
end
local function refresh(t)
    if not t.catalog or mq.gettime()>=(t.catalogAt or 0)+1800000 then
        t.catalog=fetch(t,'catalog')
        t.catalogAt,t.dirty=mq.gettime(),true
        coroutine.yield()
    end
    local feed=fetch(t,'status')
    if t.feed and feed.updated<t.feed.updated then error('Outdated timer snapshot',0) end
    t.feed,t.dirty,t.failures,t.error=feed,true,0,nil
    t.nextFetch=mq.gettime()+20000
end
function M.tick(s,cfg,now)
    local watching=s.engaged and not s.paused and s.farm and s.farm.plan.repeatRoute
    if watching and not s.timers then s.timers=M.new() end
    local t=s.timers
    if not t then return end
    local visible=t.seen and s.uiOpen and now-t.seen<=600
    if not visible then
        if not watching then
            if t.task or t.loading or (t.detail and t.detail.pending) then M.stop(s) end
            return
        end
        -- Background monitoring never opens item links or loads drop lists.
        cancelProfile(t)
        if t.detail then t.detail.pending=nil end
        t.view=nil
    end
    if not t.task and now>=t.nextFetch then
        t.task=coroutine.create(refresh)
        t.refreshAt=now+5000
    end
    if t.task then
        local ok,why=coroutine.resume(t.task,t)
        if not ok or coroutine.status(t.task)=='dead' then
            close(t)
            if not ok then
                t.failures=t.failures+1
                t.error='Could not load '..(t.kind or 'timers')..'. '..tostring(why):gsub('^.-%.lua:%d+: ',''):sub(1,96)
                t.nextFetch=now+math.min(120000,15000*2^math.min(t.failures-1,3))
            end
            t.task,t.kind=nil,nil
        end
    end
    if not visible then return end
    profileTick(s,t,now)
    local wall=os.time()
    if t.catalog and (t.dirty or not t.view or t.view.live~=M.fresh(t.feed,wall)
            or (t.view.soon and t.view.soon.due<=wall)) then
        M.index(t,cfg.raidTimers.watch,wall)
    end
end
return M
