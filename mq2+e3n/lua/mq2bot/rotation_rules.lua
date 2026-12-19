-- Class preferences supply candidates, never ownership. The scanner checks
-- each entry against the active character before it can enter a rotation.
local Rotation=require('rotation')
local Actions=require('combat_actions')
local M={}

local ids={'WAR','CLR','PAL','RNG','SHD','DRU','MNK','BRD','ROG','SHM','NEC','WIZ','MAG','ENC','BST','BER'}
local classId={}
for i,name in ipairs(ids) do classId[name]=i end
local aliases={SK='SHD',SHADOWKNIGHT='SHD',WARRIOR='WAR',CLERIC='CLR',PALADIN='PAL',RANGER='RNG',
    DRUID='DRU',MONK='MNK',BARD='BRD',ROGUE='ROG',SHAMAN='SHM',NECROMANCER='NEC',
    WIZARD='WIZ',MAGICIAN='MAG',ENCHANTER='ENC',BEASTLORD='BST',BERSERKER='BER'}

function M.classes(primary,extra)
    local out,seen={},{}
    local function include(text)
        local key=text:upper():gsub('[^A-Z]','')
        key=aliases[key] or key
        if classId[key] and not seen[key] then seen[key]=true out[#out+1]=key end
    end
    include(primary or '')
    for token in (extra or ''):gmatch('[^/,&|\r\n]+') do include(token) end
    return out
end

-- Only one skill per shared attack family. Earlier alternatives win if learnt.
local skills={
    WAR={{'Kick','Bash'}}, CLR={{'Bash'}}, PAL={{'Bash'}}, SHD={{'Bash'}},
    RNG={{'Kick'}}, BST={{'Kick'}}, ROG={{'Backstab'}}, BER={{'Frenzy','Kick'}},
    MNK={{'Flying Kick','Round Kick','Kick'},{'Dragon Punch','Tail Rake','Eagle Strike','Tiger Claw'},{'Mend'}},
}

local aa={
    WAR={strike={'Gut Punch'},burn={"Warlord's Fury",'Rage of Rallos Zek'},guard={'Blade Guardian',"Warlord's Tenacity"}},
    CLR={burn={'Divine Avatar','Battle Frenzy','Improved Twincast'}},
    PAL={strike={'Divine Stun','Hand of Disruption'},guard={'Armor of the Inquisitor'}},
    SHD={strike={'Vicious Bite of Chaos'},burn={'Harm Touch'},guard={'Leech Touch'}},
    RNG={burn={'Auspice of the Hunter','Guardian of the Forest'}},
    DRU={burn={'Spirit of the Black Wolf','Improved Twincast','Focus of Arcanum'}},
    MNK={strike={'Stunning Kick','Eye Gouge','Crippling Strike'},guard={'Hold the Line'}},
    BRD={strike={'Boastful Bellow'},burn={'Dance of Blades','Funeral Dirge'},guard={'Shield of Notes'}},
    ROG={strike={'Twisted Shank','Ligament Slice'},burn={'Envenomed Blades','Dirty Fighting'}},
    SHM={slow={"Turgur's Swarm"},weaken={'Malosinete'},burn={'Rabid Bear','Spirit Call'},guard={'Ancestral Guard'}},
    NEC={weaken={'Scent of Terris'},burn={'Hand of Death','Funeral Pyre','Swarm of Decay'}},
    WIZ={burn={'Improved Twincast','Frenzied Devastation','Prolonged Destruction','Focus of Arcanum'}},
    MAG={weaken={'Malosinete'},burn={'Improved Twincast','Host of the Elements','Heart of Flames','Servant of Ro'}},
    ENC={weaken={'Bite of Tashani'},burn={'Illusions of Grandeur','Improved Twincast','Mental Contortion'},guard={'Eldritch Rune'}},
    BST={strike={'Feral Swipe','Chameleon Strike','Roar of Thunder'},burn={'Bestial Alignment','Frenzy of Spirit','Bloodlust'}},
    BER={burn={'Savage Spirit','Vehement Rage','Untamed Rage'},guard={'Uncanny Resilience'}},
}

-- Named disciplines cover buffs and special attacks whose payload is
-- indirect. Other learned single-target attacks are inspected by effect.
local discNames={
    guard={'Defensive Discipline','Fortitude Discipline','Stonewall Discipline','Evasive Discipline','Deflection Discipline',
        'Stonestance Discipline','Voiddance Discipline','Protective Spirit Discipline','Weapon Shield Discipline',
        'Deftdance Discipline','Ichor Guard','Soul Guard','Guard of Piety','Guard of Humility','Nimble Discipline'},
    burn={'Mighty Strike Discipline','Furious Discipline','Fellstrike Discipline','Speed Focus Discipline','Hundred Fists Discipline',
        'Innerflame Discipline','Thunderkick Discipline','Bestial Fury Discipline','Unholy Aura Discipline','Blinding Speed Discipline',
        'Duelist Discipline','Frenzied Stabbing Discipline','Twisted Chance Discipline','Battle Focus Discipline',
        'Cleaving Rage Discipline','Cleaving Anger Discipline','Puretone Discipline','Thousand Blades'},
    strike={'Elbow Strike','Head Strike','Leg Strike','Head Crush','Overpowering Frenzy','Kyv Strike','Ancient: Chaos Strike'},
}
local discType={}
for role,names in pairs(discNames) do
    for _,name in ipairs(names) do discType[name:lower()]=role end
end

local spellOrder={
    NEC={'dot','tap','nuke'},SHD={'tap','dot','nuke'},SHM={'dot','nuke','tap'},DRU={'dot','nuke','tap'},
    BST={'nuke','dot','tap'},ENC={'nuke','dot','tap'},BRD={'dot','nuke','tap'},
}
local roles={guard='Low HP',heal='Self heal',burn='Burn',slow='Slow',weaken='Debuff',strike='Attack',
    dot='Damage over time',tap='Lifetap',nuke='Direct damage',stun='Stun'}
local priorities={guard=5,heal=7,burn=10,slow=15,weaken=17,stun=23,strike=25}
local function priority(job,role)
    if priorities[role] then return priorities[role] end
    for i,k in ipairs(spellOrder[job.classes[1]] or {'nuke','tap','dot'}) do
        if k==role then return 30+i end
    end
    return 40
end

-- Resource dumps, movement and control AAs can carry a damage effect too.
-- Keep them manual even when a local catalog offers them as attacks.
local manualOnly={'manaburn','manablaze','manablast','lifeburn','bloodmagic','sacrifice','actofvalor',
    'taunt','leap','fling','grappling','rampage','presstheattack','paralysis','paralytic','deathpeace','feign'}

function M.setup(job,triune)
    job.aa,job.skills,job.limits={},{},{slow=1,weaken=1,heal=1,stun=1,tap=1,nuke=2,dot=2,guard=2}
    local seen={}
    local function suggest(name,role)
        if not Actions.validName(name) or seen[name:lower()] then return end
        local normalized=name:lower():gsub('[^a-z]','')
        for _,word in ipairs(manualOnly) do
            if normalized:find(word,1,true) then return end
        end
        seen[name:lower()]=true
        job.aa[#job.aa+1]={name=name,role=role}
    end
    for _,cls in ipairs(job.classes) do
        if cls=='NEC' then job.limits.dot=4 end
        if cls=='SHM' or cls=='DRU' then job.limits.dot=math.max(job.limits.dot,3) end
        if cls=='SHD' then job.limits.tap=2 end
        if cls=='WIZ' or cls=='MAG' then job.limits.nuke=3 end
        for _,family in ipairs(skills[cls] or {}) do job.skills[#job.skills+1]=family end
        for role,list in pairs(aa[cls] or {}) do
            for _,name in ipairs(list) do suggest(name,role) end
        end
    end
    job.skills[#job.skills+1]={'Slam'}
    -- A local Triune catalog can extend the list of AA names. Its rows are
    -- hints only. Unknown names still need a safe, live single-target effect.
    for _,cls in ipairs(job.classes) do
        local key=cls=='SHD' and 'SK' or cls:sub(1,1)..cls:sub(2):lower()
        local list=triune and triune[key]
        if type(list)=='table' then
            for _,row in pairs(list) do
                if type(row)=='table' then
                    if type(row[2])=='number' then suggest(row[1])
                    else for _,v in ipairs(row) do suggest(type(v)=='table' and v[1] or v) end end
                end
            end
        end
    end
    table.sort(job.aa,function(a,b) return a.name<b.name end)
end

local function entry(job,kind,name,role,level,reuse)
    local e=Rotation.new()
    e.name,e.kind,e.role,e.reason=name,kind,role,roles[role]
    e.level,e.priority=level or 0,priority(job,role)
    e.cooldown=math.max(kind=='Skill' and 2 or 1, math.ceil(reuse or 0))
    if role=='slow' or role=='weaken' then e.once,e.targetMin=true,35
    elseif role=='dot' then e.once,e.targetMin=true,30
    elseif role=='guard' then e.hp,e.cooldown=45,math.max(30,e.cooldown)
    elseif role=='heal' then e.hp,e.cooldown=55,math.max(6,e.cooldown)
    elseif role=='stun' then e.cooldown=math.max(e.cooldown,6)
    elseif role=='burn' then e.when,e.once,e.targetMin='Burn',true,45 end
    if kind=='Disc' and role~='guard' then e.endurance=10 end
    if kind=='Spell' and role~='heal' then e.mana=job.reserve end
    e.key=kind..'/'..name:lower()
    e.enabled=not job.disabled[e.key]
    return e
end

function M.skill(job,name)
    return entry(job,'Skill',name,name=='Mend' and 'guard' or 'strike')
end

local unsafe={[20]=true,[22]=true,[23]=true,[26]=true,[27]=true,[30]=true,[31]=true,[32]=true,[63]=true,[99]=true}
local function effect(sp,allowHeal)
    if not sp then return end
    local target=sp.TargetType()
    local good=sp.Beneficial()
    if good==nil or (good and (not allowHeal or target~='Self'))
        or (not good and target~='Single' and target~='LifeTap') then return end
    local category=((sp.Category() or '')..' '..(sp.Subcategory() or '')):lower()
    for _,label in ipairs({'charm','mesmer','fear','root','memory blur','banish','teleport','taunt','knockback','blind','dispel','evac'}) do
        if category:find(label,1,true) then return end
    end
    local damage,heal,slow,weak,stun
    for i=1,math.min(32,tonumber(sp.NumEffects()) or 0) do
        local attrib=tonumber(sp.Attrib(i)())
        if unsafe[attrib] then return end
        local base=tonumber(sp.Base(i)()) or 0
        if attrib==0 or attrib==79 then
            if base<0 then damage=true elseif base>0 then heal=true end
        elseif attrib==11 and base<100 then slow=true
        elseif attrib and ((attrib>=46 and attrib<=50) or attrib==111) and base<0 then weak=true
        elseif attrib==21 then stun=true end
    end
    local seconds=tonumber(sp.Duration.TotalSeconds()) or 0
    if good then
        if heal and not damage and seconds==0 and category:find('heal',1,true) then return 'heal' end
        return
    end
    if target=='LifeTap' or category:find('lifetap',1,true) then return 'tap' end
    if slow or category:find('slow',1,true) then return 'slow' end
    if damage or category:find('direct damage',1,true) or category:find('damage over time',1,true) then
        return (seconds>0 or category:find('damage over time',1,true)) and 'dot' or 'nuke'
    end
    if weak or category:find('resist debuff',1,true) then return 'weaken' end
    if stun then return 'stun' end
end

local function requiredLevel(job,sp)
    local level=tonumber(sp.Level())
    for i=2,#job.classes do
        local other=tonumber(sp.Level(classId[job.classes[i]])())
        if other and other>0 and (not level or level<=0 or other<level) then level=other end
    end
    if level and level>=1 and level<255 and level<=job.level then return level end
end

local function area(sp)
    if not sp or sp.Beneficial()==true then return false end
    local target=sp.TargetType()
    return target and target~='Single' and target~='LifeTap' and target~='Self'
end

function M.spell(job,sp,kind,slot)
    if not sp then return end
    local name=sp.Name()
    if not name or name=='' or name=='NULL' then return end
    local level=requiredLevel(job,sp)
    if not level then return end
    local base=(sp.BaseName() or name):lower():gsub('%s+rk%.?%s+[ivx]+$','')
    if base=='' then base=name:lower() end
    local disc=kind=='Disc'
    if disc and (not Actions.validName(name) or area(sp)) then return end
    local role=disc and discType[base] or effect(sp,not disc)
    if not role then return end
    if disc and role=='nuke' then role='strike' end
    local seconds=tonumber(sp.RecastTime.TotalSeconds()) or 0
    if seconds>=120 and (role=='strike' or role=='nuke') then role='burn' end
    local e=entry(job,kind,name,role,level,seconds)
    if slot then e.slot=slot end
    if not disc and tonumber(sp.Mana())==0 then e.mana=0 end
    local group=tonumber(sp.SpellGroup()) or 0
    e.family=kind..'/'..(group>0 and tostring(group) or base)
    e.rank=tonumber(sp.Rank()) or 1
    e.timer=disc and (tonumber(sp.RecastTimerID()) or 0) or 0
    return e
end

function M.alt(job,candidate,alt)
    if not alt then return end
    local id=tonumber(alt.ID()) or 0
    if id<=0 or (tonumber(alt.Rank()) or 0)<=0 or alt.Passive()~=false then return end
    local level=tonumber(alt.MinLevel()) or 0
    if level>job.level or area(alt.Spell) then return end
    local role=candidate.role or effect(alt.Spell,false)
    if not role then return end
    local seconds=tonumber(alt.MyReuseTime()) or tonumber(alt.ReuseTime()) or 0
    if role=='nuke' then role='strike' end
    if seconds>=120 and role=='strike' then role='burn' end
    local e=entry(job,'AA',candidate.name,role,level,seconds)
    e.rank=tonumber(alt.Rank()) or 1
    return e
end

return M
