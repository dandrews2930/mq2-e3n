-- Live raid snapshots, saved layouts and explicit, paced roster jobs.
local mq=require('mq')
local T=mq.TLO
local Keys=require('bot_keys')
local Data=require('bot_data')
local Config=require('config')
local Recovery=require('recovery')
local Gear=require('gear')
local M={}
function M.reset(s)
    Gear.reset(s)
    s.botCache,s.botNames,s.botMap,s.importedRaids={},{},{},{}
    s.liveBots={raid={},party={},slots={},extra={},count=0}
    s.raidJob,s.raidRequest,s.comparison,s.raidSeen,s.gearSeen=nil,nil,nil,nil,nil
    s.cacheNote,s.refreshBots,s.raidNote=nil,false,nil
    s.nextRaid,s.nextRefill,s.raidZone,s.raidRetry=0,0,nil,0
    s.afterRaid,s.refillStopped=nil,false
end
function M.put(slots,at,name)
    if at<1 or at>72 or at%1~=0 or not Keys.valid(name) then return end
    for i,v in pairs(slots) do
        if v:lower()==name:lower() then slots[i]=slots[at] break end
    end
    slots[at]=name
end
function M.save(raid,name)
    name=(name or ''):match('^%s*(.-)%s*$')
    if name=='' or #name>48 or name:find('[%c#]') then return false,'Choose a layout name without #.' end
    if not next(raid.slots) then return false,'Add at least one member.' end
    raid.saved[name]=Data.copy(raid.slots)
    raid.selected=name
    return true,'Saved '..name..'.'
end
local function quiet(s)
    local me=T.Me
    return not s.paused and not s.groupJob and not s.groupAction and not s.lootBusy and not s.transfer
        and not s.buffWork and not s.autoMem and not me.Moving() and not me.Casting()
        and not me.Combat() and me.CombatState()~='COMBAT' and (T.Target.Type()~='NPC' or T.Target.Dead())
        and (tonumber(T.SpawnCount('npc xtarhater')()) or 0)==0 and (tonumber(T.Cursor.ID()) or 0)==0
        and not T.Window('LootWnd').Open() and not T.Window('ConfirmationDialogBox').Open()
end
local function finish(s,message)
    s.raidJob,s.raidRequest,s.raidNote=nil,nil,message
    s.nextRefill=mq.gettime()+30000
end
local function leader()
    return T.Raid.Leader.Name()==T.Me.Name()
end
local function plan(s,cfg)
    local a=cfg.raid
    if a.maintain and not s.refillStopped and not s.paused and a.selected~='' then
        return a.saved[a.selected]
    end
end
function M.stopRefill(s)
    s.afterRaid,s.refillStopped=nil,true
    if s.raidJob and s.raidJob.auto then s.raidJob=nil end
end
-- Reserve the gap before the next pull. Loot already in progress can finish,
-- and fresh aggro always takes precedence over raid maintenance.
function M.holding(s,cfg,now)
    local layout=plan(s,cfg)
    if not layout or s.zoneKey~=s.raidZone then return false end
    local pending=s.afterRaid
    return (s.raidJob and s.raidJob.auto) or (pending and pending.plan==layout
        and pending.holdUntil and now<pending.holdUntil and leader()) or false
end
-- Observe combat even with the main controller idle and the raid page closed.
-- Raid damage covers manual bot fights where the player never auto-attacks.
local function observe(s,cfg,now)
    local layout=plan(s,cfg)
    if not layout or not s.zoneKey or not T.Raid or (tonumber(T.Raid.Members()) or 0)<1
            or Recovery.dead() or s.deathEvent then
        s.afterRaid=nil
        return
    end
    local pending=s.afterRaid
    if pending and (pending.plan~=layout or now>=pending.expires) then s.afterRaid=nil end
    local last=cfg.monitor.dps and s.meter and s.meter.zone==s.zoneKey and s.meter.last
    local fighting=T.Me.Combat() or T.Me.CombatState()=='COMBAT'
        or (tonumber(T.SpawnCount('npc xtarhater')()) or 0)>0
        or (last and now-last<1200)
    if fighting then
        if s.raidJob and s.raidJob.auto then s.raidJob=nil end
        local event=s.afterRaid
        if not event or event.unlock or event.retry then
            event={plan=layout}
            s.afterRaid=event
        end
        event.due,event.expires,event.holdUntil=now+800,now+180000,now+30000
        return
    end
    pending=s.afterRaid
    if pending then
        if now<pending.due then return end
        if pending.unlock and (T.Raid.Locked() or not leader() or (tonumber(T.Raid.Members()) or 0)>=72) then return end
        return layout
    end
    -- Periodic checks are still limited to a running controller.
    if s.engaged and cfg.combat.useBots and now>=s.nextRefill then return layout end
