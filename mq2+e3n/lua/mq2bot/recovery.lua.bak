-- Only run this confirmation handler for a death observed while engaged.
local mq = require('mq')
local T = mq.TLO
local M = {}

function M.dead()
    return T.Me.Dead() or T.Me.Hovering() or T.Window('RespawnWnd').Open()
end

local function offer(text)
    text = (text or ''):lower():gsub('<[^>]*>', ' '):gsub('%s+', ' ')
    if text:find('sacrifice',1,true) or text:find('resurrection later',1,true)
            or text:find('loot',1,true) or text:find('delete',1,true) then return false end
    return text:find('wants to resurrect you',1,true)
        or text:find('is attempting to resurrect you',1,true)
        or text:find('offers to resurrect you',1,true)
        or text:find('you have been offered a resurrection',1,true)
        or (text:find('return you to your corpse',1,true) and text:find('experience',1,true)
            and (text:find('percent',1,true) or text:find('%',1,true)))
end

function M.tick(state, cfg, now)
    local d = state.death
    if not d or not state.paused or not cfg.recovery.acceptRez or now < d.nextCheck then return end
    d.nextCheck = now + 250
    if d.character ~= T.Me.Name() or d.server ~= T.EverQuest.Server() or now - d.at > 1800000 then return end
    local dialog = T.Window('ConfirmationDialogBox')
    if dialog.Open() then
        local msg = dialog.Child('CD_TextOutput').Text()
        if offer(msg) and d.clicked ~= msg then
            d.clicked, d.acceptedAt = msg, now
            mq.cmd('/nomodkey /notify ConfirmationDialogBox Yes_Button leftmouseup')
            state.addLog('info', 'Accepted resurrection offer. Hunting remains paused.')
        end
        return
    end
    d.clicked = nil
    if not d.acceptedAt or now - d.acceptedAt > 15000 or d.selected then return end
    local wnd = T.Window('RespawnWnd')
    if not wnd.Open() then return end
    local list = wnd.Child('RW_OptionsList')
    for i=1,tonumber(list.Items()) or 0 do
        local label = (list.List(i .. ',1')() or ''):lower()
        if label == 'resurrect' or label == 'resurrection' then
            if tonumber(list.SelectedIndex()) ~= i then
                if d.row ~= i then
                    d.row = i
                    mq.cmdf('/notify RespawnWnd RW_OptionsList listselect %d', i)
                end
            elseif wnd.Child('RW_SelectButton').Enabled() then
                d.selected = true
                mq.cmd('/notify RespawnWnd RW_SelectButton leftmouseup')
            end
            return
        end
    end
end

return M
