-- Overview and HUD share a short-lived snapshot. Never scan the spawn list,
-- inventory or spell book from the draw callback.
local mq=require('mq')
local T=mq.TLO
local D=require('moon_skin')
local Keep=require('moon_keep')
local Rules=require('loot_rules')
local Rotation=require('rotation')
local Camp=require('camp')
local Nav=require('nav')
local M={}
local floor,min,max=math.floor,math.min,math.max
local shot,animated=nil,{}
function M.reset() shot,animated=nil,{} end
function M.alt(cfg)
    return cfg.ui.focus=='Loot alt' or (cfg.ui.focus~='Main' and cfg.loot.enabled and not cfg.combat.enabled)
end
local function read(fn)
    local ok,v=pcall(fn)
    if ok and v~=nil and v~='NULL' and v~='' then return v end
end
local function snapshot(cfg)
    local now=mq.gettime()
    if shot and now>=shot.at and now-shot.at<150 and shot.warp==cfg.nav.useWarp then return shot end
    local p={at=now,warp=cfg.nav.useWarp,party={}}
    local me,t=T.Me,T.Target
    p.name=read(function() return me.Name() end) or 'Waiting for character'
    p.zone=read(function() return T.Zone.Name() end) or read(function() return T.Zone.ShortName() end) or 'Changing zones'
    p.class=read(function() return me.Class.ShortName() end) or ''
    p.level=read(function() return me.Level() end) or '-'
    p.hp=read(function() return me.PctHPs() end)
    p.mp=read(function() return me.PctMana() end)
    p.endurance=read(function() return me.PctEndurance() end)
    p.mana=(tonumber(read(function() return me.MaxMana() end) or 0) or 0)>0
    p.free=read(function() return me.FreeInventory() end)
    p.cast=read(function() return me.Casting.Name() end)
    p.id=tonumber(read(function() return t.ID() end) or 0) or 0
    if p.id>0 then
        p.target=read(function() return t.CleanName() end)
        p.kind=read(function() return t.Type() end) or 'Target'
        p.thp=read(function() return t.PctHPs() end)
        p.tlevel=read(function() return t.Level() end)
        p.range=tonumber(read(function() return t.Distance3D() end) or '')
        if p.kind=='NPC' then
            p.reach=read(function() return t.MaxRangeTo() end)
            p.blocked=read(function() return t.LineOfSight() end)==false
        end
    end
    local count=tonumber(read(function() return T.Group.Members() end) or 0) or 0
    for i=1,min(5,count) do
        local m=T.Group.Member(i)
        local name=read(function() return m.Name() end)
        if name then
            p.party[#p.party+1]={name=name,class=read(function() return m.Class.ShortName() end) or '-',
                hp=read(function() return m.PctHPs() end),away=read(function() return m.OtherZone() end),
                dead=read(function() return m.Dead() end)}
        end
    end
    p.ready,p.nav=Nav.ready(p.warp)
    shot=p
    return p
end
function M.status(state,cfg)
    if state.paused then return 'Paused',D.amber end
    if state.farm then return 'Boss Farm',D.gold end
    if not state.engaged then return 'Idle',D.muted end
    if state.transfer then return 'Looting',D.green end
    if state.lootBusy then
        if state.modules.loot.status:find('^Waiting') then return 'Waiting',D.amber end
        return 'Looting',D.green
    end
    if state.buffWork then return 'Buffing',D.blue end
    if state.groupJob then return 'Grouping',D.blue end
    if state.hold then return 'On hold',D.amber end
    if state.recovering then return 'Resting',D.blue end
    if Camp.returning() then return 'Returning',D.blue end
    if cfg.combat.enabled then return 'Hunting',D.green end
    if cfg.loot.enabled then return 'Scanning',D.green end
    return 'Running',D.green
end
local function clock(state)
    local s=floor(state.stats.elapsed/1000)
    return ('%02d:%02d:%02d'):format(floor(s/3600),floor(s/60)%60,s%60)
