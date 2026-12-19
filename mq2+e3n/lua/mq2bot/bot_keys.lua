-- Manual EQEmu orders. Validate each saved key again on use. The controller
-- sends a single /say per step, never a pasted MQ command or macro.
local mq=require('mq')
local T=mq.TLO
local Config=require('config')
local M={}
M.classes={'Warrior','Cleric','Paladin','Ranger','Shadow Knight','Druid','Monk','Bard',
    'Rogue','Shaman','Necromancer','Wizard','Magician','Enchanter','Beastlord','Berserker'}
M.short={'WAR','CLR','PAL','RNG','SHD','DRU','MNK','BRD','ROG','SHM','NEC','WIZ','MAG','ENC','BST','BER'}
M.actions={attack='attack',summon='summon',guard='guard',follow='guard clear',hold='hold',release='hold clear'}
local function tidy(text) return (text or ''):match('^%s*(.-)%s*$') end
local function validActionName(name)
    return type(name)=='string' and #name<=120 and name:find('%a')
        and name:match("^[%w '.(),:+%-]+$")~=nil
end
function M.valid(name)
    return type(name)=='string' and #name<=63 and name:match('^%a+$')~=nil
end
function M.classID(text)
    local key=tostring(text or ''):upper():gsub('[^A-Z]','')
    if key=='SK' then return 5 end
    for i,n in ipairs(M.classes) do
        if key==M.short[i] or key==n:upper():gsub(' ','') then return i end
    end
end
function M.recipient(who)
    if type(who)~='table' then return end
    if who.mode=='all' then return 'spawned','All bots' end
    if who.mode=='class' and M.classes[who.class] then return 'byclass '..who.class,M.short[who.class] end
    if who.mode=='one' and M.valid(who.name) then return 'byname '..who.name,who.name end
end
local function spell(id)
    local s=T.Spell(id)
    local n=s and s.Name()
    local actual=s and tonumber(s.ID())
    if not n or n=='' or n=='NULL' or not actual or actual<1 or actual~=math.floor(actual) then return end
    return s,n,actual
end
local function verify(entry)
    if type(entry)~='table' or type(entry.name)~='string' or type(entry.id)~='number' then return end
    local _,name,id=spell(entry.id)
    if name~=entry.name then _,name,id=spell(entry.name) end
    if name==entry.name then return id end
end

-- EQEmu orders give us a send time, not a per-bot cast acknowledgement.
-- MQ returns the client's base RecastTime in milliseconds, including
-- fractional seconds. Missing data must never prevent sending an order.
function M.recast(pin,id)
    if pin.aa then return end
    if pin.kind=='custom' and type(pin.command)=='string' then
        id=tonumber((pin.command:lower()..' '):match('^%^cast%s+spellid%s+(%d+)%s'))
    elseif not pin.kind then id=id or verify(pin) end
    if not id then return end
    local ok,ms=pcall(function() return tonumber(T.Spell(id).RecastTime()) end)
    if ok and ms and ms>0 then return ms end
end

local function duration(pin,id)
    if pin.cooldown==nil then return M.recast(pin,id) end
    local seconds=tonumber(pin.cooldown)
    if seconds and seconds>0 and seconds<=86400 then return seconds*1000 end
end

-- Keyed by the saved button itself, so reordering never moves a running
-- timer to another command. The active clocks stay out of saved profiles.
function M.cooldown(state,pin,now)
    local timer=state.keyTimers[pin]
    if timer then return math.max(0,timer.start+timer.ms-now),timer.ms end
end

function M.setCooldown(state,pin,seconds)
    pin.cooldown=seconds
    local timer=state.keyTimers[pin]
    if timer then
        local ms=duration(pin)
        if ms then timer.ms=ms else state.keyTimers[pin]=nil end
    end
end

local function startTimer(state,pin,id,now)
    -- Allow retrying a rejected cast without extending a running timer.
    if (M.cooldown(state,pin,now) or 0)>0 then return end
    local ms=duration(pin,id)
    if ms then state.keyTimers[pin]={start=now,ms=ms} end
end

