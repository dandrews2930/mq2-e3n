-- Read carried items on demand. Never click inventory slots or move items.
local mq = require('mq')
local T = mq.TLO
local M = {}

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
