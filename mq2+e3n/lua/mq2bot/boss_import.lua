-- Import and export Boss Farm routes as plain text. Every name goes through the
-- same Plan.addZone and Plan.addBoss checks as the route editor, so imported
-- text cannot add anything the editor would refuse.
--
-- Accepted layouts, mixed freely, one zone at a time:
--   sebilis: Trakanon, The Fabled Tolapumj      zone, a colon, then bosses
--   veeshan | Hoshkar; Silverwing               | or = also separate the zone
--   templeveeshan:                              zone alone on a line, then one
--     - Vulak`Aerr                              boss per line; - * 1. bullets
--     - Aaryonar                                are fine
--   [kael]                                      [zone] also starts a zone
--   # comments and blank lines are ignored
local Plan=require('boss_plan')
local M={}

M.MAX_CHARS=16384
M.MAX_ZONES=64
M.MAX_BOSSES=64   -- per zone

local function bare(line)
    line=line:gsub('^\226\128\162%s*','')                -- bullet dot
    line=line:gsub('^[%-%*]+%s+','')                     -- - or * bullets
    line=line:gsub('^%d+[%.%)]%s+','')                   -- 1. or 1)
    return (Plan.clean(line))
end

local function names(list)
    local out={}
    for piece in (list..','):gmatch('([^,;]*)[,;]') do
        local name=bare(piece)
        if name~='' then out[#out+1]=name end
    end
    return out
end

-- Returns zones, problems. zones is an ordered list of {zone=, bosses={...}}.
function M.parse(text)
    local zones,byZone,problems={}, {}, {}
    local function problem(n,msg)
        if #problems<12 then problems[#problems+1]=('Line %d: %s'):format(n,msg) end
    end
    if #text>M.MAX_CHARS then
        return zones,{('The text is longer than %d characters.'):format(M.MAX_CHARS)}
    end
    local current
    local function enter(n,name)
        local z=Plan.zone(name)
        if not z then
            problem(n,('"%s" is not a zone short name.'):format(name:sub(1,40)))
            current=nil
            return false
        end
        if not byZone[z] then
            byZone[z]={zone=z,bosses={}}
            zones[#zones+1]=byZone[z]
        end
        current=byZone[z]
        return true
    end
    local n=0
    for raw in (text:gsub('\r','')..'\n'):gmatch('([^\n]*)\n') do
        n=n+1
        local line=raw:gsub('#.*$',''):gsub('//.*$','')
        line=Plan.clean(line)
        if line~='' then
            local boxed=line:match('^%[([%w_ ]+)%]%s*:?$')
            local alone=line:match('^([%w_]+)%s*:$')
            local zone,list=line:match('^([%w_]+)%s*[:|=]%s*(.+)$')
            if boxed then enter(n,boxed)
            elseif alone then enter(n,alone)
            elseif zone and Plan.zone(zone) then
                if enter(n,zone) then
                    for _,b in ipairs(names(list)) do current.bosses[#current.bosses+1]={name=b,line=n} end
                end
            elseif line:match('^[a-z][a-z0-9_]*$') then
                -- A lone lowercase word is a zone. NPC names are capitalised.
                enter(n,line)
            elseif line:find('[:|=]') then
                -- Looks like a "zone: bosses" line whose zone is not a short name,
                -- such as a full zone name. Do not file it under the zone above.
                problem(n,('"%s" does not start with a zone short name.'):format(line:sub(1,40)))
                current=nil
            elseif not current then
                problem(n,'Boss "'..line:sub(1,40)..'" has no zone above it.')
            else
                for _,b in ipairs(names(line)) do current.bosses[#current.bosses+1]={name=b,line=n} end
            end
        end
    end
    return zones,problems
end

-- Apply parsed zones to a route. mode is 'add' or 'replace'. Returns a report.
function M.apply(plan,zones,mode)
    local report={zones=0,bosses=0,duplicates=0,rejected={},skipped={}}
    if #zones==0 then return nil,'Nothing to import. Check the layout in the help text.' end
    local fresh={}
    local copy={hub=plan.hub,zones=mode=='replace' and {} or Plan.copy(plan.zones)}
    for _,z in ipairs(zones) do
        local index
        for i,existing in ipairs(copy.zones) do
            if existing.zone==z.zone then index=i end
        end
        if not index then
            if #copy.zones>=M.MAX_ZONES then
                report.skipped[#report.skipped+1]=z.zone..' (route is limited to '..M.MAX_ZONES..' zones)'
            else
                local i,why=Plan.addZone(copy,z.zone)
                if i then index=i report.zones=report.zones+1 fresh[i]=true
                else report.skipped[#report.skipped+1]=z.zone..' ('..tostring(why):gsub('%.$','')..')' end
            end
        end
        if index then
            local entry=copy.zones[index]
            for _,b in ipairs(z.bosses) do
                if #entry.bosses>=M.MAX_BOSSES then
                    report.rejected[#report.rejected+1]=('%s: %s (limit %d bosses per zone)'):format(z.zone,b.name,M.MAX_BOSSES)
                else
                    local ok,why=Plan.addBoss(entry,b.name)
                    if ok then report.bosses=report.bosses+1
                    elseif why=='Already on this list.' then report.duplicates=report.duplicates+1
                    else report.rejected[#report.rejected+1]=('%s: "%s" is not a valid NPC name'):format(z.zone,b.name:sub(1,40)) end
                end
            end
        end
    end
    if report.zones==0 and report.bosses==0 and mode=='replace' then
        return nil,'No valid zones or bosses were found, so your route was left alone.'
    end
    plan.zones=copy.zones
    return report
end

function M.summary(report)
    local parts={('Imported %d new zone(s) and %d boss(es).'):format(report.zones,report.bosses)}
    if report.duplicates>0 then parts[#parts+1]=report.duplicates..' already on the list.' end
    for i,r in ipairs(report.rejected) do
        if i>4 then parts[#parts+1]=('... and %d more rejected.'):format(#report.rejected-4) break end
        parts[#parts+1]='Rejected '..r..'.'
    end
    for i,r in ipairs(report.skipped) do
        if i>3 then break end
        parts[#parts+1]='Skipped '..r..'.'
    end
    return table.concat(parts,' ')
end

-- Enabled zones and bosses, in route order. This is exactly what a run visits.
function M.export(plan)
    local out={}
    for _,z in ipairs(plan.zones) do
        if z.enabled~=false then
            local list,comma={}, false
            for _,b in ipairs(z.bosses) do
                if b.enabled~=false then
                    list[#list+1]=b.name
                    if b.name:find(',',1,true) then comma=true end
                end
            end
            if #list>0 then
                if comma then
                    out[#out+1]=z.zone..':'
                    for _,name in ipairs(list) do out[#out+1]='  - '..name end
                else
                    out[#out+1]=z.zone..': '..table.concat(list,', ')
                end
            end
        end
    end
    return table.concat(out,'\n')
end

return M
