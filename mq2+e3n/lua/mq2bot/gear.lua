-- One request at a time. EQEmu's slot lines carry no owner or bot name.
-- Never merge a partial reply with a previous scan or continue on timeout.
local mq=require('mq')
local T=mq.TLO
local Config=require('config')
local Keys=require('bot_keys')
local Items=require('gear_items')
local BagUpgrades=require('bag_upgrades')
local Recovery=require('recovery')
local Update=require('update')
local M={}

function M.reset(s)
    s.gear={bots={},note='Scan your raid while idle or paused.'}
end

local function filename(profile) return 'mq2bot/gear/'..profile..'.lua' end
function M.load(s,cfg)
    local g=s.gear
    if g.loaded or not cfg.profile or not mq.configDir then return end
    g.loaded=true
    local chunk=loadfile(mq.configDir..'/'..filename(cfg.profile))
    if not chunk then return end
    setfenv(chunk,{})
    local ok,data=pcall(chunk)
    if not ok or type(data)~='table' or data.profile~=cfg.profile or type(data.bots)~='table' then
        g.note='Could not read saved equipment. Scan again.'
        return
    end
    for key,b in pairs(data.bots) do
        if type(b)=='table' and Keys.valid(b.name) and key==b.name:lower() and type(b.items)=='table'
                and b.scanned and Keys.classes[b.class] then g.bots[key]=b end
    end
end
local function save(g)
    if not g.dirty then return true end
    local ok=pcall(mq.pickle,filename(g.profile),{profile=g.profile,bots=g.bots})
    if ok then g.dirty=nil end
    return ok
end
local function finish(s,msg,warning)
    local g=s.gear
    local request=g.job and g.job.routeRequest or g.request
    if warning and g.job and g.job.bags then
        local batch=g.job.bags
        local e=batch.queue[batch.index]
        if e and not e.review then e.status='Stopped' end
        if (tonumber(T.Cursor.ID()) or 0)>0 then msg=msg..' Check the cursor.' end
    end
    if g.job and g.job.sent and warning then
        msg=msg..' Give already sent. Check the bot and cursor before trying again.'
    end
    g.request,g.job=nil,nil
    if not save(g) then msg=msg..' Equipment could not be saved.' warning=true end
    if request and request.route then
        request.done,request.ok,request.message=true,not warning,msg
    end
    g.note=msg
    s.addLog(warning and 'warn' or 'info',msg)
end
function M.cancel(s)
    if s.gear and (s.gear.job or s.gear.request) then finish(s,'Gear operation stopped.',true) end
end

local function ownerLine(line)
    local name,level,tail,owner=line:match('^Bot%s+%d+%s*|%s*(%a+)%s+is a Level%s+(%d+)%s+%S+%s+(.+)%s+owned by%s+([%a]+)%.')
    if not Keys.valid(name) or name:lower()==(T.Me.Name() or ''):lower() then return end
    if owner:lower()~='you' and owner:lower()~=(T.Me.Name() or ''):lower() then return end
    local race,class=tail:match('^(.+)%s+(%S+)$')
    if tail:lower():match(' shadow knight$') then race,class=tail:sub(1,-15),'SHD' end
    if not race then return end
    return {name=name,level=tonumber(level),race=race,class=Keys.classID(class),owned=true}
end

local function extract(line)
    for _,link in ipairs(mq.ExtractLinks(line) or {}) do
        if link.type==mq.LinkTypes.Item then
            local parsed=mq.ParseItemLink(link.link)
            local id=parsed and tonumber(parsed.itemID)
            if id and id>0 and link.text and link.text~='' then
                return {name=link.text,id=id,link=link.link},link
            end
        end
    end
end

