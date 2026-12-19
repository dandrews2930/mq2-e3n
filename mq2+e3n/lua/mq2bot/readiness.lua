-- Hold new engagements during recovery. Never suppress defense against an add.
local mq=require('mq')
local T=mq.TLO
local Groups=require('roster')
local M={}
local resources={'hp','mana','endurance'}
local labels={hp='HP',mana='mana',endurance='endurance'}

local function vitals(me)
    return {
        hp=tonumber(me.PctHPs()),
        mana=(tonumber(me.MaxMana()) or 0)>0 and tonumber(me.PctMana()) or nil,
        endurance=(tonumber(me.MaxEndurance()) or 0)>0 and tonumber(me.PctEndurance()) or nil,
    }
end

-- A resource that dips below the low mark must reach its own resume
-- threshold. A second resource can independently join the same break.
local function recovery(state,r)
    if not r.enabled then
        if next(state.resting) then state.resting={} end
        return
    end
    local values=vitals(T.Me)
    local waiting={}
    for _,k in ipairs(resources) do
        local value,limit,goal=values[k],r[k],r[k..'Stop']
        if not value or limit<=0 or value>=goal then
            state.resting[k]=nil
        elseif value<=limit then
            state.resting[k]=true
        end
        if state.resting[k] then
            waiting[#waiting+1]=('%s %d/%d%%'):format(labels[k],value,goal)
        end
    end
    if #waiting>0 then return 'Recovering '..table.concat(waiting,', ') end
end

local function clean(name)
    return (name or ''):lower():match('^%s*(.-)%s*$')
end

local function group(cfg)
    local g=cfg.ready
    if not g.enabled then return end
    local self=clean(T.Me.Name())
    local party={[self]=T.Me}
    local count=1
    local tank,healer=clean(g.tank),clean(g.healer)
    local healers={CLR=true,DRU=true,SHM=true}
    local autoHealer,autoTank
    for i=1,math.min(5,tonumber(T.Group.Members()) or 0) do
        local member=T.Group.Member(i)
        local name=clean(member.Name())
        if name~='' and member.MainTank() then autoTank=name end
        if name~='' and not member.OtherZone() and (tonumber(member.ID()) or 0)>0
                and not member.Dead() and (tonumber(member.PctHPs()) or 0)>0 then
            party[name]=member
            count=count+1
            if not autoHealer and healers[member.Class.ShortName()] then autoHealer=name end
        end
    end
    if count<g.minimum then return ('Group ready %d/%d'):format(count,g.minimum) end
    if g.roster then
        local saved=Groups.current(cfg)
        if not saved then return 'Select a roster on Bots' end
        for _,name in ipairs(saved.members) do
            if not party[clean(name)] then return 'Waiting for '..name end
        end
    end
    if tank=='' then tank=autoTank or self end
    if healer=='' then
        healer=autoHealer or (healers[T.Me.Class.ShortName()] and self or '')
    end
    if g.hp>0 then
        local unit=party[tank]
        if not unit then return 'Waiting for tank '..tank end
        local hp=tonumber(unit.PctHPs())
        if not hp or hp<g.hp then return ('Tank %s HP %s/%d%%'):format(tank,hp or '?',g.hp) end
    end
    if g.mana>0 then
        if healer=='' then return 'Waiting for a healer' end
        local unit=party[healer]
        if not unit then return 'Waiting for healer '..healer end
        local mana=(tonumber(unit.MaxMana()) or 0)>0 and tonumber(unit.PctMana()) or nil
        if not mana or mana<g.mana then return ('Healer %s mana %s/%d%%'):format(healer,mana or '?',g.mana) end
    end
end

local function stand(state, now)
    if not state.sat then return end
    if not T.Me.Sitting() then
        if now>=(state.seatAt or 0)+500 then state.sat=nil end
        return
    end
    if now>=(state.standAt or 0) then
        mq.cmd('/stand')
        state.standAt=now+1000
    end
    return true
end

function M.stop(state)
    if state.sat and T.EverQuest.GameState()=='INGAME' and not T.Me.Zoning()
            and not T.Me.Dead() and not T.Me.Hovering() then stand(state,mq.gettime()) end
    state.resting,state.sat,state.hold,state.recovering,state.atLimit={},nil,nil,nil,false
    state.standAt,state.checkParty,state.groupHold=0,0,nil
end

function M.tick(state,cfg,now,peaceful)
    state.atLimit=cfg.combat.pullLimit>0 and state.addCount>=cfg.combat.pullLimit
    state.recovering=recovery(state,cfg.rest)
    if not cfg.ready.enabled then
        state.groupHold,state.checkParty=nil,0
    elseif now>=state.checkParty then
        state.groupHold=group(cfg)
        state.checkParty=now+350
    end
    state.hold=state.recovering or state.groupHold
    if state.atLimit then state.hold=('Pull limit %d/%d'):format(state.addCount,cfg.combat.pullLimit) end
    local needSeat=state.recovering and cfg.rest.sit and peaceful and cfg.combat.enabled
    if not needSeat or T.Me.Moving() or (tonumber(T.Target.ID()) or 0)>0 or state.lootBusy then
        if stand(state,now) and peaceful then state.hold=state.hold or 'Standing up' end
    end
end

-- Only sit after loot, camp return and high-priority work have settled.
function M.wait(state,cfg,now)
    if not state.hold then return false end
    state.modules.combat.status=state.hold
    local me=T.Me
    if state.recovering and cfg.rest.sit and state.quiet and not state.maintenance
            and not state.lootBusy and not me.Sitting() and me.Standing()
            and (tonumber(me.Mount.ID()) or 0)==0 and now>=(state.seatAt or -2000)+2000 then
        state.sat,state.seatAt=true,now
        mq.cmd('/sit')
    end
    return true
end

return M
