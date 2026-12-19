-- Moonlit Keep window shell. The same controller and editors serve both layouts.
local I=require('window_ui')
local ImVec2=I.vector
local D=require('moon_skin')
local View=require('moon_view')
local Update=require('update')
local Bags=require('bags')
local M={}
local page='Overview'
local pages={
    {'Overview'}, {'Combat','Battle'}, {'Rotation'}, {'Readiness'}, {'Mobs'},
    {'Camp','World'}, {'Radar'}, {'Navigation'}, {'Looting'}, {'Inventory'},
    {'Bots','Party'}, {'Bot Auto'}, {'Raid Timers'}, {'Boss Farm'}, {'Buffs'}, {'Session','System'}, {'Settings'},
}
function M.reset()
    page='Overview'
    View.reset()
end
function M.bots() page='Bots' end
function M.farm() page='Boss Farm' end
function M.timers() page='Raid Timers' end
function M.session() page='Session' end
function M.openRadar(state,cfg)
    if not M.supported() then
        state.addLog('warn','Radar requires the ImGui drawing API.')
        return
    end
    page,state.uiOpen,cfg.ui.classic='Radar',true,false
end
function M.supported()
    return I.GetWindowDrawList and I.GetFont and I.GetFontSize and I.GetTime
        and I.SetCursorScreenPos and I.InvisibleButton and ImGuiCol and ImGuiStyleVar and I.BeginChild
end
function M.appearance(ui)
    I.SeparatorText('Appearance')
    I.controls(ui)
    if not M.supported() then
        I.TextWrapped('Using Classic. Moonlit Keep needs the ImGui drawing API.')
        return
    end
    ui.classic=I.Checkbox('Classic tabbed interface',ui.classic)
    if ui.classic then return end
    I.SetNextItemWidth(196)
    if I.BeginCombo('Theme',ui.theme) then
        for _,name in ipairs(D.names) do
            if I.Selectable(name,ui.theme==name) then ui.theme=name end
        end
        I.EndCombo()
    end
    I.SetNextItemWidth(196)
    if I.BeginCombo('Dashboard view',ui.focus) then
        for _,name in ipairs({'Auto','Main','Loot alt'}) do
            if I.Selectable(name,ui.focus==name) then ui.focus=name end
        end
        I.EndCombo()
    end
    I.TextWrapped('Auto shows the corpse sweep when Looting is enabled and Combat is off. These views only change the display.')
    ui.landscape=I.Checkbox('Show the Moonlit Keep landscape',ui.landscape)
    ui.motion=I.Checkbox('Animate status lights and resource bars',ui.motion)
    ui.collapsed=I.Checkbox('Use a narrow sidebar',ui.collapsed)
    ui.hud=I.Checkbox('Compact HUD',ui.hud)
end

local function button(label,icon,x,y,w,primary,tip)
    local small=I.scale<.6
    local height=small and 40 or 30
    local cy=y+15
    y=cy-height/2
    local press,over=D.hit('btn_'..icon,x,y,w,height,tip)
    local c=primary and D.gold or D.ink
    if over then c=icon=='Stop' and D.red or D.gold end
    D.box(x,y,w,height,over and D.hover or primary and D.sel or D.panel,5)
    D.border(x,y,w,height,over and c or primary and D.rim or D.line,5)
    if small and label~='' then
        D.text(x+2,cy,label,c,math.ceil(9/I.scale)-2,w-4,'center')
    else
        D.icon(icon,x+(label=='' and w/2 or 17),cy,small and 20 or 15,c)
        D.text(x+29,cy,label,c,14,w-36,'center')
    end
    return press
