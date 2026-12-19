-- The Raid Timers panel only reads snapshots and edits its own filters.
-- All HTTP, JSON parsing and catalog indexing run in the controller.
local mq=require('mq')
local I=require('window_ui')
local D=require('moon_skin')
local Timers=require('raid_timers')
local M={}
local min,max,floor=math.min,math.max,math.floor
local modes={'All','Up now','Timers','Asleep','Other','Watching'}

local function toggle(s,cfg,t,id)
    local pins=cfg.raidTimers.watch
    if pins[id] then pins[id]=nil else pins[id]=true end
    t.dirty=true
    s.uiCommand='save'
end
local function mode(t,name)
    t.mode=name
    Timers.change(t)
end
local function reset(t)
    t.text,t.zone,t.expansion,t.allNPCs='','','',false
    mode(t,'All')
end
local function connection(t,now,wall)
    if t.error then
        return ('%s   Retry in %ds'):format(t.error,max(0,math.ceil((t.nextFetch-now)/1000))),D.amber
    end
    if not t.feed then return t.catalog and 'Checking raid status...' or 'Loading Deletar raid catalog...',D.muted end
    local age=wall-t.feed.updated
    if age < -15 then return 'Check your system clock. Server time is ahead.',D.amber end
    if not Timers.fresh(t.feed,wall) then return 'Status expired. Waiting for a fresh server check.',D.amber end
    return ('Deletar   /   checked %ds ago%s'):format(max(0,age),t.task and '   /   refreshing' or ''),D.green
end
local function duration(n)
    if n<=0 then return 'Due now' end
    local d=floor(n/86400)
    if d>0 then return ('%dd %02dh %02dm'):format(d,floor(n/3600)%24,floor(n/60)%60) end
    return ('%02d:%02d:%02d'):format(floor(n/3600),floor(n/60)%60,n%60)
end
local function localTime(due,now)
    if os.date('%Y%j',now)==os.date('%Y%j',due) then return os.date('%I:%M:%S %p',due) end
    return os.date('%b %d  %H:%M',due)
end
local function status(r,wall)
    local key=r.key
    if r.due and r.due<=wall then key='due' end
    local tint=({up=D.green,respawning=D.gold,due=D.amber,down=D.red,unconfirmed=D.blue})[key] or D.muted
    local label=Timers.labels[key]
    if key=='respawning' and r.roll then label='Next roll' end
    local short=({up='Seen alive',unconfirmed='Unverified',down='No timer',encounter='Triggered',
        instance='Check lockout',unavailable='Restricted',unknown='No live data',due='Confirming'})[key]
    local tip=Timers.notes[key]
    if r.roll then tip=tip..' The next roll may be a placeholder.' end
    return label,tint,short or duration(r.due-wall),tip
end
local function combo(t,key,prompt,choices,w)
    I.SetNextItemWidth(w)
    if I.BeginCombo('##rt_'..key,t[key]~='' and t[key] or prompt) then
        if I.Selectable(prompt,t[key]=='') then t[key]='' Timers.change(t) end
        for _,name in ipairs(choices) do
            if I.Selectable(name,t[key]==name) then t[key]=name Timers.change(t) end
        end
        I.EndCombo()
    end
end
local function filters(t)
    local w=I.GetContentRegionAvail()
    local wide=w>=580
    I.SetNextItemWidth(wide and floor((w-122)*.41) or max(110,w-126))
    local text,changed=I.InputTextWithHint('##rt_query','Boss, zone, expansion or ID',t.text)
    if changed then t.text=text Timers.change(t) end
    I.SameLine()
    if not wide then
        local all,ch=I.Checkbox('All NPCs',t.allNPCs)
        if ch then t.allNPCs=all Timers.change(t) end
    end
    combo(t,'expansion','All expansions',t.catalog.expansions,wide and floor((w-122)*.33) or floor(w*.51))
    I.SameLine()
    combo(t,'zone','All zones',t.catalog.zones,wide and floor((w-122)*.26) or floor(w*.44))
    if wide then
        I.SameLine()
        local all,ch=I.Checkbox('All NPCs',t.allNPCs)
        if ch then t.allNPCs=all Timers.change(t) end
    end
