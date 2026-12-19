-- North-up camp view. Selecting a map marker never changes the EQ target.
local mq=require('mq')
local I=require('window_ui')
local ImVec2=I.vector
local D=require('moon_skin')
local Radar=require('radar')
local Areas=require('areas')
local Rules=require('loot_rules')
local M={}
local min,max,floor,ceil,cos,sin=math.min,math.max,math.floor,math.ceil,math.cos,math.sin
local mint=0x6ee6d3
local directions={'N','NE','E','SE','S','SW','W','NW'}
local ui
function M.reset()
    ui={list=1,timers=1,filter='All'}
end
M.reset()

local function ring(x,y,r,c,a,t,n)
    D.dl:AddCircle(ImVec2(x,y),r*I.scale,D.color(c,a),n or 64,math.max(1,(t or 1)*I.scale))
end
local function triangle(x,y,u,v,b,d,c,a)
    D.dl:AddTriangleFilled(ImVec2(x,y),ImVec2(u,v),ImVec2(b,d),D.color(c,a))
end
local function chip(id,x,y,w,label,on,tip,c,h)
    c,h=c or D.gold,h or 24
    local click,hot=D.hit('radar_'..id,x,y,w,h,tip)
    D.box(x,y,w,h,hot and D.hover or on and D.sel or D.bg,4)
    D.border(x,y,w,h,hot and c or on and D.rim or D.line,4)
    D.text(x+2,y+h/2,label,(hot or on) and c or D.muted,13,w-4,'center')
    return click
end
local function pages(field,x,y,count)
    local n=max(1,count)
    ui[field]=min(n,ui[field])
    if n==1 then return end
    if chip(field..'Prev',x,y,23,'<',false,'Previous page') then ui[field]=max(1,ui[field]-1) end
    if chip(field..'Next',x+75,y,23,'>',false,'Next page') then ui[field]=min(n,ui[field]+1) end
    D.text(x+24,y+12,ui[field]..'/'..n,D.muted,12,50,'center')
end
local function kind(p,cfg)
    if p.corpse then return 'Corpse',D.blue end
    local action=Rules.action(cfg.mobs,p.name)
    if action=='Ignore' then return 'Ignore',D.muted end
    if p.named then return 'Named',0xffce70 end
    if action=='Keep' then return 'Hunt',D.green end
    return 'NPC',D.red
end
local function marker(x,y,style,c)
    if style=='Named' then
        D.diamond(x,y,6,c)
        D.diamond(x,y,2,D.bg)
    elseif style=='Corpse' then
        D.box(x-4,y-4,8,8,D.bg,1)
        D.border(x-4,y-4,8,8,c,1)
        D.lineTo(x-2,y,x+2,y,c,1.5)
    elseif style=='Ignore' then
        D.lineTo(x-3,y-3,x+3,y+3,c,1.8)
        D.lineTo(x-3,y+3,x+3,y-3,c,1.8)
    else
        D.dot(x,y,5.2,D.bg)
        D.dot(x,y,3.9,c)
    end
end
local function dist(p,r)
    return math.sqrt((r.me.x-p.x)^2+(r.me.y-p.y)^2)
end
local function describe(p,r,cfg)
    local label=kind(p,cfg)
    if p.named and label~='Named' then label='Named / '..label end
    local outside=(p.x-r.center.x)^2+(p.y-r.center.y)^2>r.radius^2
    return ('%s    %s    %.0f ft    Z %+.0f%s'):format(p.name,label,dist(p,r),p.z-r.me.z,
        outside and '    Outside radius' or '')
end
local function selectPoint(p)
    ui.id,ui.name,ui.corpse=p.id,p.name,p.corpse
end
local function selected(r)
    local p=r.byId[ui.id]
    if p and p.name==ui.name and p.corpse==ui.corpse then return p end
    ui.id,ui.name,ui.corpse=nil,nil,nil