end
local function header(state,cfg)
    local x,y,w=D.canvas()
    local cy=y+28
    D.box(x,y,w,56,D.rail)
    D.lineTo(x,y+55,x+w,y+55,D.rim)
    D.icon('crest',x+31,cy-1,33,D.gold)
    D.text(x+57,cy,'MQ2BOT',D.gold,21,106)
    if D.hit('home',x+8,y+4,154,48,'Moonlit Keep  /  Open Overview') then page='Overview' end
    local alt=View.alt(cfg)
    local bx=x+171
    D.box(bx,y+12,126,32,D.bg,5)
    D.border(bx,y+12,126,32,D.line,5)
    for j,label in ipairs({'Main','Loot alt'}) do
        local on=j==2 and alt or j==1 and not alt
        local px=bx+(j==1 and 4 or 55)
        local bw=j==1 and 49 or 67
        local clicked,over=D.hit('view_'..j,px,y+15,bw,26,'Show '..label..' on Overview. Automation stays unchanged.')
        if clicked then cfg.ui.focus=label page='Overview' end
        if on or over then D.box(px,y+15,bw,26,on and D.sel or D.hover,4) end
        if on then D.border(px,y+15,bw,26,D.rim,4) end
        D.text(px,cy,label,on and D.gold or D.muted,13,bw,'center')
    end
    local corner=Bags.corner(state,cfg.ui)
    local label=corner and 'Expand' or 'Corner'
    local tip=corner and 'Restore normal size and position  /  /mq2bot full' or 'Shrink this tab into a screen corner  /  /mq2bot corner'
    if button(label,label,bx+138,y+13,99,corner,tip) then
        Bags.toggleCorner(state,cfg.ui)
    end
    local right=x+w-14
    if state.engaged then
        if button('','Stop',right-36,y+13,36,false,'Stop all active modules') then state.uiCommand='stop' end
        right=right-44
    end
    local action=state.engaged and (state.paused and 'Resume' or 'Pause') or 'Start'
    if button(action,action,right-92,y+13,92,true) then state.uiCommand=state.engaged and 'pause' or 'start' end
    right=right-100
    if button('HUD','HUD',right-72,y+13,72,cfg.ui.hud,'Toggle the movable compact HUD') then cfg.ui.hud=not cfg.ui.hud end
    right=right-80
    if button(Update.busy and 'Cancel' or 'Update','Update',right-94,y+13,94,false,Update.busy and 'Cancel update' or 'Check GitHub for updates') then
        state.uiCommand=Update.busy and 'cancelupdate' or 'update'
    end
    local status,color=View.status(state,cfg)
    local sw=math.min(D.width(status,14)+1,right-126-(bx+254))
    if sw>28 then
        D.glow(right-125-sw,cy,color)
        D.text(right-112-sw,cy,status,color,14,sw)
    else
        local cx=(bx+237+right-94)/2
        D.glow(cx,cy,color)
        D.hit('compact_status',cx-9,cy-10,18,20,status)
    end
    D.finish(x,y,w,56)