end
local function paginate(t,v,per)
    local pages=max(1,math.ceil(#v.rows/per))
    t.page=min(pages,max(1,t.page))
    local first=(t.page-1)*per+1
    return pages,first,min(#v.rows,first+per-1)
end

local function classic(s,cfg,t,v,now,wall)
    local connectionText=connection(t,now,wall)
    I.TextWrapped('%s',connectionText)
    if I.SmallButton('Refresh timers') and not t.task and now>=t.refreshAt then t.nextFetch=0 end
    if not v then return end
    I.SameLine()
    if I.SmallButton('Clear filters') then reset(t) end
    I.TextWrapped('%d up   /   %d timers   /   %d in sleeping zones',v.up,v.timers,v.asleep)
    filters(t)
    for i,name in ipairs(modes) do
        if i>1 and i~=4 then I.SameLine() end
        if I.RadioButton(name..'##rt',name==t.mode) then mode(t,name) end
    end
    local pages,first,last=paginate(t,v,10)
    if I.SmallButton('Previous##rt') then t.page=max(1,t.page-1) end
    I.SameLine() I.Text('%d / %d    %d matches',t.page,pages,#v.rows)
    I.SameLine()
    if I.SmallButton('Next##rt') then t.page=min(pages,t.page+1) end
    if #v.rows==0 then I.TextWrapped('No matches. Try All or clear the filters.') end
    for i=first,last do
        local r=v.rows[i]
        local b=r.b
        local label,_,when,tip=status(r,wall)
        I.Separator()
        if I.SmallButton((cfg.raidTimers.watch[b.id] and 'Unwatch' or 'Watch')..'##rt'..b.id) then toggle(s,cfg,t,b.id) end
        I.SameLine()
        I.TextWrapped('%s  /  %s (%s)  /  %s',b.name,b.zone_name,b.zone,b.expansion)
        I.TextWrapped('%s  /  %s%s',label,when,r.due and '  /  '..localTime(r.due,wall)..' local' or '')
        I.TextDisabled('%s',tip)
    end
end

local function star(x,y,c,on)
    if on then D.dot(x,y,4,c) end
    local u,v
    for n=0,10 do
        local a=(n-5)*math.pi/5+math.pi/2
        local r=n%2==0 and 8 or 3.8
        local px,py=x+r*math.cos(a),y+r*math.sin(a)
        if u then D.lineTo(u,v,px,py,c,1.35) end
        u,v=px,py
    end
end
local function button(id,x,y,w,label,active)
    local hit,over=D.hit('rt_'..id,x,y,w,24)
    D.box(x,y,w,24,over and D.hover or D.panel,4)
    D.border(x,y,w,24,active and D.rim or D.line,4)
    D.text(x,y+12,label,active and D.gold or D.muted,13,w,'center')
    return hit
end
local function overview(t,v,now,wall)
    local x,y,w=D.canvas()
    local text,c=connection(t,now,wall)
    D.glow(x+7,y+12,c)
    D.text(x+22,y+12,text,c,13,w-205)
    D.hit('rt_source',x,y,w-185,24,text..'  /  Deletar updates about every 20 seconds.')
    if button('reset',x+w-175,y,88,'Reset filters',true) then reset(t) end
    local enabled=not t.task and now>=t.refreshAt
    if button('refresh',x+w-80,y,80,t.task and 'Loading' or 'Refresh',enabled) and enabled then t.nextFetch=0 end
    if not v then D.finish(x,y,w,26) return end
    local top=y+32
    local width=floor(w*.18)
    for i,card in ipairs({{'Up now',v.up,D.green},{'Timers',v.timers,D.gold},{'Asleep',v.asleep,D.blue}}) do
        local left=x+(i-1)*width
        local hit,over=D.hit('rt_box'..i,left,top,width-7,62,card[1]=='Asleep' and Timers.notes.unconfirmed or 'Filter by '..card[1])
        D.box(left,top,width-7,62,over and D.hover or D.panel,6)
        D.border(left,top,width-7,62,t.mode==card[1] and card[3] or D.line,6)
        D.dot(left+14,top+16,3,card[3])
        D.text(left+24,top+16,card[1]:upper(),D.muted,12,width-35)
        D.text(left+12,top+40,v.live and card[2] or '--',card[3],23,width-28)
        if hit then mode(t,card[1]) end
    end
    local left,ww=x+width*3,w-width*3
    D.box(left,top,ww,62,D.sel,6)
    D.border(left,top,ww,62,D.rim,6)
    D.icon('clock',left+18,top+17,14,D.gold)
    local r=v.soon
    D.text(left+33,top+17,r and r.roll and 'NEXT ROLL' or 'NEXT TIMER',D.gold,12,ww-158)
    D.text(left+12,top+41,r and r.b.name or 'No countdowns',D.ink,16,ww-125)
    if r then
        D.text(left+ww-123,top+18,duration(r.due-wall),D.gold,16,111,'right')
        D.text(left+ww-113,top+41,r.b.zone,D.muted,12,101,'right')
        if D.hit('rt_soon',left,top,ww,62,r.b.name..'  /  '..localTime(r.due,wall)..' local') then mode(t,'Timers') end
    end
    D.finish(x,y,w,94)
end
local function board(s,cfg,t,v,wall)
    local x,y,w,h=D.canvas()
    local part=w/#modes
    for i,name in ipairs(modes) do
        local left=x+(i-1)*part
        local hit,over=D.hit('rt_mode'..i,left,y,part,29)
        local active=t.mode==name
        if active or over then D.box(left,y,part,28,active and D.sel or D.hover,3) end
        D.lineTo(left,y+28,left+part,y+28,active and D.gold or D.line,active and 2 or 1)
        D.text(left,y+14,name,active and D.gold or D.muted,14,part,'center')
        if hit then mode(t,name) end
    end
    local per=max(4,min(16,floor((h-103)/39)))
    local pages,first,last=paginate(t,v,per)
    local boss,zone,flag,when=x+38,x+w*.375,x+w*.634,x+w-122
    D.text(boss,y+47,'BOSS',D.muted,12)
    D.text(zone,y+47,'ZONE',D.muted,12)
    D.text(flag,y+47,'STATUS',D.muted,12)
    D.text(when,y+47,'TIME   /   LOCAL',D.muted,12,110,'right')
    local top=y+61
    if #v.rows==0 then
        D.box(x,top,w,101,D.panel,5)
        D.text(x,top+34,t.mode=='Watching' and 'No watched bosses match' or 'No matches in this view',D.ink,17,w,'center')
        D.text(x,top+64,t.mode=='Watching' and 'Click a star beside a boss to save it here.' or 'Try All or reset the filters.',D.muted,14,w,'center')
    end
    for i=first,last do
        local r=v.rows[i]
        local b=r.b
        local yy=top+(i-first)*39
        local watched=cfg.raidTimers.watch[b.id]
        local label,tint,info,tip=status(r,wall)
        local hit,hover=D.hit('rt_pin'..b.id,x,yy,35,38,(watched and 'Unwatch ' or 'Watch ')..b.name)
        local _,over=D.hit('rt_row'..b.id,x+36,yy,w-36,38,
            ('%s  /  %s (%s)  /  ID %s\n%s'):format(b.name,b.zone_name,b.zone,b.id,tip))
        if over or hover or (i-first)%2==0 then D.box(x,yy,w,38,(over or hover) and D.hover or D.panel,3) end
        star(x+17,yy+19,(watched or hover) and D.gold or D.muted,watched)
        if hit then toggle(s,cfg,t,b.id) end
        D.text(boss,yy+11,b.name,D.ink,14,zone-boss-8)
        D.text(boss,yy+27,'Lv '..b.level..'   /   '..b.expansion,D.muted,12,zone-boss-8)
        D.text(zone,yy+11,b.zone_name,D.ink,13,flag-zone-9)
        D.text(zone,yy+27,b.zone,D.muted,12,flag-zone-9)
        D.box(flag,yy+8,103,22,tint,4,21)
        D.dot(flag+10,yy+19,2.8,tint)
        D.text(flag+20,yy+19,label,tint,13,82)
        D.text(when,yy+(r.due and 11 or 19),info,r.due and tint or D.muted,r.due and 15 or 13,110,'right')
        if r.due then D.text(when,yy+27,localTime(r.due,wall),D.muted,12,110,'right') end
    end
    local foot=top+per*39+6
    D.lineTo(x,foot-4,x+w,foot-4,D.line)
    local note=('%d results   /   Star to watch   /   Hover for details'):format(#v.rows)
    if s.saveFailed then note=s.saveNotice or 'Watchlist save failed' end
    D.text(x+3,foot+12,note,s.saveFailed and D.amber or D.muted,13,w-190)
    if button('prev',x+w-177,foot,49,'Prev',t.page>1) then t.page=max(1,t.page-1) end
    D.text(x+w-128,foot+12,t.page..' / '..pages,D.ink,13,79,'center')
    if button('next',x+w-49,foot,49,'Next',t.page<pages) then t.page=min(pages,t.page+1) end
    D.finish(x,y,w,foot-y+26)
end
function M.draw(s,cfg)
    local now,wall=mq.gettime(),os.time()
    if not s.timers then s.timers=Timers.new() end
    local t=s.timers
    t.seen=now
    -- Never show a cached Up row on the first frame after reopening.
    local v=t.view
    if v and v.live~=Timers.fresh(t.feed,wall) then v=nil end
    if cfg.ui.classic or not I.GetWindowDrawList or I.GetContentRegionAvail()<560 then
        return classic(s,cfg,t,v,now,wall)
    end
    overview(t,v,now,wall)
    if not v then
        if t.error then I.TextWrapped('%s',t.error) end
        return
    end
    filters(t)
    board(s,cfg,t,v,wall)
end
return M
