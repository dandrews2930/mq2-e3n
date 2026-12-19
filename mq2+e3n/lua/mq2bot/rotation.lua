-- Process one eligible entry at a time, always against the current NPC.
-- Cooldowns and per-spawn requests are runtime state, never profile data.
local mq=require('mq')
local T=mq.TLO
local Actions=require('combat_actions')
local M={kinds={'Spell','Skill','Disc','AA','Item'}}

function M.new()
    return {kind='Spell',slot=1,name='',enabled=true,when='Always',once=false,
        cooldown=3,targetMin=0,targetMax=100,hp=100,mana=0,endurance=0,adds=0}
end

function M.validSpell(spell)
    local kind=spell.TargetType()
    local beneficial=spell.Beneficial()
    if not kind or beneficial==nil then return false end
    if beneficial then return kind=='Self' or kind:find('^Group')~=nil end
    return kind~='Free Target' and kind~='Corpse' and kind~='Pet'
end

function M.store(r,entry,index)
    if index and not r.entries[index] then return false,'Select an entry to edit.' end
    if not index and #r.entries>=50 then return false,'The rotation is full (50 actions).' end
    local saved={}
    for k,v in pairs(entry) do saved[k]=v end
    if saved.targetMin>saved.targetMax then return false,'Increase maximum enemy HP.' end
    if saved.kind=='Spell' then
        local gem=T.Me.Gem(saved.slot)
        saved.name=gem.Name()
        if not saved.name then return false,'That gem is empty.' end
        if not M.validSpell(gem) then return false,'Choose an offensive, self or group spell.' end
    else
        saved.name=saved.name:match('^%s*(.-)%s*$')
        if not Actions.validName(saved.name) then return false,'Use an exact name without slash commands.' end
    end
    r.entries[index or #r.entries+1]=saved
    return true,(index and 'Updated ' or 'Added ')..saved.name..'. Save settings to keep your rotation.'
end

function M.swap(r,i,j)
    if not r.entries[i] or not r.entries[j] then return false end
    r.entries[i],r.entries[j]=r.entries[j],r.entries[i]
    return true
end

local empty={}
function M.entries(r,state)
    if not r.auto then return r.entries end
    local p=state.autoPlan
    return p and p.config==r and p.entries or empty
end

function M.hasActions(r,state)
    for _,entry in ipairs(M.entries(r,state)) do
        local canOpen=not r.auto or not r.ranged or (entry.kind~='Skill' and entry.role~='guard'
            and entry.role~='heal' and entry.role~='burn')
        if canOpen and entry.enabled and (entry.when~='Burn' or r.burn~='Off') then return true end
    end
    return false
end

local function spellCommand(entry,target)
    local me=T.Me
    local gem=me.Gem(entry.slot)
    if gem.Name()~=entry.name or not M.validSpell(gem) then return nil,'Check gem '..entry.slot end
    if not me.SpellReady(entry.slot)() then return nil,'Spell not ready' end
    if not gem.Beneficial() then
        local reach=tonumber(gem.MyRange()) or tonumber(gem.Range()) or 0
        if reach>0 and target.distance>reach then return nil,'Beyond spell range' end
        if T.Target.LineOfSight()==false then return nil,'No line of sight' end
    end
    if (tonumber(gem.Mana()) or 0)>(tonumber(me.CurrentMana()) or 0) then return nil,'Not enough mana' end
    if (tonumber(gem.EnduranceCost()) or 0)>(tonumber(me.CurrentEndurance()) or 0) then return nil,'Not enough endurance' end
    return '/cast '..entry.slot
end

local function condition(e,r,env)
    if not e.enabled then return 'Disabled' end
    if e.when=='Burn' and (r.burn=='Off' or (r.burn=='Named' and not env.named)) then return 'Burn held' end
    if e.when=='Named' and not env.named then return 'Named only' end
    if env.target.hp<e.targetMin or env.target.hp>e.targetMax then return 'Enemy HP' end
    if env.hp>e.hp then return 'Your HP' end
    if env.mana<e.mana then return 'Mana floor' end
    if env.endurance<e.endurance then return 'Endurance floor' end
    if env.adds<e.adds then return 'Hostile count' end
end

function M.tick(state,cfg,target,now)
    local r=cfg.rotation
    if not r.enabled then state.rotationStatus='Off' return end
    local entries=M.entries(r,state)
    local n=#entries
    if n==0 then state.rotationStatus='No actions configured' return end
    local run=state.rotation
    if not run or run.config~=r then
        run={config=r, nextCheck=0, timers={}, used={}, reasons={}, nextClean=0}
        state.rotation=run
    end
    if now<run.nextCheck or now<state.actionLock then return end
    run.nextCheck=now+200
    if run.id~=target.id or run.entries~=entries then
        run.entries=entries
        run.id,run.cursor,run.reasons=target.id,1,{}
    end
    if now>=run.nextClean then
        for id,record in pairs(run.used) do
            local s=T.Spawn(id)
            if s.Type()~='NPC' or s.Dead() or s.CleanName()~=record.name then run.used[id]=nil end
        end
        run.nextClean=now+2500
    end
    local me=T.Me
    if me.Casting() or me.Moving() or me.Sitting() or state.transfer or (tonumber(T.Cursor.ID()) or 0)>0
        or T.Window('LootWnd').Open() or T.Window('ConfirmationDialogBox').Open() then
        state.rotationStatus='Waiting for cast, movement or UI'
        return
    end
    local env={target=target,named=T.Target.Named()==true,hp=tonumber(me.PctHPs()) or 100,
        mana=tonumber(me.PctMana()) or 0,endurance=tonumber(me.PctEndurance()) or 0,adds=state.addCount}
    local start=r.mode=='Cycle' and run.cursor or 1
    local used=run.used[target.id]
    if used and used.name~=target.name then used=nil run.used[target.id]=nil end
    run.reasons={}
    for step=0,n-1 do
        local index=(start+step-1)%n+1
        local e=entries[index]
        local key=e.kind..'/'..e.name:lower()
        local reason=condition(e,r,env)
        if not reason and e.once and used and used.actions[key] then reason='Used this fight' end
        local remaining=(run.timers[key] or 0)-now
        if not reason and remaining>0 then reason=('%ds'):format(math.ceil(remaining/1000)) end
        local cmd
        if not reason then
            if e.kind=='Spell' then cmd,reason=spellCommand(e,target)
            elseif e.kind=='Skill' and r.ranged and target.distance>math.max(5,tonumber(T.Target.MaxRangeTo()) or 0) then
                reason='Outside melee range'
            else cmd,reason=Actions.resolve(e) end
        end
        run.reasons[e]=reason
        if cmd then
            if tonumber(T.Target.ID())~=target.id or T.Target.Type()~='NPC' or T.Target.Dead()~=false then return end
            if e.once then
                used=used or {name=target.name,actions={}}
                run.used[target.id]=used
                used.actions[key]=true
            end
            run.timers[key]=now+math.max(0,e.cooldown)*1000
            run.cursor=index%n+1
            state.actionLock=now+math.max(250,r.delay)
            run.reasons[e]='Requested'
            state.rotationStatus=('Requested #%d %s'):format(index,e.name)
            if cfg.debug then state.addLog('info',state.rotationStatus..' on '..target.name) end
            mq.cmd(cmd)
            return
        end
    end
    state.rotationStatus='Waiting for an eligible action'
end

return M