end
local function sidebar(cfg,narrow)
    local x,y,w,h=D.canvas()
    local row=math.max(27,math.min(32,math.floor((h-156)/#pages)))
    local top=y+12
    for _,entry in ipairs(pages) do
        local label,section=entry[1],entry[2]
        if section then
            local cut=x+12
            if not narrow then
                D.text(cut+4,top+15,section:upper(),D.muted,11)
                cut=cut+D.width(section:upper(),11)+14
            end
            D.lineTo(cut,top+15,x+w-15,top+15,D.line)
            top=top+26
        end
        local click,over=D.hit('nav_'..label,x+8,top,w-16,row,narrow and label or nil)
        if click then page=label end
        local on=page==label
        if on or over then D.box(x+8,top,w-16,row,on and D.sel or D.hover,4) end
        if on then D.box(x+8,top+1,2,row-2,D.gold,1) end
        D.icon(label,narrow and x+w/2 or x+27,top+row/2,15,on and D.gold or D.muted)
        if not narrow then
            D.text(x+45,top+row/2,label,on and D.gold or D.ink,14,w-64)
            if on then D.diamond(x+w-20,top+row/2,3.4,D.gold) end
        end
        top=top+row
    end
    if D.hit('collapse',x+8,top+3,w-16,30,narrow and 'Expand sidebar' or 'Collapse sidebar') then
        cfg.ui.collapsed=not cfg.ui.collapsed
    end
    D.icon(narrow and 'right' or 'left',narrow and x+w/2 or x+27,top+18,14,D.muted)
    if not narrow then D.text(x+45,top+18,'Collapse',D.muted,13) end
    D.finish(x,y,w,top-y+39)
end
local function panelTitle(state,cfg)
    local x,y,w=D.canvas()
    D.icon(page,x+13,y+17,22,D.gold)
    D.text(x+37,y+17,page=='Radar' and 'Camp radar' or page,D.ink,23,w-210)
    if page=='Radar' then
        if button('Camp','Camp',x+w-93,y+1,93,false,'Open camp settings') then page='Camp' end
        if button('Mobs','Mobs',x+w-191,y+1,90,false,'Open mob filters') then page='Mobs' end
    end
    local note=({['Boss Farm']=state.farm and state.farm.note or (cfg.farm.enabled and 'Ready' or 'Disabled'),
        Combat=state.modules.combat.status,Navigation=state.modules.nav.status,Looting=state.modules.loot.status,
        Rotation=state.rotationStatus,Bots=state.groupStatus,Buffs=state.modules.buffs.status,
        ['Bot Auto']=state.botAutoStatus})[page]
    if note then D.text(x+w*.41,y+17,note,D.muted,13,w*.59,'right') end
    D.lineTo(x,y+38,x+w,y+38,D.line)
    D.lineTo(x,y+38,x+92,y+38,D.gold)
    D.finish(x,y,w,45)
    if page=='Combat' or page=='Bots' then
        cfg.combat.useBots=I.Checkbox('Use EQEmu bots',cfg.combat.useBots)
    elseif page=='Navigation' then
        cfg.nav.useWarp=I.Checkbox('Use MQ2RWarp',cfg.nav.useWarp)
    end
    if page=='Combat' or page=='Navigation' then
        I.SameLine()
        if I.Button('Save settings') then state.uiCommand='save' end
        if state.saveNotice then I.SameLine() I.TextDisabled('%s',state.saveNotice) end
    end
end
local function main(state,cfg,panels,filter)
    header(state,cfg)
    local msg=Update.busy and Update.status or state.pauseReason or (state.saveFailed and state.saveNotice)
        or (state.watch and state.watch.untilMs and require('mq').gettime()<state.watch.untilMs and state.watch.notice)
        or state.hold or Update.status
    if msg then
        local x,y,w=D.canvas()
        D.box(x,y,w,27,D.sel)
        D.text(x+17,y+13,msg,D.gold,13,w-34)
        if D.hit('notice',x,y,w,27,msg) and not Update.busy and msg==Update.status then Update.status=nil end
    end
    local x,y,w,h=D.canvas()
    local slim=cfg.ui.collapsed or w<875
    local side=slim and 68 or 166
    h=math.max(95,h-35)
    I.PushStyleColor(ImGuiCol.ChildBg,16/255,23/255,32/255,1)
    if I.BeginChild('##mk_sidebar',ImVec2(side,h),false) then sidebar(cfg,slim) end
    I.EndChild()
    I.PopStyleColor()
    I.SetCursorScreenPos(x+side+1,y)
    local current=page
    local detail=current~='Overview'
    if detail then
        I.PushStyleVar(ImGuiStyleVar.WindowPadding,16,12)
        I.PushStyleVar(ImGuiStyleVar.ItemSpacing,8,7)
    end
    if I.BeginChild('##mk_body_'..current,ImVec2(w-side-1,h),detail) then
        if detail then
            panelTitle(state,cfg)
            I.PushItemWidth(math.min(320,math.floor(I.GetContentRegionAvail()*.49)))
            panels[current](state,cfg)
            I.PopItemWidth()
        else
            View.overview(state,cfg,function(label,item)
                page=label
                if item then filter(item) end
            end)
        end
    end
    I.EndChild()
    if detail then I.PopStyleVar(2) end
    I.SetCursorScreenPos(x,y+h)
    View.footer(state,cfg)
end
function M.draw(state,cfg,panels,filter)
    if not cfg.ui.hud and not state.uiOpen then return end
    local count=D.push(cfg.ui)
    if cfg.ui.hud then
        local open,visible=I.Begin('MQ2Bot  /  HUD###MQ2BotV1HUD',true,ImGuiWindowFlags.AlwaysAutoResize)
        if visible then View.hud(state,cfg,button) end
        I.End()
        cfg.ui.hud=open
    end
    if state.uiOpen then
        local flags=I.prepare(cfg.ui,false,state.autoCorner)
        local open,visible=I.Begin('MQ2Bot   /   Moonlit Keep   v'..Update.version..'###MQ2BotV1',true,ImGuiWindowFlags.NoScrollbar+flags)
        I.enter(visible)
        if visible then main(state,cfg,panels,filter) end
        I.leave()
        state.uiOpen=open
    end
    D.pop(count)
end
return M