end
local function dial(x,y,radius,limit,cfg)
    -- A faint grid, a solid range circle and a graduated outer rim.
    local color=cfg.ui.theme=='Midnight Gold' and 0x55c3c8 or D.gold
    for i=1,5 do
        local a=radius*i/6
        local b=math.sqrt(radius^2-a^2)
        for _,s in ipairs({-1,1}) do
            D.lineTo(x+a*s,y-b,x+a*s,y+b,color,1,15)
            D.lineTo(x-b,y+a*s,x+b,y+a*s,color,1,15)
        end
    end
    D.dl:AddCircleFilled(ImVec2(x,y),limit*I.scale,D.color(color,15),80)
    for i=1,3 do ring(x,y,limit*i/4,color,66) end
    ring(x,y,limit,color,193,1.3,96)
    ring(x,y,radius,color,60,1,96)
    for i=0,59 do
        local a=i*math.pi/30
        local u,v=sin(a),-cos(a)
        local major=i%5==0
        local len=major and 6 or 2
        D.lineTo(x+radius*u,y+radius*v,x+(radius+len)*u,y+(radius+len)*v,color,major and 1.4 or 1,major and 190 or 110)
    end
    for i,label in ipairs({'N','E','S','W'}) do
        local a=(i-1)*math.pi/2
        local u,v=sin(a),-cos(a)
        D.text(x+(radius+17)*u-9,y+(radius+17)*v,label,label=='N' and D.gold or D.muted,13,18,'center')
        for j=7,radius-3,7 do D.dot(x+j*u,y+j*v,.85,color,99) end
    end
    if cfg.ui.motion then
        local a=D.time*.89
        for i=1,16 do
            local b=a-i*.04
            triangle(x,y,x+radius*sin(b),y-radius*cos(b),x+radius*sin(b+.04),y-radius*cos(b+.04),color,37-i*2)
        end
        D.lineTo(x,y,x+radius*sin(a),y-radius*cos(a),color,1,119)
    end
