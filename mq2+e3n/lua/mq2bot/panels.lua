-- Configuration and read-only views. Game actions are queued to the controller.
local mq = require('mq')
local I = require('window_ui')
local ImVec2=I.vector
local T = mq.TLO
local Rules = require('loot_rules')
local Groups = require('roster')
local Buffs = require('upkeep')
local Camp = require('camp')
local Areas = require('areas')
local Emergency = require('emergency')
local Rotation = require('rotation')
local Builder = require('rotation_builder')
local P = {}
local input
function P.reset()
    input = {mob='', filter='', title='', names='', slot=1, effect='', history='', takenOnly=true,camp='',spell='',spellFilter=''}
    input.area,input.radius,input.height='',40,30
end
P.reset()

local function save(state)
    if I.Button('Save settings') then state.uiCommand = 'save' end
    if state.saveNotice then I.SameLine() I.TextDisabled('%s', state.saveNotice) end
end

local function tableView(key, columns, height, body)
    if I.BeginTable(key, #columns, ImGuiTableFlags.ScrollY + ImGuiTableFlags.RowBg, ImVec2(0,height)) then
        for _, c in ipairs(columns) do
            if c[2] then I.TableSetupColumn(c[1], ImGuiTableColumnFlags.WidthFixed, c[2])
            else I.TableSetupColumn(c[1], ImGuiTableColumnFlags.WidthStretch) end
        end
        I.TableSetupScrollFreeze(0,1)
        I.TableHeadersRow()
        body()
        I.EndTable()
    end
end

local function col(text)
    I.TableNextColumn()
    I.TextWrapped('%s', tostring(text))
end

function P.areas(state,cfg,marker,zone)
    I.SeparatorText('Blacklisted areas')
    I.TextWrapped('Avoid destinations and direct crossings in this zone. Curved Nav routes can still enter an area. Red rings on Radar show enabled areas.')
    input.area=I.InputText('Area name (optional)',input.area)
    input.radius=I.SliderInt('Area radius',input.radius,5,2000,'%d ft')
    input.height=I.SliderInt('Area height +/-',input.height,1,1000,'%d ft')
    local current=Areas.zone()
    local function add(point,key)
        local ok,message=Areas.add(cfg,key,point,input.area,input.radius,input.height)
        input.areaNotice=message
        if ok then input.area='' state.uiCommand='save' end
    end
    if I.Button('Blacklist here') then add(Areas.point(T.Me),current) end
    I.SameLine()
    if I.Button('Blacklist target') then
        add((tonumber(T.Target.ID()) or 0)>0 and Areas.point(T.Target),current)
    end
    if marker then
        I.SameLine()
        if I.Button('Blacklist marker') then add(marker,zone) end
    end
    if input.areaNotice then I.TextWrapped('%s',input.areaNotice) end
    local list=Areas.list(cfg)
    if not list or #list==0 then return end
    local remove
    tableView('zone_areas',{{'On',38},{'Area'},{'Y / X / Z'},{'Radius / +/- Z',112},{'',79}},145,function()
        for i,a in ipairs(list) do
            I.TableNextRow()
            I.TableNextColumn()
            local enabled,changed=I.Checkbox('##area'..i,a.enabled~=false)
            if changed then
                if enabled and cfg.camp.enabled and cfg.camp.point and tostring(cfg.camp.point.zone)==current
                        and Areas.inside(a,cfg.camp.point) then
                    input.areaNotice='This area would cover your active camp.'
                else
                    a.enabled=enabled
                    input.areaNotice=nil
                    state.uiCommand='save'
                end
            end
            col(a.name)
            col(('%.0f / %.0f / %.0f'):format(a.y,a.x,a.z))
            col(a.radius..' / '..a.height)
            I.TableNextColumn()
            if I.SmallButton('Remove##area'..i) then remove=i end
        end
    end)
    if remove then
        input.areaNotice='Removed '..table.remove(list,remove).name
        if #list==0 then cfg.areas[current]=nil end
        state.uiCommand='save'
    end
end

function P.camps(state,cfg)
    local c=cfg.camp
    local function queue(op,key,replace)
        state.campRequest={op=op,key=key,name=input.camp,replace=replace}
        state.uiCommand='savedcamp'
    end
    I.SeparatorText('Saved camps in this instance')
    I.SetNextItemWidth(210)
    local changed
    input.camp,changed=I.InputTextWithHint('##save_camp','Camp name',input.camp)
    if changed then state.campConflict=nil end
    I.SameLine()
    if I.Button('Save active camp') then queue('store') end
    if state.campConflict then
        I.SameLine()
        if I.SmallButton('Update existing camp') then queue('store',state.campConflict,true) end
    end
    I.TextWrapped('Set Camp Here marks a location. Save active camp stores the marker and both limits. Selecting a camp pauses a running hunt.')
    local keys=Camp.available(cfg)
    if #keys==0 then return end
    tableView('saved_camps',{{'Name'},{'Y / X / Z',153},{'Radius / Z',85},{'Action',149}},130,function()
        for _,k in ipairs(keys) do
            local s=c.saved[k]
            I.PushID(k)
            I.TableNextRow()
            col((c.selected==k and '* ' or '')..s.name)
            col(('%.0f / %.0f / %.0f'):format(s.point.y,s.point.x,s.point.z))
            col(s.radius..' / '..s.height)
            I.TableNextColumn()
            if input.removeCamp==k then
                if I.SmallButton('Confirm') then queue('remove',k) input.removeCamp=nil end
                I.SameLine()
                if I.SmallButton('Cancel') then input.removeCamp=nil end
            else
                if I.SmallButton('Use') then queue('use',k) input.camp=s.name end
                I.SameLine()
                if I.SmallButton('Remove') then input.removeCamp=k end
            end
            I.PopID()
        end
    end)
end

local function limits(r,key,label)
    I.PushID(key)
    I.SetNextItemWidth(125)
    r[key]=I.SliderInt(label..' low',r[key],0,99,'%d%%')
    I.SameLine(255)
    I.SetNextItemWidth(125)
    local stop=key..'Stop'
    r[stop]=I.SliderInt('Resume at',math.max(r[key]+1,r[stop]),r[key]+1,100,'%d%%')
    I.PopID()
end

function P.readiness(state,cfg)
    local r,g,e=cfg.rest,cfg.ready,cfg.emergency
    I.TextWrapped('New pulls - %s',state.hold or (state.engaged and not state.paused and 'No readiness hold' or 'Idle'))
    I.SeparatorText('Recovery between fights')
    r.enabled=I.Checkbox('Wait for recovery',r.enabled)
    I.SameLine()
    r.sit=I.Checkbox('Sit while recovering',r.sit)
    if r.enabled then
        limits(r,'hp','HP')
        limits(r,'mana','Mana')
        limits(r,'endurance','Endurance')
        I.TextDisabled('Zero disables a low mark. Classes without mana skip the mana check.')
    end
    I.SeparatorText('Group readiness')
    g.enabled=I.Checkbox('Check party before pulling',g.enabled)
    if g.enabled then
        g.minimum=I.SliderInt('Minimum present, including you',g.minimum,1,6)
        g.roster=I.Checkbox('Require every member of the selected bot roster',g.roster)
        I.SetNextItemWidth(165)
        g.tank=I.InputTextWithHint('Tank','Main tank or self',g.tank)
        I.SameLine(255)
        I.SetNextItemWidth(125)
        g.hp=I.SliderInt('Minimum HP',g.hp,0,100,'%d%%')
        I.SetNextItemWidth(165)
        g.healer=I.InputTextWithHint('Healer','First CLR / DRU / SHM',g.healer)
        I.SameLine(255)
        I.SetNextItemWidth(125)
        g.mana=I.SliderInt('Minimum mana',g.mana,0,100,'%d%%')
        I.TextWrapped('Blank names use automatic roles. Zero disables a role check. Missing or unreadable required roles hold pulls.')
    end
    cfg.combat.pullLimit=I.SliderInt('Hostile limit',cfg.combat.pullLimit,0,20)
    I.TextWrapped('At this many hostiles, hold new pulls and assists. Active fights and defense continue. Zero disables this extra limit.')
    I.SeparatorText('Emergency response')
    e.enabled=I.Checkbox('Enable low HP response',e.enabled)
    if e.enabled then
        e.hp=I.SliderInt('Trigger at or below',e.hp,1,95,'%d%%')
        if I.BeginCombo('Action',e.kind) then
            for _,kind in ipairs(Emergency.kinds) do
                local _,pressed=I.Selectable(kind,kind==e.kind)
                if pressed and e.kind~=kind then e.kind,e.name=kind,'' end
            end
            I.EndCombo()
        end
        if e.kind~='Pause' then
            e.name=I.InputTextWithHint('Exact name','Potion, defensive ability or escape',e.name)
            if not Emergency.validName(e.name) then I.TextDisabled('Enter a name without slash commands.') end
            e.cooldown=I.SliderInt('Retry delay',e.cooldown,5,600,'%d s')
            e.pause=I.Checkbox('Pause after requesting action (recommended for escapes)',e.pause)
            I.TextWrapped('Choose a self-use action. The bot keeps your target. Items can be consumed while HP stays low.')
        end
        I.TextWrapped('Response - %s',state.emergencyStatus)
    end
    save(state)
end

local function selectOption(label,current,options,width)
    I.SetNextItemWidth(width or 125)
    if I.BeginCombo(label,current) then
        for _,v in ipairs(options) do
            local _,clicked=I.Selectable(v,current==v)
            if clicked then current=v end
        end
        I.EndCombo()
    end
    return current
end

local function percent(label,number)
    I.SetNextItemWidth(105)
    return (I.SliderInt(label,number,0,100,'%d%%'))
end

local function editRotation(r)
    local entry=input.draft
    I.SeparatorText(input.index and ('Edit action '..input.index) or 'New action')
    local kind=selectOption('Type',entry.kind,Rotation.kinds,100)
    if kind~=entry.kind then entry.kind,entry.name=kind,'' end
    I.SameLine()
    if entry.kind=='Spell' then
        I.SetNextItemWidth(280)
        local slot=entry.slot
        if I.BeginCombo('Gem',slot..' - '..(T.Me.Gem(slot).Name() or 'Empty')) then
            for i=1,13 do
                local name=T.Me.Gem(i).Name()
                if name then
                    local _,pressed=I.Selectable(i..' - '..name,slot==i)
                    if pressed then entry.slot=i end
                end
            end
            I.EndCombo()
        end
        if input.index and entry.name~='' and entry.name~=T.Me.Gem(entry.slot).Name() then
            I.TextWrapped('Stored spell is %s. Applying changes binds the spell currently in the selected gem.',entry.name)
        end
    else
        I.SetNextItemWidth(280)
        entry.name=I.InputTextWithHint('Name','Exact in-game name',entry.name)
    end
    entry.when=selectOption('Use',entry.when,{'Always','Named','Burn'},100)
    I.SameLine()
    entry.once=I.Checkbox('Once per target',entry.once)
    I.SameLine()
    I.SetNextItemWidth(100)
    local cooldown=I.InputInt('Cooldown (s)',entry.cooldown)
    entry.cooldown=math.max(0,math.min(3600,cooldown))
    entry.targetMin=percent('Enemy HP min',entry.targetMin)
    I.SameLine(225)
    entry.targetMax=percent('Enemy HP max',entry.targetMax)
    I.SameLine(450)
    entry.hp=percent('My HP max',entry.hp)
    entry.mana=percent('Mana min',entry.mana)
    I.SameLine(225)
    entry.endurance=percent('Endurance min',entry.endurance)
    I.SameLine(450)
    I.SetNextItemWidth(105)
    entry.adds=I.SliderInt('Hostiles min',entry.adds,0,20)
    if I.Button(input.index and 'Apply changes' or 'Add action') then
        local ok,msg=Rotation.store(r,entry,input.index)
        input.rotNote=msg
        if ok then input.index,input.draft=nil,nil end
    end
    I.SameLine()
    if I.Button('Cancel edit') then input.index,input.draft,input.rotNote=nil,nil,nil end
end

local function generated(state,r)
    I.SeparatorText('Automatic rotation')
    if I.SmallButton('Rescan character') then Builder.request(state) end
    I.SameLine()
    I.SetNextItemWidth(130)
    r.manaFloor=I.SliderInt('Spell mana minimum',r.manaFloor,0,90,'%d%%')
    I.SameLine()
    r.fillEmpty=I.Checkbox('Fill empty gems',r.fillEmpty)
    if r.fillEmpty then
        I.TextWrapped('While running, memorize suggested attack spells in empty gems between fights. Occupied and reserved buff gems stay unchanged.')
    end
    I.TextWrapped('%s',state.buildStatus)
    local plan=state.autoPlan
    if not plan or plan.config~=r then return end
    if #plan.entries>0 then
        tableView('auto_rotation',{{'On',34},{'Action'},{'Purpose',106},{'Condition',102},{'Last check',105}},180,function()
            for i,e in ipairs(plan.entries) do
                I.PushID(e.key)
                I.TableNextRow()
                I.TableNextColumn()
                local on,changed=I.Checkbox('##include',e.enabled)
                if changed then
                    e.enabled=on
                    if on then r.excluded[e.key]=nil else r.excluded[e.key]=true end
                    Builder.request(state)
                end
                col(i..'. '..(e.kind=='Spell' and 'Gem '..e.slot or e.kind)..' - '..e.name)
                col(e.reason)
                local rule=e.when
                if e.hp<100 then rule='HP <= '..e.hp..'%'
                elseif e.once then rule=rule..' / once' end
                col(rule)
                col(state.rotation and state.rotation.reasons[e] or '-')
                I.PopID()
            end
        end)
    else
        I.TextWrapped('No eligible combat actions found. Check the spellbook suggestions or switch to the manual editor.')
    end
    if #plan.suggestions>0 and I.CollapsingHeader('Spellbook suggestions ('..#plan.suggestions..')') then
        for _,e in ipairs(plan.suggestions) do
            I.PushID(e.key)
            if r.excluded[e.key] then I.TextDisabled('Skipped')
            elseif I.SmallButton('Skip') then
                r.excluded[e.key]=true
                Builder.request(state)
            end
            I.SameLine()
            I.TextWrapped('Level %d   %s - %s%s',e.level,e.name,e.reason,
                e.upgrade and (' (upgrade for '..e.upgrade..')') or '')
            I.PopID()
        end
    end
    if I.SmallButton('Append enabled actions to manual list') then
        local n=Builder.append(r,plan)
        input.copied=('Added %d actions. Manual list now has %d/50.'):format(n,#r.entries)
    end
    if next(r.excluded) then
        I.SameLine()
        if I.SmallButton('Reset exclusions') then
            r.excluded={}
            for _,e in ipairs(plan.entries) do e.enabled=true end
            Builder.request(state)
        end
    end
    if input.copied then I.TextWrapped('%s',input.copied) end
    I.TextWrapped('Uncheck a row to exclude it. Turn off auto-build to use your manual list. Save settings to keep these choices.')
end

function P.rotation(state,cfg)
    local r=cfg.rotation
    r.enabled=I.Checkbox('Enable rotation',r.enabled)
    I.SameLine()
    local automatic,changed=I.Checkbox('Auto-build from character',r.auto)
    if changed then
        r.auto=automatic
        input.draft,input.index,input.removeAction,input.copied=nil,nil,nil,nil
        if automatic then Builder.request(state) else Builder.reset(state) end
    end
    I.SameLine()
    r.ranged=I.Checkbox('Casting range, no melee',r.ranged)
    if not cfg.combat.enabled then I.TextWrapped('Enable Combat to run this rotation.') end
    if r.ranged then
        r.range=I.SliderInt('Engage within',r.range,10,250,'%d ft')
        I.TextWrapped('Applies while the rotation is enabled. Use a distance within spell range. Warp still goes directly to the target.')
    end
    r.mode=selectOption('Order',r.mode,{'Cycle','Priority'},100)
    I.SameLine()
    r.burn=selectOption('Burns',r.burn,{'Off','Named','All'},100)
    I.SameLine()
    I.SetNextItemWidth(125)
    r.delay=I.SliderInt('Action delay',r.delay,250,3000,'%d ms')
    I.TextWrapped('%s',r.mode=='Cycle' and 'Cycle continues from the last action and skips unavailable entries.'
        or 'Priority checks the list from the top each time. Put important actions first.')
    I.TextWrapped('Status - %s',state.rotationStatus)
    if r.auto then
        generated(state,r)
        save(state)
        return
    end
    local op,index
    tableView('rotation',{{'On',36},{'Action'},{'Use',58},{'Last check',115},{'Edit order',186}},158,function()
        for i,e in ipairs(r.entries) do
            I.PushID(i)
            I.TableNextRow()
            I.TableNextColumn()
            e.enabled=I.Checkbox('##active',e.enabled)
            col(i..'. '..(e.kind=='Spell' and ('Gem '..e.slot) or e.kind)..' - '..e.name)
            col(e.when)
            col(state.rotation and state.rotation.reasons[e] or '-')
            I.TableNextColumn()
            if input.removeAction==i then
                if I.SmallButton('Confirm delete') then op,index='delete',i end
                I.SameLine()
                if I.SmallButton('Cancel') then input.removeAction=nil end
            else
                if I.SmallButton('Edit') then op,index='edit',i end
                I.SameLine()
                if I.SmallButton('Up') then op,index='up',i end
                I.SameLine()
                if I.SmallButton('Down') then op,index='down',i end
                I.SameLine()
                if I.SmallButton('Delete') then input.removeAction=i end
            end
            I.PopID()
        end
    end)
    if op then
        input.removeAction,input.draft,input.index,input.rotNote=nil,nil,nil,nil
        if op=='edit' then
            input.draft,input.index={},index
            for k,v in pairs(r.entries[index]) do input.draft[k]=v end
        elseif op=='delete' then table.remove(r.entries,index)
        else Rotation.swap(r,index,index+(op=='up' and -1 or 1)) end
    end
    if not input.draft and I.Button('New action') then
        input.draft,input.rotNote,input.removeAction=Rotation.new(),nil,nil
    end
    if input.draft then editRotation(r) end
    if input.rotNote then I.TextWrapped('%s',input.rotNote) end
    save(state)
end

local function mobButtons(f, name, adding)
    local changed
    if I.SmallButton('Hunt') then changed = Rules.set(f,name,'Keep') end
    I.SameLine()
    if I.SmallButton('Ignore') then changed = Rules.set(f,name,'Ignore') end
    if not adding then
        I.SameLine()
        if I.SmallButton('Clear') then changed = Rules.set(f,name,nil) end
    elseif changed then input.mob, input.filter = '', '' end
end

function P.mobs(state,cfg)
    local f = cfg.mobs
    I.SeparatorText('Target selection')
    I.SetNextItemWidth(120)
    local minLevel=I.InputInt('Min level',f.minLevel)
    f.minLevel = math.max(0,minLevel)
    I.SameLine()
    I.SetNextItemWidth(120)
    local maxLevel=I.InputInt('Max level',f.maxLevel)
    f.maxLevel = math.max(0,maxLevel)
    if f.maxLevel > 0 and f.minLevel > f.maxLevel then
        I.TextColored(1,0.65,0.28,1,'No eligible levels. Increase the maximum.')
    else I.TextDisabled('Zero disables that level limit.') end
    f.leveling = I.Checkbox('Leveling mode (skip low-level mobs)',f.leveling)
    if f.leveling then
        I.SetNextItemWidth(160)
        f.levelingBelow = I.SliderInt('Levels below me',f.levelingBelow or 6,0,20,'%d')
        I.TextDisabled('Skips mobs more than this many levels below you. No upper limit.')
    end
    f.namedOnly = I.Checkbox('Named only',f.namedOnly)
    I.SameLine()
    f.preferNamed = I.Checkbox('Prefer named mobs',f.preferNamed)
    f.manageAdds = I.Checkbox('Prioritize attackers before new pulls',f.manageAdds)
    I.TextWrapped('Filters also apply to attackers, assists and selected NPCs. Add priority uses auto-target with no assist name.')
    if T.Target.Type() == 'NPC' then
        I.Text('Target - %s  (level %d%s)',T.Target.CleanName() or '?',tonumber(T.Target.Level()) or 0,T.Target.Named() and ', named' or '')
    end
    I.SeparatorText('Exact NPC names')
    f.listedOnly = I.Checkbox('Hunt only listed mobs',f.listedOnly)
    I.SetNextItemWidth(235)
    input.mob = I.InputTextWithHint('##mob_name','NPC name',input.mob)
    I.SameLine()
    if I.SmallButton('Use target') and T.Target.Type()=='NPC' then input.mob=T.Target.CleanName() or '' end
    I.SameLine()
    mobButtons(f,input.mob,true)
    input.filter = I.InputTextWithHint('##find_mob','Search rules',input.filter)
    local keys = {}
    for key in pairs(f.rules) do
        if key:find(input.filter:lower(),1,true) then keys[#keys+1]=key end
    end
    table.sort(keys)
    tableView('mob_rules',{{'Name'},{'Rule',60},{'Change',160}},125,function()
        for _,k in ipairs(keys) do
            local rule=f.rules[k]
            I.PushID(k)
            I.TableNextRow()
            col(rule.name)
            col(rule.action=='Keep' and 'Hunt' or 'Ignore')
            I.TableNextColumn()
            mobButtons(f,rule.name,false)
            I.PopID()
        end
    end)
    I.SeparatorText('Unreachable mobs')
    cfg.nav.stuckTimeout=I.SliderInt('No movement',cfg.nav.stuckTimeout,1,30,'%d s')
    f.noDamageSeconds=I.SliderInt('No HP progress',f.noDamageSeconds,0,180,'%d s')
    f.skipSeconds=I.SliderInt('Skip duration',f.skipSeconds,10,600,'%d s')
    I.TextDisabled('Zero disables the HP check. Skips apply to one spawn ID.')
    if I.SmallButton('Clear temporary skips') then state.blocked={} end
    save(state)
end

function P.inventory(state,cfg)
    I.SeparatorText('Carried items')
    I.Text('Free slots now - %s', tostring(state.freeSlots or '-'))
    I.SameLine()
    if I.Button('Refresh bags') then state.uiCommand='bags' end
    local bags = state.bags
    if not bags or bags.owner~=T.Me.Name() or bags.server~=T.EverQuest.Server() then
        I.TextWrapped('Refresh to inspect loose items and bag contents. Set the free slot reserve under Settings.')
        return
    end
    I.Text('Scanned %s    %d occupied slots    %.2f pp base value', bags.at, #bags.rows, bags.value)
    I.TextWrapped('Keep and Ignore update future loot rules. Items stay in place. Refresh after inventory changes.')
    input.item = I.InputTextWithHint('##bag_filter','Search carried items',input.item or '')
    local q=input.item:lower()
    tableView('inventory',{{'Bag/slot',62},{'Item'},{'Qty',38},{'Base pp',70},{'Rule',62},{'Change',155}},315,function()
        for _,e in ipairs(bags.rows) do
            if e.name:lower():find(q,1,true) then
                I.PushID(e.location)
                I.TableNextRow()
                col(e.location)
                col(e.name .. (e.noDrop and ' [No drop]' or '') .. (e.lore and ' [Lore]' or ''))
                col(e.qty) col(('%.3f'):format(e.value)) col(Rules.action(cfg.loot,e.name) or '-')
                I.TableNextColumn()
                if I.SmallButton('Keep') then Rules.set(cfg.loot,e.name,'Keep') state.uiCommand='save' end
                I.SameLine()
                if I.SmallButton('Ignore') then Rules.set(cfg.loot,e.name,'Ignore') state.uiCommand='save' end
                I.SameLine()
                if I.SmallButton('Clear') then Rules.set(cfg.loot,e.name,nil) state.uiCommand='save' end
                I.PopID()
            end
        end
    end)
    save(state)
end

local function loadGroup(state,cfg,key)
    cfg.groups.selected = key
    local g = cfg.groups.saved[key]
    input.title, input.names = g.name, table.concat(g.members, ', ')
    state.groupAction, state.roster, state.rosterPoll = 'select', {}, 0
    input.groupNote = nil
end

function P.bots(state,cfg)
    local g = Groups.current(cfg)
    I.SeparatorText('Saved bot groups')
    if I.BeginCombo('Roster',g and g.name or 'Select group') then
        for _,key in ipairs(Groups.available(cfg)) do
            local _,pressed=I.Selectable(cfg.groups.saved[key].name,cfg.groups.selected==key)
            if pressed then
                loadGroup(state,cfg,key)
                g=Groups.current(cfg)
            end
        end
        I.EndCombo()
    end
    if g and I.SmallButton('Edit selected') then loadGroup(state,cfg,cfg.groups.selected) end
    if g then
        I.SameLine()
        if I.SmallButton('Remove saved group') then input.remove=cfg.groups.selected end
        if input.remove==cfg.groups.selected then
            I.TextWrapped('Remove %s from saved rosters? Spawned bots are unaffected.',g.name)
            if I.SmallButton('Confirm removal') then
                cfg.groups.saved[input.remove]=nil
                cfg.groups.selected, input.remove, g = '', nil, nil
                state.groupAction, state.uiCommand='cancel','save'
            end
            I.SameLine()
            if I.SmallButton('Cancel removal') then input.remove=nil end
        end
    end
    input.title = I.InputText('Group name',input.title)
    input.names = I.InputText('Bot names',input.names)
    I.TextWrapped('Enter 1 to 5 first names separated by commas. Check captured names and remove any players before saving.')
    if I.Button('Capture party') then input.names=Groups.capture() end
    I.SameLine()
    if I.Button('Save group') then
        local key,reason=Groups.save(cfg,input.title,input.names)
        if key then
            loadGroup(state,cfg,key)
            g=Groups.current(cfg)
            state.uiCommand='save'
            input.groupNote='Roster updated. Saving settings.'
        else input.groupNote=reason end
    end
    if input.groupNote then I.TextWrapped('%s',input.groupNote) end
    if g then
        I.SeparatorText('Selected group')
        I.TextWrapped('%s - %s',g.name,table.concat(g.members,', '))
        if not state.paused then
            if I.Button('Spawn and invite') then state.groupAction='restore' end
            I.SameLine()
            if I.Button('Cancel job') then state.groupAction='cancel' end
        else I.TextDisabled('Resume or stop the paused bot before restoring a roster.') end
        cfg.groups.maintain = I.Checkbox('Refill missing bots between fights',cfg.groups.maintain)
        I.TextWrapped('Automatic refill needs Use EQEmu bots and a running controller. The server must already know these bot names.')
        I.Text('Status - %s',state.groupStatus)
        tableView('group_status',{{'Bot'},{'State',105},{'HP',60}},130,function()
            for _,row in ipairs(state.roster) do
                I.TableNextRow()
                col(row.name) col(row.label) col(row.hp and ('%d%%'):format(row.hp) or '-')
            end
        end)
    end
    save(state)
end

function P.buffs(state,cfg)
    local b=cfg.buffs
    b.enabled=I.Checkbox('Maintain buffs between fights',b.enabled)
    I.TextWrapped('Pick buffs from your spellbook. Self and group spells use their normal target. Single-target buffs are cast on you.')
    b.autoMem=I.Checkbox('Memorize missing spells, cast, then restore the original spell',b.autoMem ~= false)
    I.SetNextItemWidth(160)
    b.swapGem=I.SliderInt('Swap gem (0 = last gem)',b.swapGem or 0,0,13,'%d')
    I.TextDisabled('Memorizing happens only between fights. The spell in the swap gem is put back afterward.')

    I.SeparatorText('Add from spellbook')
    if not state.buffBook then
        state.uiCommand=state.uiCommand or 'buffbook'
        I.TextDisabled('Reading spellbook...')
    else
        I.SetNextItemWidth(200)
        input.spellFilter=I.InputTextWithHint('##spell_filter','Filter spells',input.spellFilter)
        I.SetNextItemWidth(260)
        if I.BeginCombo('Spell',input.spell ~= '' and input.spell or 'Select a spell') then
            local f=input.spellFilter:lower()
            for _,name in ipairs(state.buffBook) do
                if name:lower():find(f,1,true) then
                    local _,pressed=I.Selectable(name,input.spell==name)
                    if pressed then input.spell=name end
                end
            end
            I.EndCombo()
        end
        I.SameLine()
        if I.SmallButton('Rescan book') then state.uiCommand='buffbook' end
        I.TextDisabled('%d buff spells found', #state.buffBook)
    end
    input.effect=I.InputTextWithHint('Buff name','Blank uses the spell name',input.effect)
    if I.Button('Add buff') then
        local ok,msg=Buffs.addBook(cfg,input.spell,input.effect)
        input.buffNote=msg
        if ok then input.effect,input.spell='','' state.uiCommand='save' end
    end
    if input.buffNote then I.TextWrapped('%s',input.buffNote) end

    if I.CollapsingHeader('Bind to a memorized gem (advanced)') then
        I.TextWrapped('Always casts from this gem and never memorizes. Use it when you want a fixed spell set.')
        input.slot=I.SliderInt('Spell gem',input.slot,1,13,'%d')
        I.Text('Memorized - %s', T.Me.Gem(input.slot).Name() or 'Empty')
        if I.Button('Add or replace gem') then
            local ok,msg=Buffs.add(cfg,input.slot,input.effect)
            input.buffNote=msg
            if ok then input.effect='' state.uiCommand='save' end
        end
    end

    I.Text('Status - %s',state.modules.buffs.status)
    tableView('buffs',{{'Source',60},{'Spell and effect'},{'State',105},{'Edit',68}},200,function()
        for i,e in ipairs(b.book) do
            I.PushID('book'..i)
            I.TableNextRow()
            col('Book')
            col(e.name==e.effect and e.name or e.name .. ' / ' .. e.effect)
            local active = (tonumber(T.Me.Buff(e.effect).ID()) or 0)>0 or (tonumber(T.Me.Song(e.effect).ID()) or 0)>0
            local gem = tonumber(T.Me.Gem(e.name)()) or 0
            col(active and 'Active' or (gem>0 and 'Missing' or 'Will memorize'))
            I.TableNextColumn()
            local remove = I.SmallButton('Remove')
            I.PopID()
            if remove then
                table.remove(b.book,i)
                state.uiCommand='save'
                break
            end
        end
        for slot=1,13 do
            local e=b.spells[slot]
            if e then
                I.PushID(slot)
                I.TableNextRow()
                col('Gem '..slot)
                col(e.name==e.effect and e.name or e.name .. ' / ' .. e.effect)
                local active = (tonumber(T.Me.Buff(e.effect).ID()) or 0)>0 or (tonumber(T.Me.Song(e.effect).ID()) or 0)>0
                col(active and 'Active' or (T.Me.Gem(slot).Name()==e.name and 'Missing' or 'Check gem'))
                I.TableNextColumn()
                if I.SmallButton('Remove') then b.spells[slot]=nil state.uiCommand='save' end
                I.PopID()
            end
        end
    end)
    save(state)
end

local function duration(stats)
    local s=math.floor(stats.elapsed/1000)
    return ('%02d:%02d:%02d'):format(math.floor(s/3600),math.floor(s/60)%60,s%60)
end

function P.session(state)
    local s = state.stats
    local rate = s.elapsed > 0 and 3600000/s.elapsed or 0
    I.SeparatorText('Active play')
    I.Text('%s    %d kills    %d named    %d deaths    %d skips',duration(s),s.kills,s.named,s.deaths,s.skips)
    I.Text('%.1f kills/hr    XP %+.2f%% (%+.2f%%/hr)    AA %+.2f (%+.2f/hr)',s.kills*rate,s.xp,s.xp*rate,s.aa,s.aa*rate)
    I.Text('%d transfers    %d items    %.2f pp base value',s.loots,s.units,s.value)
    I.Text('Net cash %+.3f pp    Free slots %s',s.cash/1000,tostring(state.freeSlots or '-'))
    if I.SmallButton('Reset session totals') then input.reset=true end
    if input.reset then
        I.SameLine()
        if I.SmallButton('Confirm reset') then state.uiCommand='resetstats' input.reset=false end
        I.SameLine()
        if I.SmallButton('Cancel') then input.reset=false end
    end
    I.SeparatorText('Loot history')
    if I.SmallButton('Export history to CSV') then state.uiCommand='export' end
    if state.exportNotice then I.TextWrapped('%s',state.exportNotice) end
    input.history=I.InputTextWithHint('##history','Search by item, corpse or zone',input.history)
    I.SameLine()
    input.takenOnly=I.Checkbox('Looted only',input.takenOnly)
    local q=input.history:lower()
    tableView('log',{{'Date and time',142},{'Item'},{'Qty',32},{'Base pp',62},{'Source'},{'Result',92}},300,function()
        for _,e in ipairs(state.history) do
            if (not input.takenOnly or e.result=='Looted') and (e.name..' '..e.corpse..' '..e.zone):lower():find(q,1,true) then
                I.TableNextRow()
                col(e.date..' '..e.time) col(e.name) col(e.qty) col(('%.2f'):format(e.value)) col(e.corpse .. ' / ' .. e.zone) col(e.result)
            end
        end
    end)
    I.TextDisabled('Last 500 decisions across sessions. Resetting totals keeps history.')
end

function P.hud(state,cfg)
    if not cfg.ui.hud then return end
    local s=state.stats
    I.SetNextWindowBgAlpha(0.9)
    local open,visible=I.Begin('MQ2Bot HUD',true,ImGuiWindowFlags.AlwaysAutoResize)
    if visible then
        local text=state.paused and 'PAUSED' or (state.engaged and 'RUNNING' or 'IDLE')
        I.TextColored(0.59,0.84,1,1,'%s  |  %s  |  %s',T.Me.Name() or 'MQ2Bot',text,duration(s))
        local hp,mp=tonumber(T.Me.PctHPs()) or 0,tonumber(T.Me.PctMana()) or 0
        I.ProgressBar(hp/100,ImVec2(250,0),('HP %d%%    Mana %d%%'):format(hp,mp))
        I.Text('Kills %d   Loot %d   Deaths %d',s.kills,s.loots,s.deaths)
        I.Text('Adds %d   Free slots %s   XP %+.1f%%',state.addCount,tostring(state.freeSlots or '-'),s.xp)
        if T.Target.Type()=='NPC' then
            I.Text('%s  %d%%',(T.Target.CleanName() or '?'):sub(1,28),tonumber(T.Target.PctHPs()) or 0)
        end
        local line=state.pauseReason or (state.lootBusy and state.modules.loot.status)
            or (state.buffWork and state.modules.buffs.status) or (state.groupJob and state.groupStatus)
            or state.modules.combat.status
        I.TextDisabled('%s',line:sub(1,40))
        if I.SmallButton('Main') then state.uiOpen=not state.uiOpen end
        I.SameLine()
        if state.engaged then
            if I.SmallButton(state.paused and 'Resume' or 'Pause') then state.uiCommand='pause' end
            I.SameLine()
            if I.SmallButton('Stop') then state.uiCommand='stop' end
        elseif I.SmallButton('Start') then state.uiCommand='start' end
    end
    I.End()
    cfg.ui.hud=open
end

return P
