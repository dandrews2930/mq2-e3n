-- Immediate-mode drawing helpers. Coordinates are in screen pixels. No fonts,
-- textures or globals shared with other MacroQuest scripts are modified.
local I=require('window_ui')
local ImVec2=I.vector
local D={names={'Midnight Gold','Arcane Purple','Emerald','Bloodstone'}}
local palettes={
    ['Midnight Gold']={gold=0xeec784,rim=0x806b48,sel=0x292e31,sky={0x101c39,0x306080,0x86adb3,0x263e56}},
    ['Arcane Purple']={gold=0xcda5ff,rim=0x795896,sel=0x30263f,sky={0x171336,0x54447d,0xb195c6,0x352c54}},
    Emerald={gold=0x73e7be,rim=0x397f71,sel=0x153632,sky={0x081e34,0x146160,0x88c3ac,0x214049}},
    Bloodstone={gold=0xff9683,rim=0x95544c,sel=0x3b2529,sky={0x21132e,0x7c3e55,0xe29982,0x432b42}},
}
D.bg,D.rail,D.panel,D.line,D.hover=0x091019,0x101720,0x141d26,0x30404d,0x223240
D.ink,D.muted,D.green,D.red,D.blue,D.amber=0xf4efe7,0xa9b9ca,0x69dfb3,0xf07680,0x75b5ff,0xe6b66c
local floor,min,max=math.floor,math.min,math.max
local function fontPixels(size)
    size=size or 14
    -- A little extra height keeps small labels legible on the in-game atlas.
    return max(8/I.scale,size+(size<=12 and 1 or size<=24 and 2 or 0))
end
local colors={}
-- ImDrawList colors are ABGR. Cache the byte swap for the small fixed palette.
function D.color(rgb,alpha)
    local c=colors[rgb]
    if not c then
        c=rgb%256*65536+floor(rgb/256)%256*256+floor(rgb/65536)
        colors[rgb]=c
    end
    return c+floor((alpha or 255)*I.alpha+.5)*16777216
end
local col=D.color
function D.choose(ui)
    local p=palettes[ui.theme] or palettes[D.names[1]]
    D.gold,D.rim,D.sel,D.sky=p.gold,p.rim,p.sel,p.sky
    D.time=ui.motion and I.GetTime() or 0
    D.pulse=ui.motion and (0.5+0.5*math.sin(D.time*3.4)) or 0.5
end
function D.push(ui)
    D.choose(ui)
    local count=0
    local function tint(key,rgb,a)
        if ImGuiCol[key]==nil then return end
        I.PushStyleColor(ImGuiCol[key],floor(rgb/65536)/255,floor(rgb/256)%256/255,rgb%256/255,a or 1)
        count=count+1
    end
    tint('WindowBg',D.bg) tint('ChildBg',D.bg) tint('PopupBg',D.rail)
    tint('TitleBg',D.rail) tint('TitleBgActive',D.rail) tint('TitleBgCollapsed',D.bg)
    tint('Border',D.line) tint('Text',D.ink) tint('TextDisabled',D.muted)
    tint('FrameBg',0x1a2835) tint('FrameBgHovered',D.hover) tint('FrameBgActive',D.sel)
    tint('Button',0x233341) tint('ButtonHovered',D.rim) tint('ButtonActive',D.sel)
    tint('Header',D.sel) tint('HeaderHovered',D.hover) tint('HeaderActive',D.rim)
    tint('CheckMark',D.gold) tint('SliderGrab',D.gold) tint('SliderGrabActive',D.ink)
    tint('Separator',D.line) tint('SeparatorHovered',D.rim) tint('SeparatorActive',D.gold)
    tint('ScrollbarBg',D.bg) tint('ScrollbarGrab',D.line)
    tint('ScrollbarGrabHovered',D.rim) tint('ScrollbarGrabActive',D.gold)
    tint('TableHeaderBg',D.hover) tint('TableRowBgAlt',D.panel,0.58)
    tint('ResizeGrip',D.rim,0.55) tint('ResizeGripHovered',D.gold) tint('PlotHistogram',D.gold)
    I.PushStyleVar(ImGuiStyleVar.WindowPadding,0,0)
    I.PushStyleVar(ImGuiStyleVar.FramePadding,8,5)
    I.PushStyleVar(ImGuiStyleVar.WindowRounding,7)
    I.PushStyleVar(ImGuiStyleVar.FrameRounding,4)
    I.PushStyleVar(ImGuiStyleVar.GrabRounding,3)
    I.PushStyleVar(ImGuiStyleVar.ItemSpacing,0,0)
    return count
end
function D.pop(n)
    I.PopStyleVar(6)
    I.PopStyleColor(n)
    D.dl,D.font=nil,nil
