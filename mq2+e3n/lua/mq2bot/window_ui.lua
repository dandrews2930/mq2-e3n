-- Logical pixels for the main MQ2Bot window. This wrapper is local to the
-- script: the shared ImGui table, HUD, orders bar and other scripts stay intact.
local I=require('ImGui')
local mq=require('mq')
local M=setmetatable({scale=1,alpha=1},{__index=I})
local floor,min,max=math.floor,math.min,math.max
local sizes,active,drag={},nil,{}
local corners={'Top right','Top left','Bottom right','Bottom left'}
local minScale=40
local function clamp(n,lo,hi,default)
    return min(hi,max(lo,tonumber(n) or default))
end
function M.vector(x,y) return ImVec2(x*M.scale,y*M.scale) end
local function logical(x,y) return x/M.scale,(y or 0)/M.scale end
function M.GetCursorScreenPos() return logical(I.GetCursorScreenPos()) end
function M.GetContentRegionAvail() return logical(I.GetContentRegionAvail()) end
if I.GetMousePos then
    function M.GetMousePos() return logical(I.GetMousePos()) end
end
if I.SetCursorScreenPos then
    function M.SetCursorScreenPos(x,y) I.SetCursorScreenPos(x*M.scale,y*M.scale) end
end
function M.PushClipRect(x,y,u,v,intersect)
    I.PushClipRect(x*M.scale,y*M.scale,u*M.scale,v*M.scale,intersect)
end
function M.SameLine(x,...)
    if not x then return I.SameLine() end
    return I.SameLine(x*M.scale,...)
end
function M.SetNextItemWidth(w) I.SetNextItemWidth(w*M.scale) end
function M.PushItemWidth(w) I.PushItemWidth(w*M.scale) end
function M.TableSetupColumn(name,flags,w)
    if w then return I.TableSetupColumn(name,flags,w*M.scale) end
    return I.TableSetupColumn(name,flags)
end
function M.PushStyleVar(k,a,b)
    if b then I.PushStyleVar(k,a*M.scale,b*M.scale)
    else I.PushStyleVar(k,a*M.scale) end
end
function M.reset()
    sizes,drag={},{}
end

-- WorkPos is a screen coordinate. In windowed EQ the game can be offset
-- from the desktop origin, even when it is on the primary display.
local function workArea()
    if not I.SetNextWindowPos then return end
    local view=I.GetMainViewport and I.GetMainViewport()
    local pos=view and (view.WorkPos or view.Pos)
    local size=view and (view.WorkSize or view.Size)
    if not size and I.GetIO then size=I.GetIO().DisplaySize end
    if not size or size.x<=0 or size.y<=0 then return end
    return pos and pos.x or 0,pos and pos.y or 0,size.x,size.y
end
local function place(x,y,w,h,width,height,anchor,restore)
    local dx,dy=max(0,w-width),max(0,h-height)
    if anchor then
        local mx,my=min(10,dx/2),min(10,dy/2)
        x=x+(anchor:find('left',1,true) and mx or dx-mx)
        y=y+(anchor:find('Bottom',1,true) and dy-my or my)
    else
        x=clamp(restore and restore.x,x,x+dx,x+dx/2)
        y=clamp(restore and restore.y,y,y+dy,y+dy/2)
    end
    I.SetNextWindowPos(floor(x),floor(y),ImGuiCond.Always or 1)
end

-- Apply a size once when switching profiles or changing scale. Subsequent
-- frames leave the window free to resize via the usual corner grip.
function M.prepare(ui,classic,autoCorner)
    local normal=classic and 'classicSize' or 'moonSize'
    local corner=ui.corner==true or autoCorner==true
    local key=corner and (classic and 'classicCornerSize' or 'moonCornerSize') or normal
    local now=mq.gettime()
    local percent=corner and clamp(ui.cornerScale,minScale,75,50) or clamp(ui.scale,minScale,125,100)
    local scale=I.SetWindowFontScale and percent/100 or 1
    local last=sizes[normal]
    if not last or last.ui~=ui then
        last={ui=ui,hover=now}
        sizes[normal]=last
    end
    local x,y,w,h
    if corner or last.corner or last.reset then x,y,w,h=workArea() end
    local anchor=corner and (ui.cornerPosition or corners[1]) or nil
    local snap=corner and (anchor~=last.anchor or w~=last.w or h~=last.h or x~=last.x or y~=last.y)
    local switch=corner~=last.corner
    if last.scale~=scale or switch or last.reset or snap then
        local prev=not last.reset and ui[key]
        local width=prev and prev.w or (corner and 800 or classic and 720 or 1000)
        local height=prev and prev.h or (corner and 600 or classic and 720 or 746)
        width,height=floor(width*scale+.5),floor(height*scale+.5)
        local force=corner or last.reset or prev or scale~=1 or last.scale
        I.SetNextWindowSize(ImVec2(width,height),
            force and (ImGuiCond.Always or 1) or ImGuiCond.FirstUseEver)
        if x and (corner or last.corner or last.reset) then
            place(x,y,w,h,width,height,anchor,prev)
        end
        if switch and (corner or last.corner) and not (autoCorner or last.autoCorner) and I.SetNextWindowCollapsed then
            I.SetNextWindowCollapsed(false,ImGuiCond.Always or 1)
        end
        if switch then last.hover=now end
        last.corner,last.anchor,last.x,last.y,last.w,last.h=corner,anchor,x,y,w,h
        last.scale,last.reset=scale,nil
    end
    last.autoCorner=autoCorner
    if I.SetNextWindowSizeConstraints then
        I.SetNextWindowSizeConstraints(ImVec2((classic and 480 or 760)*scale,(classic and 320 or 400)*scale),ImVec2(4096,4096))
    end
    active={ui=ui,key=key,last=last,styles=0}
    M.scale=scale
    local opacity=clamp(ui.opacity,30,100,100)
    if ui.fade and I.IsWindowHovered then
        local fade=clamp((now-last.hover-600)/300,0,1,0)
        opacity=opacity+(min(opacity,clamp(ui.idleOpacity,20,95,65))-opacity)*fade
    end
    M.alpha=floor(opacity+.5)/100
    local function push(k,...)
        if k==nil then return end
        I.PushStyleVar(k,...)
        active.styles=active.styles+1
    end
    if M.alpha<1 and ImGuiStyleVar then push(ImGuiStyleVar.Alpha,M.alpha) end
    if scale~=1 and ImGuiStyleVar then
        push(ImGuiStyleVar.FramePadding,(classic and 4 or 8)*scale,(classic and 3 or 5)*scale)
        push(ImGuiStyleVar.ScrollbarSize,max(9,14*scale))
        push(ImGuiStyleVar.ItemInnerSpacing,4*scale,4*scale)
        push(ImGuiStyleVar.CellPadding,4*scale,2*scale)
        if classic then
            push(ImGuiStyleVar.WindowPadding,8*scale,8*scale)
            push(ImGuiStyleVar.ItemSpacing,8*scale,4*scale)
        end
    end
    -- Keep ImGui's normal saved placement intact while using the same tab IDs.
    return corner and ImGuiWindowFlags and ImGuiWindowFlags.NoSavedSettings or 0
