-- Deletar publishes item IDs and chances. Only a locally validated item
-- link can reach the EQ inspection window. Never execute text from a feed.
local mq=require('mq')
local JSON=require('timer_json')
local M={}
local function validChance(n)
    return type(n)=='number' and n>=0 and n<=100
end
local function pct(n)
    if n>0 and n<.01 then return '<0.01%' end
    if n>=99.9995 then return '100%' end
    local value=(n>=10 and '%.1f' or '%.2f'):format(n)
    return (value:gsub('0+$',''):gsub('%.$',''))..'%'
end
function M.chance(lo,hi)
    if not validChance(lo) or not validChance(hi) or lo>hi then return 'Unknown' end
    if lo==hi then return pct(hi) end
    return pct(lo)..' - '..pct(hi)
end
function M.parse(bytes,checkpoint)
    local profiles=JSON.decode(bytes,checkpoint,true)
    if type(profiles)~='table' then error('Invalid profiles',0) end
    for id,p in pairs(profiles) do
        if type(id)~='string' or not id:match('^%d+$') or type(p)~='table'
            or type(p.loot)~='table' or #p.loot>12000 then error('Invalid loot table',0) end
    end
    return profiles
end
function M.rows(profiles,id)
    local p=profiles[id]
    if not p then return nil,'No profile published for this boss.' end
    local rows={}
    for _,v in ipairs(p.loot) do
        if type(v)=='table' and type(v.id)=='number' and v.id>=1 and v.id<2147483648 and v.id%1==0
            and type(v.name)=='string' and #v.name<=180 and v.name:find('%S') and not v.name:find('%c') then
            local name=v.name:gsub('##','  ')
            local label=M.chance(v.low,v.high)
            rows[#rows+1]={id=v.id,name=name,chance=label,high=label~='Unknown' and v.high or 0,
                search=(name..' '..v.id):lower()}
        end
    end
    if #rows==0 and #p.loot>0 then return nil,'No readable item entries for this boss.' end
    return rows
end
function M.filter(d)
    local q=d.query:lower():match('^%s*(.-)%s*$')
    local list={}
    for _,item in ipairs(d.rows) do
        if q=='' or item.search:find(q,1,true) then list[#list+1]=item end
    end
    d.list,d.page=list,1
end

-- Recent MQ2LinkDB versions have a primary key on item_id. Query one
-- record per click, with no database creation, writes or plugin changes.
local function query(db,id)
    local st=assert(db:prepare('SELECT link FROM item_links WHERE item_id = ? LIMIT 1'))
    local ok,raw=pcall(function()
        st:bind_values(tostring(id))
        for row in st:nrows() do return row.link end
    end)
    st:finalize()
    if ok then return raw end
end
local function database(id)
    local root=mq.TLO.MacroQuest and mq.TLO.MacroQuest.Path('resources')()
    if not root or root=='' then root=type(mq.luaDir)=='string' and mq.luaDir..'/../resources' end
    if not root then return end
    local loaded,sqlite=pcall(require,'lsqlite3')
    if not loaded or not sqlite.OPEN_READONLY then return end
    local db=sqlite.open(root..'/MQ2LinkDB.db',sqlite.OPEN_READONLY)
    if not db then return end
    local ok,raw=pcall(query,db,id)
    db:close()
    if ok then return raw end
end
local function normalize(name)
    return name:lower():gsub('\096',"'"):gsub('%s+',' '):match('^%s*(.-)%s*$')
end
local function validate(raw,item)
    if type(raw)~='string' or #raw>512 or not raw:match('^\0180[^\018]+\018$') then return end
    local links=mq.ExtractLinks(raw)
    local link=links and links[1]
    if not link or links[2] or link.type~=mq.LinkTypes.Item or link.link~=raw
        or not link.text or normalize(link.text)~=normalize(item.name) then return end
    local parsed=mq.ParseItemLink(link.link)
    if parsed and tonumber(parsed.itemID)==item.id then return link end
end
function M.inspect(s,item)
    if s.gear and (s.gear.job or s.gear.request) then return false,'Wait for the raid gear scan or transfer to finish.' end
    if not (mq.ExtractLinks and mq.ParseItemLink and mq.LinkTypes and mq.ExecuteTextLink) then
        return false,'This MacroQuest build cannot inspect item links.'
    end
    -- TextTagInfo points into the input string. Keep that string in scope
    -- until the game has received the click.
    local ok,raw=pcall(database,item.id)
    local link
    if ok then ok,link=pcall(validate,raw,item) end
    if not ok or not link then
        -- Other LinkDB builds expose an exact-name lookup instead.
        ok,raw=pcall(function()
            if mq.TLO.LinkDB then return mq.TLO.LinkDB('='..item.name)() end
        end)
        if ok then ok,link=pcall(validate,raw,item) end
    end
    if not ok or not link then
        return false,('No matching MQ2LinkDB link for %s (#%d). Check the plugin and local database.'):format(item.name,item.id)
    end
    local opened,result=pcall(mq.ExecuteTextLink,link)
    if not opened or result==false then return false,'EQ could not open this item link. Try again in game.' end
    return true,'Inspecting '..item.name
end
return M
