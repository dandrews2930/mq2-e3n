-- Exact names are case-insensitive. Keep overrides the value/name filters,
-- but never inventory checks or the opt-in for no-drop items.
local M = {}

function M.trim(name)
    return (name or ''):match('^%s*(.-)%s*$')
end

function M.set(cfg, name, action)
    name = M.trim(name)
    if name == '' then return false end
    local key = name:lower()
    if action == 'Keep' or action == 'Ignore' then
        cfg.rules[key] = { name = name, action = action }
    elseif action == nil then
        cfg.rules[key] = nil
    else
        return false
    end
    return true
end

function M.action(cfg, name)
    local rule = cfg.rules[M.trim(name):lower()]
    return rule and rule.action
end

function M.decide(cfg, item)
    local rule = M.action(cfg, item.name)
    if rule == 'Ignore' then return false, 'Ignored' end
    if item.noDrop == nil then return false, 'Unknown trade status' end
    if item.noDrop and (not cfg.lootNoDrop or rule ~= 'Keep') then
        return false, 'No drop'
    end
    if rule == 'Keep' then return true, 'Keep' end
    if cfg.listedOnly then return false, 'Unlisted' end
    local filter = M.trim(cfg.filter):lower()
    if not item.name:lower():find(filter, 1, true) then return false, 'Name filter' end
    if item.value < math.max(0, tonumber(cfg.minValue) or 0) * 1000 then
        return false, 'Below minimum'
    end
    return true, 'Unlisted'
end

-- This is a session history, separate from the saved list.
function M.remember(state, name, result)
    local recent = state.lootRecent
    for i, entry in ipairs(recent) do
        if entry.name == name then
            table.remove(recent, i)
            break
        end
    end
    table.insert(recent, 1, {name = name, result = result})
    if #recent > 50 then table.remove(recent) end
end

return M