function M.pin(keys,entry,who,label)
    local arg=M.recipient(who)
    if not arg or not entry or not entry.name or not entry.id then return nil,'Choose a spell and a valid recipient.' end
    for i,p in ipairs(keys.pins) do
        if p.id==entry.id and p.aa==(entry.aa==true) and M.recipient(p.who)==arg then return nil,'Already on button '..i..'.' end
    end
    if #keys.pins>=18 then return nil,'Remove a button before adding more.' end
    label=tidy(label)
    if #label>32 or label:find('[%c#]') then return nil,'Use a label of up to 32 characters without #.' end
    local p={id=entry.id,name=entry.name,label=label~='' and label or entry.name:gsub(' Discipline$',''),
        who={mode=who.mode,class=who.class,name=who.name},disc=entry.disc,aa=entry.aa==true}
    keys.pins[#keys.pins+1]=p
    keys.open=true
    return true,'Added '..p.label..' to button '..#keys.pins..'.'
end
function M.autoPin(auto,entry,who,label)
    local selector=M.recipient(who)
    if not selector or not entry or not entry.name or not entry.id then return nil,'Choose an ability and recipient.' end
    if type(entry.id)~='number' or entry.id<1 or entry.id%1~=0 or not validActionName(entry.name) then
        return nil,'Enter an exact ability name and a positive ID.'
    end
    auto.pins=auto.pins or {}
    for _,p in ipairs(auto.pins) do
        if p.id==entry.id and p.aa==(entry.aa==true) and M.recipient(p.who)==selector then
            return nil,'That action is already in Bot Auto.'
        end
    end
    if #auto.pins>=50 then return nil,'Bot Auto supports up to 50 actions.' end
    label=tidy(label)
    if #label>32 or label:find('[%c#]') then return nil,'Use a label of up to 32 characters without #.' end
    local aa=entry.aa==true
    auto.pins[#auto.pins+1]={id=entry.id,name=entry.name,label=label~='' and label or entry.name,
        who={mode=who.mode,class=who.class,name=who.name},disc=entry.disc,aa=aa,
        cooldown=aa and 60 or nil}
    return true,'Added '..entry.name..' to Bot Auto.'
end
function M.burnPin(burn,entry,who,label)
    local selector=M.recipient(who)
    if not selector or not entry or not entry.name or not entry.id then return nil,'Choose an ability and recipient.' end
    if type(entry.id)~='number' or entry.id<1 or entry.id%1~=0 or not validActionName(entry.name) then
        return nil,'Enter an exact ability name and a positive ID.'
    end
    burn.pins=burn.pins or {}
    for _,p in ipairs(burn.pins) do
        if p.id==entry.id and p.aa==(entry.aa==true) and M.recipient(p.who)==selector then
            return nil,'That action is already in the Burn list.'
        end
    end
    if #burn.pins>=50 then return nil,'The Burn list supports up to 50 actions.' end
    label=tidy(label)
    if #label>32 or label:find('[%c#]') then return nil,'Use a label of up to 32 characters without #.' end
    burn.pins[#burn.pins+1]={id=entry.id,name=entry.name,label=label~='' and label or entry.name,
        who={mode=who.mode,class=who.class,name=who.name},disc=entry.disc,aa=entry.aa==true,waitAfter=0}
    return true,'Added '..entry.name..' to the Burn list.'
end
M.heals={
    {key='hotheals',label='Heal over time',short='HoT'},
    {key='fastheals',label='Fast heals',short='Fast'},
    {key='veryfastheals',label='Very fast heals',short='VFast'},
}
-- A sequence runs several orders from one button. A step is either a spell or
-- discipline cast for a recipient, or one literal ^command like a custom key.
M.MAX_STEPS=12
local CUSTOM='^%^[a-zA-Z][a-zA-Z0-9_ %-]*$'
local function stepLine(step,check)
    if type(step)~='table' then return end
    if step.command~=nil then
        local cmd=step.command
        if type(cmd)~='string' or #cmd>180 or not cmd:match(CUSTOM) then return end
        return tidy(cmd:sub(2))
    end
    local selector=M.recipient(step.who)
    if not selector or type(step.id)~='number' or step.id%1~=0 then return end
    local id=step.id
    if check then
        if step.aa then
            id=id>0 and id or nil -- The recipient bot, not this character, owns the AA.
        else id=verify(step) end
        if not id then return end
    end
    if step.aa then
        return 'cast aa '..id..' '..selector
    end
    return 'cast spellid '..id..' '..selector
end
function M.addStep(draft,entry,who)
    draft.steps=draft.steps or {}
    if #draft.steps>=M.MAX_STEPS then return nil,'A sequence can have '..M.MAX_STEPS..' steps.' end
    if type(entry)~='table' or not entry.id or not entry.name then return nil,'Choose a spell, discipline or AA first.' end
    if not M.recipient(who) then return nil,'Choose a class or enter a bot name.' end
    draft.steps[#draft.steps+1]={id=entry.id,name=entry.name,disc=entry.disc,aa=entry.aa==true,
        who={mode=who.mode,class=who.class,name=who.name}}
    return true,'Step '..#draft.steps..' added: '..entry.name..'.'
end
function M.addOrder(draft,command)
    draft.steps=draft.steps or {}
    command=tidy(command)
    if #draft.steps>=M.MAX_STEPS then return nil,'A sequence can have '..M.MAX_STEPS..' steps.' end
    if #command>180 or not command:match(CUSTOM) then
        return nil,'Enter one ^command using letters, digits, spaces, underscores or hyphens.'
    end
    draft.steps[#draft.steps+1]={command=command}
    return true,'Step '..#draft.steps..' added.'
end
function M.copySteps(steps)
    local out={}
    for i,st in ipairs(steps or {}) do
        local c={}
        for k,v in pairs(st) do c[k]=type(v)=='table' and {mode=v.mode,class=v.class,name=v.name} or v end
        out[i]=c
    end
    return out
end

-- Use the same builder for the preview, the saved button and actual dispatch.
-- check=false skips spell verification, which the button bar uses every frame.
function M.preview(p,check)
    if p.kind=='sequence' then
        local steps=p.steps
        if type(steps)~='table' or #steps<1 then return nil,'Add at least one step.' end
        if #steps>M.MAX_STEPS then return nil,'A sequence can have '..M.MAX_STEPS..' steps.' end
        local gap=tonumber(p.gap) or 0.5
        if gap<0.1 or gap>30 then return nil,'Choose a gap from 0.1 to 30 seconds.' end
        local lines={}
        for i,step in ipairs(steps) do
            local line=stepLine(step,check~=false)
            if not line then return nil,('Step %d is invalid, or its spell changed. Check it in Spells.'):format(i) end
            lines[i]=line
        end
        return lines,('Sequence (%d)'):format(#steps),'Sequence'
    end
    if p.kind=='custom' then
        local cmd=p.command
        if type(cmd)~='string' or #cmd>180 or not cmd:match('^%^[a-zA-Z][a-zA-Z0-9_ %-]*$') then
            return nil,'Enter one ^command using letters, digits, spaces, underscores or hyphens.'
        end
        return {tidy(cmd:sub(2))},cmd:match('^%^(%S+)'),'Custom'
    end
    if p.kind~='heals' or type(p.levels)~='table' then return nil,'Invalid preset.' end
    local selector,scope=M.recipient(p.who)
    if not selector then return nil,'Choose a class or enter a bot name.' end
    local lines,short,level={},nil,nil
    for _,h in ipairs(M.heals) do
        local v=p.levels[h.key]
        if v~=nil then
            if type(v)~='number' or v%1~=0 or v<0 or v>100 then return nil,'Choose a percentage from 0 to 100.' end
            lines[#lines+1]=('spellmaxthresholds %s %d %s'):format(h.key,v,selector)
            short=short and 'Heals' or h.short
            if level==nil then level=v elseif level~=v then level=false end
        end
    end
    if not short then return nil,'Select at least one heal type.' end
    return lines,level and (short..' '..level..'%') or 'Heal mix',scope
end
function M.saveButton(keys,draft,slot)
    local lines,title=M.preview(draft)
    if not lines then return nil,title end
    local label=tidy(draft.label)
    if label:find('[%c#]') or #label>32 then return nil,'Use a label of up to 32 characters without #.' end
    local pins=keys.pins
    if slot and (not pins[slot] or not pins[slot].kind) then return nil,'Select the button again.' end
    if not slot and #pins>=18 then return nil,'Remove a button before adding more.' end
    for i,old in ipairs(pins) do
        if i~=slot and old.kind then
            local other=M.preview(old,false)
            if other and table.concat(other,'\n')==table.concat(lines,'\n') then
                return nil,'Already on button '..i..'.'
            end
        end
    end
    local p={kind=draft.kind,name=title,label=label~='' and label or title,autoLabel=label==''}
    if slot then p.cooldown=pins[slot].cooldown end
    if p.kind=='heals' then
        local w=draft.who
        p.who={mode=w.mode,class=w.class,name=w.name}
        p.levels={}
        for _,h in ipairs(M.heals) do p.levels[h.key]=draft.levels[h.key] end
    elseif p.kind=='sequence' then
        p.steps=M.copySteps(draft.steps)
        p.gap=tonumber(draft.gap) or 0.5
    else p.command='^'..lines[1] end
    slot=slot or #pins+1
    pins[slot]=p
    keys.open=true
    return slot,'Saved '..p.label..' on button '..slot..'.'
end
local function notice(state,msg)
    state.keyStatus=msg
    state.keyUntil=mq.gettime()+4000
end
function M.cancel(state)
    local job=state.keyJob
    if job and job.sequence then
        state.keyJob=nil
        notice(state,'Sequence stopped after '..job.sent..' of '..job.total..' steps.')
        return true
    end
end
local function selfTarget()
    local id=tonumber(T.Target.ID()) or 0
    return id>0 and id==tonumber(T.Me.ID())
end
function M.request(state,cfg,action,who)
    if state.keyJob then notice(state,'Finish the previous command first.') return false end
    local pin=type(action)=='number' and cfg.botKeys.pins[action] or nil
    if pin then who=pin.who
    elseif action~='auras' and not M.actions[action] then notice(state,'Unknown button.') return false end
    local selector,label=M.recipient(who)
    local lines
    if pin and pin.kind then
        local message
        lines,message=M.preview(pin)
        if not lines then notice(state,message) return false end
        if pin.kind=='heals' and selfTarget() then
            notice(state,'Clear your self-target before changing bot heals.') return false
        end
    elseif not selector then notice(state,'Choose a class or a bot first.') return false end
    local target=tonumber(T.Target.ID()) or 0
    if action=='attack' and (target<=0 or T.Target.Type()~='NPC' or T.Target.Dead()~=false) then
        notice(state,'Target a living NPC first.') return false
    end
    local entries
    if pin and not lines then entries={pin}
    elseif action=='auras' then entries=cfg.botKeys.auras end
    local now=mq.gettime()
    state.keyJob={action=action,pin=pin,entries=entries,lines=lines,selector=selector,label=label,zone=state.zoneKey,
        custom=pin and pin.kind=='custom',heals=pin and pin.kind=='heals',
        sequence=pin and pin.kind=='sequence' or nil,
        gap=pin and pin.kind=='sequence' and (tonumber(pin.gap) or 0.5)*1000 or 100,
        total=lines and #lines or 1,sent=0,
        target=target,at=now,expires=now+1800,profile=cfg.profile}
    return true
end
local function send(state,cfg,now)
    local job=state.keyJob
    if not job or now<job.at then return end
    if not job.zone or job.zone~=state.zoneKey or now>job.expires or not job.profile
        or job.profile~=cfg.profile or Config.identity()~=cfg.profile or T.Me.Dead() or T.Me.Hovering()
        or (tostring(T.Zone.ID())..'/'..tostring(T.Me.Instance()))~=job.zone then
        state.keyJob=nil notice(state,'Command cancelled. Character or zone changed.') return
    end
    if (job.action=='attack' or job.entries or job.custom) and (tonumber(T.Target.ID()) or 0)~=job.target then
        state.keyJob=nil notice(state,'Target changed. Click again.') return
    end
    if job.heals and selfTarget() then
        state.keyJob=nil notice(state,'Stopped heal orders because you targeted yourself.') return
    end
    if job.action=='attack' and (T.Target.Type()~='NPC' or T.Target.Dead()~=false) then
        state.keyJob=nil notice(state,'Attack cancelled. No living NPC.') return
    end
    if not job.lines then
        job.lines={}
        if job.entries then
            for i,e in ipairs(job.entries) do
                local id
                if e.aa then
                    id=type(e.id)=='number' and e.id>0 and e.id%1==0 and e.id or nil
                else id=verify(e) end
                if not id then
                    state.keyJob=nil notice(state,e.aa and 'AA changed or unavailable. Check the button in Spells.' or 'Spell changed or missing. Check the button in Spells.') return
                end
                job.lines[i]=e.aa and ('cast aa '..id..' '..job.selector) or ('cast spellid '..id..' '..job.selector)
                if job.pin then job.spellID=id end
            end
        else
            job.lines[1]=M.actions[job.action]..' '..job.selector
            if job.action=='summon' and job.selector=='spawned' then job.lines[1]='summon all' end
        end
    end
    local cmd=table.remove(job.lines,1)
    if not cmd then state.keyJob=nil notice(state,'Choose an aura first.') return end
    mq.cmd('/say ^'..cmd)
    if job.pin then
        startTimer(state,job.pin,job.spellID,now)
        job.pin=nil -- one clock even for a multi-line heal preset
    end
    job.sent=job.sent+1
    notice(state,job.sequence and ('Sent step %d of %d: ^%s'):format(job.sent,job.total,cmd) or 'Sent ^'..cmd)
    if #job.lines==0 then state.keyJob=nil
    else
        job.at=now+job.gap
        job.expires=job.at+1800
    end
end

local function beginAutoBatch(state,cfg,targetID,manual)
    local auto=cfg.botKeys and cfg.botKeys.auto
    if not auto or type(auto.pins)~='table' or #auto.pins==0 then
        state.botAutoStatus='Add actions to Bot Auto first.'
        return false,state.botAutoStatus
    end
    if state.botAutoJob or state.botBurn or state.keyJob then
        state.botAutoStatus='Finish the current bot command first.'
        return false,state.botAutoStatus
    end
    local me,target=T.Me,T.Target
    if T.EverQuest.GameState()~='INGAME' or me.Zoning() or me.Dead() or me.Hovering()
        or not cfg.profile or cfg.profile~=Config.identity() then
        state.botAutoStatus='Quick Burn requires the active character in game.'
        return false,state.botAutoStatus
    end
    targetID=targetID or tonumber(target.ID()) or 0
    if targetID<=0 or (tonumber(target.ID()) or 0)~=targetID or target.Type()~='NPC'
        or target.Dead()~=false then
        state.botAutoStatus='Target a living NPC before using Bot Auto.'
        return false,state.botAutoStatus
    end
    if me.Combat()~=true and me.CombatState()~='COMBAT' then
        state.botAutoStatus='Enter combat before using Bot Auto.'
        return false,state.botAutoStatus
    end
    local pins={}
    for i,pin in ipairs(auto.pins) do pins[i]=pin end
    local zone=tostring(T.Zone.ID())..'/'..tostring(me.Instance())
    if state.botAutoSeenZone~=zone then state.botAutoSeenZone,state.botAutoSeen=zone,{} end
    state.botAutoSeen=state.botAutoSeen or {}
    local name=target.CleanName() or ''
    state.botAutoJob={phase='self',pins=pins,index=1,nextAt=mq.gettime(),target=targetID,
        targetName=name,me=tonumber(me.ID()),zone=zone,profile=cfg.profile,manual=manual==true}
    mq.cmdf('/target id %d',tonumber(me.ID()))
    state.botAutoStatus='Targeting yourself for '..(manual and 'Quick Burn' or 'Bot Auto')
    return true,state.botAutoStatus
end

function M.triggerQuickBurn(state,cfg)
    if state.botAutoJob then return false,'Bot Auto is already running.' end
    return beginAutoBatch(state,cfg,nil,true)
end

local function runAutoBatch(state,cfg,now)
    local job=state.botAutoJob
    if not job then return false end
    local me,target=T.Me,T.Target
    local zone=tostring(T.Zone.ID())..'/'..tostring(me.Instance())
    if T.EverQuest.GameState()~='INGAME' or me.Zoning() or me.Dead() or me.Hovering()
        or Config.identity()~=job.profile or cfg.profile~=job.profile or zone~=job.zone then
        if job.index==1 then state.botAutoSeen[job.target]=nil end
        state.botAutoJob=nil
        state.botAutoStatus='Stopped: character or zone changed.'
        return true
    end
    local targetID=tonumber(target.ID()) or 0
    if job.phase=='self' then
        if targetID==job.me then
            job.phase='send'
            job.nextAt=now
            state.botAutoSeen[job.target]=job.targetName
        elseif targetID~=0 and targetID~=job.target then
            state.botAutoJob=nil
            state.botAutoStatus='Stopped: target changed before Bot Auto started.'
            return true
        elseif now-job.nextAt>3000 then
            state.botAutoJob=nil
            state.botAutoStatus='Stopped: could not target yourself.'
            return true
        else return true end
    elseif job.phase=='send' and targetID~=job.me then
        state.botAutoJob=nil
        state.botAutoStatus='Stopped: target changed while sending Bot Auto.'
        return true
    elseif job.phase=='retarget' then
        if targetID==job.target then
            state.botAutoJob=nil
            state.botAutoStatus=job.manual and 'Quick Burn complete.' or 'Bot Auto complete for this target.'
        elseif targetID~=0 and targetID~=job.me then
            state.botAutoJob=nil
            state.botAutoStatus='Finished sending; target was changed manually.'
        elseif now-job.nextAt>3000 then
            state.botAutoJob=nil
            state.botAutoStatus='Finished sending; could not retarget the NPC.'
        end
        return true
    end
    if state.keyJob then state.botAutoStatus='Waiting for the current bot order' return true end
    if now<job.nextAt then return true end
    local pin=job.pins[job.index]
    if not pin then
        job.phase='retarget'
        job.nextAt=now
        mq.cmdf('/target id %d',job.target)
        state.botAutoStatus='Retargeting NPC'
        return true
    end
    local selector=M.recipient(pin.who)
    local id
    if pin.aa then id=type(pin.id)=='number' and pin.id>0 and pin.id%1==0 and pin.id
    else id=verify(pin) end
    if not selector or not id then
        job.index=job.index+1 -- Skip invalid rows without abandoning the remaining actions.
        job.nextAt=now+100
        state.botAutoStatus='Skipping unavailable action '..(pin.name or '?')
        return true
    end
    if (tonumber(T.Target.ID()) or 0)~=job.me then return true end
    mq.cmd('/say ^'..(pin.aa and 'cast aa ' or 'cast spellid ')..id..' '..selector)
    state.botAutoSeen[job.target]=job.targetName
    job.index=job.index+1
    job.nextAt=now+250
    state.botAutoStatus='Sent '..pin.name
    return true
end

local function autoUse(state,cfg,now)
    if state.botAutoJob then runAutoBatch(state,cfg,now) return end
    local auto=cfg.botKeys and cfg.botKeys.auto
    if not auto or not auto.enabled or type(auto.pins)~='table' or #auto.pins==0 then state.botAutoStatus='Off' return end
    local me=T.Me
    if T.EverQuest.GameState()~='INGAME' or me.Zoning() or (tonumber(me.ID()) or 0)<=0
        or not cfg.profile or cfg.profile~=Config.identity() then return end
    if me.Combat()~=true and me.CombatState()~='COMBAT' then state.botAutoStatus='Waiting for combat' return end
    if state.keyJob or state.botBurn or me.Dead() or me.Hovering() then return end
    local target=T.Target
    local targetID=tonumber(target.ID()) or 0
    if targetID<=0 or target.Type()~='NPC' or target.Dead()~=false then
        state.botAutoStatus='Waiting for a living NPC target'
        return
    end
    local zone=tostring(T.Zone.ID())..'/'..tostring(me.Instance())
    if state.botAutoSeenZone~=zone then state.botAutoSeenZone,state.botAutoSeen=zone,{} end
    state.botAutoSeen=state.botAutoSeen or {}
    local targetName=target.CleanName() or ''
    if state.botAutoSeen[targetID]==targetName then
        state.botAutoStatus='Already used on this target; use Quick Burn to repeat.'
        return
    end
    beginAutoBatch(state,cfg,targetID,false)
end

function M.triggerBurn(state,cfg)
    local burn=cfg.botKeys and cfg.botKeys.burn
    if state.botBurn or state.botAutoJob then return false,'Finish the current bot ability sequence first.' end
    if not burn or type(burn.pins)~='table' or #burn.pins==0 then
        state.botBurnStatus='Add actions to the Burn list first.'
        return false,state.botBurnStatus
    end
    local me,target=T.Me,T.Target
    if T.EverQuest.GameState()~='INGAME' or me.Zoning() or me.Dead() or me.Hovering()
        or not cfg.profile or cfg.profile~=Config.identity() then
        state.botBurnStatus='Burn requires the active character in game.'
        return false,state.botBurnStatus
    end
    if me.Combat()~=true and me.CombatState()~='COMBAT' then
        state.botBurnStatus='Enter combat before triggering Burn.'
        return false,state.botBurnStatus
    end
    local id=tonumber(target.ID()) or 0
    if id<=0 or target.Type()~='NPC' or target.Dead()~=false then
        state.botBurnStatus='Target a living named NPC before triggering Burn.'
        return false,state.botBurnStatus
    end
    if burn.requireNamed~=false and target.Named()~=true then
        state.botBurnStatus='The target is not marked as named. Turn off Require named target to use Burn here.'
        return false,state.botBurnStatus
    end
    local pins={}
    for i,pin in ipairs(burn.pins) do pins[i]=pin end
    state.botBurn={index=1,pins=pins,nextAt=mq.gettime(),target=id,name=target.CleanName(),
        zone=tostring(T.Zone.ID())..'/'..tostring(me.Instance()),profile=cfg.profile}
    state.botBurnStatus='Burn started on '..(target.CleanName() or 'target')
    return true,state.botBurnStatus
end

function M.cancelBurn(state,message)
    if not state.botBurn then return false end
    state.botBurn=nil
    state.botBurnStatus=message or 'Burn cancelled.'
    return true
end

local function burnTick(state,cfg,now)
    local job=state.botBurn
    if not job then return end
    local me,target=T.Me,T.Target
    local zone=tostring(T.Zone.ID())..'/'..tostring(me.Instance())
    if T.EverQuest.GameState()~='INGAME' or me.Zoning() or me.Dead() or me.Hovering()
        or Config.identity()~=job.profile or cfg.profile~=job.profile or zone~=job.zone then
        M.cancelBurn(state,'Burn cancelled: character or zone changed.')
        return
    end
    if (tonumber(target.ID()) or 0)~=job.target or target.Type()~='NPC' or target.Dead()~=false
        or target.CleanName()~=job.name then
        M.cancelBurn(state,'Burn cancelled: target changed or died.')
        return
    end
    local burn=cfg.botKeys.burn
    if burn.requireNamed~=false and target.Named()~=true then
        M.cancelBurn(state,'Burn cancelled: target is no longer marked named.')
        return
    end
    if state.keyJob then state.botBurnStatus='Waiting for the current bot order' return end
    if now<job.nextAt then
        local pin=job.pins[job.index]
        state.botBurnStatus=('Next: %s in %ds'):format(pin and pin.name or 'action',math.ceil((job.nextAt-now)/1000))
        return
    end
    local pin=job.pins[job.index]
    if not pin then
        M.cancelBurn(state,'Burn sequence complete.')
        return
    end
    local selector=M.recipient(pin.who)
    local id
    if pin.aa then id=type(pin.id)=='number' and pin.id>0 and pin.id%1==0 and pin.id
    else id=verify(pin) end
    if not selector or not id then
        M.cancelBurn(state,'Burn cancelled: '..(pin.name or 'action')..' is invalid. Check the action in Bot Auto.')
        return
    end
    if (tonumber(T.Target.ID()) or 0)~=job.target or target.Dead()~=false then
        M.cancelBurn(state,'Burn cancelled: target changed or died.')
        return
    end
    mq.cmd('/say ^'..(pin.aa and 'cast aa ' or 'cast spellid ')..id..' '..selector)
    job.index=job.index+1
    job.nextAt=now+math.max(500,(tonumber(pin.waitAfter) or 0)*1000)
    if job.index>#job.pins then M.cancelBurn(state,'Burn sequence complete.')
    else state.botBurnStatus=('Sent %s; next action queued.'):format(pin.name) end
end

-- Use the current client's spell file as a name index. Check results against
-- the active spell TLO so ranks, levels and IDs follow the server's data.
local catalog,source,aaCatalog
local AA_SCAN_LIMIT=65535
local function scanAAs(q)
    if aaCatalog then
        for _,entry in ipairs(aaCatalog) do
            if q.query=='' or entry.name:lower():find(q.query,1,true) or entry.id==tonumber(q.text) then
                q.rows[#q.rows+1]=entry
            end
        end
        q.done=q.query~='' and (#q.rows..' matches') or (#q.rows..' activated AAs')
        return
    end
    q.catalogRows=q.catalogRows or {}
    local started=os.clock()
    local budget=0.004 -- Keep the full AA database scan responsive in the draw loop.
    while q.aaIndex<=AA_SCAN_LIMIT and os.clock()-started<budget do
        local id=q.aaIndex
        q.aaIndex=id+1
        local ok,ability=pcall(function() return T.AltAbility(id) end)
        if ok and ability then
            local valid,actual,name,passive=pcall(function()
                return tonumber(ability.ID()),ability.Name(),ability.Passive()
            end)
            if valid and actual==id and type(name)=='string' and name~='' and name~='NULL'
                    and passive==false and not q.seen[id]
                    and (q.query=='' or name:lower():find(q.query,1,true) or id==tonumber(q.text)) then
                q.seen[id]=true
                local row={id=id,name=name,aa=true}
                q.catalogRows[#q.catalogRows+1]=row
                if q.query=='' or name:lower():find(q.query,1,true) or id==tonumber(q.text) then
                    q.rows[#q.rows+1]=row
                end
            end
        end
    end
    q.status=('Scanning all-class AAs (%d / %d)'):format(math.min(q.aaIndex-1,AA_SCAN_LIMIT),AA_SCAN_LIMIT)
    if q.aaIndex>AA_SCAN_LIMIT then
        aaCatalog=q.catalogRows
        q.catalogRows=nil
        q.done=q.query~='' and (#q.rows..' matches') or (#q.rows..' activated AAs')
        table.sort(q.rows,function(a,b) return a.name==b.name and a.id<b.id or a.name<b.name end)
    end
end
local function closeFile()
    if source then source:close() source=nil end
end
function M.reset(state)
    closeFile()
    if catalog and not catalog.ready then catalog=nil end
    aaCatalog=nil
    state.keyJob,state.botSearch,state.keyStatus=nil,nil,nil
    state.keyTimers=setmetatable({},{__mode='k'})
    state.botAuto,state.botAutoJob,state.botAutoSeen=nil,nil,nil
    state.botBurn,state.botBurnStatus=nil,'Off'
end
local function addResult(q,key)
    local s,name,id=spell(key)
    if not s or q.seen[id] or (type(key)=='number' and key~=id) then return end
    if q.query~='' and not name:lower():find(q.query,1,true) and id~=tonumber(q.query) then return end
    local level=q.class and tonumber(s.Level(q.class)()) or nil
    if q.class and (not level or level<1 or level>=255 or (q.cap>0 and level>q.cap)) then return end
    local disc=s.IsSkill()==true or name:lower():find('discipline',1,true)~=nil
    if q.kind=='Disc' and not disc or q.kind=='Spell' and disc then return end
    q.seen[id]=true
    q.rows[#q.rows+1]={name=name,id=id,level=level,disc=disc}
end
function M.search(state,query,class,cap,kind)
    query=tidy(query)
    state.botSearch={query=query:lower(),text=query,class=class,cap=cap or 0,kind=kind,rows={},seen={},i=1}
    if kind=='AA' then
        local q=state.botSearch
        q.aaIndex=1
        q.status='Scanning all-class AAs...'
    end
end
local function scan(state)
    local q=state.botSearch
    if not q then return end
    if q.kind=='AA' then
        if not q.done then scanAAs(q) end
        return
    end
    if q.done then return end
    if not q.started then
        q.started=true
        if q.query=='' and not q.class then q.done='Enter a name or select a class.' return end
        if q.query~='' then
            addResult(q,tonumber(q.text) or q.text)
            if not tonumber(q.text) then addResult(q,q.text..' Discipline') end
        end
        if not catalog then
            local path=T.EverQuest.Path and T.EverQuest.Path()
            if path and path~='' then source=io.open(path..'/spells_us.txt','rb') end
            if not source then q.done='Name index unavailable. Try the full spell or discipline name.' return end
            catalog={}
        end
    end
    -- A finite amount of disk and TLO work per controller pulse.
    if source then
        for i=1,850 do
            local line=source:read('*l')
            if not line then closeFile() catalog.ready=true break end
            local id,name=line:match('^(%d+)%^([^^]+)%^')
            if name then
                local index=tonumber(id)
                catalog[#catalog+1]={id=index,key=name:lower()}
                -- For class browsing skip spells whose class field is 255.
                -- RoF2 spells_us has class levels at zero-based fields 104..119.
                do
                    local pos=1
                    for j=1,104 do
                        local div=line:find('^',pos,true)
                        if not div then pos=nil break end
                        pos=div+1
                    end
                    if pos then
                        local mask,shift=0,1
                        for j=1,16 do
                            local div=line:find('^',pos,true)
                            local level=div and tonumber(line:sub(pos,div-1))
                            if not level then mask=nil break end
                            if level>0 and level<255 then mask=mask+shift end
                            shift=shift*2
                            pos=div+1
                        end
                        catalog[#catalog].mask=mask
                    end
                end
            end
        end
    end
    local budget=45
    while q.i<=#catalog and budget>0 and #q.rows<240 do
        local v=catalog[q.i]
        q.i=q.i+1
        if (q.query=='' and (not v.mask or math.floor(v.mask/2^(q.class-1))%2==1))
            or (q.query~='' and (v.key:find(q.query,1,true) or v.id==tonumber(q.query))) then
            addResult(q,v.id)
            budget=budget-1
        end
    end
    if #q.rows>=240 then q.done='First 240 matches. Narrow your search.'
    elseif catalog.ready and q.i>#catalog then q.done=#q.rows..' matches' end
    if q.done then
        if source then closeFile() catalog=nil end
        table.sort(q.rows,function(a,b)
            if a.level~=b.level then return (a.level or 0)>(b.level or 0) end
            if a.name==b.name then return a.id<b.id end
            return a.name<b.name
        end)
    end
end
function M.tick(state,cfg)
    local ok,err=pcall(send,state,cfg,mq.gettime())
    if not ok then state.keyJob=nil notice(state,'Command unavailable. '..tostring(err)) end
    local burnOK,burnErr=pcall(burnTick,state,cfg,mq.gettime())
    if not burnOK then M.cancelBurn(state,'Burn stopped after an error: '..tostring(burnErr)) end
    local autoOK,autoErr=pcall(autoUse,state,cfg,mq.gettime())
    if not autoOK then state.botAutoStatus='Paused: '..tostring(autoErr) end
    if state.botSearch and not state.botSearch.done then
        local success,why=pcall(scan,state)
        if not success then
            closeFile() catalog=nil
            state.botSearch.done='Cannot read client spells. '..tostring(why)
        end
    end
end
return M