end
function D.canvas()
    D.dl,D.font,D.base=I.GetWindowDrawList(),I.GetFont(),I.GetFontSize()
    local x,y=I.GetCursorScreenPos()
    local w,h=I.GetContentRegionAvail()
    return x,y,floor(w),floor(h)
end
function D.box(x,y,w,h,c,r,a)
    if w>0 and h>0 then D.dl:AddRectFilled(ImVec2(x,y),ImVec2(x+w,y+h),col(c,a),(r or 0)*I.scale) end
end
function D.border(x,y,w,h,c,r,a)
    D.dl:AddRect(ImVec2(x,y),ImVec2(x+w,y+h),col(c,a),(r or 0)*I.scale)
end
function D.lineTo(x,y,u,v,c,t,a)
    D.dl:AddLine(ImVec2(x,y),ImVec2(u,v),col(c,a),max(1,(t or 1)*I.scale))
end
function D.dot(x,y,r,c,a)
    D.dl:AddCircleFilled(ImVec2(x,y),r*I.scale,col(c,a),12)
end
function D.diamond(x,y,r,c)
    D.dl:AddQuadFilled(ImVec2(x,y-r),ImVec2(x+r,y),ImVec2(x,y+r),ImVec2(x-r,y),col(c))
end
function D.glow(x,y,c)
    D.dot(x,y,10,c,10+D.pulse*15)
    D.dot(x,y,6,c,25+D.pulse*30)
    D.dot(x,y,3.5,c,170+D.pulse*85)
end
function D.width(s,size)
    local w=I.CalcTextSize(s)
    return w*fontPixels(size)/D.base
end
function D.text(x,y,s,c,size,w,align)
    s=tostring(s or '')
    if s=='' or (w and w<4) then return end
    size=size or 14
    if w then
        local n=D.width(s,size)
        if n>w then
            local l,h=0,#s
            while l<h do
                local m=floor((l+h+1)/2)
                if D.width(s:sub(1,m)..'...',size)<=w then l=m else h=m-1 end
            end
            -- Avoid splitting the final UTF-8 character.
            while l>0 and (s:byte(l+1) or 0)>=128 and (s:byte(l+1) or 0)<192 do l=l-1 end
            s=s:sub(1,l)..'...'
            n=D.width(s,size)
            if n>w then return end
        end
        if align=='right' then x=x+w-n elseif align=='center' then x=x+(w-n)/2 end
    end
    size=fontPixels(size)
    D.dl:AddText(D.font,size*I.scale,ImVec2(floor(x),floor(y-size/2)),col(c or D.ink),s)
end
function D.hit(id,x,y,w,h,tip)
    I.SetCursorScreenPos(x,y)
    local pressed=I.InvisibleButton('##mk_'..id,ImVec2(w,h))
    local over=I.IsItemHovered()
    if over and tip then I.SetTooltip('%s',tip) end
    return pressed,over
end
function D.finish(x,y,w,h)
    I.SetCursorScreenPos(x,y)
    I.Dummy(ImVec2(w,h))
end