end
local function begin(s,cfg,mode,slots,auto,now)
    if not next(slots) then return finish(s,'Load or capture a layout first.') end
    if not auto and not quiet(s) then return finish(s,'Try again out of combat with a free cursor.') end
    if mode=='apply' and (not leader() or not T.Raid.Locked()) then
        return finish(s,'The raid leader must lock the raid before applying groups.')
    end
    if mode=='fill' and s.liveBots.count>0 and (not leader() or (T.Raid.Locked() and not auto)) then
        return finish(s,'Fill needs the raid leader and an unlocked raid.')
    end
    if mode~='fill' and mode~='apply' then return finish(s,'Unknown raid action.') end
    s.raidJob={slots=Data.copy(slots),auto=auto,mode=mode,zone=s.zoneKey,next=now,i=1,changed=0,skips=0,
        pending={},seen={},untilMs=now+300000,spawns=0,deferred=0,
        plan=auto and slots or nil,retry=auto and s.afterRaid and s.afterRaid.retry}
    if mode=='fill' then s.afterRaid=nil end
    s.raidNote=mode=='fill' and 'Checking missing bots' or 'Checking assignments'
end
local function spawned(name)
    local unit=T.Spawn('= '..name)
    return (tonumber(unit.ID()) or 0)>0 and (unit.CleanName() or ''):lower()==name:lower()
        and unit.Type()~='Corpse' and not unit.Dead()
end
function M.delay(raid)
    return math.max(100,math.min(1000,math.floor(tonumber(raid.fillDelay) or 150)))