function M.events(s)
    mq.event('MQ2BotGearLore','You already have #1#, the trade has been cancelled!',function(_,name)
        local j=s.gear.job
        if not j or not j.bags or not j.sent or not j.before or not j.give then return end
        local old=j.before[j.give.slot]
        if old and old.id and old.name==name then j.loreCancelled=true end
    end)
    mq.event('MQ2BotGearOwner','Bot #*# is a Level #*# owned by #*#',function(line)
        local j=s.gear.job
        if not j or j.phase~='owners' then return end
        local b=ownerLine(line)
        if b then j.owners[b.name:lower()]=b j.last=mq.gettime() end
    end)
    mq.event('MQ2BotGearSlot','Slot #1# (#2#) #*#',function(line,n)
        local j=s.gear.job
        if not j or j.phase~='slots' then return end
        local slot=tonumber(n)
        -- Some servers skip secondary when primary occupies both hands.
        if slot==15 and j.nextSlot==14 and j.items[13] and j.items[13].id then
            j.items[14]={locked=true,name='Unavailable'}
            j.nextSlot=15
        end
        if not Items.slots[slot] or slot~=j.nextSlot then j.bad=true return end
        local item
        if line:match('|%s*Empty%s*$') then item={empty=true}
        else
            local ok,x=pcall(extract,line)
            if not ok or not x then j.bad=true return end
            item=x
        end
        j.items[slot],j.nextSlot,j.last=item,slot+1,mq.gettime()
    end,{keepLinks=true})
end

local function guard(s,cfg,j)
    local me=T.Me
    if not s.zoneKey or cfg.profile~=Config.identity() or Recovery.dead() or me.Zoning()
            or (j and (j.zone~=s.zoneKey or j.profile~=cfg.profile)) then return 'Character or zone changed.' end
    if j and j.routeRequest then
        if not s.farm or not s.engaged or s.paused or s.farm~=j.routeRequest.route
                or s.farm.request~=j.routeRequest then return 'Boss route interrupted.' end
    elseif s.engaged and not s.paused then return 'Pause hunting or stop MQ2Bot before managing gear.' end
    if Update.busy or s.raidJob or s.raidRequest or s.groupJob or s.groupAction or s.keyJob
            or s.lootBusy or s.transfer or s.autoMem or s.buffWork or s.death then return 'Finish other bot work first.' end
    if me.Moving() or me.Casting() or me.Combat() or me.CombatState()=='COMBAT'
            or (tonumber(T.SpawnCount('npc xtarhater')()) or 0)>0 then return 'Wait until stationary and out of combat.' end
    if T.Window('LootWnd').Open() or T.Window('ConfirmationDialogBox').Open()
            or T.Window('TradeWnd').Open() or T.Window('GiveWnd').Open() then return 'Close loot, trade and confirmation windows.' end
    if j and j.give then
        if not j.sent and not Items.sameCursor(j.give.item,Items.cursor()) then return 'Cursor item changed.' end
    -- The bag job verifies the cursor and source together in both directions.
    elseif not (j and (j.phase=='pickup' or j.phase=='restore')) and (tonumber(T.Cursor.ID()) or 0)>0 then
        return 'Clear the cursor before scanning.'
    end
end

-- A route keeps only the owned records completed by its startup scan.
-- Spawn IDs change on zoning and respawn, so bind the current one at pickup.
function M.routeBot(s,route,key)
    local b=route.scanned and route.scanned[key]
    local p=s.liveBots.raid[key]
    if b and b==s.gear.bots[key] and b.owned and p and p.here and not p.dead and (p.id or 0)>0
            and p.name:lower()==key and (not p.class or p.class==b.class) then
        return b,p
    end
end
local function eligible(s,j)
    if j.routeRequest and j.give and not M.routeBot(s,j.routeRequest.route,j.key) then return false end
    local live=s.liveBots.raid[j.key]
    return live and live.here and live.id==j.spawn and live.id>0
