-- Optional read-only EmuBot imports. No database is created or migrated.
local mq=require('mq')
local T=mq.TLO
local Keys=require('bot_keys')
local Items=require('gear_items')
local M={}
local function lower(s) return (s or ''):lower() end
local function query(db,sql,owner,consume)
    local stmt=assert(db:prepare(sql))
    local ok,err=pcall(function()
        stmt:bind_values(owner)
        for row in stmt:nrows() do consume(row) end
    end)
    stmt:finalize()
    if not ok then error(err) end
end
function M.readDatabase(db,owner)
    local bots={}
    query(db,[[SELECT name, class, race, level FROM bots WHERE owner = ? COLLATE NOCASE]],owner,function(row)
        if Keys.valid(row.name) and lower(row.name)~=lower(owner) then
            bots[lower(row.name)]={name=row.name,class=Keys.classID(row.class),race=row.race,
                level=tonumber(row.level),items={},owned=true}
        end
    end)
    query(db,[[SELECT e.bot_name, e.slotid, i.item_id, i.name, i.ac, i.hp, i.mana, i.endurance, i.damage, i.delay
        FROM bot_equipment e LEFT JOIN items_catalog i ON i.id=e.catalog_id
        WHERE e.owner = ? COLLATE NOCASE AND e.location='Equipped']],owner,function(row)
        local bot=bots[lower(row.bot_name)]
        local slot=tonumber(row.slotid)
        if bot and slot then row.id=tonumber(row.item_id) bot.items[slot]=row end
    end)
    return bots
end
local function inventory(owner)
    local root=T.MacroQuest and T.MacroQuest.Path('resources')()
    if not root or root=='' then root=type(mq.luaDir)=='string' and mq.luaDir..'/../resources' end
    if not root then return {},'No resources folder.' end
    local name=(T.EverQuest.Server() or ''):gsub('[^%w%-_%.]','_')
    local path=root..'/emubot_'..name..'.sqlite'
    local f=io.open(path,'rb')
    if not f then return {},'No EmuBot database for this server.' end
    f:close()
    local loaded,sqlite=pcall(require,'lsqlite3')
    if not loaded or not sqlite.OPEN_READONLY then return {},'EmuBot import needs lsqlite3.' end
    local db=sqlite.open(path,sqlite.OPEN_READONLY)
    if not db then return {},'Could not open the EmuBot database read-only.' end
    local ok,rows=pcall(M.readDatabase,db,owner)
    db:close()
    if not ok then return {},'EmuBot equipment unavailable. Refresh after its scan completes.' end
    local count=0
    for _ in pairs(rows) do count=count+1 end
    return rows,count..' bots in EmuBot cache'
end
function M.copy(slots)
    local out={}
    for i=1,72 do if Keys.valid(slots[i]) then out[i]=slots[i] end end
    return out
end
function M.importLayouts(data)
    local result={}
    if type(data)~='table' then return result end
    for title,groups in pairs(data) do
        if type(title)=='string' and not title:find('[%c#]') and type(groups)=='table' then
            local slots,seen={},{}
            for i=1,72 do
                local g=groups[math.ceil(i/6)]
                local name=type(g)=='table' and g[(i-1)%6+1]
                if Keys.valid(name) and not seen[lower(name)] then
                    slots[i],seen[lower(name)]=name,true
                end
            end
            if next(slots) then result[title]=slots end
        end
    end
    return result
end
local function layouts()
    if not mq.configDir then return {} end
    local file=io.open(mq.configDir..'/EmuBot/raid_layouts.json','rb')
    if not file then return {} end
    local text=file:read(1024*1024)
    file:close()
    if not text then return {} end
    local ok,json=pcall(require,'dkjson')
    if not ok then ok,json=pcall(require,'EmuBot.dkjson') end
    if not ok then return {} end
    return M.importLayouts(json.decode(text))
end
function M.refresh(state)
    local ok,bots,msg=pcall(inventory,T.Me.Name())
    state.botCache=ok and bots or {}
    if state.gear then
        for k,b in pairs(state.gear.bots) do state.botCache[k]=b end
    end
    state.cacheNote=ok and msg or 'EmuBot cache unavailable.'
    local loaded,data=pcall(layouts)
    state.importedRaids=loaded and data or {}
    state.refreshBots=false
end
local function read(fn)
    local ok,v=pcall(fn)
    if ok and v~=nil and v~='' and v~='NULL' then return v end
end
local function member(unit,group,spawn)
    local name=unit.Name()
    if not Keys.valid(name) then return end
    local row={name=name,group=group,class=Keys.classID(read(function() return unit.Class.ShortName() end)),
        level=read(function() return unit.Level() end)}
    row.id=spawn and tonumber(spawn.ID()) or 0
    local here=row.id>0 and not read(function() return unit.OtherZone() end)
    row.dead=here and (spawn.Dead() or spawn.Type()=='Corpse') or false
    row.here=here and not row.dead
    if row.here then
        row.hp=read(function() return spawn.PctHPs() end)
        row.mana=read(function() return spawn.PctMana() end)
    end
    return row
