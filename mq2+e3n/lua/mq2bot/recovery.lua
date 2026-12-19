-- Only run this confirmation handler for a death observed while engaged.
local mq = require('mq')
local T = mq.TLO
local Camp=require('camp')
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

function M.arm(state,cfg,now)
    state.death={at=now,nextCheck=now,character=T.Me.Name(),server=T.EverQuest.Server()}
    if cfg.recovery.returnCamp and cfg.recovery.acceptRez and cfg.camp.enabled and Camp.check(cfg) then
        state.death.home=cfg.camp.point
    end
end

function M.cancel(state,reason)
    local d=state.death
    if not d then return end
    if d.travel then Camp.stop() end
    state.death=nil
    if reason then
        state.pauseReason=reason..'. Resume manually when ready.'
        state.addLog('info',state.pauseReason)
    end
end

local function returnAlive(state,cfg,d,now)
    if not cfg.recovery.returnCamp or not cfg.camp.enabled or d.home~=cfg.camp.point or not Camp.check(cfg) then
        return M.cancel(state,'Camp return canceled')
    end
    d.alive=d.alive or now
    if now-d.alive<2000 then return end
    if now-d.alive>90000 or T.Me.Combat() or T.Me.CombatState()=='COMBAT'
            or (tonumber(T.SpawnCount('npc xtarhater')()) or 0)>0 then
        return M.cancel(state,'Camp return interrupted')
    end
    d.travel=true
    local status,failed=Camp.returnHome(state,cfg,now)
    if failed or not status then return M.cancel(state,status or 'Back at camp') end
    state.pauseReason=status..' after resurrection. Hunting paused.'
end

function M.tick(state, cfg, now)
    local d = state.death
    if not d or not state.paused then return end
    if not cfg.recovery.acceptRez then
        if d.acceptedAt then M.cancel(state,'Recovery turned off') end
        return
    end
    if d.character ~= T.Me.Name() or d.server ~= T.EverQuest.Server()
            or now-d.at>1800000 then return M.cancel(state) end
    if d.alive and M.dead() then return M.cancel(state,'Death during camp return') end
    if now < d.nextCheck then return end
    d.nextCheck = now + 250
    local dead=M.dead()
    local wnd=T.Window('RespawnWnd')
    if wnd.Open() then d.options=true end
    if dead then d.wasDead=true end
    if d.acceptedAt and not dead then
        if not d.wasDead and now-d.acceptedAt<15000 then return end
        -- Some clients accept directly. If the options window appeared,
        -- require the explicit Resurrect row to rule out a bind respawn.
        if d.home and (d.selected or (d.wasDead and not d.options))
                and (d.alive or now-d.acceptedAt<=30000) then
            return returnAlive(state,cfg,d,now)
        end
        return M.cancel(state)
    end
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
