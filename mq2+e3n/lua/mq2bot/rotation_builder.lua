-- Scan live MacroQuest data in small batches. The manual rotation stays in
-- the profile. Generated rows live only in memory for the current character.
local mq=require('mq')
local T=mq.TLO
local Rules=require('rotation_rules')
local Rotation=require('rotation')
local Config=require('config')
local M={}
local catalog
local BOOK_SLOTS,DISC_SLOTS=1120,300

local function triuneNames()
    if catalog~=nil then return catalog end
    catalog=false
    for _,dir in ipairs({mq.configDir or '',mq.luaDir or ''}) do
        if dir~='' then
            local chunk=loadfile(dir..'/triune_data.lua')
            if chunk then
                setfenv(chunk,{})
                local ok,data=pcall(chunk)
                if ok and type(data)=='table' and type(data.aas)=='table' then
                    catalog=data.aas
                    break
                end
            end
        end
    end
    return catalog
end

local function gems()
    local names={}
    for slot=1,math.min(13,tonumber(T.Me.NumGems()) or 8) do
        names[slot]=T.Me.Gem(slot).Name() or ''
    end
    return table.concat(names,'|'),names
end

local function classes()
    local ok,abbr=pcall(function() return T.Window('InventoryWindow').Child('IW_ClassAbbr').Text() end)
    return Rules.classes(T.Me.Class.ShortName(),ok and abbr or '')
end

local function prefer(a,b)
    if a.priority~=b.priority then return a.priority<b.priority end
    if a.level~=b.level then return a.level>b.level end
    if (a.rank or 0)~=(b.rank or 0) then return (a.rank or 0)>(b.rank or 0) end
    return a.key<b.key
end

