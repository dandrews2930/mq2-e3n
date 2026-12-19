-- A single, explicitly configured emergency action. Commands are constructed
-- from a fixed action type and validated names, never from arbitrary Lua.
local mq=require('mq')
local T=mq.TLO
local M={kinds={'Item','AA','Disc','Self spell','Pause'}}

local Actions=require('combat_actions')
M.validName=Actions.validName

function M.tick(state,cfg,now,peaceful)
    local e=cfg.emergency
    if not e.enabled then state.emergencyStatus='Off' return end
    local me=T.Me
    local hp=tonumber(me.PctHPs())
    if not hp or hp<=0 then return end
    if hp>e.hp then
        state.emergencyStatus=now<state.emergencyAt and 'Cooldown' or 'Ready'
        return
    end
    state.hold=state.hold or 'Low HP - holding pulls'
    if e.kind=='Pause' then return 'Low HP - emergency pause' end
    if now<state.emergencyAt then return end
    if state.transfer or me.Casting() or me.Moving() or me.Sitting() or (tonumber(T.Cursor.ID()) or 0)>0
        or T.Window('LootWnd').Open() or T.Window('ConfirmationDialogBox').Open() then
        state.emergencyStatus='Waiting for hands free'
        return
    end
    if now<state.emergencyCheck then return end
    state.emergencyCheck=now+750
    local cmd,reason=Actions.resolve(e)
    if not cmd then
        if state.emergencyStatus~=reason then state.addLog('warn','Emergency - '..reason) end
        state.emergencyStatus=reason
        return
    end
    state.emergencyAt=now+math.max(5,e.cooldown)*1000
    state.emergencyStatus='Requested '..e.name
    state.addLog('warn',('Emergency at %d%% HP - %s'):format(hp,state.emergencyStatus))
    state.actionLock=now+1250
    mq.cmd(cmd)
    if e.pause then return 'Emergency action requested - resume manually' end
    if peaceful then state.maintenance=true end
end

return M