end
function M.enter(visible)
    if I.SetWindowFontScale then I.SetWindowFontScale(M.scale) end
    if not visible then return end
    if I.GetWindowSize then
        local w,h=I.GetWindowSize()
        if w and h and w>0 and h>0 then
            local prev=active.ui[active.key]
            if not prev or math.abs(prev.w*M.scale-w)>.55 or math.abs(prev.h*M.scale-h)>.55 then
                active.ui[active.key]={w=w/M.scale,h=h/M.scale}
            end
            if not active.last.corner and I.GetWindowPos then
                local size=active.ui[active.key]
                size.x,size.y=I.GetWindowPos()
            end
        end
    end
end
function M.leave()
    if I.IsWindowHovered and (I.IsWindowHovered(ImGuiHoveredFlags and ImGuiHoveredFlags.RootAndChildWindows or 3)
            or (I.IsAnyItemActive and I.IsAnyItemActive() and I.IsWindowFocused
                and I.IsWindowFocused(ImGuiFocusedFlags and ImGuiFocusedFlags.RootAndChildWindows or 3))) then
        active.last.hover=mq.gettime()
    end
    I.End()
    if active.styles>0 then I.PopStyleVar(active.styles) end
    active,M.scale,M.alpha=nil,1,1
end

local function scalePicker(ui,key,label,limit,buttons)
    M.SetNextItemWidth(196)
    local value,changed=I.SliderInt(label,drag[key] or ui[key],minScale,limit,'%d%%')
    if changed then drag[key]=clamp(value,minScale,limit,ui[key]) end
    if drag[key] and (not I.IsItemActive or not I.IsItemActive()) then ui[key],drag[key]=drag[key],nil end
    for _,n in ipairs(buttons) do
        I.SameLine()
        if I.SmallButton(n..'%') then ui[key],drag[key]=n,nil end
    end
end
function M.controls(ui)
    if I.SetWindowFontScale then
        scalePicker(ui,'scale','Window scale',125,{75,100})
        scalePicker(ui,'cornerScale','Corner scale',75,{40,50,60})
    end
    M.SetNextItemWidth(196)
    if I.BeginCombo('Corner position',ui.cornerPosition) then
        for _,name in ipairs(corners) do
            if I.Selectable(name,ui.cornerPosition==name) then ui.cornerPosition=name end
        end
        I.EndCombo()
    end
    ui.inventoryCorner=I.Checkbox('Use Corner when inventory or bags open',ui.inventoryCorner)
    if ui.inventoryCorner then
        I.TextWrapped('Your layout returns when inventory and all bags close. Click Expand or use /mq2bot full to restore it sooner.')
    end
    M.SetNextItemWidth(196)
    ui.opacity=clamp((I.SliderInt('Window opacity',ui.opacity,30,100,'%d%%')),30,100,100)
    ui.fade=I.Checkbox('Fade when mouse leaves',ui.fade)
    if ui.fade then
        M.SetNextItemWidth(196)
        ui.idleOpacity=clamp((I.SliderInt('Background opacity',ui.idleOpacity,20,95,'%d%%')),20,95,65)
        I.TextWrapped('Hover over the main window to restore its normal opacity.')
    end
    if I.SmallButton('Reset size and opacity') then
        ui.scale,ui.opacity,ui.idleOpacity,ui.fade,drag=100,100,65,false,{}
        ui.corner,ui.cornerScale,ui.cornerPosition=false,50,corners[1]
        ui.classicCornerSize,ui.moonCornerSize=nil,nil
        if active then active.last.reset=true end
    end
    I.TextDisabled('Drag a corner to resize. Save settings to keep these preferences.')
end
return M