end
function M.live(state)
    local raid,party,slots,extra,counters={}, {}, {}, {}, {}
    local n=tonumber(T.Raid and T.Raid.Members() or 0) or 0
    for i=1,math.min(72,n) do
        local m=T.Raid.Member(i)
        local g=tonumber(m.Group()) or 0
        if g<1 or g>12 then g=0 end
        local p=member(m,g,m.Spawn or m)
        if p then
            raid[lower(p.name)]=p
            counters[g]=(counters[g] or 0)+1
            if g>0 and counters[g]<=6 then slots[(g-1)*6+counters[g]]=p.name
            else extra[#extra+1]=p.name end
        end
    end
    for i=1,math.min(5,tonumber(T.Group.Members()) or 0) do
        local m=T.Group.Member(i)
        local p=member(m,nil,m)
        if p then party[lower(p.name)]=p end
    end
    state.liveBots={raid=raid,party=party,slots=slots,extra=extra,count=n}
end
function M.directory(state,cfg)
    local list,map={},{}
    local owner=lower(T.Me.Name())
    local function put(name,source)
        if not Keys.valid(name) or lower(name)==owner then return end
        local k=lower(name)
        if not map[k] then
            local p=state.liveBots.raid[k] or state.liveBots.party[k] or {}
            local cached=state.botCache[k] or {}
            local row={name=name,class=p.class or cached.class,group=p.group,owned=cached.owned or cfg.raid.owned[k]}
            map[k]=row
            list[#list+1]=row
        end
        if source then map[k].owned=true end
    end
    for _,v in pairs(state.botCache) do put(v.name,true) end
    for _,v in pairs(cfg.raid.owned) do put(v,true) end
    for _,v in pairs(state.liveBots.party) do put(v.name) end
    for _,v in pairs(state.liveBots.raid) do put(v.name) end
    for _,g in pairs(cfg.groups.saved) do
        if g.owner==(T.EverQuest.Server() or '')..'/'..(T.Me.Name() or '') then
            for _,v in ipairs(g.members) do put(v,true) end
        end
    end
    table.sort(list,function(a,b) return a.name<b.name end)
    state.botNames,state.botMap=list,map
end
function M.placement(state,cfg,name)
    local k=lower(name)
    local live=state.liveBots.raid[k]
    if live then return live.group,'live' end
    for index,s in pairs(cfg.raid.slots) do
        if lower(s)==k then return math.ceil(index/6),'plan' end
    end
end
M.slots=Items.slots
-- Everything the ranking depends on, as one string. While it is unchanged the
-- existing comparison is kept, so the window does not rebuild and reshuffle
-- several times a second.
local function signature(state,cfg,item)
    -- A cursor can appear before the client supplies the level and slot data.
    -- Include those values but ignore the fluctuating display link.
    local parts={item.id,item.name,item.stack,item.req,table.concat(item.slots,',')}
    for _,key in ipairs({'hp','ac','mana','endurance','damage','delay','weaponType','backstab','allClasses','allRaces','lore'}) do
        parts[#parts+1]=tostring(item[key])
    end
    for _,set in ipairs({item.classes,item.races}) do
        local list={}
        for key in pairs(set) do list[#list+1]=key end
        table.sort(list)
        parts[#parts+1]=table.concat(list,',')
    end
    local keys={}
    for k in pairs(state.botCache) do keys[#keys+1]=k end
    table.sort(keys)
    for _,k in ipairs(keys) do
        local b=state.botCache[k]
        local group,source=M.placement(state,cfg,b.name)
        parts[#parts+1]=table.concat({k,tostring(b.scanned),tostring(group),tostring(source),
            tostring(b.level),tostring(b.class),tostring(b.race)},':')
    end
    return table.concat(parts,'|')
end
function M.compare(state,cfg)
    local item=Items.cursor()
    local old=state.comparison
    if not item then
        state.daggerCheck=nil
        if not old or old.id~=0 then state.comparison={id=0,rows={}} end
        return
    end
    local player=Items.player(item)
    local check=state.daggerCheck
    if check and not Items.sameCursor(check.item,item) then state.daggerCheck,check=nil,nil end
    if Items.piercing(item) then
        item.backstab=item.backstab or Items.displayBackstab(item)
        if check then
            local ready=Items.inspectDagger(item,check.cursor,mq.gettime())
            local worn=player.class==9 and player.items[13]
            if ready and worn and worn.id and worn.id==check.wornID then
                Items.inspectDagger(worn,check.worn,mq.gettime())
            end
        end
        for i,r in ipairs(player.rows) do
            if r.number==13 and player.class==9 then player.rows[i]=Items.row(item,player,13,nil,'player') end
        end
    end
    local sig=signature(state,cfg,item)
    if old and old.id==item.id and old.sig==sig then old.player=player return end
    local result={id=item.id,rows={},item=item,sig=sig,player=player}
    state.comparison=result
    result.name=item.name
    for _,b in pairs(state.botCache) do
        if lower(b.name)~=lower(player.name) and Items.compatible(item,b) then
            local group,source=M.placement(state,cfg,b.name)
            for _,slot in ipairs(item.slots) do
                result.rows[#result.rows+1]=Items.row(item,b,slot,group,source)
            end
        end
    end
    table.sort(result.rows,Items.better)
end
return M