end
local function bar(x,y,w,h,value,c)
    D.box(x,y,w,h,0x2b3742,2)
    local len=w*min(1,max(0,(tonumber(value) or 0)/100))
    if len>0 then
        D.box(x,y,len,h,c,2)
        D.box(x,y,len,h,0x091019,2,45)
        D.box(x,y,len,1,c,1)
    end
end
local function pct(v) return v and ('%d%%'):format(v) or '--' end
local function gauge(x,y,w,label,num,c,key,ui)
    local v=tonumber(num)
    local old=animated[key]
    local shown=v
    if ui.motion and v and old and old.label==label and D.time-old.at<.4 then
        shown=v+(old.value-v)*math.exp(-max(0,D.time-old.at)*17)
    end
    animated[key]=v and {value=shown,at=D.time,label=label} or nil
    D.text(x,y,label,D.muted,12)
    if ui.motion and label=='HP' and v and v<=25 then
        D.box(x+27,y-6,w-68,12,c,4,18+D.pulse*54)
    end
    bar(x+29,y-3,w-72,6,shown,c)
    D.text(x+w-41,y,pct(v),D.ink,13,41,'right')
end
local function targetLine(p,cfg)
    if not p.target then return 'No target selected' end
    local kind=p.kind
    if p.blocked then kind='Sight blocked'
    elseif p.range and kind=='NPC' and p.range<=Nav.meleeRange(cfg,p.reach) then kind='Melee range' end
    return kind..(p.range and ('  /  %.0f ft'):format(p.range) or '')
end
local roles={CLR='shield',PAL='shield',DRU='Buffs',SHM='Buffs',WIZ='AA',MAG='AA',ENC='Spell',NEC='Spell',
    BRD='Buffs',BST='wolf',ROG='Combat',MNK='Disc',BER='Combat',RNG='Navigation'}
local function plate(x,y,w,p,cfg,target,go)
    local name=target and (p.target or 'No target') or p.name
    local level=target and (p.tlevel and 'Lv '..p.tlevel or '') or (p.level..' '..p.class)
    local clicked,over=D.hit(target and 'target' or 'player',x,y,w,92,name..(target and '  /  Open Mobs' or '  /  Open Readiness'))
    if clicked then go(target and 'Mobs' or 'Readiness') end
    D.box(x,y,w,92,D.panel,5)
    D.border(x,y,w,92,over and D.gold or D.line,5)
    local c=target and (p.target and D.red or D.muted) or D.gold
    local pad=w>=316 and 81 or 14
    if pad>14 then
        D.dot(x+41,y+44,24,c,18)
        D.icon('badge',x+41,y+44,52,c)
        D.icon('badge',x+41,y+44,45,over and c or D.line)
        D.icon(target and 'wolf' or roles[p.class] or 'shield',x+41,y+43,27,c)
        D.diamond(x+41,y+64,2.7,c)
    end
    x,w=x+pad,w-pad-14
    D.text(x,y+21,name,D.ink,19,w-62)
    D.text(x+w-62,y+21,level,D.muted,13,62,'right')
    if target then
        if p.target and p.kind~='Corpse' then gauge(x,y+47,w,'HP',p.thp,D.red,'target',cfg.ui) end
        D.text(x,y+69,p.target and targetLine(p,cfg) or 'Select a target to see range and HP',D.muted,13,w)
    else
        gauge(x,y+43,w,'HP',p.hp,D.red,'hp',cfg.ui)
        if p.mana then gauge(x,y+60,w,'MP',p.mp,D.blue,'mp',cfg.ui) end
        gauge(x,y+(p.mana and 77 or 66),w,'END',p.endurance,D.amber,'end',cfg.ui)
    end
