-- Saved route definitions. Runs take a snapshot, so an edit cannot redirect
-- the current trip, change a recipient policy or inject command arguments.
local T=require('mq').TLO
local Rules=require('loot_rules')
local Actions=require('combat_actions')
local M={}

function M.copy(t)
    local out={}
    for k,v in pairs(t) do out[k]=type(v)=='table' and M.copy(v) or v end
    return out
end

function M.clean(s)
    return Rules.trim((s or ''):gsub('’',"'"))
end

-- Raid Timers and EQ can use different separators and apostrophes.
-- Keep the full name, including numbers, for both lookup and targeting.
function M.key(name)
    return M.clean((name or ''):gsub('[_%s]+',' '):gsub('`',"'")):lower()
end

function M.zone(s)
    s=M.clean(s):lower()
    if #s<=48 and s:match('^[a-z][a-z0-9_]*$') then return s end
end

function M.addZone(plan,name)
    local z=M.zone(name)
    if not z or z==M.zone(plan.hub) then return nil,'Enter a destination short name, e.g. sebilis.' end
    for _,v in ipairs(plan.zones) do
        if v.zone==z then return nil,'Zone already listed.' end
    end
    plan.zones[#plan.zones+1]={zone=z,bosses={},enabled=true}
    return #plan.zones
end

local function npc(name)
    return #name>0 and #name<=96 and name:find('%a') and not name:find('[%c#"$/;{}]')
end

function M.addBoss(entry,name)
    name=M.clean(name)
    if not entry or not npc(name) then return nil,'Select a zone and enter an exact NPC name.' end
    for _,v in ipairs(entry.bosses) do
        if v.name:lower()==name:lower() then return nil,'Already on this list.' end
    end
    entry.bosses[#entry.bosses+1]={name=name,enabled=true}
    return true
end

-- Old profiles with no enabled field keep their original selections.
function M.checked(list)
    local n=0
    for _,entry in ipairs(list) do if entry.enabled~=false then n=n+1 end end
    return n
end

function M.build(cfg)
    local plan=M.copy(cfg.farm)
    plan.hub,plan.gate,plan.porter=M.zone(plan.hub),M.clean(plan.gate),M.clean(plan.porter)
    if not plan.hub or not npc(plan.porter) then return nil,'Check hub short name and porter name.' end
    if not Actions.validName(plan.gate) then return nil,'Check the gate item name.' end
    local source=plan.zones
    plan.zones={}
    for _,v in ipairs(source) do
        if v.enabled~=false and M.checked(v.bosses)>0 then
            local i,err=M.addZone(plan,v.zone)
            if not i then return nil,err end
            for _,b in ipairs(v.bosses) do
                if b.enabled~=false then
                    local ok,why=M.addBoss(plan.zones[i],b.name)
                    if not ok then return nil,why end
                end
            end
        end
    end
    if #plan.zones==0 then return nil,'Check at least one zone and a boss in that zone.' end
    plan.delay=math.min(3600,math.max(30,tonumber(plan.delay) or 300))
    plan.recheckMinutes=math.min(120,math.max(1,math.floor(tonumber(plan.recheckMinutes) or 15)))
    return plan
end

function M.hasGate(name)
    local item=T.FindItem('='..name)
    return (item.Name() or ''):lower()==name:lower()
end

-- Scan a bounded number of spawns per controller tick. A zone change
-- invalidates the menu; selecting a name never targets it in the game.
function M.catalog(s)
    local a=s.farmList
    if not a then return end
    if a.zone~=M.zone(T.Zone.ShortName()) or T.Me.Zoning() then s.farmList=nil return end
    if a.done then return end
    a.count=a.count or tonumber(T.SpawnCount('npc targetable')()) or 0
    for i=a.next,math.min(a.count,a.next+31) do
        local u=T.NearestSpawn(i..',npc targetable')
        local name=u.CleanName() or ''
        if u.Type()=='NPC' and u.Dead()==false and npc(name) and not a.seen[name] then
            a.seen[name]=true
            a.rows[#a.rows+1]={name=name,named=u.Named()==true}
        end
        a.next=i+1
    end
    if a.next>a.count then
        table.sort(a.rows,function(x,y)
            if x.named~=y.named then return x.named end
            return x.name:lower()<y.name:lower()
        end)
        a.done=true
    end
end

-- A fresh scope for the route. Remove ordinary auto-hunting, follow and camp
-- from the effective settings without ever editing the character's profile.
function M.settings(cfg,plan)
    local out={}
    for k,v in pairs(cfg) do out[k]=v end
    for _,k in ipairs({'combat','nav','mobs','loot'}) do out[k]=M.copy(cfg[k]) end
    out.combat.enabled,out.combat.useBots=true,true
    out.combat.autoTarget,out.combat.assistName=false,''
    out.nav.enabled=false
    out.camp={enabled=false}
    local m=out.mobs
    m.smartPull,m.namedOnly,m.listedOnly,m.leveling=false,false,false,false
    m.minLevel,m.maxLevel=0,0
    local l=out.loot
    l.ignoreCombat,l.listedOnly,l.filter,l.minValue,l.radius=false,false,'',0,10000
    l.lootNoDrop=l.lootNoDrop or plan.noDrop
    return out
end

return M
