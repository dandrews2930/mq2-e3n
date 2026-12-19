-- Only client-visible, attributed damage. Keep names and class metadata
-- outside the hot chat callback, even with a full 72-member raid.
local mq=require('mq')
local T=mq.TLO
local M={}
local verbs={}
for v in ('hit hits strike strikes slash slashes pierce pierces crush crushes bash bashes kick kicks punch punches '..
    'backstab backstabs frenzy frenzies maul mauls bite bites claw claws gore gores sting stings '..
    'shoot shoots throw throws smash smashes rend rends burn burns slice slices'):gmatch('%a+') do verbs[v]=true end
local function amount(s)
    return tonumber((s:gsub(',','')))
end
function M.parse(line)
    if not line or #line>700 or not line:find('damage',1,true) then return end
    -- Ignore player chat, healing and the duplicate unattributed spell line.
    if line:find(" says, '",1,true) or line:find(" tells ",1,true) then return end
    local owner,rest=line:match('^%S+ %(Owner: (%a+)%) (.+)$')
    if owner then line=owner..' '..rest end
    local actor,v,target,n,kind=line:match('^(%a+) (%a+) (.-) for ([%d,]+) points? of ([%a%-]*%s?)damage%f[%A]')
    if actor and verbs[v] and target~='YOU' and target~='you' and target~='' then
        if v=='frenzy' or v=='frenzies' then target=target:gsub('^on ','') end
        return actor,amount(n),target,kind~='' and 'spell' or 'melee'
    end
    local victim,dot,tail=line:match('^(.+) has taken ([%d,]+) (.+)$')
    if victim then
        tail=tail:gsub('^points? of ','')
        if tail:match('^damage from your ') then return 'You',amount(dot),victim,'spell' end
        local by=tail:match('^damage from .+ by (%a+)[%.!]?$')
        if by then return by,amount(dot),victim,'spell' end
    end
end
function M.reset(s)
    s.meter={roster={},rows={},total=0,party=0,nextRoster=0,nextDraw=0}
end
local function roster(d)
    local names={}
    local function put(name,group)
        if name and name~='' and name~='NULL' then names[name:lower()]={name=name,group=group} end
    end
    local me=T.Me.Name()
    put(me)
    for i=1,math.min(5,tonumber(T.Group.Members()) or 0) do put(T.Group.Member(i).Name()) end
    for i=1,math.min(72,tonumber(T.Raid and T.Raid.Members() or 0) or 0) do
        local unit=T.Raid.Member(i)
        put(unit.Name(),tonumber(unit.Group()))
    end
    d.me=me
    if me then names.you=names[me:lower()] end
    d.roster=names
end
local function finish(d)
    if not d.active then return end
    d.active=false
    d.endAt=d.last
    d.nextDraw=0
end
local function begin(d,now,target)
    d.active,d.start,d.target,d.last=true,now,target,now
    d.byName,d.rows,d.total,d.nextDraw,d.hits={}, {},0,0,0
end
function M.hit(s,cfg,line,now)
    local d=s.meter
    if not d or not cfg.monitor.dps or not s.zoneKey or d.zone~=s.zoneKey then return end
    local who,n,target,kind=M.parse(line)
    if not who or not n or n<1 then return end
    local member=d.roster[who:lower()]
    if not member or d.roster[target:lower()] then return end
    now=now or mq.gettime()
    if not d.active or now-d.last>=cfg.monitor.gap*1000 then begin(d,now,target) end
    local name=member.name
    local row=d.byName[name]
    if not row then
        row={name=name,group=member.group,damage=0,melee=0,spell=0,hits=0,best=0}
        d.byName[name]=row
    end
    row.damage,row[kind],row.hits=row.damage+n,row[kind]+n,row.hits+1
    row.best=math.max(row.best,n)
    d.total,d.last,d.hits=d.total+n,now,d.hits+1
    if d.target~=target then d.target='Multiple targets' end
    if s.engaged and not s.paused then
        s.stats.damage=(s.stats.damage or 0)+n
        if name==d.me then s.stats.personal=(s.stats.personal or 0)+n end
    end
end
function M.events(s,cfg)
    mq.event('MQ2BotDamage','#*# damage#*#',function(line) M.hit(s,cfg,line) end)
end
function M.tick(s,cfg,now)
    local d=s.meter
    if d.reset or d.zone~=s.zoneKey then
        M.reset(s)
        d=s.meter
        d.zone=s.zoneKey
    end
    if not s.zoneKey or not cfg.monitor.dps then finish(d) return end
    if now>=d.nextRoster then
        d.nextRoster=now+1800
        roster(d)
    end
    if d.active and now-d.last>=cfg.monitor.gap*1000 then finish(d) end
    if not d.start or now<d.nextDraw then return end
    d.nextDraw=d.active and now+250 or math.huge
    -- End at the last observed hit rather than charging the idle timeout.
    local seconds=math.max(1,((d.active and math.min(now,d.last+1000) or d.last)-d.start)/1000)
    local rows={}
    for _,row in pairs(d.byName) do
        row.dps,row.share=row.damage/seconds,row.damage/d.total
        rows[#rows+1]=row
    end
    table.sort(rows,function(a,b)
        if a.damage==b.damage then return a.name<b.name end
        return a.damage>b.damage
    end)
    d.rows,d.seconds,d.rate=rows,seconds,d.total/seconds
end
return M
