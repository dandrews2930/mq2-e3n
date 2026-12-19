-- Item snapshots contain plain values only. Slot 0 is a real equipment slot.
local mq=require('mq')
local Keys=require('bot_keys')
local M={}
M.slots={'Ear 1','Head','Face','Ear 2','Neck','Shoulders','Arms','Back','Wrist 1','Wrist 2','Range','Hands',
    'Primary','Secondary','Finger 1','Finger 2','Chest','Legs','Feet','Waist','Power','Ammo',[0]='Charm'}
local fields={ac='AC',hp='HP',mana='Mana',endurance='Endurance',damage='Damage',delay='ItemDelay'}
local function race(s) return tostring(s or ''):lower():gsub('[^a-z]','') end
local function read(fn)
    local ok,v=pcall(fn)
    if ok and v~=nil and v~='' and v~='NULL' then return v end
end
function M.stats(t)
    local result={}
    for k,member in pairs(fields) do
        local v=read(function() return t[member]() end)
        result[k]=tonumber(v)
    end
    result.weaponType=read(function() return t.Type() end)
    if M.piercing(result) then
        result.backstab=tonumber(read(function() return t.BackstabDamage() end) or nil)
    end
    return result
end

function M.piercing(item)
    local kind=tostring(item.weaponType or ''):lower():gsub('[%s%-]','')
    return kind=='piercing' or kind=='1hpiercing' or kind=='1hpierce' or kind=='dagger'
end

-- Older clients expose the Backstab Dmg line only in MQ2ItemDisplay.
-- Never read the last open item's stats without matching its identity.
function M.displayBackstab(item)
    return read(function()
        local d=mq.TLO.DisplayItem
        if not d or not d() then return end
        local t=d.Item or d
        if tonumber(t.ID())~=item.id or t.Name()~=item.name then return end
        local text=(read(function() return d.Info() end) or '')..' '..(read(function() return d.Information() end) or '')
        text=text:lower():gsub('<[^>]*>',' '):gsub('damage','dmg')
        return tonumber(text:match('back%s*stab%s+dmg%s*:%s*%+?(%d+)') or '')
    end)
end

-- One verified link per request. The controller polls on subsequent ticks.
function M.inspectDagger(item,check,now)
    if not M.piercing(item) or item.backstab~=nil then return true end
    item.backstab=check.value or M.displayBackstab(item)
    if item.backstab then check.value=item.backstab return true end
    if not check.untilMs then
        check.untilMs=now
        local ok,opened=pcall(function()
            if not mq.TLO.DisplayItem or not item.click then return end
            local link=mq.ExtractLinks(item.click)[1]
            if link and link.type==mq.LinkTypes.Item and link.link==item.click and link.text==item.name
                    and tonumber(mq.ParseItemLink(link.link).itemID)==item.id then
                mq.ExecuteTextLink(link)
                return true
            end
        end)
        if ok and opened then check.untilMs=now+2000 end
    end
    return now>=check.untilMs
end

function M.primaryProblem(c,b,slot)
    if b.class~=9 then return end
    -- Some servers choose the first open hand even when given a slot.
    -- Do not send a dual-slot weapon to a rogue's offhand first.
    if slot==14 and b.owned and b.items[13] and b.items[13].empty then
        for _,n in ipairs(c.slots) do
            if n==13 then return 'Equip a primary dagger first' end
        end
    end
    if slot~=13 then return end
    if not M.piercing(c) then return 'Rogue needs a piercing dagger' end
    if not c.backstab or c.backstab<=0 then return 'Positive Backstab damage required' end
    local old=b.items[slot]
    if old and old.id and old.id~=c.id then
        if not old.weaponType or (M.piercing(old) and not old.backstab) then return 'Read worn Backstab stats first' end
        if M.piercing(old) and c.backstab<=old.backstab then
            return ('No Backstab gain (%d to %d)'):format(old.backstab,c.backstab)
        end
    end
