-- Boss loot is accounted for by physical inventory position. Never use a
-- name lookup to pick up gear: the player may already own an identical copy.
local mq=require('mq')
local T=mq.TLO
local Items=require('gear_items')
local Gear=require('gear')
local Data=require('bot_data')
local Rules=require('loot_rules')
local M={}

local function positions()
    local list={}
    local function put(t,where)
        local id=tonumber(t.ID()) or 0
        list[where]={id=id,unit=t}
    end
    for i=1,tonumber(T.Me.NumBagSlots()) or 10 do
        local slot='pack'..i
        local bag=T.InvSlot(slot).Item
        local n=tonumber(bag.Container()) or 0
        if n>0 then
            for j=1,n do put(bag.Item(j),'in '..slot..' '..j) end
        else put(bag,slot) end
    end
    return list
end

-- Only this route's initial scan supplies candidates. Live raid membership
-- and spawn IDs are read again locally before picking an item up.
local function choose(s,f,c)
    local best
    for key in pairs(f.scanned) do
        local b,p=Gear.routeBot(s,f,key)
        if b then
            for _,slot in ipairs(c.slots) do
                if Items.vacant(c,b,slot) then
                    local row=Items.row(c,b,slot,p.group,'live')
                    row.spawn=p.id
                    if not best or Items.better(row,best) then best=row end
                end
            end
        end
    end
    return best
end