end
local function collect(j,item)
    if not item.link or not item.id then return end
    local list=j.byLink[item.link]
    if not list then
        j.links[#j.links+1]=item.link
        list={}
        j.byLink[item.link]=list
    end
    list[#list+1]=item
end
local function statsFrom(t,entry)
    if not t or tonumber(t.ID())~=entry.id or t.Name()~=entry.name then return end
    local stats=Items.stats(t)
    if Items.piercing(stats) then stats.backstab=stats.backstab or Items.displayBackstab(entry) end
    if stats.hp and stats.ac and stats.mana and stats.endurance then return stats end
end
local function readStats(j)
    local di=T.DisplayItem
    if di and di() then
        local entry=j.byLink[j.links[j.index]][1]
        return statsFrom(di.Item,entry) or statsFrom(di,entry)
    end
end
local function needStats(item,roguePrimary)
    return item and item.id and (not item.hp or not item.ac or not item.mana or not item.endurance
        or roguePrimary and (not item.weaponType or Items.piercing(item) and not item.backstab))
end
local function complete(s,j)
    local msg=('Scanned %d bots. %d unavailable.'):format(j.done,j.skipped)
    if j.onlyStats then msg='Stat check complete.' end
    if #j.links>0 then
        msg=msg..(' Read %d / %d unique item links.'):format(j.read,#j.links)
        if j.read<#j.links then msg=msg..' Retry missing stats with MQ2ItemDisplay loaded.' end
    end
    return finish(s,msg)
end
local function inspect(s,j,now)
    local g=s.gear
    if j.index>#j.links then return complete(s,j) end
    local raw=j.links[j.index]
    local entry=j.byLink[raw][1]
    g.note=('Reading stats %d / %d  /  %s'):format(j.index,#j.links,entry.name)
    if not T.DisplayItem or not mq.ExecuteTextLink then return complete(s,j) end
    if not j.wait then
        -- Only click an isolated, parsed item link from this scan.
        local item,link=extract(raw)
        if not item or item.link~=raw or item.id~=entry.id or item.name~=entry.name then
            return finish(s,'Unrecognized item link. Scan again.',true)
        end
        mq.ExecuteTextLink(link)
        j.wait=now+1800
        return
    end
    local ok,stats=pcall(readStats,j)
    if ok and stats then
        for _,item in ipairs(j.byLink[raw]) do
            for k,v in pairs(stats) do item[k]=v end
        end
        j.read,g.dirty,j.misses=j.read+1,true,0
    elseif now<j.wait then return
    else
        j.misses=(j.misses or 0)+1
        if j.misses>=3 then return complete(s,j) end
    end
    j.index,j.wait,j.next=j.index+1,nil,now+150
end

local function start(s,cfg,req,now)
    local g=s.gear
    local j={zone=s.zoneKey,profile=cfg.profile,phase='owners',owners={},next=now,started=now,
        names={},done=0,skipped=0,index=1,links={},byLink={},read=0,details=req.details,
        onlyStats=req.mode=='stats',name=req.name,give=req.mode=='give' and req or nil}
    if req.route then j.routeRequest=req end
    j.bags=req.bags
    g.job=j
    local reason=guard(s,cfg,j)
    if reason then return finish(s,reason,true) end
    g.profile=cfg.profile
    if req.mode=='bags' or req.mode=='bagReview' then
        local err=BagUpgrades.begin(s,cfg,j,req)
        if err then return finish(s,err,true) end
        return
    end
    if j.onlyStats then
        for key,b in pairs(g.bots) do
            if s.liveBots.raid[key] then
                for slot,item in pairs(b.items) do if needStats(item,b.class==9 and slot==13) then collect(j,item) end end
            end
        end
        if #j.links==0 then return finish(s,'No missing stats in saved raid scans.') end
        j.phase='inspect'
        return
    end
    if j.give and (not j.name or not j.give.item or j.give.item.stack~=1) then
        return finish(s,'Choose one unstacked item and its recipient.',true)
    end
    if not next(s.liveBots.raid) then return finish(s,'Join a raid to scan your bots.',true) end
    if req.route and j.give then
        local key=j.name:lower()
        local b,p=M.routeBot(s,req.route,key)
        if not b or b.name~=j.name or p.id~=req.spawn then
            return finish(s,'Route recipient changed. Check the cursor.',true)
        end
        -- Skip a second ^botlist. Still read all slots of this bot immediately
        -- before and after giving. Both replies refresh the same route record.
        j.owners[key],j.names[1],j.phase=b,key,'next'
        g.note='Checking '..b.name
        return
    end
    g.note=j.give and ('Confirming ownership of '..j.name..'...') or 'Checking your bots with ^botlist...'
    mq.cmd('/say ^botlist')
end

local function prepare(s,j,now)
    if now-j.started<1200 or (not j.last and now-j.started<5000)
            or (j.last and now-j.last<500 and now-j.started<6000) then return end
    for k,b in pairs(j.owners) do
        local p=s.liveBots.raid[k]
        if p and (not j.name or j.name:lower()==k) then
            b.class=b.class or p.class
            if p.here and p.id>0 and b.class and (not p.class or b.class==p.class) then
                j.names[#j.names+1]=k
            else j.skipped=j.skipped+1 end
        end
    end
    if #j.names==0 then
        return finish(s,'No matching owned bots in zone. Check your raid and ^botlist output.',true)
    end
    table.sort(j.names)
    j.phase='next'
end
local function requestSlots(s,j,now)
    local k=j.names[j.index]
    if not k then
        if #j.links==0 then return complete(s,j) end
        j.phase,j.index='inspect',1
        return
    end
    local p=s.liveBots.raid[k]
    if not p or not p.here or (j.give and p.id~=j.give.spawn) then
        if j.give then return finish(s,'Recipient changed or left the zone.',true) end
        j.index,j.skipped=j.index+1,j.skipped+1
        return
    end
    j.key,j.spawn,j.phase=k,p.id,'slots'
    j.items,j.nextSlot,j.last,j.deadline={},0,now,now+4500
    local name=j.owners[k].name
    s.gear.note=j.give and ((j.sent and 'Verifying ' or 'Checking ')..name)
        or ('Scanning %d / %d  /  %s'):format(j.index,#j.names,name)
    mq.cmdf('/say ^inventorylist byname %s',name)
end
local function remember(s,j)
    local b=j.owners[j.key]
    local old=s.botCache[j.key]
    for slot,item in pairs(j.items) do
        if item.id then
            local prev=old and old.items[slot]
            if prev and Items.sameSlot(prev,item) and prev.link==item.link then
                for _,k in ipairs({'hp','ac','mana','endurance','damage','delay','backstab'}) do item[k]=tonumber(prev[k]) end
                item.weaponType=prev.weaponType
            end
            if j.sent and not j.already[slot] and item.id==j.give.item.id and item.name==j.give.item.name then
                for _,k in ipairs({'hp','ac','mana','endurance','damage','delay','weaponType','backstab'}) do item[k]=j.give.item[k] end
            end
            if j.details and needStats(item,b.class==9 and slot==13) then collect(j,item) end
        end
    end
    b.items,b.scanned=j.items,os.time()
    s.gear.bots[j.key],s.botCache[j.key],s.gear.dirty=b,b,true
    if j.routeRequest and not j.give then
        j.routeRequest.scanned[j.key]=b
    end
    s.comparison=nil
end

local function send(s,cfg,j,now)
    local req,b=j.give,j.owners[j.key]
    local slot=req.slot
    local c=Items.cursor()
    if not Items.sameCursor(req.item,c) or c.stack~=1 or not Items.compatible(c,b)
            or not Keys.valid(b.name) or req.name~=b.name or not Items.slots[slot] then
        return finish(s,'Item or recipient no longer matches.',true)
    end
    local worn=false
    for _,v in ipairs(c.slots) do if v==slot then worn=true end end
    local old=b.items[slot]
    if (slot==13 or slot==14) and b.class==9 then
        if c.link and Items.piercing(c) then c.backstab=c.backstab or req.item.backstab end
        local reason=Items.primaryProblem(c,b,slot)
        if reason then return finish(s,reason,true) end
    end
    if j.routeRequest then
        if not Items.vacant(c,b,slot) then return finish(s,'Empty slot is no longer available.',true) end
        j.before=b.items
    end
    if not worn or not old or old.locked or not Items.sameSlot(req.old,old) then
        return finish(s,'Equipment changed. Review the fresh comparison before giving.',true)
    end
    if j.bags then
        local reason=BagUpgrades.beforeGive(cfg,j,c,b)
        if reason then return finish(s,reason,true) end
        if BagUpgrades.blockedReturn(j.bags,old) then return BagUpgrades.skipLore(s,j,now) end
    end
    j.already={}
    for n,item in pairs(b.items) do
        if item.id==c.id then
            if c.lore or n==slot then return finish(s,'Bot already wears this item.',true) end
            j.already[n]=true
        end
    end
    local room=old.empty and 0 or 1
    if slot==13 and b.items[14].id then room=room+1 end
    if (tonumber(T.Me.FreeInventory()) or 0)<room then
        return finish(s,'Make bag space for returned items.',true)
    end
    -- The server owns the exchange. Never remove gear, clear the cursor,
    -- retry a give, or assume disappearance from the cursor means success.
    j.phase,j.sent,j.next='next',true,now+950
    s.gear.note='Sent to '..b.name..'. Waiting to verify equipment...'
    mq.cmdf('/say ^inventorygive byname %s %d',b.name,slot)
end

local function received(s,cfg,j,now)
    local b=j.owners[j.key]
    if not eligible(s,j) then return finish(s,b.name..' left or changed. Scan stopped.',true) end
    if j.bad or now>j.deadline then
        return finish(s,('Incomplete or overlapping response for %s. Stop other scans and retry.'):format(b.name),true)
    end
    if j.nextSlot~=23 or now-j.last<200 then return end
    remember(s,j)
    if j.give then
        if not j.sent then return send(s,cfg,j,now) end
        local item=j.give.item
        if j.routeRequest or j.bags then
            local slot=j.give.slot
            for n,old in pairs(j.before) do
                if n~=slot and not Items.sameSlot(old,b.items[n]) and not (old.locked and b.items[n].locked)
                        and not (n==14 and slot==13 and old.empty and b.items[n].locked) then
                    return finish(s,'Another equipment slot changed.',true)
                end
            end
            if j.bags and j.loreCancelled and Items.sameSlot(j.before[slot],b.items[slot]) then
                return BagUpgrades.skipLore(s,j,now)
            end
            if b.items[slot].id~=item.id or b.items[slot].name~=item.name
                    or j.routeRequest and (tonumber(T.Cursor.ID()) or 0)>0 then
                return finish(s,'Could not verify the intended slot and cursor.',true)
            end
            if j.bags then
                local reason=BagUpgrades.returned(s,j,now)
                if reason then return finish(s,reason,true) end
                return
            end
        end
        for slot,v in pairs(b.items) do
            if not j.already[slot] and v.id==item.id and v.name==item.name then
                local message=('Verified %s on %s  /  %s.'):format(item.name,b.name,Items.slots[slot])
                if slot~=j.give.slot then message=message..' Server chose a different slot.' end
                if (tonumber(T.Cursor.ID()) or 0)>0 then message=message..' Check returned item on cursor.' end
                return finish(s,message)
            end
        end
        return finish(s,'Could not verify the requested item.',true)
    end
    j.done,j.index,j.phase,j.next=j.done+1,j.index+1,'next',now+250
end

local function advance(s,cfg,now)
    local g=s.gear
    local j=g.job
    local req=g.request
    g.request=nil
    if req and req.mode=='cancel' then return M.cancel(s) end
    if not j then
        if req then start(s,cfg,req,now) end
        return
    end
    local reason=guard(s,cfg,j)
    if reason then return finish(s,reason,true) end
    if now<j.next then return end
    if j.phase=='bags' or j.phase=='pickup' or j.phase=='restore' then
        local nextJob,why=BagUpgrades.step(s,cfg,j,now)
        if why then return finish(s,why,true) end
        if nextJob==true then return finish(s,'Finished. '..BagUpgrades.progress(j.bags)) end
        if nextJob then start(s,cfg,nextJob,now) end
    elseif j.phase=='stow' then
        local why=BagUpgrades.returned(s,j,now)
        if why then return finish(s,why,true) end
    elseif j.phase=='owners' then prepare(s,j,now)
    elseif j.phase=='next' then requestSlots(s,j,now)
    elseif j.phase=='slots' then received(s,cfg,j,now)
    elseif j.phase=='inspect' then inspect(s,j,now) end
end
function M.tick(s,cfg,now)
    if not s.gear.job and not s.gear.request then return end
    local ok,err=pcall(advance,s,cfg,now)
    if not ok then finish(s,'Equipment check stopped. '..tostring(err),true) end
end
return M