end
local function banner(x,y,w,h,state,cfg,p,go)
    local click,over=D.hit('camp',x,y,w-122,h,'Open Camp')
    if click then go('Camp') end
    if cfg.ui.landscape then Keep.draw(x,y,w,h) else D.box(x,y,w,h,D.rail) end
    local bx,by=x+w-108,y+13
    local radar,hover=D.hit('radar',bx,by,94,30,'Open the live camp radar')
    if radar then go('Radar') end
    D.box(bx,by,94,30,hover and D.sel or D.bg,5,220)
    D.border(bx,by,94,30,hover and D.gold or D.rim,5)
    D.icon('Radar',bx+18,by+15,17,D.gold)
    D.text(bx+34,by+15,'Radar',D.ink,14,55)
    local camp=cfg.camp
    local active=camp.enabled and read(function() return Camp.check(cfg) end)
    local label=active and 'C A M P   A C T I V E' or (camp.enabled and 'C H E C K   C A M P' or 'F R E E   R O A M')
    local saved=camp.saved[camp.selected]
    local location=active and ((saved and saved.name or 'Camp')..'  /  '..camp.radius..' ft')
        or (camp.enabled and 'Check zone or instance' or (M.alt(cfg) and 'Loot  /  '..cfg.loot.radius..' ft' or 'Search  /  '..cfg.combat.targetRadius..' ft'))
    local cx,cy=x+24,y+h*.48
    local gap=cfg.ui.landscape and 37 or 26
    D.text(cx,cy-gap,label,D.gold,12)
    D.lineTo(cx+149,cy-gap,cx+195,cy-gap,D.rim)
    local size=cfg.ui.landscape and 38 or 23
    local width=cfg.ui.landscape and w*.54 or w-52
    size=max(18,min(size,size*width/max(1,D.width(p.zone,size))))
    D.text(cx+1,cy+2,p.zone,0x050b11,size,width)
    D.text(cx,cy,p.zone,0xfff1d4,size,width)
    D.text(cx+1,cy,p.zone,0xfff1d4,size,width)
    local info=min(D.width(location,14)+5,w*.51-122)
    D.icon('pin',cx+6,cy+gap,14,D.gold)
    D.text(cx+20,cy+gap,location,D.ink,14,info)
    D.icon('clock',cx+info+36,cy+gap,14,D.gold)
    D.text(cx+info+51,cy+gap,clock(state),D.ink,14)
    local mid=x+w/2
    D.lineTo(x,y+h,mid-16,y+h,over and D.gold or D.rim)
    D.lineTo(mid+16,y+h,x+w,y+h,over and D.gold or D.rim)
    D.diamond(mid,y+h,11,D.rim) D.diamond(mid,y+h,9,D.bg) D.diamond(mid,y+h,6,D.gold)
    D.diamond(mid-14,y+h,2,D.gold) D.diamond(mid+14,y+h,2,D.gold)
end
local function heading(x,y,w,h,icon,name,suffix,page,go)
    local click,over=D.hit('link_'..name,x,y,w,34,'Open '..page)
    if click then go(page) end
    D.box(x,y,w,h,D.panel,5)
    D.border(x,y,w,h,over and D.gold or D.line,5)
    D.icon(icon,x+22,y+21,15,D.gold)
    D.text(x+38,y+21,name,D.gold,14)
    local a,b=48+D.width(name,14),w-25-D.width(suffix,13)
    if b>a then D.lineTo(x+a,y+21,x+b,y+21,D.line) end
    D.text(x+a,y+21,suffix,D.muted,13,w-15-a,'right')
end
local types={Spell=0xd1a0ff,Disc=0x82e5c9,AA=0xffaf72,Skill=0x87c9ff,Item=0xffda89}
local function tile(x,y,w,icon,c,name,detail,active,progress)
    D.box(x,y,w,48,active and D.sel or D.bg,4)
    D.border(x,y,w,48,active and D.rim or D.line,4)
    local pad=w>121 and 48 or 8
    if pad>8 then D.jewel(icon,x+8,y+8,32,c) end
    D.text(x+pad,y+16,name,D.ink,14,w-pad-5)
    D.text(x+pad,y+33,detail,active and D.gold or D.muted,12,w-pad-5)
    if progress then D.box(x,y+46,w*progress,2,active and D.gold or c,1,active and 220 or 130) end
