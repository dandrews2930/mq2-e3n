-- One click takes an inventory snapshot. Returned items and later additions
-- are never candidates for the same run. Only pack permissions go to disk.
local mq=require('mq')
local T=mq.TLO
local Items=require('gear_items')
local M={}

local function bagAt(i)
    local bag=T.InvSlot('pack'..i).Item
    local size=tonumber(bag.Container()) or 0
    if size<=0 then return end
    local id,name=tonumber(bag.ID()),bag.Name()
    if id and id>0 and name and name~='' then return {index=i,id=id,name=name,size=size},bag end
end

function M.packs()
    local packs={}
    for i=1,tonumber(T.Me.NumBagSlots()) or 10 do
        local pack=bagAt(i)
        if pack then packs[#packs+1]=pack end
    end
    return packs
end

function M.allowed(cfg,pack)
    local saved=cfg.raid.gearBags[pack.index]
    return saved and saved.id==pack.id and saved.name==pack.name or false
end

local function source(cfg,e)
    local pack,bag=bagAt(e.pack.index)
    if pack and M.allowed(cfg,pack) and pack.id==e.pack.id and pack.name==e.pack.name and e.slot<=pack.size then
        return bag.Item(e.slot)
    end
end

local function snapshot(cfg)
    local queue={}
    for _,pack in ipairs(M.packs()) do
        if M.allowed(cfg,pack) then
            local bag=T.InvSlot('pack'..pack.index).Item
            for slot=1,pack.size do
                local unit=bag.Item(slot)
                if (tonumber(unit.ID()) or 0)>0 and (tonumber(unit.WornSlots()) or 0)>0
                        and not unit.Stackable() and (tonumber(unit.Container()) or 0)==0 then
                    local item=Items.read(unit)
                    if item and item.known and item.stack==1 and item.link and #item.slots>0
                            and item.name:lower()~=cfg.farm.gate:lower() then
                        queue[#queue+1]={pack=pack,slot=slot,item=item}
                    end
                end
            end
        end
    end
    return queue
end

-- Only MQ2Bot's completed profile scans have a verified equipment layout.
-- Pair them with today's live spawn IDs, never an imported or planned roster.
function M.saved(s,spawns)
    local count=0
    for key,b in pairs(s.gear.bots) do
        local live=s.liveBots.raid[key]
        if b.owned and b.scanned and b.items and live and live.here and not live.dead
                and (live.id or 0)>0 and (not live.class or live.class==b.class) then
            if spawns then spawns[key]=live.id end
            count=count+1
        end
    end
    return count
end

function M.begin(s,cfg,j,req)
    if s.farm then return 'Stop Boss Farm before scanning bags.' end
    if req.mode=='bagReview' then
        local r=s.gear.bagReport
        if not r or r.zone~=s.zoneKey or r.profile~=cfg.profile or not req.entry
                or r.rows[req.index]~=req.entry or not req.entry.review or not req.entry.bot then
            return 'Review expired. Scan bags again.'
        end
        j.bags={queue={req.entry},index=1,report=r,scanned=r.scanned,review=true}
        j.phase='bags'
        return
    end
    local scanned={}
    local count=M.saved(s,scanned)
    s.gear.bagReport=nil
    if count==0 then
        s.gear.showPacks=true
        return 'No saved scans for raid bots here. Use Back to upgrades, then Scan raid.'
    end
    local queue=snapshot(cfg)
    local r={rows={},zone=s.zoneKey,profile=cfg.profile,given=0,total=#queue,scanned=scanned,blockedReturns={}}
    s.gear.bagReport=r
    if #queue==0 then return 'No single wearable items in the allowed bags. Check your bag selections.' end
    j.bags={queue=queue,index=1,report=r,scanned=scanned}
    j.phase='bags'
    s.gear.note=('Comparing bag items with %d saved bot scans.'):format(count)
end

local function personal(c,unit)
    local p=Items.player(c,unit)
    local best,unknown
    if p.reason=='Waiting for character data' then return 'Check your character' end
    for _,r in ipairs(p.rows) do
        if r.score and r.score>0 and (not best or r.score>best.score) then best=r end
        if r.reason and r.reason~='Already equipped' and r.reason~='Lore duplicate'
                and not r.reason:find('No Backstab gain',1,true) then unknown=true end
    end
    if best then return ('%s %+d vs %s'):format(best.slot,best.score,best.current or '?') end
    if unknown then return 'Check your worn stats' end
end

-- Require a known positive comparison. Never trade away an offhand to fit
-- a new primary, or infer an empty slot from an incomplete server answer.
local function upgrade(c,b,n,group)
    local old=b.items[n]
    if not c.known or not b.owned or not Items.compatible(c,b) or not old or old.locked then return end
    if n==13 and not (b.items[14] and b.items[14].empty) and not Items.piercing(c)
            and not (c.weaponType or ''):match('^1H ') then return end
    local row=Items.row(c,b,n,group,'live')
    if row.score and row.score>0 then return row end
end

-- A replacement gives the old item back to the player. Check by ID across
-- all possessions, including bags that are not sources of upgrades.
local function ownsLore(find,id)
    if not find then return false end
    local item=find(id)
    return item and tonumber(item.ID())==id and item.Lore()==true
end
function M.blockedReturn(batch,old,cache)
    if not old.id then return false end
    if batch.report.blockedReturns[old.id] then return true end
    if cache and cache[old.id]~=nil then return cache[old.id] end
    local blocked=ownsLore(T.FindItem,old.id) or ownsLore(T.FindItemBank,old.id) or false
    if cache then cache[old.id]=blocked end
    return blocked
end

local function choose(s,batch,e)
    -- A previous exchange can have just returned a lore item. Cache the
    -- inventory lookups for this comparison only.
    local item,cache=e.item,{}
    local best
    for key,spawn in pairs(batch.scanned) do
        local live,b=s.liveBots.raid[key],s.gear.bots[key]
        if not (e.skipped and e.skipped[key]) and live and live.here and live.id==spawn
                and b and (not live.class or live.class==b.class) then
            for _,slot in ipairs(item.slots) do
                local row=upgrade(item,b,slot,live.group)
                if row and (not best or Items.better(row,best)) then
                    if M.blockedReturn(batch,row.old,cache) then
                        e.loreReturn=row.old.name
                    else
                        row.spawn=spawn
                        best=row
                    end
                end
            end
        end
    end
    return best
end

local function ready(s,e)
    local row=e.bot
    local key=row.name:lower()
    local live,b=s.liveBots.raid[key],s.gear.bots[key]
    return live and live.here and live.id==row.spawn and b and b.class==row.class
        and Items.sameSlot(row.old,b.items[row.number]) and upgrade(e.item,b,row.number,live.group)
end

function M.progress(batch)
    return ('Bag items %d / %d    Equipped %d'):format(math.min(batch.index-1,#batch.queue),#batch.queue,batch.report.given)
end

local function nextEntry(j,note,now)
    local batch=j.bags
    local entry=batch.queue[batch.index]
    entry.status=note
    batch.index=batch.index+1
    j.phase,j.give,j.sent,j.before,j.next='bags',nil,nil,nil,now+100
end

-- Called before sending, or after the server cancels the exchange and a
-- complete inventory reply confirms that the bot still wears the old item.
function M.skipLore(s,j,now)
    local batch=j.bags
    local e=batch.queue[batch.index]
    local old=e.bot.old
    e.skipped=e.skipped or {}
    e.skipped[j.key]=true
    batch.report.blockedReturns[old.id]=true
    e.loreReturn,e.status=old.name,'Checking original bag slot'
    s.gear.note='Skipping '..e.bot.name..'. You already have '..old.name..'.'
    s.addLog('info',s.gear.note)
    j.phase,j.next,j.restoreUntil,j.restoring='restore',now,now+3000,nil
    j.give,j.sent,j.before,j.loreCancelled=nil,nil,nil,nil
end

local function reviewAgain(s,j,e,now)
    e.bot=choose(s,j.bags,e)
    e.review=e.bot~=nil
    nextEntry(j,e.review and 'Held for review' or 'Kept for you',now)
end

-- A review click approves one exact recommendation. No retargeting it to a
-- different bot if the old equipment, raid, bag or spawn has changed.
function M.step(s,cfg,j,now)
    local batch=j.bags
    local e=batch.queue[batch.index]
    if not e then
        -- A later automatic handoff may have filled the slot that initially
        -- looked best for an item held for the player.
        if not batch.review then
            for _,held in ipairs(batch.report.rows) do
                if held.review then
                    held.bot=choose(s,batch,held)
                    if not held.bot then held.review,held.status=false,'Kept for you' end
                end
            end
        end
        return true
    end
    local unit=source(cfg,e)
    if not unit then return nil,'Bag selection changed. Check your inventory.' end
    if j.phase=='restore' then
        -- Some servers leave the upgrade on the cursor, others put it
        -- back. A new recipient still goes through all live give checks.
        if now>=j.restoreUntil then return nil,'Could not confirm the returned upgrade. Check bags and cursor.' end
        if (tonumber(T.Cursor.ID()) or 0)>0 then
            if j.restoring then return end
            if not Items.sameCursor(e.item,Items.cursor()) or (tonumber(unit.ID()) or 0)~=0 then
                return nil,'Unexpected cursor or occupied bag slot after lore cancellation.'
            end
            if not batch.review and not personal(e.item,T.Cursor) then
                e.bot=choose(s,batch,e)
                if e.bot and ready(s,e) then
                    e.status='Checking next bot'
                    j.phase,j.pickupUntil='pickup',now+3000
                    return
                end
            end
            -- No automatic recipient. Put the item back in its original
            -- slot and verify the result before touching the next drop.
            j.restoring=true
            mq.cmdf('/nomodkey /itemnotify in pack%d %d leftmouseup',e.pack.index,e.slot)
            return
        end
        if not Items.sameCursor(e.item,Items.read(unit)) then return end
        if batch.review then return reviewAgain(s,j,e,now) end
        j.phase='bags'
    end
    if j.phase=='pickup' then
        local cursor=Items.cursor()
        if not cursor and now<j.pickupUntil then return end
        if not Items.sameCursor(e.item,cursor) or (tonumber(unit.ID()) or 0)~=0 then
            return nil,'Could not verify pickup. Check your cursor.'
        end
        local b=e.bot
        return {mode='give',name=b.name,spawn=b.spawn,slot=b.number,item=e.item,old=b.old,bags=batch}
    end
    local c=Items.read(unit)
    if not Items.sameCursor(e.item,c) then return nil,'Bag contents changed. Check '..e.item.name..'.' end
    if not batch.review then
        if Items.piercing(c) and c.backstab==nil then
            e.check=e.check or {}
            if not Items.inspectDagger(c,e.check,now) then
                s.gear.note='Reading Backstab damage on '..c.name
                return
            end
        end
        e.item=c
        e.player=personal(c,unit)
        e.bot=choose(s,batch,e)
        local result=batch.report.rows
        if result[#result]~=e then result[#result+1]=e end
        if e.player then
            e.review=e.bot~=nil
            nextEntry(j,e.bot and 'Held for review' or 'Kept for you',now)
            return
        end
        if not e.bot then nextEntry(j,e.loreReturn and 'Kept in bag' or 'No verified upgrade',now) return end
    elseif M.blockedReturn(batch,e.bot.old) then
        e.loreReturn=e.bot.old.name
        return reviewAgain(s,j,e,now)
    end
    if not ready(s,e) then return nil,'Recommendation changed. Scan bags again.' end
    if not e.bot.old.empty and (tonumber(T.Me.FreeInventory()) or 0)<1 then
        return nil,'Free a bag slot for returned equipment.'
    end
    e.review,e.status=false,'Picking up'
    j.phase,j.pickupUntil='pickup',now+3000
    s.gear.note='Picking up '..e.item.name..' for '..e.bot.name
    mq.cmdf('/nomodkey /itemnotify in pack%d %d leftmouseup',e.pack.index,e.slot)
end

function M.beforeGive(cfg,j,c,b)
    local batch=j.bags
    local e=batch.queue[batch.index]
    local origin=source(cfg,e)
    if not origin or (tonumber(origin.ID()) or 0)~=0 then return 'Original bag slot changed.' end
    if not batch.review and personal(c,T.Cursor) then return 'Possible player upgrade. Review your cursor.' end
    if b.class~=e.bot.class or not upgrade(c,b,j.give.slot,e.bot.group) then return 'Upgrade no longer verified.' end
    j.before=b.items
end

-- Only stow the exact previous item of a verified exchange. Never click
-- through a prompt, clear an unexpected cursor, or resend a give.
function M.returned(s,j,now)
    local batch=j.bags
    local e=batch.queue[batch.index]
    local old=e.bot.old
    if (tonumber(T.Cursor.ID()) or 0)>0 then
        local cursor=Items.cursor()
        if not cursor or old.empty or cursor.id~=old.id or cursor.name~=old.name or cursor.stack~=1
                or not old.link or not cursor.link or old.link:gsub(string.char(18),'')~=cursor.link:gsub(string.char(18),'') then
            return 'Unexpected returned item. Check your cursor.'
        end
        if not j.stowUntil then
            if (tonumber(T.Me.FreeInventory()) or 0)<1 then return 'No room for returned gear. Check your cursor.' end
            j.phase,j.stowUntil='stow',now+3000
            mq.cmd('/autoinv')
        elseif now>=j.stowUntil then return 'Returned gear still on cursor.' end
        return
    end
    batch.report.given=batch.report.given+1
    s.addLog('info','Verified '..e.item.name..' on '..e.bot.name..' / '..e.bot.slot)
    nextEntry(j,'Equipped',now)
    s.gear.note=M.progress(batch)
end

return M