function M.batch(s,f)
    local batch={id=f.id,queue={},lore={},checked=0,total=0}
    local cfg=f.cfg.loot
    function batch.inspect(item,unit)
        if Rules.action(cfg,item.name)=='Ignore' then return false,'Ignored' end
        if (tonumber(unit.WornSlots()) or 0)<1 then return false,'Not equipment' end
        local c=Items.read(unit)
        if not c or #c.slots==0 or c.id~=item.id or c.name~=item.name then return false,'Unknown slot' end
        if item.noDrop and f.plan.noDrop then
            -- This table is a route-only copy. Never change saved loot rules.
            Rules.set(cfg,item.name,'Keep')
        end
        if not Rules.decide(cfg,item) then return false,'Loot rule' end
        if f.plan.give and item.stack==1 then
            item.beforeSlots={}
            for k,v in pairs(positions()) do item.beforeSlots[k]=v.id end
        end
        return true
    end
    function batch.received(item,now)
        -- Hold a separate receipt for each drop, including duplicate IDs.
        -- Never resolve one by name or substitute an existing copy.
        local entry={name=item.name,id=item.id}
        if item.beforeSlots and item.received==1 then
            item.packDeadline=item.packDeadline or now+2000
            for where,v in pairs(positions()) do
                if v.id==item.id and item.beforeSlots[where]==0 then
                    if entry.where then entry.where,entry.item=nil,nil break end
                    entry.where,entry.item=where,Items.read(v.unit)
                end
            end
            local c=entry.item
            if not c or c.name~=item.name or c.id~=item.id or c.stack~=1 or not c.link or not c.known or #c.slots==0 then
                if now<item.packDeadline then return false end
                entry.reason='Could not verify a unique new bag slot and item data.'
            end
        else
            entry.reason='Only single equipment drops can be given.'
        end
        f.loot=f.loot+1
        if f.plan.give then
            batch.total=batch.total+1
            batch.queue[#batch.queue+1]=entry
        end
        return true
    end
    return batch
end

local function request(s,f,r,now)
    r.route,r.at=f,now
    s.gear.request,f.request=r,r
end

function M.scan(s,f,now)
    if not f.plan.give or f.scanned then return true end
    if not f.request then
        request(s,f,{mode='raid',scanned={}},now)
    elseif f.request.done then
        if not f.request.ok then return false,f.request.message end
        if not next(f.request.scanned) then return false,'No bots completed the route gear scan.' end
        f.scanned,f.request=f.request.scanned,nil
        return true
    elseif now-f.request.at>180000 then return false,'Raid equipment scan timed out.' end
end

local function complete(s,f,reason,unverified)
    local batch=f.batch
    local entry=table.remove(batch.queue,1)
    batch.checked=batch.checked+1
    if reason then
        f.note=(unverified and 'Skipped give for ' or 'Kept ')..entry.name..'. '..reason
        s.addLog(unverified and 'warn' or 'info',f.note)
    end
end

-- Never resend a failed give. Keep this exact receipt at the front of
-- the queue until the cursor settles, even if combat interrupted pickup.
function M.skipGive(s,f,now,reason)
    Gear.cancel(s)
    local entry=f.batch.queue[1]
    f.request,f.pickup=nil,nil
    f.returning={reason=reason,checkAt=now+750}
    f.note='Checking cursor after skipped give for '..entry.name
end

function M.stow(s,f,now,retryMs)
    local r,entry=f.returning,f.batch.queue[1]
    if (tonumber(T.Cursor.ID()) or 0)==0 then
        if now<r.checkAt then return end
        f.returning=nil
        complete(s,f,r.reason,true)
        return
    end
    if now<r.checkAt then return end
    if not Items.sameCursor(entry.item,Items.cursor()) then return 'Unexpected item on cursor after give.' end
    if r.sent and now-r.sent<retryMs then
        f.note='Waiting for bag space for '..entry.name..'. Retrying in '..math.ceil((retryMs-now+r.sent)/1000)..'s'
        return
    end
    if T.Window('ConfirmationDialogBox').Open() or T.Window('TradeWnd').Open()
            or T.Window('GiveWnd').Open() or T.Window('LootWnd').Open() then return end
    r.sent,r.checkAt=now,now+250
    f.note='Returning '..entry.name..' to bags'
    mq.cmd('/autoinv')
end

local function needsBackstab(s,f,item)
    if not Items.piercing(item) or item.backstab~=nil then return false end
    for _,slot in ipairs(item.slots) do
        if slot==13 then
            for key in pairs(f.scanned) do
                local b=Gear.routeBot(s,f,key)
                if b and b.class==9 and Items.compatible(item,b)
                        and b.items[13] and b.items[13].empty and b.items[14] and b.items[14].empty then
                    return true
                end
            end
        end
    end
    return false
end

function M.distribute(s,f,now)
    if f.request then
        local r=f.request
        if not r.done then
            if now-r.at>20000 then return M.skipGive(s,f,now,'Equipment verification timed out.') end
            f.note=s.gear.note
            return
        end
        if not r.ok then return M.skipGive(s,f,now,r.message) end
        if f.batch.lore[r.item.id] then f.batch.revisit=true end
        f.given,f.request=f.given+1,nil
        f.note=r.message
        complete(s,f)
        return
    end
    if f.pickup then
        local nextItem=f.pickup
        local c=Items.cursor()
        if not c and now<nextItem.deadline then return end
        local origin=positions()[nextItem.where]
        if not Items.sameCursor(nextItem.item,c) or not origin or origin.id~=0 then
            return M.skipGive(s,f,now,'Pickup could not be confirmed.')
        end
        local b=nextItem.bot
        if Items.piercing(c) then c.backstab=c.backstab or nextItem.item.backstab end
        f.pickup=nil
        request(s,f,{mode='give',name=b.name,spawn=b.spawn,slot=b.number,item=c,old={empty=true}},now)
        f.note='Verifying '..c.name..' for '..b.name
        return
    end
    if (tonumber(T.Cursor.ID()) or 0)>0 then return false,'Cursor occupied. Check your bags.' end
    local entry=f.batch.queue[1]
    if not entry then return true end
    if entry.reason then return complete(s,f,entry.reason) end
    local slot=positions()[entry.where]
    if not slot or slot.id~=entry.item.id or not Items.sameCursor(entry.item,Items.read(slot.unit)) then
        return false,'Bag contents changed. Check '..entry.item.name..'.'
    end
    Data.live(s)
    if needsBackstab(s,f,entry.item) then
        entry.check=entry.check or {}
        if not Items.inspectDagger(entry.item,entry.check,now) then
            f.note='Checking Backstab damage on '..entry.name
            return
        end
    end
    local b=choose(s,f,entry.item)
    if not b then
        return complete(s,f,'No verified compatible empty slot remains.')
    end
    entry.deadline,entry.bot=now+3000,b
    f.pickup=entry
    f.note='Picking up '..entry.item.name..' for '..b.name
    mq.cmdf('/nomodkey /itemnotify %s leftmouseup',entry.where)
end

return M