local function add(rows,entry)
    if entry then rows[#rows+1]=entry end
end

local function start(cfg,level,classesNow,signature,names)
    local r=cfg.rotation
    local job={level=level,classes=classesNow,signature=signature,names=names,disabled=r.excluded,
        reserve=r.manaFloor,rows={},book={},index=1,phase='Spellbook',profile=cfg.profile,config=r}
    Rules.setup(job,triuneNames())
    for slot,name in ipairs(names) do
        if name~='' then add(job.rows,Rules.spell(job,T.Me.Gem(slot),'Spell',slot)) end
    end
    local known={}
    for _,family in ipairs(job.skills) do
        for _,name in ipairs(family) do
            local ability=T.Me.Ability(name)()
            if ability==true or (tonumber(ability) or 0)>0 or (tonumber(T.Me.Skill(name)()) or 0)>0 then
                if not known[name] then
                    add(job.rows,Rules.skill(job,name))
                    known[name]=true
                end
                break
            end
        end
    end
    return job
end

local function step(job)
    local start=job.index
    if job.phase=='Spellbook' then
        local last=math.min(start+47,BOOK_SLOTS)
        for i=start,last do
            local spell=T.Me.Book(i)
            add(job.book,Rules.spell(job,spell,'Spell'))
        end
        job.index=last+1
        if last==BOOK_SLOTS then job.phase,job.index='Disciplines',1 end
    elseif job.phase=='Disciplines' then
        local last=math.min(start+39,DISC_SLOTS)
        for i=start,last do
            add(job.rows,Rules.spell(job,T.Me.CombatAbility(i),'Disc'))
        end
        job.index=last+1
        if last==DISC_SLOTS then job.phase,job.index='AAs',1 end
    else
        local last=math.min(start+7,#job.aa)
        for i=start,last do
            local candidate=job.aa[i]
            add(job.rows,Rules.alt(job,candidate,T.Me.AltAbility(candidate.name)))
        end
        job.index=last+1
        return last==#job.aa
    end
end

local function finish(job)
    local result={entries={},suggestions={},classes=job.classes,level=job.level,
        signature=job.signature,profile=job.profile,config=job.config,reserve=job.reserve,
        counts={Spell=0,Disc=0,AA=0,Skill=0}}
    local seen,roles,timers={},{},{}
    table.sort(job.rows,prefer)
    for _,e in ipairs(job.rows) do
        local key=e.family or e.key
        local count=roles[e.role] or 0
        local hasTimer=e.timer and e.timer>0
        if not seen[key] and not (hasTimer and timers[e.timer]) and count<(job.limits[e.role] or 50)
            and #result.entries<50 then
            add(result.entries,e)
            result.counts[e.kind]=result.counts[e.kind]+1
            seen[key]=e
            if e.enabled then
                roles[e.role]=count+1
                if hasTimer then timers[e.timer]=true end
            end
        end
    end
    -- Known, unmemorized upgrades are visible even with a full gem bar.
    -- Never automatically replace a lesser rank or another memorized spell.
    table.sort(job.book,prefer)
    local proposed={}
    for _,e in ipairs(job.book) do
        local memorized=seen[e.family]
        if not proposed[e.family] and e.enabled and not job.disabled[e.key] then
            proposed[e.family]=true
            local count=roles[e.role] or 0
            if memorized and e.key~=memorized.key and prefer(e,memorized) then
                e.upgrade=memorized.name
                add(result.suggestions,e)
            elseif not memorized and count<(job.limits[e.role] or 1) then
                add(result.suggestions,e)
                roles[e.role]=count+1
            end
        end
        if #result.suggestions>=12 then break end
    end
    return result
end

function M.reset(state)
    state.autoPlan,state.buildJob,state.buildRequest=nil,nil,false
    state.buildStatus,state.nextBuild,state.nextGems='Waiting for character scan',0,0
    state.autoMem,state.memRetry=nil,0
end

function M.request(state)
    -- Discard a partial scan so edits made while scanning cannot publish
    -- rows with stale exclusions. The current completed plan stays usable.
    state.buildJob=nil
    state.buildRequest,state.nextGems,state.memRetry=true,0,0
end

local function scan(state,cfg,now)
    local r=cfg.rotation
    if not r.auto then
        if state.autoPlan or state.buildJob or state.autoMem then M.reset(state) end
        return
    end
    if state.autoMem and not (r.fillEmpty and r.enabled and cfg.combat.enabled) then
        state.autoMem=nil
        M.request(state)
    end
    if state.buffWork or state.buffRestore or state.autoMem then return end
    local plan=state.autoPlan
    local level=tonumber(T.Me.Level()) or 0
    if level<=0 or not cfg.profile or cfg.profile~=Config.identity() then return end
    if plan and (plan.level~=level or plan.config~=r or plan.profile~=cfg.profile) then
        M.reset(state)
        plan=nil
    end
    local job=state.buildJob
    if job and (job.level~=level or job.config~=r or job.profile~=cfg.profile) then
        state.buildJob=nil
        M.request(state)
        job=nil
    end
    if not job then
        if now<state.nextGems and not state.buildRequest then return end
        state.nextGems=now+1000
        local signature,names=gems()
        local current=classes()
        if #current==0 then state.buildStatus='Waiting for class' return end
        if plan and #current==1 and #plan.classes>1 and current[1]==plan.classes[1] then current=plan.classes end
        local changed=not plan or plan.signature~=signature or plan.reserve~=r.manaFloor or
            table.concat(current,'/')~=table.concat(plan.classes,'/')
        if not state.buildRequest and not changed then
            if now<state.nextBuild or state.addCount>0 or T.Me.Combat() or T.Me.CombatState()=='COMBAT' then return end
        end
        state.buildRequest=false
        job=start(cfg,level,current,signature,names)
        state.buildJob=job
    end
    if not step(job) then
        state.buildStatus='Scanning '..job.phase..' ('..job.index..')'
        return
    end
    state.buildJob=nil
    if job.signature~=gems() or job.reserve~=r.manaFloor then M.request(state) return end
    local result=finish(job)
    state.autoPlan,state.nextBuild,state.nextGems=result,now+120000,now+1000
    local counts=result.counts
    state.buildStatus=('%s %d   |   %d spells, %d skills, %d AAs, %d discs'):format(
        table.concat(result.classes,'/'),level,counts.Spell,counts.Skill,counts.AA,counts.Disc)
    if not plan or #plan.entries~=#result.entries or plan.signature~=result.signature then
        state.addLog('info','Rotation built - '..state.buildStatus)
    end
end

function M.tick(state,cfg,now)
    local ok,err=pcall(scan,state,cfg,now)
    if not ok then
        state.buildJob,state.buildRequest=nil,false
        state.nextGems=now+30000
        state.buildStatus='Scan error - '..tostring(err)
        state.addLog('warn',state.buildStatus)
    end
end

-- Run after looting and buff upkeep. The setting is opt-in and applies only
-- while the bot is running. Never reserve an occupied or buff-bound gem.
function M.prepare(state,cfg,now)
    local r,plan=cfg.rotation,state.autoPlan
    if not r.enabled or not r.auto or not r.fillEmpty or not cfg.combat.enabled or not plan then
        state.autoMem=nil
        return
    end
    local mem=state.autoMem
    if mem then
        local actual=T.Me.Gem(mem.slot).Name()
        local danger=state.addCount>0 or T.Me.Combat() or T.Me.CombatState()=='COMBAT'
        if actual==mem.name or (actual and actual~='') or now>=mem.deadline or danger then
            if actual~=mem.name then
                state.addLog('warn',(danger and 'Interrupted while memorizing ' or 'Could not memorize ')..mem.name..'.')
            end
            -- Some clients leave us sitting. Let readiness restore our
            -- previous posture, including on an interrupted memorization.
            if mem.standing and T.Me.Sitting() then state.sat,state.seatAt=true,now end
            state.autoMem=nil
            M.request(state)
            if actual~=mem.name then state.memRetry=now+60000 end
        end
        if not danger then state.maintenance=true end
        return
    end
    if not state.quiet or state.maintenance or state.lootBusy or state.buffWork or state.buffRestore
            or state.recovering or state.hold or state.buildJob or state.buildRequest or now<state.memRetry
            or now<state.actionLock or plan.config~=r or plan.profile~=Config.identity() then return end
    if #plan.suggestions==0 or plan.reserve~=r.manaFloor then return end
    local signature,names=gems()
    if plan.signature~=signature then return end
    local slot
    for i,name in ipairs(names) do
        if name=='' and not cfg.buffs.spells[i] and not (cfg.buffs.enabled and #cfg.buffs.book>0
                and i==(cfg.buffs.swapGem>0 and cfg.buffs.swapGem or #names)) then slot=i break end
    end
    if not slot then state.memRetry=now+1000 return end
    for _,e in ipairs(plan.suggestions) do
        if not e.upgrade and not r.excluded[e.key] and not e.name:find('[%c"/;$]')
            and (tonumber(T.Me.Book(e.name)()) or 0)>0 and (tonumber(T.Me.Gem(e.name)()) or 0)==0
            and (T.Me.Gem(slot).Name() or '')=='' then
            state.maintenance=true
            state.autoMem={name=e.name,slot=slot,deadline=now+15000,standing=T.Me.Standing()}
            state.buildStatus='Memorizing '..e.name..' in empty gem '..slot
            mq.cmdf('/memspell %d "%s"',slot,e.name)
            return
        end
    end
    state.memRetry=now+2000
end

function M.append(r,plan)
    local used={}
    for _,entry in ipairs(r.entries) do used[entry.kind..'/'..entry.name:lower()]=true end
    local n=0
    for _,entry in ipairs(plan.entries) do
        if entry.enabled and not used[entry.key] and #r.entries<50 then
            local copy=Rotation.new()
            for k in pairs(copy) do if entry[k]~=nil then copy[k]=entry[k] end end
            r.entries[#r.entries+1]=copy
            used[entry.key]=true
            n=n+1
        end
    end
    return n
end

return M