end
-- Keep a small window of names in flight. A slow spawn must not block the
-- next bot, but wait for raid confirmation before sending another invite.
local function fill(s,j,now)
    local locked=T.Raid.Locked()
    if s.liveBots.count>0 and (not leader() or (locked and not j.auto)) then return finish(s,'Raid locked or leadership changed.') end
    local raid=s.liveBots.raid
    -- A raid lock prevents new invites. Bots already assigned to a group
    -- can respawn in their seats without issuing any raid-window commands.
    local spawnOnly=j.auto and (locked or s.liveBots.count>=72)
    local reserved,inviting=0,false
    for i=#j.pending,1,-1 do
        local p=j.pending[i]
        local live=raid[p.key]
        local present=not (live and live.here) and spawned(p.name)
        local done=live and (live.here or p.invited or present)
        if spawnOnly and not live and present then
            done=true
            j.deferred=j.deferred+1
        end
        local expired=p.invited and now-p.invited>=6000
            or (not p.invited and p.sent and now-p.sent>=7000 and not present)
        if done or expired or not (s.botMap[p.key] and s.botMap[p.key].owned) then
            table.remove(j.pending,i)
            if not done then j.skips=j.skips+1 end
        else
            if not live then reserved=reserved+1 end
            if p.invited then inviting=true end
        end
    end
    local self=T.Me.Name():lower()
    while j.i<=72 and #j.pending<6 do
        local name=j.slots[j.i]
        local k=Keys.valid(name) and name:lower()
        local bot=k and s.botMap[k]
        local live=k and raid[k]
        if bot and bot.owned and k~=self and not j.seen[k] and not (live and (live.here or spawned(name))) then
            if not spawnOnly and not live and s.liveBots.count+reserved>=72 then
                if reserved>0 then break end
                return finish(s,'Raid full.')
            end
            j.seen[k]=true
            j.pending[#j.pending+1]={key=k,name=name}
            if not live then reserved=reserved+1 end
        end
        j.i=j.i+1
    end
    if #j.pending==0 then
        local msg=('Fill complete. %d spawn requests, %d invites, %d unavailable.'):format(j.spawns,j.changed,j.skips)
        if j.auto and j.skips>0 and not j.retry then
            s.afterRaid={plan=j.plan,due=now+5000,expires=now+120000,holdUntil=now+10000,retry=true}
            msg=msg..' Retrying missing bots in 5 seconds.'
        elseif j.deferred>0 then
            s.afterRaid={plan=j.plan,due=now+500,expires=now+300000,unlock=true}
            msg=msg..(' %d invites waiting for an unlocked raid with space.'):format(j.deferred)
        end
        if j.auto and (j.spawns>0 or j.changed>0 or j.skips>0) then s.addLog('info',msg) end
        return finish(s,msg)
    end
    if not spawnOnly and s.liveBots.count+reserved>72 then return finish(s,'Raid capacity changed. Check the plan.') end
    local nextSpawn
    for _,p in ipairs(j.pending) do
        if not p.invited then
            if spawned(p.name) then
                if not spawnOnly and not raid[p.key] and not inviting and s.liveBots.count<72 then
                    mq.cmdf('/raidinvite %s',p.name)
                    p.invited,j.changed=now,j.changed+1
                    s.raidNote='Inviting '..p.name
                    return
                end
            elseif not p.sent and not nextSpawn then nextSpawn=p end
        end
    end
    if nextSpawn then
        mq.cmdf('/say ^spawn %s',nextSpawn.name)
        j.spawns=j.spawns+1
        nextSpawn.sent=now
        s.raidNote='Spawning '..nextSpawn.name
    end
end
local function findRow(list,name)
    for i=1,math.min(72,tonumber(list.Items()) or 0) do
        if (list.List(i,2)() or ''):lower()==name:lower() then return i end
    end
end
local function assign(s,j,now)
    if not leader() or not T.Raid.Locked() then return finish(s,'Stopped. Lock or leadership changed.') end
    local win=T.Window('RaidWindow')
    if not win.Open() then
        if j.opened then return finish(s,'Open RaidWindow and try again.') end
        win.DoOpen()
        j.opened,j.next=true,now+550
        return
    end
    if j.wait then
        local row=s.liveBots.raid[j.wait]
        if row and row.group==j.dest then
            j.changed,j.wait=j.changed+1,nil
        elseif now-j.sent>3500 then return finish(s,'Move unconfirmed. Check the live raid before retrying.')
        else return end
    end
    if j.row then
        local list=win.Child(j.list)
        local actual=findRow(list,j.member)
        if actual~=j.row or tonumber(list.SelectedIndex())~=actual then return finish(s,'Selection changed. Move cancelled.') end
        mq.cmdf('/notify RaidWindow RAID_Group%dButton LeftMouseUp',j.dest)
        j.wait,j.sent,j.next,j.row=j.member:lower(),now,now+450,nil
        return
    end
    -- Recalculate after every move. Never evict a player or disband a group.
    local occupancy={}
    for _,row in pairs(s.liveBots.raid) do occupancy[row.group]=(occupancy[row.group] or 0)+1 end
    local blocked=0
    for i=1,72 do
        local name=j.slots[i]
        local k=name and name:lower()
        local row=k and s.liveBots.raid[k]
        local dest=math.ceil(i/6)
        if row and row.group~=dest and s.botMap[k] and s.botMap[k].owned then
            if (occupancy[dest] or 0)<6 then
                j.list=row.group==0 and 'RAID_NotInGroupPlayerList' or 'RAID_PlayerList'
                j.row=findRow(win.Child(j.list),name)
                if not j.row then return finish(s,'Missing raid row for '..name) end
                j.dest,j.member,j.next=dest,name,now+180
                mq.cmdf('/notify RaidWindow %s ListSelect %d',j.list,j.row)
                s.raidNote='Moving '..name..' to group '..dest
                return
            else blocked=blocked+1 end
        end
    end
    finish(s,('Applied %d moves. %d blocked by full groups.'):format(j.changed,blocked))
end
local function tick(s,cfg,now)
    if s.raidZone~=s.zoneKey then
        s.raidJob,s.raidRequest,s.raidZone,s.afterRaid=nil,nil,s.zoneKey,nil
        s.nextRaid,s.nextRefill=0,now+3000
    end
    local auto
    if s.farm then
        s.raidRequest=nil
        if s.farm.allowRaid and not s.paused then auto=observe(s,s.farm.cfg,now) end
        if s.gear.request and s.gear.request~=s.farm.request and s.gear.request.mode~='cancel' then
            s.gear.request=nil
        end
    else auto=observe(s,cfg,now) end
    local visible=s.raidSeen and now-s.raidSeen<400
    local gear=s.gear.job or s.gear.request
    if not (visible or gear or s.refreshBots or s.raidJob or s.raidRequest or auto) then return end
    if not s.zoneKey or not cfg.profile or cfg.profile~=Config.identity() or Recovery.dead() then
        Gear.cancel(s)
        return finish(s,'Waiting for a living character.')
    end
    if s.raidRequest=='cancel' then s.afterRaid=nil return finish(s,'Raid job cancelled.') end
    if now<s.nextRaid and not s.raidRequest and not s.refreshBots and not s.gear.request
            and not (s.gear.job and s.gear.job.give) then
        if gear then Gear.tick(s,cfg,now) end
        return
    end
    s.nextRaid=now+((s.raidJob or gear) and 170 or 520)
    Gear.load(s,cfg)
    if not s.cacheNote or s.refreshBots then Data.refresh(s) s.comparison=nil end
    Data.live(s)
    Data.directory(s,cfg)
    if gear then Gear.tick(s,cfg,now) end
    if s.gearSeen and now-s.gearSeen<400 then
        if s.gear.bagPane then
            if not gear then s.gear.packs=require('bag_upgrades').packs() end
        else Data.compare(s,cfg) end
    end
    if s.raidRequest and not s.raidJob then
        local mode=s.raidRequest
        s.raidRequest=nil
        begin(s,cfg,mode,cfg.raid.slots,false,now)
    elseif not s.raidJob and auto and not gear then
        s.nextRefill=now+4000
        if s.liveBots.count>0 and leader() and quiet(s) then
            begin(s,cfg,'fill',auto,true,now)
        elseif s.afterRaid then
            s.raidNote=not leader() and 'Raid refill waiting for raid leadership.'
                or (T.Target.Type()=='NPC' and 'Raid refill waiting for a clear NPC target.'
                or 'Raid refill waiting for looting, movement or casting to finish.')
            s.afterRaid.due=now+500
        end
    end
    local j=s.raidJob
    if not j then return end
    if j.zone~=s.zoneKey or now>j.untilMs or (j.auto and (j.plan~=plan(s,cfg) or s.liveBots.count==0 or not leader())) then
        return finish(s,'Raid work stopped. Check combat, cursor and roster settings.')
    end
    if not quiet(s) or gear then
        if not j.auto then return finish(s,'Raid work stopped. Check combat, cursor and roster settings.') end
        s.raidNote='Raid refill waiting for a quiet moment.'
        return
    end
    if now<j.next then return end
    if j.mode=='apply' then assign(s,j,now) else
        local delay=M.delay(cfg.raid)
        j.next,s.nextRaid=now+delay,now+delay
        fill(s,j,now)
    end
end
function M.tick(s,cfg)
    local now=mq.gettime()
    if now<s.raidRetry then return end
    local ok,err=pcall(tick,s,cfg,now)
    if not ok then
        Gear.cancel(s)
        finish(s,'Raid tools unavailable. '..tostring(err))
        s.raidRetry=now+2500
    end
end
return M