end

function M.read(c)
    local id=tonumber(c.ID()) or 0
    if id<1 then return end
    local name=c.Name()
    if not name or name=='' then return end
    local item=M.stats(c)
    item.id,item.name=id,name
    item.link=read(function() return c.ItemLink('RAW')() end)
    if M.piercing(item) then item.click=read(function() return c.ItemLink('CLICKABLE')() end) end
    item.stack=tonumber(read(function() return c.Stack() end) or 1) or 1
    local lore=read(function() return c.Lore() end)
    item.lore=lore==true
    local req=tonumber(c.RequiredLevel())
    item.req=req or 0
    item.slots,item.classes,item.races={},{},{}
    local nc,nr=tonumber(c.Classes()),tonumber(c.Races())
    item.known=nc~=nil and nr~=nil and req~=nil and lore~=nil
    nc,nr=nc or 0,nr or 0
    item.allClasses,item.allRaces=nc>=16,nr>=16 or nr==0
    for i=1,math.min(24,tonumber(c.WornSlots()) or 0) do
        local slot=tonumber(c.WornSlot(i).ID())
        if M.slots[slot] then item.slots[#item.slots+1]=slot end
    end
    if not item.allClasses then
        for i=1,math.min(16,nc) do
            local class=Keys.classID(c.Class(i)())
            if class then item.classes[class]=true end
        end
    end
    if not item.allRaces then
        for i=1,math.min(16,nr) do
            local r=race(c.Race(i)())
            if r~='' then item.races[r]=true end
        end
    end
    return item
end

function M.cursor()
    return M.read(mq.TLO.Cursor)
end

-- Auto distribution never replaces a worn item or risks displacing an
-- offhand with a two-handed primary. A missing slot report is not empty.
function M.vacant(c,b,slot)
    if not c.known or not b or not b.owned or not b.items or not M.compatible(c,b) or c.stack~=1 then return false end
    if not b.items[slot] or not b.items[slot].empty then return false end
    if M.primaryProblem(c,b,slot) then return false end
    if slot==13 and not (b.items[14] and b.items[14].empty) then return false end
    if c.lore then
        for _,v in pairs(b.items) do if v.id==c.id then return false end end
    end
    for _,v in ipairs(c.slots) do if v==slot then return true end end
    return false
end

function M.compatible(c,b)
    return b.class and (c.allClasses or c.classes[b.class]) and (c.allRaces or c.races[race(b.race)])
        and (b.level or 0)>=c.req
end
function M.sameCursor(a,b)
    return a and b and a.id==b.id and a.name==b.name and a.link==b.link and a.stack==b.stack
end
-- Looser than sameCursor: the link text can read differently between frames,
-- which must not count as a new item when only drawing the window.
function M.sameStack(a,b)
    return a==b or (a and b and a.id==b.id and a.name==b.name and a.stack==b.stack) or false
end
function M.sameSlot(a,b)
    if not a or not b then return false end
    if a.empty or b.empty then return a.empty and b.empty end
    return a.id and a.id==b.id and a.name==b.name and (not a.link or a.link==b.link)
end
local tank={[1]=true,[3]=true,[5]=true}
local healer={[2]=true,[6]=true,[10]=true}
local caster={[11]=true,[12]=true,[13]=true,[14]=true}
-- Relative weights make the tradeoffs visible. Unknown values never turn
-- into zero points. Damage / delay is considered only for comparable items.
local weights={
    Tank={hp=1,ac=5,endurance=.15},
    Healer={hp=.6,ac=1,mana=1},
    Caster={hp=.5,ac=1,mana=1},
    Melee={hp=.8,ac=2,endurance=.4},
}
local function role(class)
    return tank[class] and 'Tank' or healer[class] and 'Healer' or caster[class] and 'Caster' or 'Melee'
end
local function score(row)
    local n=0
    for stat,w in pairs(weights[row.role]) do
        if not row[stat] then return end
        n=n+w*row[stat]
    end
    if row.ratio then n=n+row.ratio*100 end
    return math.floor(n+.5)
end
local function ratio(item)
    local delay=tonumber(item.delay)
    if delay and delay>0 and tonumber(item.damage) then return item.damage/delay end
end
function M.row(c,b,slot,group,source)
    local old=b.items[slot] or {}
    local row={name=b.name,group=group,source=source,class=b.class,slot=M.slots[slot],number=slot,
        role=role(b.class),current=old.empty and 'Empty' or old.name,old=old,scanned=b.scanned}
    if old.locked then row.reason='Unavailable slot' return row end
    if c.lore then
        for _,v in pairs(b.items) do
            if v.id==c.id then row.reason='Lore duplicate' return row end
        end
    end
    if old.id==c.id then row.reason='Already equipped' return row end
    if not old.empty and not old.name then row.reason='Not scanned' return row end
    row.reason=M.primaryProblem(c,b,slot)
    if row.reason then return row end
    for k in pairs(fields) do
        local v=old.empty and 0 or tonumber(old[k])
        if c[k] and v then row[k]=c[k]-v end
    end
    if slot==13 and b.class==9 then
        row.backstab=c.backstab-(M.piercing(old) and old.backstab or 0)
        row.score=row.backstab
    elseif slot==11 or slot==13 or slot==14 then
        local before,after=ratio(old),ratio(c)
        if before and after then row.ratio=after-before
        elseif old.empty then row.ratio=after
        elseif before or after then row.reason='Check item types' end
    end
    if not row.reason and not row.backstab then row.score=score(row) end
    if not row.score and not row.reason then row.reason='Stats missing' end
    return row
end
-- Kept separate from bot recipients and refreshed even when the bot ranking
-- is cached. Read both sides of paired slots before checking lore.
function M.player(c,source)
    local me=mq.TLO.Me
    local p={name=read(function() return me.Name() end) or 'Player',rows={},items={},
        class=Keys.classID(read(function() return me.Class.ShortName() end)),
        level=tonumber(read(function() return me.Level() end) or nil)}
    local usable=read(function() return (source or mq.TLO.Cursor).CanUse() end)
    if #c.slots==0 then p.reason='No wearable slots'
    elseif not p.class or not p.level then p.reason='Waiting for character data'
    elseif p.level<c.req then p.reason='Requires level '..c.req
    elseif not c.allClasses and not c.classes[p.class] then p.reason='Cannot equip as '..Keys.short[p.class]
    elseif usable==false or (usable==nil and not c.allRaces and not c.races[race(read(function() return me.Race() end))]) then
        p.reason='Cannot equip on this character'
    end
    if p.reason then return p end
    for _,slot in ipairs(c.slots) do
        local old=read(function()
            local t=me.Inventory(slot)
            local id=tonumber(t.ID())
            if not id or id<=0 then return {empty=true} end
            local v=M.stats(t)
            v.id,v.name=id,read(function() return t.Name() end)
            if M.piercing(v) then
                v.click=read(function() return t.ItemLink('CLICKABLE')() end)
                v.backstab=v.backstab or M.displayBackstab(v)
            end
            return v
        end)
        p.items[slot]=old or {}
    end
    for _,slot in ipairs(c.slots) do
        local row=M.row(c,p,slot,nil,'player')
        if row.reason=='Not scanned' then row.reason='Gear unavailable' end
        p.rows[#p.rows+1]=row
    end
    return p
end
function M.better(a,b)
    if a.score~=b.score then return (a.score or -math.huge)>(b.score or -math.huge) end
    if a.source~=b.source then return a.source=='live' or (b.source~='live' and a.source=='plan') end
    if a.group~=b.group then return (a.group or 99)<(b.group or 99) end
    if a.name~=b.name then return a.name<b.name end
    return a.number<b.number
end
return M