-- Outlined pictograms in a 16 by 16 design grid.
local paths={
    ['Boss Farm']={{1,4,5,8,8,2,11,8,15,4,13,13,3,13,1,4},{3,10,13,10},{5,15,11,15}},
    Overview={{1,1,7,1,7,7,1,7,1,1},{10,1,15,1,15,7,10,7,10,1},{1,10,7,10,7,15,1,15,1,10},{10,10,15,10,15,15,10,15,10,10}},
    Combat={{2,1,5,2,13,11,11,13,2,5,2,1},{10,14,14,10},{12,12,15,15},{1,15,6,10},{2,10,6,14},{9,5,12,2,15,1,14,5,11,8}},
    Rotation={{1,1,1,6,6,6},{1,6,5,2,10,2,14,6},{15,15,15,10,10,10},{15,10,11,14,6,14,2,10},{6,8,8,6,10,8,8,10,6,8}},
    Readiness={{8,1,14,4,13,11,8,15,3,11,2,4,8,1},{5,8,7,10,11,6}},
    Mobs={{8,0,8,5},{8,11,8,16},{0,8,5,8},{11,8,16,8}},
    Camp={{1,14,10,1},{6,1,15,14,1,14},{5,14,8,9,11,14}},
    Radar={{8,8,14,2},{7,8,8,9,9,8}},
    Navigation={{5,11,7,7,11,5,9,9,5,11}},
    Looting={{1,7,2,3,14,3,15,7,15,14,1,14,1,7,15,7},{6,7,6,10,10,10,10,7},{5,3,5,7},{11,3,11,7}},
    Inventory={{3,15,2,7,4,4,12,4,14,7,13,15,3,15},{5,4,6,1,10,1,11,4},{5,14,5,9,11,9,11,14},{6,7,10,7}},
    Bots={{1,14,2,10,5,9,8,9,11,11,11,14},{11,3,13,4,13,7,11,8},{12,9,15,11,15,14}},
    Buffs={{6,1,8,6,13,8,8,10,6,15,4,10,0,8,4,6,6,1},{13,0,13,5},{11,3,15,3},{12,13,16,13},{14,11,14,15}},
    Session={{1,14,15,14},{4,11,4,6},{8,11,8,2},{12,11,12,4}},
    Settings={{1,4,4,4},{8,4,15,4},{1,8,9,8},{13,8,15,8},{1,12,4,12},{8,12,15,12}},
    Update={{8,1,8,11},{4,7,8,11,12,7},{2,10,2,14,14,14,14,10}},
    HUD={{1,2,15,2,15,14,1,14,1,2},{4,5,8,5,8,9,4,9,4,5},{10,11,12,11}},
    Corner={{1,1,15,1,15,15,1,15,1,1},{8,3,13,3,13,8,8,8,8,3},{3,13,6,10}},
    Expand={{1,6,1,1,6,1},{10,1,15,1,15,6},{15,10,15,15,10,15},{6,15,1,15,1,10}},
    Pause={{6,3,6,13},{10,3,10,13}},Stop={{3,3,13,3,13,13,3,13,3,3}},
    Start={{4,2,13,8,4,14,4,2}},close={{3,3,13,13},{3,13,13,3}},
    left={{10,3,5,8,10,13}},right={{6,3,11,8,6,13}},
    pin={{3,6,4,3,8,1,12,3,13,6,12,9,8,15,4,9,3,6}},clock={{8,4,8,8,11,10}},
    shield={{8,1,14,4,13,11,8,15,3,11,2,4,8,1},{8,4,8,12},{4,7,12,7}},
    wolf={{0,1,5,4,8,3,11,4,16,1,13,10,8,15,3,10,0,1},{4,7,7,8},{9,8,12,7},{6,10,10,10,8,12,6,10}},
    gem={{1,6,5,2,11,2,15,6,8,15,1,6,15,6},{5,2,8,6,11,2},{5,6,8,15,11,6}},
    Spell={{1,5,8,1,15,5,12,14,10,6,6,6,4,14,1,5},{1,5,15,5}},
    AA={{8,15,3,13,1,9,2,6,5,8,6,4,10,1,11,6,14,5,15,10,13,13,8,15,6,12,9,8,11,12,8,15}},
    Disc={{8,1,14,4,15,10,11,14,5,14,1,10,2,4,8,1},{8,4,11,8,8,12,5,8,8,4}},
    crest={{8,0,15,3,14,11,8,17,2,11,1,3,8,0},{8,2,13,4,12,10,8,14,4,10,3,4,8,2},{5,10,5,5,8,9,11,5,11,10}},
    badge={{8,0,15,4,15,11,8,17,1,11,1,4,8,0}},
    coin={{5,1,8,3,11,1,10,5,6,5,5,1},{6,5,3,9,4,13,8,15,12,13,13,9,10,5}},
}
paths.Resume,paths.Skill,paths.Item=paths.Start,paths.shield,paths.gem
function D.icon(key,x,y,size,c)
    if key=='Raid Timers' then key='clock' end
    local s=size/16
    local l,t=x-size/2,y-size/2
    for _,points in ipairs(paths[key] or paths.gem) do
        for i=1,#points-2,2 do
            D.lineTo(l+s*points[i],t+s*points[i+1],l+s*points[i+2],t+s*points[i+3],c,
                key=='Pause' and 2 or min(1.7,max(1.1,s)))
        end
    end
    local function ring(a,b,r)
        D.dl:AddCircle(ImVec2(l+s*a,t+s*b),s*r*I.scale,col(c),18,1.2)
    end
    if key=='Mobs' then ring(8,8,5.5) D.dot(x,y,1.3,c)
    elseif key=='Radar' then ring(8,8,7) ring(8,8,3.8) D.dot(x-2,y+4,1.4,c)
    elseif key=='Navigation' or key=='clock' then ring(8,8,7)
    elseif key=='Bots' then ring(6.5,5,3)
    elseif key=='pin' then ring(8,6,2)
    elseif key=='Settings' then ring(6,4,1.8) ring(11,8,1.8) ring(6,12,1.8) end
end
function D.jewel(key,x,y,size,c)
    D.box(x,y,size,size,0x070c14,4)
    D.box(x,y,size,size,c,4,58)
    D.diamond(x+size/2,y+size/2,size*.49,c==D.red and 0x842440 or 0x182436)
    D.dot(x+size/2,y+size/2,size*.41,c,80)
    D.border(x,y,size,size,c,4,115)
    D.icon(key,x+size/2,y+size/2,size*.68,c)
end
return D
