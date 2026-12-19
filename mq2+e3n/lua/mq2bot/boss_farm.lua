-- One explicit route owns movement, combat, loot and handoffs. It never
-- enables a normal hunt or restores a running trip from disk.
local mq=require('mq')
local T=mq.TLO
local Plan=require('boss_plan')
local Schedule=require('boss_schedule')
local Drops=require('boss_gear')
local Config=require('config')
local Combat=require('combat')
local Loot=require('loot')
local Gear=require('gear')
local Raid=require('raid_tools')
local Nav=require('nav')
local Areas=require('areas')
local Targets=require('targets')
local Ready=require('readiness')
local Emergency=require('emergency')
local Recovery=require('recovery')
local M={}
local ZONE_SETTLE_MS=4000
local RETARGET_MS=250
local TARGET_RETRY_MS=750
local IDLE_MS=30000

local function zone() return (T.Zone.ShortName() or ''):lower() end
local function cursor() return (tonumber(T.Cursor.ID()) or 0)>0 end
local function windows()
    return T.Window('ConfirmationDialogBox').Open() or T.Window('TradeWnd').Open()
        or T.Window('GiveWnd').Open() or T.Window('LootWnd').Open()
end
local function peaceful(s)
    return s.addCount==0 and not T.Me.Combat() and T.Me.CombatState()~='COMBAT'
end
local function quiet()
    return not T.Me.Moving() and not T.Me.Casting() and not Nav.inUse() and not windows() and not cursor()
end

local function phase(f,key,note,now)
    f.phase,f.note,f.since=key,note,now
    f.quietSince,f.interrupted,f.waitSince=nil,nil,nil
    f.lastProgress,f.idleReason,f.travelProgress=now,nil,nil
end
local function log(s,f,msg)
    f.note=msg
    s.addLog('info','Boss Farm - '..msg)
    table.insert(f.history,1,msg)
    if #f.history>24 then table.remove(f.history) end
end
local function stopFight(s,f)
    if f.combat then Combat.stop(s) f.combat=nil end
    f.targetAt,f.add=nil,nil
end
local function release(s,f)
    Nav.stopMovement('porter')
    stopFight(s,f)
    if f.batch and f.batch.started then Loot.stop(s) end
    Gear.cancel(s)
    Ready.stop(s)
    s.hold,s.maintenance,s.lootBusy,s.transfer=nil,false,false,false
    f.allowRaid=false
    if s.raidJob and s.raidJob.auto then s.raidJob=nil end
end
function M.pause(s)
    local f=s.farm
    if not f then return end
    -- An interrupted startup scan has no item in flight. Discard its
    -- incomplete roster and allow a fresh attempt on explicit resume.
    if f.request and f.request.mode=='raid' then f.request=nil end
    f.review=f.review or f.request or f.pickup or s.transfer or cursor() or f.phase=='distribute'
    release(s,f)
end
function M.resume(s,cfg)
    local f=s.farm
    if not cfg.farm.enabled or f.review then
        s.pauseReason='Review bags and cursor. Stop and start a new route.'
        return false
    end
    if f.phase=='loot' and f.batch then
        if #f.batch.queue>0 then
            s.pauseReason='Loot interrupted. Check bags and start a new route.'
            return false
        end
        f.batch=nil
    end
    f.retry,f.since,f.checkAt=nil,mq.gettime(),nil
    f.lastProgress,f.travelProgress=f.since,nil
    return true
end
function M.stop(s)
    local f=s.farm
    if not f then return end
    release(s,f)
    s.farmReport={kills=f.kills,loot=f.loot,given=f.given,skips=f.skips,history=f.history}
    s.farm,s.zoneProfileKey=nil,nil
    s.farmNote=f.complete and 'Route complete. Back at the hub.' or 'Route stopped. '..(s.pauseReason or f.note)
end