end
local function map(x,y,w,h,r,state,cfg,now)
    D.box(x,y,w,h,0x0b1821,6)
    D.border(x,y,w,h,D.line,6)
    local cx,cy=x+w/2,y+floor(h/2)
    local radius=min(floor(w/2)-29,math.floor(h/2)-49)
    local scale=radius/r.range
    local limit=r.radius*scale
    dial(cx,cy,radius,limit,cfg)
    for _,a in ipairs(Areas.list(cfg) or {}) do
        if a.enabled~=false then
            local dx,dy=Radar.offset(a,r.center,scale)
            local rad=a.radius*scale
            local u,v
            for i=0,64 do
                local angle=i*math.pi/32
                local px,py=dx+rad*cos(angle),dy+rad*sin(angle)
                if px*px+py*py<=radius*radius then
                    if u then D.lineTo(u,v,cx+px,cy+py,D.red,2,215) end
                    u,v=cx+px,cy+py
                else u=nil end
            end
        end
    end
    local camp=cfg.camp
    local saved=camp.saved[camp.selected]
    local title=r.anchor and (saved and saved.name or 'Camp') or 'Follow player'
    D.icon('pin',x+19,y+20,14,D.gold)
    D.text(x+33,y+20,title,D.gold,14,w-154)
    D.text(x+w-126,y+20,r.radius..' ft radius',D.ink,13,112,'right')
    D.text(x+14,y+41,r.title,D.muted,12,w*.39)
    D.text(x+w-134,y+41,'Z +/- '..r.height..' ft',D.muted,12,120,'right')
    if r.anchor then
        D.diamond(cx,cy,5.5,D.gold)
        D.diamond(cx,cy,3,D.bg)
    end
    local function project(p)
        local dx,dy=Radar.offset(p,r.center,scale)
        local ratio=math.sqrt(dx*dx+dy*dy)/radius
        return cx+dx/max(1,ratio),cy+dy/max(1,ratio),ratio>1
    end
    if cfg.radar.trail then
        local lastX,lastY
        for _,point in ipairs(r.trail) do
            local px,py,out=project(point)
            if out then lastX=nil
            else
                if lastX then D.lineTo(lastX,lastY,px,py,mint,2,max(8,160-(now-point.at)/60)) end
                lastX,lastY=px,py
            end
        end
    end
    local clicked,over=D.hit('radar_map',cx-radius-10,cy-radius-10,radius*2+20,radius*2+20)
    local mx,my
    if over and I.GetMousePos then mx,my=I.GetMousePos() end
    local nearest,bestr,nearX,nearY=nil,11*11
    local npcs,corpses=0,0
    local pct=cfg.ui.motion and max(0,min(1,(now-r.at)/260)) or 1
    for i=#r.list,1,-1 do
        local p=r.list[i]
        local px,py=p.x,p.y
        if p.fromX and pct<1 then
            px,py=p.fromX+(px-p.fromX)*pct,p.fromY+(py-p.fromY)*pct
        end
        local dx,dy=(r.center.x-px)*scale,(r.center.y-py)*scale
        if dx*dx+dy*dy<=(radius+.01)^2 then
            local sx,sy=cx+dx,cy+dy
            local style,c=kind(p,cfg)
            if dx*dx+dy*dy<=limit^2 then
                if p.corpse then corpses=corpses+1 else npcs=npcs+1 end
            end
            if p.id==r.target then ring(sx,sy,10,D.ink,190,1,24) end
            if p.id==ui.id then ring(sx,sy,8,D.gold,255,1.6,24) end
            if style=='Named' then D.dot(sx,sy,10,c,20+25*D.pulse) end
            marker(sx,sy,style,c)
            if mx then
                local d=(sx-mx)^2+(sy-my)^2
                if d<bestr then nearest,bestr,nearX,nearY=p,d,sx,sy end
            end
        end
    end
    if nearest then
        ring(nearX,nearY,12,D.ink,210,1,24)
        I.SetTooltip('%s',describe(nearest,r,cfg))
        if clicked then selectPoint(nearest) end
    end
    local px,py,off=project(r.me)
    D.dot(px,py,12,mint,30+D.pulse*23)
    if r.heading then
        local u,v=Radar.direction(r.heading)
        triangle(px+u*10,py+v*10,px-u*6-v*6,py-v*6+u*6,px-u*6+v*6,py-v*6-u*6,mint)
        triangle(px,py,px-u*6-v*5,py-v*6+u*5,px-u*6+v*5,py-v*6-u*5,0x164449)
    else D.glow(px,py,mint) end
    local heading=r.heading and directions[floor(r.heading/45+.5)%8+1] or '--'
    local pad=w*.26
    D.text(x+14,y+h-67,'YOU  /  '..heading,mint,12,pad)
    local offset=r.anchor and ('%.0f ft%s'):format(r.offset,off and '  /  off map' or ' out') or 'Centered'
    D.text(x+14,y+h-49,offset,r.offset>r.radius and D.amber or D.muted,12,pad)
    D.text(x+w-14-pad,y+h-67,'IN RANGE',D.muted,12,pad,'right')
    D.text(x+w-14-pad,y+h-49,npcs..' NPC  /  '..corpses..' dead',D.ink,12,pad,'right')
    local labels={{'NPC',D.red},{'Named',0xffce70},{'Ignore',D.muted},{'Corpse',D.blue},{'Hunt',D.green}}
    local sw=(w-19)/#labels
    for i,v in ipairs(labels) do
        local bx=x+19+(i-1)*sw
        marker(bx,y+h-17,v[1],v[2])
        D.text(bx+10,y+h-17,v[1],D.muted,12,sw-13)
    end
end

