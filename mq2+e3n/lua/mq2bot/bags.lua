-- Read carried items on demand. Never click inventory slots or move items.
local mq = require('mq')
local T = mq.TLO
local M = {}

-- EQ's inventory screen and each carried bag can open independently.
-- Reading window visibility never opens a container or examines its contents.
local function visible(name)
    local win=T.Window(name)
    local value=win and win.Open and win.Open()
    return value==true or value==1
end

local function windowsOpen()
    if visible('InventoryWindow') then return true end
    local slots=tonumber(T.Me.NumBagSlots()) or 10
    for i=1,slots do
        if visible('pack'..i) then return true end
    end
    return false
end

-- Keep the requested layout separate from temporary inventory visibility.
-- A short release delay covers opening several bags or swapping between them.
function M.observe(state,cfg,inGame,now)
    if not inGame or not cfg.ui.inventoryCorner or (not state.uiOpen and not state.bagsUntil) then
        state.bagsUntil,state.bagsOverride,state.autoCorner=nil,nil,nil
        return
    end
    local ok,open=pcall(windowsOpen)
    if ok and open then state.bagsUntil=now+150 end
    if not state.bagsUntil or now>=state.bagsUntil then
        state.bagsUntil,state.bagsOverride,state.autoCorner=nil,nil,nil
    else
        state.autoCorner=not state.bagsOverride
    end
end

function M.corner(state,ui)
    return ui.corner or state.autoCorner==true
end

-- A manual Expand wins until the last EQ inventory window closes.
function M.toggleCorner(state,ui,full)
    ui.corner=not full and not M.corner(state,ui)
    if state.bagsUntil then state.bagsOverride,state.autoCorner=true,nil end
end

local function append(result, item, location)
    if (tonumber(item.ID()) or 0) <= 0 then return end
    local name = item.Name()
    if not name or name == '' then return end
    local qty = math.max(1, tonumber(item.Stack()) or 1)
    local value = qty * (tonumber(item.Value()) or 0) / 1000
    result.value = result.value + value
    result.rows[#result.rows+1] = {location=location, name=name, qty=qty, value=value,
        noDrop=item.NoDrop()==true, lore=item.Lore()==true}
end

function M.scan(state)
    state.bags = nil
    if T.EverQuest.GameState() ~= 'INGAME' or T.Me.Zoning() then return end
    local result = {at=os.date('%H:%M:%S'), rows={}, value=0, owner=T.Me.Name(), server=T.EverQuest.Server()}
    local n = tonumber(T.Me.NumBagSlots()) or 10
    for i=1,n do
        local pack = T.InvSlot('pack' .. i).Item
        local size = tonumber(pack.Container()) or 0
        if size > 0 then
            for j=1,size do append(result, pack.Item(j), i .. '/' .. j) end
        else
            append(result, pack, tostring(i))
        end
    end
    state.bags = result
end

return M