function M.start(s,cfg)
    if not cfg.farm.enabled then return false,'Enable boss farming first.' end
    if s.engaged or s.groupJob or s.groupAction or s.raidJob or s.raidRequest or s.keyJob or s.gear.job or s.gear.request
            or require('update').busy then return false,'Stop the controller and finish other jobs first.' end
    if not cfg.profile or cfg.profile~=Config.identity() or Recovery.dead() or not quiet()
            or T.Me.Combat() or T.Me.CombatState()=='COMBAT' or (tonumber(T.SpawnCount('npc xtarhater')()) or 1)~=0 then
        return false,'Start in game while alive, stationary, out of combat and with a clear cursor.'
    end
    local plan,reason=Plan.build(cfg)
    if not plan then return false,reason end
    if not Plan.hasGate(plan.gate) then return false,'Gate item missing - '..plan.gate end
    -- Start where we are when it is already a destination. Rotate only
    -- this run's snapshot so earlier destinations still get a turn.
    for i,z in ipairs(plan.zones) do
        if z.zone==zone() then
            for _=2,i do table.insert(plan.zones,table.remove(plan.zones,1)) end
            break
        end
    end
    local now=mq.gettime()
    local f={plan=plan,cfg=Plan.settings(cfg,plan),profile=cfg.profile,i=1,n=1,kills=0,loot=0,given=0,skips=0,
        history={},lap=1}
    s.farm,s.farmReport,s.farmNote=f,nil,nil
    s.paused,s.engaged,s.refillStopped,s.startedAt=false,true,false,now
    s.pauseReason,s.death,s.deathEvent,s.lastFailure=nil,nil,false,nil
    phase(f,'arrive','Checking starting zone',now)
    log(s,f,'Starting '..#plan.zones..' zone route')
    return true
end

-- Count actual PC spawns instead of group names, cached layouts or raid size.
-- The raid filter is a subset of exactly the same search excluding myself.
function M.outsiders()
    local me=tonumber(T.Me.ID())
    if not me or me<=0 then return end
    local q='pc notid '..me
    local all=tonumber(T.SpawnCount(q)())
    local raid=tonumber(T.SpawnCount(q..' raid')())
    if not all or not raid or raid>all or raid<0 then return end
    return all-raid
end

local key=Plan.key
local function matches(unit,wanted)
    local id=tonumber(unit.ID()) or 0
    if id>0 and unit.Type()=='NPC' and unit.Dead()==false and unit.Targetable()~=false
            and key(unit.CleanName())==wanted then return unit,id end
end
local function exact(name)
    return matches(T.Spawn('npc = '..name),key(name))
end

-- Name filters can interpret pieces of NPC names as search arguments. On
-- a miss, check the actual zone list, retaining only IDs between ticks.
local function locate(f,name,now)
    local u,id=exact(name)
    if u then return u,id end
    local wanted=key(name)
    local scan=f.scan
    if not scan or now>=scan.refresh then
        scan={ids={},refresh=now+1000}
        f.scan=scan
        local function add(spawn)
            if spawn.Type()~='NPC' or spawn.Dead()~=false or spawn.Targetable()==false then return end
            local k,n=key(spawn.CleanName()),tonumber(spawn.ID())
            if n and n>0 then scan.ids[k]=n end
        end
        if mq.getAllSpawns then
            for _,spawn in ipairs(mq.getAllSpawns()) do add(spawn) end
        else
            scan.count,scan.index=tonumber(T.SpawnCount('npc targetable')()) or 0,1
            scan.refresh=math.huge
        end
    end
    if scan.index then
        for i=scan.index,math.min(scan.count,scan.index+31) do
            local spawn=T.NearestSpawn(i..',npc targetable')
            local n=tonumber(spawn.ID())
            if n and n>0 then scan.ids[key(spawn.CleanName())]=n end
            scan.index=i+1
        end
        if scan.index>scan.count then scan.index,scan.refresh=nil,now+1000 end
    end
    if scan.ids[wanted] then return matches(T.Spawn(scan.ids[wanted]),wanted) end
end
local function waitAtHub(f,now)
    -- A timer can change while walking to the porter. Only count circuits
    -- that actually visited a destination, and charge the hub delay once.
    if f.visited then
        f.lap,f.visited=f.lap+1,nil
        f.waitUntil=now+f.plan.delay*1000
    end
    f.i,f.n,f.pollAt=1,1,now
    phase(f,'wait','Waiting at hub for next circuit',now)
end

local function wait(f,now)
    if now<f.pollAt then return end
    f.pollAt=now+1000
    local left=math.ceil((f.waitUntil-now)/1000)
    local i,note=Schedule.pick(f,1,os.time())
    if left>0 or not i then
        local rest=left>0 and ('Hub wait %ds. '):format(left) or ''
        f.note=rest..(note or 'Next zone - '..f.plan.zones[i].zone)
        return
    end
    f.i=i
    phase(f,'porter','Finding '..f.plan.porter,now)
end

local function arrive(s,f,now,here)
    if f.expected and here~=f.expected then
        if here~=f.from then return 'Unexpected zone. Expected '..f.expected..', got '..here end
        return
    end
    if not f.settle or f.settleZone~=s.zoneKey then
        f.settle,f.settleZone=now+ZONE_SETTLE_MS,s.zoneKey
    end
    if now<f.settle then
        f.note=('Waiting for %s to load (%ds)'):format(here,math.ceil((f.settle-now)/1000))
        return
    end
    if not quiet() or not peaceful(s) then
        if now-f.since>60000 then return 'Travel did not settle.' end
        return
    end
    f.expected,f.from,f.settle,f.checkAt,f.busy=nil,nil,nil,nil,nil
    f.zone=s.zoneKey
    f.scan,f.searchAt,f.encounter=nil,nil,nil
    if here==f.plan.hub then
        if f.i>#f.plan.zones then
            if not f.plan.repeatRoute then
                log(s,f,'Route complete')
                f.complete=true
                return
            end
            waitAtHub(f,now)
        else
            phase(f,'porter','Finding '..f.plan.porter,now)
        end
    elseif f.plan.zones[f.i] and here==f.plan.zones[f.i].zone then
        f.visited=true
        f.zoneReady=now+10000
        log(s,f,'Arrived in '..here)
        phase(f,'find','Checking players and bosses',now)
    else
        phase(f,'gate','Returning to hub before starting route',now)
    end
    if f.plan.give and not f.scanned and (f.phase=='porter' or f.phase=='find') then
        phase(f,'scan','Preparing the raid gear scan',now)
    end
end

local function scanRaid(s,f,now)
    if not f.request then
        if now-f.since>30000 then return 'Join a raid and stand still to scan route gear.' end
        if (tonumber(T.Raid.Members()) or 0)<2 or not quiet() or not peaceful(s) or s.raidJob
                or s.autoMem or s.buffWork then
            f.note='Waiting for raid and character before the gear scan'
            return
        end
        f.note='Scanning raid gear once for this route'
    end
    local ready,reason=Drops.scan(s,f,now)
    if not ready then return reason end
    log(s,f,'Route gear ready. '..s.gear.note)
    if zone()==f.plan.hub then
        phase(f,'porter','Finding '..f.plan.porter,now)
    else
        f.zoneReady=now+10000
        phase(f,'find','Checking players and bosses',now)
    end
end

local function travel(f,now,where)
    f.expected,f.from,f.settle=where,zone(),nil
    phase(f,'arrive','Waiting to zone into '..where,now)
end

local function porter(s,f,now)
    if f.lap>1 then
        local i=Schedule.pick(f,f.i,os.time())
        if not i then
            Nav.stopMovement('porter')
            f.porter,f.retry,f.moveAt=nil,nil,nil
            return waitAtHub(f,now)
        end
        f.i=i
    end
    if now-f.since>75000 then return 'Could not reach the porter. Check NPC name and mesh.' end
    if not peaceful(s) or windows() or cursor() then return 'Interrupted at the porter.' end
    if s.raidJob or T.Me.Casting() then return end
    local u,id=exact(f.plan.porter)
    if not u then Nav.stopMovement('porter') f.note='Waiting for '..f.plan.porter return end
    if f.porter and f.porter~=id then Nav.stopMovement('porter') f.retry=nil end
    f.porter=id
    local block=Areas.destination(f.cfg,u)
    if block then return block end
    if tonumber(T.Target.ID())~=id then
        if T.Me.Combat() then return 'Target changed during combat.' end
        if not f.retry then
            mq.cmdf('/target id %d',id)
            f.retry=now+3000
        elseif now>=f.retry then f.note='Waiting for porter target' end
        return
    end
    if T.Target.Type()~='NPC' or (T.Target.CleanName() or ''):lower()~=f.plan.porter:lower() then return 'Porter changed.' end
    local distance=tonumber(u.Distance3D()) or math.huge
    if distance>15 or u.LineOfSight()==false then
        f.travelProgress=f.travelProgress or {}
        Nav.trackTravel(f.travelProgress,distance,now)
        f.lastProgress=f.travelProgress.progress
        if not Nav.isActive('porter') and now>=(f.moveAt or 0) then
            local ok,reason=Nav.moveToSpawn(id,7,'porter',false)
            if not ok then return reason end
            f.moveAt=now+2500
        end
        f.note='Approaching '..f.plan.porter
        return
    end
    Nav.stopMovement('porter')
    if not quiet() then return end
    if not Plan.hasGate(f.plan.gate) then return 'Gate item missing before departure.' end
    local dest=f.plan.zones[f.i].zone
    f.porter,f.retry,f.moveAt=nil,nil,nil
    log(s,f,'Requesting '..dest)
    travel(f,now,dest)
    mq.cmdf('/say %s',dest)
end

local function gate(s,f,now)
    if now-f.since>180000 then return 'Gate unavailable. Check item cooldown, aggro and cursor.' end
    if not peaceful(s) or not quiet() or s.raidJob or s.gear.job or s.gear.request then return end
    local name=f.plan.gate
    if not Plan.hasGate(name) then return 'Gate item missing - '..name end
    if not T.Me.ItemReady('='..name)() then f.note='Waiting for '..name return end
    travel(f,now,f.plan.hub)
    mq.cmdf('/useitem "%s"',name)
end

local function leave(s,f,now)
    f.allowRaid=false
    f.i,f.n,f.id,f.batch,f.boss=f.i+1,1,nil,nil,nil
    phase(f,'gate','Returning to '..f.plan.hub,now)
end
local function nextBoss(s,f,now)
    Schedule.checked(f,f.plan.zones[f.i].bosses[f.n],os.time())
    f.revisits,f.searchAt,f.encounter=nil,nil,nil
    f.n,f.id,f.batch,f.boss,f.fought,f.corpseAt=f.n+1,nil,nil,nil,nil,nil
    phase(f,'find','Checking next boss',now)
end

-- Retry the current step, never the route. The normal phase handlers
-- still validate destination, outsiders, targets and inventory on retry.
local function recoverIdle(s,f,now,here)
    local step=f.phase
    if step=='wait' or step=='distribute' or step=='loot' or f.review or f.request
            or f.pickup or s.transfer or s.gear.job or s.gear.request or s.raidJob
            or s.maintenance or s.autoMem or s.buffWork or T.Me.Casting()
            or not peaceful(s) or windows() or cursor()
            or (T.Me.Moving() and not Nav.isActive('porter')) then
        f.lastProgress=now
        return
    end
    if now-f.lastProgress<IDLE_MS then return end
    if step=='arrive' then
        if not f.expected or here~=f.from or not quiet() then return end
        step=f.expected==f.plan.hub and 'gate' or 'porter'
        f.from,f.expected,f.settle=nil,nil,nil
    elseif step=='porter' then
        Nav.stopMovement('porter')
        f.porter,f.retry,f.moveAt=nil,nil,nil
    elseif step=='fight' then
        stopFight(s,f)
        local boss=f.encounter
        if boss and boss.clearedAt then
            boss.clearAt,boss.clearedAt=now,nil
        end
    elseif step=='find' then
        if s.hold or Raid.holding(s,f.cfg,now) then return end
        f.searchAt,f.scan=nil,nil
    elseif step=='corpse' then
        if not f.idleReason then return end
    elseif step~='scan' and step~='gate' then return end
    phase(f,step,'Resuming '..step,now)
    log(s,f,'Resuming '..step..' after 30 seconds idle')
end

local function attackSelected(s,f)
    if not f.combat then Combat.start(s,f.cfg) f.combat=true end
    Combat.tick(s,f.cfg)
    f.note=s.modules.combat.status
end

-- The nearest attacker can change on every frame. Stay on one live
-- extended target until it dies, leaves aggro or becomes ineligible.
-- Its pending /target never shares a timer or an ID with the named.
local function attacker(s,f,id)
    return id>0 and (tonumber(T.SpawnCount('npc xtarhater id '..id)()) or 0)>0
        and Targets.allowed(s,f.cfg,T.Spawn(id))
end
local function defend(s,f,now)
    f.quietSince,f.waitSince=nil,nil
    local selected=tonumber(T.Target.ID()) or 0
    local add=f.add
    local skip
    if add and not attacker(s,f,add.id) then
        stopFight(s,f)
    elseif add and selected~=add.id and add.since and now-add.since>=3000 then
        -- A stubborn target must not block the rest of the pack. Give
        -- another attacker a turn, then reconsider this one next time.
        skip=add.id
        stopFight(s,f)
    end
    if not f.add then
        local id=attacker(s,f,selected) and selected or Targets.find(s,f.cfg,true,nil,skip)
        if not id and skip and attacker(s,f,skip) then id=skip end
        if not id then
            f.note='Waiting for a targetable attacker or for aggro to clear'
            return
        end
        f.add={id=id}
    end
    add=f.add
    if selected~=add.id then
        if not add.since and f.combat then Combat.releaseTarget() end
        if now>=(add.retry or 0) then
            add.since,add.retry=add.since or now,now+TARGET_RETRY_MS
            mq.cmdf('/target id %d',add.id)
        end
        f.note=('Targeting attacker  /  %d on aggro'):format(s.addCount)
        return
    end
    if not Targets.allowed(s,f.cfg,T.Target) then return stopFight(s,f) end
    add.since,add.retry=nil,nil
    attackSelected(s,f)
    f.note=('%d on aggro  /  %s'):format(s.addCount,f.note)
end

local function engageBoss(s,f,now)
    local id,boss=f.id,f.encounter
    local selected=tonumber(T.Target.ID()) or 0
    -- EQ can auto-select an incoming add during summon, clear or retarget.
    -- Keep the boss as the sole attack target until its death is confirmed.
    local switched=selected~=0 and selected~=id
    local unexpected=switched and peaceful(s) and T.Target.Type()~='Corpse'
    if boss.clearAt then
        if unexpected then return 'Target changed during bot summon.' end
        if now<boss.clearAt then return end
        boss.clearAt,boss.clearedAt=nil,now
        f.note='Clearing target before retargeting '..f.boss
        mq.cmd('/target clear')
        return
    end
    if boss.clearedAt then
        -- Require an observed clear, then a fresh selection of the original
        -- live spawn. Never attack through a delayed or ignored command.
        if unexpected then return 'Target changed during boss retarget.' end
        if not f.targetAt then
            if selected==id and now-boss.clearedAt>3000 then
                if not peaceful(s) then
                    -- The idle timer cannot fire while attackers are present.
                    boss.clearAt,boss.clearedAt=now,nil
                else
                    f.note='Waiting for target clear. Retrying after 30 seconds idle.'
                end
                return
            end
            if selected==id or now-boss.clearedAt<RETARGET_MS then return end
            f.note='Retargeting '..f.boss
        elseif selected==id then
            if now-f.targetAt<RETARGET_MS then return end
            if key(T.Target.CleanName())~=key(f.boss) then return 'Boss identity changed.' end
            boss.clearedAt=nil
        end
    end
    if selected~=id then
        if not f.targetAt and f.combat then Combat.releaseTarget() end
        if f.targetAt and now-f.targetAt<TARGET_RETRY_MS then return end
        if unexpected and f.targetAt then
            if now-f.targetAt>3000 then return 'Target changed. Check the encounter.' end
            return
        end
        if f.targetAt and peaceful(s) and selected==0 then
            f.note='Waiting for boss target. Retrying after 30 seconds idle.'
            return
        end
        f.targetAt=now
        mq.cmdf('/target id %d',id)
        return
    end
    f.targetAt=nil
    if T.Target.Type()~='NPC' or T.Target.Dead()~=false then return 'Lost the intended NPC.' end
    local allowed,reason=Targets.allowed(s,f.cfg,T.Target)
    if not allowed then return reason end
    attackSelected(s,f)
    if s.stats.engaged[id] then f.fought=true end
end

local function find(s,f,now)
    local entry=f.plan.zones[f.i]
    local boss=entry.bosses[f.n]
    if f.lap>1 then
        local wall=os.time()
        while boss and Schedule.when(f,boss,wall)>wall do
            f.n,f.searchAt=f.n+1,nil
            boss=entry.bosses[f.n]
        end
    end
    if not boss then return leave(s,f,now) end
    if not peaceful(s) or not quiet() or s.raidJob or Raid.holding(s,f.cfg,now) then return end
    local reserve=f.cfg.loot.pauseLow and f.cfg.loot.reserve or 0
    if not s.freeSlots or s.freeSlots<=reserve then return 'Free bag space before pulling another boss.' end
    s.quiet=true
    if Ready.wait(s,f.cfg,now) then f.note=s.hold return end
    if f.cfg.rotation.enabled and f.cfg.rotation.auto and not s.autoPlan then
        f.note=s.buildStatus or 'Building rotation'
        if now-f.since>45000 then return 'Check the automatic rotation.' end
        return
    end
    local u,id=locate(f,boss.name,now)
    if not u then
        f.searchAt=f.searchAt or now
        f.note='Checking spawns for '..boss.name
        if now<math.max(f.zoneReady,f.searchAt+2000) or f.scan.index then return end
        log(s,f,boss.name..' not found in '..entry.zone..' after rechecking')
        return nextBoss(s,f,now)
    end
    local ok,why=Targets.allowed(s,f.cfg,u)
    if not ok then
        log(s,f,'Skipping '..boss.name..' - '..why)
        return nextBoss(s,f,now)
    end
    if (tonumber(T.Raid.Members()) or 0)<2 then
        f.note='Waiting for raid'
        if now-f.since>30000 then return 'Join a raid before fighting.' end
        return
    end
    f.id,f.boss,f.encounter=id,boss.name,{id=id}
    log(s,f,'Engaging '..f.boss)
    phase(f,'fight','Targeting '..f.boss,now)
end

local function fight(s,f,now)
    local u=T.Spawn(f.id)
    local kind=u.Type()
    if kind=='Corpse' or kind=='NPC' and u.Dead() then
        stopFight(s,f)
        Schedule.checked(f,f.plan.zones[f.i].bosses[f.n],os.time())
        if not f.fought then
            log(s,f,'Did not engage '..f.boss..'. Skipping corpse.')
            return nextBoss(s,f,now)
        end
        f.kills=f.kills+1
        f.encounter=nil
        if T.Target.ID()==f.id then mq.cmd('/target clear') end
        log(s,f,'Defeated '..f.boss)
        phase(f,'corpse','Waiting for combat to end',now)
        return
    end
    if kind~='NPC' or key(u.CleanName())~=key(f.boss) then
        stopFight(s,f)
        f.corpseAt=f.corpseAt or now
        if now-f.corpseAt>5000 then
            log(s,f,'Lost '..f.boss..'. No confirmed corpse.')
            return nextBoss(s,f,now)
        end
        return
    end
    f.corpseAt=nil
    if now-f.since>1800000 then return 'Boss encounter exceeded 30 minutes.' end
    if s.blocked[f.id] and s.blocked[f.id].untilMs>now then
        stopFight(s,f)
        if not peaceful(s) then return 'Boss unreachable during combat.' end
        log(s,f,'Could not reach '..f.boss)
        return nextBoss(s,f,now)
    end
    return engageBoss(s,f,now)
end

local function corpse(s,f,now)
    if not peaceful(s) then
        f.quietSince,f.waitSince=nil,nil
        return
    end
    if not quiet() or s.raidJob or Raid.holding(s,f.cfg,now) then
        f.quietSince=nil
        f.waitSince=f.waitSince or now
        if now-f.waitSince>120000 then return 'Check raid recovery or bags before looting.' end
        return
    end
    f.waitSince=nil
    f.quietSince=f.quietSince or now
    if now-f.quietSince<1200 then return end
    if f.batch and f.batch.finished then
        phase(f,'distribute','Resuming equipment checks',now)
        return
    end
    if f.idleReason then
        f.note=('%s. Retrying in %ds'):format(f.idleReason,math.max(0,math.ceil((f.lastProgress+IDLE_MS-now)/1000)))
        return
    end
    local dead=T.Spawn('npccorpse id '..f.id)
    if tonumber(dead.ID())~=f.id or dead.Type()~='Corpse' then
        if now-f.quietSince<6000 then return end
        log(s,f,'No NPC corpse for '..f.boss..' with the original spawn ID.')
        if f.batch and #f.batch.queue>0 then
            f.batch.finished,f.batch.revisit=true,nil
            phase(f,'distribute','Checking equipment already collected',now)
            return
        end
        return nextBoss(s,f,now)
    end
    if Areas.destination(f.cfg,dead) then return 'Boss corpse or route is blacklisted.' end
    phase(f,'loot','Collecting '..f.boss..' equipment',now)
end

local function distribute(s,f,now)
    if now-f.since>600000 then return 'Gear distribution timed out. Check the raid.' end
    if not f.request and not f.pickup and (not quiet() or not peaceful(s) or s.raidJob) then return end
    if not f.request and not f.pickup and #f.batch.queue==0 then
        -- A second copy of a lore drop may be collectible only after its
        -- first copy was verified on a bot. Never revisit on a failed give.
        if f.batch.revisit and (f.revisits or 0)<20 then
            f.revisits,f.batch=(f.revisits or 0)+1,nil
            phase(f,'corpse','Rechecking duplicate lore equipment',now)
            return
        end
        log(s,f,'Finished '..f.boss..'. '..f.given..' verified handoffs this run.')
        return nextBoss(s,f,now)
    end
    local done,why=Drops.distribute(s,f,now)
    if why then return why end
    if done then return nextBoss(s,f,now) end
end

local function occupied(s,f,now)
    if not f.busy then
        f.busy=true
        f.skips=f.skips+1
        if f.plan.repeatRoute then
            local wall=os.time()
            for _,b in ipairs(f.plan.zones[f.i].bosses) do
                if Schedule.when(f,b,wall)<=wall then Schedule.checked(f,b,wall) end
            end
        end
        log(s,f,'Player outside raid in '..zone()..'. Skipping zone.')
    end
    -- Do not begin another pull, loot click or handoff after an arrival.
    -- Settle a command already issued before travelling.
    if f.request and f.request.mode=='give' and s.gear.job and s.gear.job.sent then
        if now-f.request.at>20000 then Drops.skipGive(s,f,now,'Equipment verification timed out.') end
        return
    end
    if f.pickup or (f.request and f.request.mode=='give') then
        if f.request and f.request.ok then Drops.distribute(s,f,now)
        else Drops.skipGive(s,f,now,'Player entered zone.') end
        return
    end
    if f.request and f.request.done and not f.request.ok then return f.request.message end
    if cursor() and not s.transfer then return 'Player arrived during pickup. Check cursor before continuing.' end
    if s.transfer and f.batch and not f.batch.finished then
        Loot.boss(s,f.cfg,f.batch,now)
        return
    end
    if f.phase=='fight' and f.fought and s.addCount>0 and
            (tonumber(T.SpawnCount('npc xtarhater id '..f.id)()) or 0)>0 then
        return fight(s,f,now)
    end
    release(s,f)
    f.request,f.combat,f.fought=nil,nil,nil
    leave(s,f,now)
end

function M.tick(s,cfg,now)
    local f=s.farm
    if not cfg.farm.enabled then f.complete=true return end
    if f.profile~=Config.identity() then return 'Character changed.' end
    if s.groupAction or s.groupJob or s.raidRequest or s.keyJob then return 'Finish other bot commands first.' end
    local here=zone()
    if f.plan.repeatRoute then Schedule.sync(f,s.timers,os.time()) end
    if f.phase=='arrive' or s.zoneKey==f.zone then recoverIdle(s,f,now,here) end
    if f.phase=='arrive' then return arrive(s,f,now,here) end
    if s.zoneKey~=f.zone then return 'Unexpected zone or instance change.' end
    if f.returning then return Drops.stow(s,f,now,IDLE_MS) end
    if f.phase=='gate' then return gate(s,f,now) end
    if f.phase=='scan' and here==f.plan.hub then return scanRaid(s,f,now) end
    if f.phase=='porter' then return porter(s,f,now) end
    if f.phase=='wait' then return wait(f,now) end
    if here~=f.plan.zones[f.i].zone then return 'Destination changed.' end
    if f.busy or not f.fought or now>=(f.checkAt or 0) or f.phase~='fight' then
        local outside=M.outsiders()
        if not outside then return 'Cannot verify who is in zone.' end
        f.checkAt=now+300
        if outside>0 or f.busy then return occupied(s,f,now) end
    end
    if f.phase=='scan' then return scanRaid(s,f,now) end
    if f.interrupted or (not peaceful(s) and (f.phase=='loot' or f.phase=='distribute')) then
        if f.pickup or f.request then
            if f.request and f.request.ok then Drops.distribute(s,f,now)
            else Drops.skipGive(s,f,now,'Combat interrupted the give.') end
            return
        end
        if cursor() and not s.transfer then return 'Unexpected item on cursor during combat.' end
        if f.phase=='loot' then
            f.interrupted=true
            f.note='Combat interrupted loot. Checking the last drop.'
            local ready,err=Loot.suspendBoss(s,f.cfg,f.batch,now)
            if not ready then return err end
        end
        phase(f,'corpse','Waiting for combat to end before resuming '..f.boss,now)
        return
    end
    f.allowRaid=f.phase=='fight' or f.phase=='corpse' or f.phase=='find'
    if f.phase=='find' or f.phase=='fight' or f.phase=='corpse' then
        s.maintenance=false
        Ready.tick(s,f.cfg,now,peaceful(s))
        local pause=Emergency.tick(s,f.cfg,now,peaceful(s))
        if pause then return pause end
        if s.maintenance or s.raidJob then return end
        if f.phase~='fight' and s.addCount>0 then
            return defend(s,f,now)
        elseif f.phase~='fight' and (f.combat or f.add) then
            stopFight(s,f)
            if T.Target.Type()=='Corpse' then mq.cmd('/target clear') end
            if f.phase=='corpse' then f.note='Aggro clear. Returning to '..f.boss end
            return
        end
    end
    if f.phase=='find' then return find(s,f,now) end
    if f.phase=='fight' then return fight(s,f,now) end
    if f.phase=='corpse' then return corpse(s,f,now) end
    if f.phase=='loot' then
        f.batch=f.batch or Drops.batch(s,f)
        Loot.boss(s,f.cfg,f.batch,now)
        f.note=s.modules.loot.status
        if f.batch.finished then
            Loot.stop(s)
            if f.batch.retryOpen then
                phase(f,'corpse','Waiting to retry corpse',now)
                f.idleReason=f.batch.error
                f.batch.started,f.batch.finished,f.batch.error,f.batch.retryOpen=nil,nil,nil,nil
                return
            end
            if f.batch.error then return f.batch.error end
            phase(f,'distribute','Checking empty slots',now)
        end
        return
    end
    if f.phase=='distribute' then return distribute(s,f,now) end
    return 'Unknown route step.'
end

return M