end
local function rotation(x,y,w,state,cfg,p,go)
    local r,now=cfg.rotation,mq.gettime()
    local entries=Rotation.entries(r,state)
    local run=state.rotation
    if not run or run.config~=r or run.entries~=entries or not state.engaged then run=nil end
    heading(x,y,w,102,'Rotation','ROTATION',r.enabled and ((r.auto and 'Auto' or 'Manual')..' / '..r.mode) or 'Off','Rotation',go)
    local slots=w<620 and 3 or 4
    local tw=(w-30-(slots-1)*10)/slots
    local first=1
    if run and r.enabled and run.id==p.id then
        for i,e in ipairs(entries) do
            if p.cast==e.name or run.reasons[e]=='Requested' then first=max(1,i-slots+1) break end
        end
    end
    if #entries==0 then
        local click,over=D.hit('build',x+14,y+40,w-28,49,'Open the rotation editor')
        if click then go('Rotation') end
        D.box(x+14,y+40,w-28,49,over and D.hover or D.bg,4)
        D.jewel('Spell',x+22,y+48,32,types.Spell)
        D.text(x+65,y+55,r.auto and 'Auto builder' or 'Set up your rotation',D.ink,15,w-90)
        D.text(x+65,y+74,r.auto and state.rotationStatus or 'Open Rotation to build from your class or add actions manually.',D.muted,13,w-90)
    end
    for i=first,min(first+slots-1,#entries) do
        local e=entries[i]
        local reason=run and run.id==p.id and run.reasons[e]
        local remaining=run and (run.timers[e.kind..'/'..e.name:lower()] or 0)-now or 0
        local detail,active,progress=e.kind,false,nil
        if not e.enabled or not r.enabled then detail='Disabled'
        elseif p.cast==e.name then detail,active='Casting',true
        elseif reason=='Requested' and now<state.actionLock and not state.paused then detail,active='Requested',true
        elseif remaining>0 then
            detail=('%ds cooldown'):format(math.ceil(remaining/1000))
            progress=1-min(1,remaining/max(1,(e.cooldown or 0)*1000))
        elseif reason and reason~='Requested' and not reason:match('^%d+s$') then detail=reason
        elseif e.when=='Burn' then detail='Burn only' end
        if active then progress=cfg.ui.motion and D.time%1 or 1 end
        local tx=x+15+(i-first)*(tw+10)
        if D.hit('entry'..i,tx,y+40,tw,48,e.name..'  /  '..detail) then go('Rotation') end
        tile(tx,y+40,tw,e.kind,types[e.kind] or D.gold,e.name,detail,active,progress)
    end
end
local function sweep(x,y,w,state,cfg,go)
    local loot=cfg.loot
    local status=state.modules.loot.status
    local on=loot.enabled and loot.lootCorpses
    local step=state.transfer and 4 or ((status:find('Opening') or status:find('Checking drops')) and 3)
        or ((status:find('Moving') or status:find('Warping') or status:find('Targeting')) and 2) or 1
    heading(x,y,w,102,'Looting','CORPSE SWEEP',on and status or 'Off','Looting',go)
    local tw=(w-60)/4
    local stages={{'Mobs','Scan',loot.radius..' ft',D.blue},{'Navigation','Travel',cfg.nav.useWarp and 'Warp' or 'Nav',D.green},
        {'Looting','Loot',loot.listedOnly and 'Keep only' or 'Filtered',D.amber},{'Readiness','Verify',(state.stats.loots or 0)..' looted',types.Spell}}
    for i,v in ipairs(stages) do
        local active=state.engaged and not state.paused and on and step==i and (state.lootBusy or state.transfer or status=='No pending corpses')
        local tx=x+15+(i-1)*(tw+10)
        if D.hit('sweep'..i,tx,y+40,tw,48,status) then go('Looting') end
        tile(tx,y+40,tw,v[1],v[4],v[2],v[3],active,active and (cfg.ui.motion and D.time%1 or 1))
    end
end
local classColors={WAR=0xf89d89,BER=0xff9d79,SHD=0xcba4ff,PAL=0xf8ce81,CLR=0xf8ce81,
    SHM=0xf8ce81,BRD=0x88ddbb,RNG=0x82e5c9,ROG=0x82e5c9,DRU=0x82e5c9,BST=0x82e5c9}
local function group(x,y,w,p,state,go)
    heading(x,y,w,186,'Bots','GROUP',(#p.party+1)..' / 6','Bots',go)
    if #p.party==0 then
        D.icon('Bots',x+w*.5,y+72,28,D.rim)
        D.text(x+10,y+106,'Solo',D.ink,17,w-20,'center')
        D.text(x+10,y+134,'Open Bots to manage a group',D.muted,13,w-20,'center')
        if D.hit('party',x,y+40,w,142,state.groupStatus) then go('Bots') end
    end
    for i,m in ipairs(p.party) do
        local cy=y+54+(i-1)*27
        local c=m.dead and D.red or m.away and D.amber or D.green
        D.box(x+15,cy-9,37,18,D.hover,3)
        D.text(x+15,cy,m.class,classColors[m.class] or D.blue,12,37,'center')
        D.text(x+59,cy,m.name,D.ink,14,w*.46-64)
        if not m.away then bar(x+w*.47,cy-3,w*.53-60,6,m.dead and 0 or m.hp,c) end
        D.text(x+w-57,cy,m.away and 'Away' or m.dead and 'Dead' or pct(m.hp),c,13,42,'right')
    end
end
local function drops(x,y,w,p,state,cfg,go)
    local slots=p.free or state.freeSlots
    heading(x,y,w,186,'Looting','LOOT RULES',slots and slots..' slots free' or 'Bags','Looting',go)
    if #state.lootRecent==0 then
        D.icon('Looting',x+w*.5,y+72,28,D.rim)
        D.text(x+10,y+106,'No drops yet',D.ink,17,w-20,'center')
        D.text(x+10,y+134,cfg.loot.enabled and 'Open your saved rules' or 'Open Looting to set rules',D.muted,13,w-20,'center')
        if D.hit('drops',x,y+40,w,142,'Open Looting') then go('Looting') end
    end
    for i=1,min(3,#state.lootRecent) do
        local e=state.lootRecent[i]
        local cy=y+60+(i-1)*44
        local rule=Rules.action(cfg.loot,e.name)
        local click,over=D.hit('item'..i,x+12,cy-18,w-138,36,e.name..'  /  '..(e.result or 'Open rules'))
        if click then go('Looting',e.name) end
        D.jewel('gem',x+15,cy-13,26,rule=='Keep' and D.amber or rule=='Ignore' and D.muted or types.Spell)
        D.text(x+49,cy,e.name,over and D.gold or D.ink,14,w-180)
        for k,action in ipairs({'Keep','Ignore'}) do
            local bx=x+w-120+(k-1)*53
            local active=rule==action
            local c=action=='Keep' and D.green or D.red
            local hit,hover=D.hit('rule_'..i..action..'_'..e.name,bx,cy-13,51,26,action..' '..e.name..'  /  Save exact item rule')
            D.box(bx,cy-12,51,24,active and c or D.bg,4,active and 34 or 170)
            if hover then D.border(bx,cy-12,51,24,c,4) end
            D.text(bx,cy,action,(active or hover) and c or D.muted,12,51,'center')
            if hit and not active and Rules.set(cfg.loot,e.name,action) then state.uiCommand='save' end
        end
    end
end
function M.overview(state,cfg,go)
    local x,y,width=D.canvas()
    local p=snapshot(cfg)
    if animated.targetId~=p.id then animated.target=nil animated.targetId=p.id end
    local h=cfg.ui.landscape and 182 or 94
    local w=width-32
    local half=floor((w-14)/2)
    banner(x,y,width,h,state,cfg,p,go)
    local l,r,top=x+16,x+30+half,y+h+15
    plate(l,top,half,p,cfg,false,go)
    plate(r,top,half,p,cfg,true,go)
    if M.alt(cfg) then sweep(l,top+105,w,state,cfg,go) else rotation(l,top+105,w,state,cfg,p,go) end
    group(l,top+220,half,p,state,go)
    drops(r,top+220,half,p,state,cfg,go)
    D.finish(x,y,width,top-y+420)
end
function M.footer(state,cfg)
    local x,y,w=D.canvas()
    local s,p=state.stats,snapshot(cfg)
    D.box(x,y,w,35,D.rail)
    D.lineTo(x,y,x+w,y,D.line)
    local left=x+22
    for _,v in ipairs({{'Session',s.kills..' kills'},{'Looting',s.loots..' looted'},{'coin',('%.2f pp'):format(s.cash/1000)}}) do
        D.icon(v[1],left,y+17,14,D.gold)
        D.text(left+15,y+17,v[2],D.ink,13,104)
        left=left+min(104,D.width(v[2],13))+42
    end
    local nav=p.ready and (p.warp and 'Warp ready' or 'Nav ready') or p.nav
    local n=min(w*.45,D.width(nav,13))
    D.icon('Navigation',x+w-n-34,y+17,14,D.gold)
    D.text(x+w-n-18,y+17,nav,p.ready and D.muted or D.amber,13,n+1,'right')
    if left<x+w-n-150 then D.text(left,y+17,state.addCount..' hostiles',D.muted,13) end
    D.finish(x,y,w,35)
end
function M.hud(state,cfg,button)
    local p,s=snapshot(cfg),state.stats
    local x,y=D.canvas()
    local w=326
    local status,c=M.status(state,cfg)
    D.box(x,y,w,194,D.rail)
    D.icon('crest',x+20,y+20,22,D.gold)
    D.text(x+40,y+21,p.name..'  /  '..p.class,D.ink,16,171)
    D.glow(x+228,y+21,c)
    D.text(x+240,y+21,status,c,14,80)
    gauge(x+14,y+48,w-28,'HP',p.hp,D.red,'hud_hp',cfg.ui)
    if p.mana then gauge(x+14,y+66,w-28,'MP',p.mp,D.blue,'hud_mp',cfg.ui)
    else gauge(x+14,y+66,w-28,'END',p.endurance,D.amber,'hud_end',cfg.ui) end
    D.text(x+14,y+88,p.target and (p.target..'  '..pct(p.thp)) or 'No target',D.ink,13,196)
    D.text(x+214,y+88,clock(state),D.gold,13,97,'right')
    local info=state.pauseReason or state.hold or (state.lootBusy and state.modules.loot.status)
        or (state.buffWork and state.modules.buffs.status) or (state.groupJob and state.groupStatus)
        or (M.alt(cfg) and state.modules.loot.status) or state.modules.combat.status
    D.text(x+14,y+108,info,D.muted,13,w-28)
    D.text(x+14,y+129,('%d kills   %d loot   %d deaths   %d adds   %s free'):format(s.kills,s.loots,s.deaths,state.addCount,tostring(p.free or '-')),D.ink,13,w-28)
    D.text(x+14,y+146,('XP %+.2f%%    AA %+.2f    %+.2f pp'):format(s.xp,s.aa,s.cash/1000),D.muted,12,w-28)
    if button('Main','Overview',x+13,y+160,85) then state.uiOpen=not state.uiOpen end
    local action=state.engaged and (state.paused and 'Resume' or 'Pause') or 'Start'
    if button(action,action,x+106,y+160,103,true) then state.uiCommand=state.engaged and 'pause' or 'start' end
    if state.engaged and button('Stop','Stop',x+217,y+160,94) then state.uiCommand='stop' end
    D.finish(x,y,w,196)
end
return M