local function nearby(x,y,w,r,cfg)
    local rows={}
    local categories={'All','NPC','Named','Corpse','Ignore'}
    for _,p in ipairs(r.list) do
        if ui.filter=='All' or (ui.filter=='NPC' and not p.corpse) or (ui.filter=='Named' and p.named)
            or (ui.filter=='Corpse' and p.corpse) or (ui.filter=='Ignore' and kind(p,cfg)=='Ignore') then
            rows[#rows+1]=p
        end
    end
    D.box(x,y,w,236,D.panel,6)
    D.border(x,y,w,236,D.line,6)
    D.icon('Radar',x+20,y+20,16,D.gold)
    D.text(x+37,y+20,'NEARBY  /  '..#rows..(r.limited and '+' or ''),D.gold,14,w-150)
    pages('list',x+w-109,y+8,ceil(#rows/6))
    local step=(w-19)/5
    for i,f in ipairs(categories) do
        if chip('filter'..f,x+11+(i-1)*step,y+39,step-3,f,ui.filter==f,'Show '..f:lower()..' markers in this list') then
            ui.filter,ui.list=f,1
        end
    end
    if #rows==0 then D.text(x+10,y+146,'No matching spawns',D.muted,14,w-20,'center') end
    for j=1,6 do
        local p=rows[(ui.list-1)*6+j]
        if not p then break end
        local cy=y+81+(j-1)*27
        local hit,hover=D.hit('radar_spawn'..p.id,x+10,cy-12,w-20,25,describe(p,r,cfg))
        if hit then selectPoint(p) end
        local style,c=kind(p,cfg)
        if ui.id==p.id or hover then D.box(x+10,cy-12,w-20,25,hover and D.hover or D.sel,4) end
        marker(x+22,cy,style,c)
        D.text(x+36,cy,p.name,ui.id==p.id and D.gold or D.ink,14,w-156)
        D.text(x+w-115,cy,p.level and 'L'..p.level or '',D.muted,12,40,'right')
        D.text(x+w-76,cy,('%.0f ft'):format(dist(p,r)),c,13,60,'right')
    end
end
local function details(x,y,w,r,state,cfg)
    D.box(x,y,w,128,D.panel,6)
    D.border(x,y,w,128,D.line,6)
    local p=selected(r)
    if not p then
        D.icon('Mobs',x+24,y+24,20,D.gold)
        D.text(x+43,y+24,'Select a marker or row',D.ink,16,w-53)
        D.text(x+15,y+53,'Hunt and Ignore apply to all NPCs',D.muted,13,w-25)
        D.text(x+15,y+72,'with that exact name.',D.muted,13,w-25)
        D.text(x+15,y+102,'Your game target stays selected.',D.green,13,w-25)
        return
    end
    local style,c=kind(p,cfg)
    local rule=Rules.action(cfg.mobs,p.name)
    marker(x+20,y+21,style,c)
    D.text(x+34,y+21,p.name,D.ink,16,w-108)
    D.text(x+w-80,y+21,p.hp and p.hp..'%' or style,c,13,65,'right')
    local outside=(p.x-r.center.x)^2+(p.y-r.center.y)^2>r.radius^2
    local info=outside and 'Outside radius' or p.corpse and 'NPC corpse' or not p.targetable and 'Untargetable'
        or p.named and 'Named NPC' or 'NPC'
    D.text(x+14,y+46,('%s   /   %.0f ft   /   Z %+.0f'):format(info,dist(p,r),p.z-r.me.z),D.muted,13,w-26)
    if p.corpse then
        D.text(x+14,y+76,'Corpse rules are managed in Looting.',D.muted,13,w-26)
        D.text(x+14,y+102,state.modules.loot.status,D.blue,13,w-26)
        return
    end
    local bw=(w-36)/3
    for i,label in ipairs({'Hunt','Ignore','Clear'}) do
        local action=label=='Hunt' and 'Keep' or label=='Ignore' and 'Ignore' or nil
        local active=action==rule and rule~=nil
        local id=label..p.id..p.name
        if chip(id,x+12+(i-1)*(bw+6),y+61,bw,label,active,label..' exact name rule for '..p.name,
            i==1 and D.green or i==2 and D.red or D.muted,28) and rule~=action then
            if Rules.set(cfg.mobs,p.name,action) then state.uiCommand='save' end
        end
    end
    D.text(x+14,y+108,'Exact name   /   Auto-save   /   Filters apply',D.muted,12,w-26)
end
local function timeText(n)
    if n>=3600 then return ('%d:%02d:%02d'):format(floor(n/3600),floor(n/60)%60,n%60) end
    return ('%02d:%02d'):format(floor(n/60),n%60)
end
local function timers(x,y,w,r,state,cfg,now)
    local list=Radar.timers(state,cfg,now)
    local interval=Radar.interval(cfg,r.zone)
    D.box(x,y,w,112,D.panel,6)
    D.border(x,y,w,112,D.line,6)
    D.icon('clock',x+22,y+21,15,D.gold)
    D.text(x+39,y+21,'RESPAWN ESTIMATES',D.gold,14,183)
    D.text(x+226,y+21,interval>0 and ('Zone interval  /  '..timeText(interval)) or 'Disabled',D.muted,13,w-350)
    pages('timers',x+w-109,y+9,ceil(#list/4))
    D.lineTo(x+15,y+41,x+w-15,y+41,D.line)
    if #list==0 then
        D.text(x+16,y+61,interval==0 and 'Set a zone interval to enable estimates.' or 'Waiting for a confirmed kill or an observed NPC death.',D.ink,14,w-32)
        D.text(x+16,y+88,'Set the interval below to match your server. Actual respawns can vary.',D.muted,13,w-32)
    end
    local cw=(w-40)/2
    for i=0,3 do
        local e=list[(ui.timers-1)*4+i+1]
        if not e then break end
        local bx,by=x+15+(i%2)*(cw+10),y+56+floor(i/2)*30
        local c=e.seconds<=30 and D.amber or mint
        D.text(bx,by,e.name,e.named and 0xffce70 or D.ink,13,cw-90)
        D.text(bx+cw-88,by,(e.learned and 'L ' or '~')..timeText(e.seconds),c,13,85,'right')
        D.box(bx,by+11,cw-3,3,D.line,2)
        D.box(bx,by+11,(cw-3)*min(1,e.seconds/e.interval),3,c,2,180)
    end
end
function M.draw(state,cfg)
    local now=mq.gettime()
    state.radarSeen=now
    local r=state.radar
    if not r or r.error or r.key~=state.zoneKey then
        I.TextWrapped('%s',r and r.error or 'Waiting for a zone and character...')
        return
    end
    if ui.zone~=r.key or ui.anchor~=r.anchor then M.reset() ui.zone,ui.anchor=r.key,r.anchor end
    local x,y,w=D.canvas()
    if w<525 then I.TextWrapped('Widen the window to show the radar.') return end
    local left=floor(w*.535)
    local right=w-left-12
    map(x,y,left,376,r,state,cfg,now)
    nearby(x+left+12,y,right,r,cfg)
    details(x+left+12,y+248,right,r,state,cfg)
    timers(x,y+388,w,r,state,cfg,now)
    D.finish(x,y,w,500)
    I.SetNextItemWidth(122)
    local value,changed=I.InputInt('Respawn (sec)',Radar.interval(cfg,r.zone))
    if I.IsItemHovered() then I.SetTooltip('%s','Estimated respawn time for this zone. Set to zero to disable.') end
    if changed then cfg.radar.seconds[r.zone]=max(0,min(86400,floor(value))) end
    I.SameLine()
    cfg.radar.trail=I.Checkbox('Movement trail',cfg.radar.trail)
    I.SameLine()
    cfg.radar.learn=I.Checkbox('Learn timers',cfg.radar.learn)
    I.SameLine()
    if I.Button('Save settings') then state.uiCommand='save' end
    if state.saveNotice then I.SameLine() I.TextDisabled('%s',state.saveNotice) end
    if r.limited then I.TextWrapped('Crowded area. Radar checks the nearest 96 NPCs and 40 NPC corpses.') end
    I.TextWrapped('%s','L marks learned timers. See Session > Alerts for samples. Set respawn to 0 to hide estimates.')
    require('panels').areas(state,cfg,selected(r),r.zone)
end
function M.classic(state,cfg)
    local n=D.push(cfg.ui)
    I.PushStyleVar(ImGuiStyleVar.ItemSpacing,8,7)
    M.draw(state,cfg)
    I.PopStyleVar(1)
    D.pop(n)
end
return M
