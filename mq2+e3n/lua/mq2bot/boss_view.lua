-- Only configure the route and queue actions here. No game commands in draw.
local T=require('mq').TLO
local I=require('window_ui')
local D=require('moon_skin')
local Plan=require('boss_plan')
local Schedule=require('boss_schedule')
local Timers=require('raid_timers')
local Import=require('boss_import')
local M={}
local ui
function M.reset()
    ui={zone='',boss='',selected=1,page='Route',importText='',importMode='add'}
end
M.reset()
local function same() I.SameLine() end
local function changed(s)
    s.uiCommand='save'
    ui.confirm,ui.remove,ui.note,s.farmNote=false,nil,nil,nil
end
local function focus(i)
    ui.selected,ui.remove,ui.edit,ui.note,ui.boss=i,nil,nil,nil,''
end
local function addZone(s,p,z)
    local i,msg=Plan.addZone(p,z)
    ui.note=msg
    if i then focus(i) ui.zone='' changed(s) end
end
local function addBoss(s,entry,name)
    local ok,msg=Plan.addBoss(entry,name)
    ui.note=msg
    if ok then ui.boss,ui.edit='',nil changed(s) end
end
local function shift(t,i,d)
    local j=i+d
    if t[j] then t[i],t[j]=t[j],t[i] return j end
    return i
end
local function summary(s,cfg)
    local f=s.farm
    local last=f or s.farmReport or {}
    local count,bosses=0,0
    local plan=f and f.plan or cfg.farm
    for _,z in ipairs(plan.zones) do
        local n=Plan.checked(z.bosses)
        if z.enabled~=false and n>0 then
            count=count+1
            bosses=bosses+n
        end
    end
    local fields={{'ZONES',count},{'BOSSES',bosses},{'KILLS',last.kills or 0},
        {'LOOTED',last.loot or 0},{'EQUIPPED',last.given or 0},{'SKIPPED',last.skips or 0}}
    if not cfg.ui.classic and require('moon_shell').supported() then
        local x,y,w=D.canvas()
        D.box(x,y,w,55,D.panel,6)
        D.border(x,y,w,55,D.line,6)
        for i,v in ipairs(fields) do
            local a=x+w*(i-1)/6
            if i>1 then D.lineTo(a,y+10,a,y+45,D.line) end
            D.text(a+10,y+15,v[1],D.muted,11,w/6-14)
            D.text(a+10,y+36,v[2],i==5 and D.green or D.gold,19,w/6-14)
        end
        D.finish(x,y,w,55)
    else
        I.TextWrapped('%d zones / %d bosses / %d kills / %d looted / %d equipped / %d zones skipped',
            count,bosses,last.kills or 0,last.loot or 0,last.given or 0,last.skips or 0)
    end
end
local function settings(p)
    I.SeparatorText('Travel')
    p.hub=I.InputText('Hub short name',p.hub)
    p.porter=I.InputText('Porter NPC',p.porter)
    same()
    if I.SmallButton('Use target##porter') then
        if T.Target.Type()=='NPC' then p.porter=T.Target.CleanName() or p.porter end
    end
    p.gate=I.InputText('Gate item',p.gate)
    same()
    if I.SmallButton('Use cursor') then p.gate=T.Cursor.Name() or p.gate end
    I.TextWrapped('MQ2Nav approaches the porter. Allow 4 seconds after zoning. Outside players cause a return to the hub and a skip to the next zone.')
    I.TextWrapped('In Warp mode, wait 2 seconds at the boss before summoning and retargeting, then 1 second at its corpse before looting. Loot resumes after combat. A stalled route retries after 30 seconds idle.')
    p.repeatRoute=I.Checkbox('Repeat route',p.repeatRoute)
    if p.repeatRoute then
        p.delay=I.SliderInt('Wait at hub',p.delay,30,3600,'%d sec')
        p.recheckMinutes=I.SliderInt('Recheck if no timer',p.recheckMinutes,1,120,'%d min')
        I.TextWrapped('The first circuit checks every selected boss. After the minimum hub wait, visit only zones with a boss up, due or ready for a recheck. Repeat routes refresh Deletar Raid Timers even with the tab closed.')
    end
    I.SeparatorText('Equipment')
    p.give=I.Checkbox('Auto-equip empty raid bot slots',p.give)
    p.noDrop=I.Checkbox('Accept no-drop boss equipment',p.noDrop)
    I.TextWrapped('Only equipment from the engaged boss is collected. Ignore rules still apply. Without auto-equip, all drops stay in your bags. Unmatched gear always stays in bags.')
    I.TextWrapped('Auto-equip scans once at route start. Each give sends a real item and rechecks only its recipient. Failed gives return the drop to your bags when possible. Restart the route to include new bots.')
end
-- One text box accepts a pasted list. Nothing here touches the game.
local function multiline(id,text,height)
    if I.InputTextMultiline and ImVec2 then
        local ok,value=pcall(I.InputTextMultiline,id,text,ImVec2(-1,height))
        if ok and type(value)=='string' then return value end
    end
    return (I.InputText(id,text))
end
local function importer(s,p)
    if not I.CollapsingHeader('Import or share a route') then return end
    I.TextWrapped('Paste zones and bosses, for example sebilis: Trakanon, The Fabled Tolapumj. A zone short name can also stand alone on a line with one boss per line under it. Lines starting with # are ignored. Names go through the same checks as the editor below.')
    local before=ui.importText
    ui.importText=multiline('##farmimport',ui.importText,120)
    if ui.importText~=before then ui.confirm=false end
    if I.Button('Paste clipboard') then
        if I.GetClipboardText then
            ui.importText,ui.importNote,ui.importProblems,ui.confirm=I.GetClipboardText() or '',nil,nil,false
        else ui.importNote='This MacroQuest build cannot read the clipboard. Paste into the box instead.' end
    end
    same()
    if I.Button('Copy my route') then
        local text=Import.export(p)
        if text=='' then ui.importNote='Your route has no enabled bosses to copy.'
        else
            ui.importText=text
            if I.SetClipboardText then
                I.SetClipboardText(text)
                ui.importNote='Copied the enabled zones and bosses. Share it, then use Paste clipboard to import it.'
            else ui.importNote='Shown in the box above. Select it to copy.' end
        end
        ui.importProblems=nil
    end
    same()
    if I.SmallButton('Clear##import') then ui.importText,ui.importNote,ui.importProblems,ui.confirm='',nil,nil,false end
    if I.RadioButton('Add to my route',ui.importMode=='add') then ui.importMode,ui.confirm='add',false end
    same()
    if I.RadioButton('Replace my route',ui.importMode=='replace') then ui.importMode,ui.confirm='replace',false end
    local replacing=ui.importMode=='replace' and #p.zones>0
    local label=not replacing and 'Import' or ui.confirm and 'Click again to replace everything' or 'Import and replace'
    if I.Button(label..'##runimport') then
        if ui.importText:match('^%s*$') then
            ui.importNote,ui.importProblems='Paste a route first.',nil
        elseif replacing and not ui.confirm then
            ui.confirm=true
        else
            ui.confirm=false
            local zones,problems=Import.parse(ui.importText)
            local report,err=Import.apply(p,zones,ui.importMode)
            ui.importProblems=#problems>0 and problems or nil
            if report then
                ui.importNote=Import.summary(report)
                ui.importText=''
                focus(1)
                changed(s)
            else ui.importNote=err end
        end
    end
    if ui.confirm then
        same()
        if I.SmallButton('Cancel##import') then ui.confirm=false end
    end
    if ui.importNote then I.TextWrapped('%s',ui.importNote) end
    if ui.importProblems then
        for _,line in ipairs(ui.importProblems) do I.TextDisabled('%s',line) end
    end
end
-- Enabling a zone controls travel only. Selecting its name opens the
-- independent boss list, including when that destination is switched off.
local function allButtons(s,list,kind)
    local on
    if I.SmallButton('All '..kind) then on=true end
    same()
    if I.SmallButton('None##'..kind) then on=false end
    if on~=nil then
        for _,entry in ipairs(list) do
            if (entry.enabled~=false)~=on then entry.enabled=on changed(s) end
        end
    end
    same()
    I.TextDisabled('%d / %d checked',Plan.checked(list),#list)
end
local function toggle(s,entry,id)
    local value,pressed=I.Checkbox(id,entry.enabled~=false)
    if pressed then entry.enabled=value changed(s) end
end
local function zones(s,p,here)
    I.SeparatorText('Zones')
    allButtons(s,p.zones,'zones')
    if I.BeginChild('##farmzones',I.vector(0,147),false) then
        if #p.zones==0 then I.TextWrapped('Add a zone below or import a route.') end
        for n,z in ipairs(p.zones) do
            toggle(s,z,'##visit_'..z.zone)
            same()
            local count=Plan.checked(z.bosses)
            local detail=count==0 and 'No bosses' or ('%d/%d'):format(count,#z.bosses)
            local label=('%02d    %s    %s###focus_%s'):format(n,z.zone,detail,z.zone)
            local _,pressed=I.Selectable(label,n==ui.selected)
            if pressed then focus(n) end
        end
    end
    I.EndChild()
    I.SetNextItemWidth(math.max(84,I.GetContentRegionAvail()-146))
    ui.zone=I.InputTextWithHint('##farmzone','Short name',ui.zone)
    same()
    if I.Button('Add zone') then addZone(s,p,ui.zone) end
    same()
    if I.Button('Add here') then addZone(s,p,here) end
    local i=ui.selected
    local z=p.zones[i]
    if not z then return end
    if I.SmallButton('Earlier') and i>1 then ui.selected=shift(p.zones,i,-1) changed(s) end
    same()
    if I.SmallButton('Later') and i<#p.zones then ui.selected=shift(p.zones,i,1) changed(s) end
    same()
    if ui.remove==z then
        if I.SmallButton('Confirm remove zone') then
            table.remove(p.zones,i)
            focus(math.max(1,math.min(i,#p.zones)))
            changed(s)
        end
        same()
        if I.SmallButton('Cancel##zone') then ui.remove=nil end
    elseif I.SmallButton('Remove zone') then ui.remove=z end
end
local function bosses(s,z,here)
    I.SeparatorText(z and ('Bosses in '..z.zone..(z.enabled==false and '  /  Zone off' or '')) or 'Bosses')
    if not z then I.TextWrapped('Select a zone to choose its bosses.') return end
    allButtons(s,z.bosses,'bosses')
    local remove,move,delta
    if I.BeginChild('##farmbosses_'..z.zone,I.vector(0,147),false) then
        if #z.bosses==0 then I.TextWrapped('Add a boss below. Zones without checked bosses are skipped.') end
        for n,b in ipairs(z.bosses) do
            local id='##boss'..n
            toggle(s,b,b.name..id)
            same()
            if I.SmallButton((ui.edit==b and 'Done' or 'Edit')..id) then
                if ui.edit==b then ui.edit=nil else ui.edit=b end
            end
            if ui.edit==b then
                if I.SmallButton('Up'..id) and n>1 then move,delta=n,-1 end
                same()
                if I.SmallButton('Down'..id) and n<#z.bosses then move,delta=n,1 end
                same()
                if I.SmallButton('Remove'..id) then remove=n end
            end
        end
    end
    I.EndChild()
    if remove then table.remove(z.bosses,remove) ui.edit=nil changed(s) end
    if move then shift(z.bosses,move,delta) changed(s) end
    I.SetNextItemWidth(math.max(90,I.GetContentRegionAvail()-88))
    ui.boss=I.InputTextWithHint('##farmboss','Exact NPC name or search',ui.boss)
    same()
    if I.Button('Add boss') then addBoss(s,z,ui.boss) end
    if here==z.zone then
        if I.SmallButton('Add target') then
            if T.Target.Type()=='NPC' and T.Target.Dead()==false then addBoss(s,z,T.Target.CleanName())
            else ui.note='Target a live NPC.' end
        end
        same()
        if I.SmallButton('Scan NPCs') then s.farmList={zone=here,rows={},seen={},next=1} end
        local a=s.farmList
        if a and a.zone==here then
            if not a.done then I.TextDisabled('Scanning NPCs...')
            elseif I.BeginCombo('Live NPCs','Select to add  /  '..#a.rows..' names') then
                for _,row in ipairs(a.rows) do
                    if row.name:lower():find(ui.boss:lower(),1,true) then
                        local _,pressed=I.Selectable((row.named and '* ' or '')..row.name,false)
                        if pressed then addBoss(s,z,row.name) end
                    end
                end
                I.EndCombo()
            end
        end
    elseif z.enabled==false then I.TextDisabled('Selections are saved while this zone is off.')
    elseif Plan.checked(z.bosses)==0 then I.TextDisabled('Skipped until you check a boss.') end
end
local function route(s,p)
    local here=Plan.zone(T.Zone.ShortName())
    ui.selected=math.max(1,math.min(ui.selected,#p.zones))
    I.TextWrapped('Check zones to visit. Click a zone name to choose its bosses. List changes save automatically.')
    local w=I.GetContentRegionAvail()
    local wide=w>=650
    local left=wide and math.floor(w*.44) or w
    if I.BeginChild('##farm_destinations',I.vector(left,305),true) then zones(s,p,here) end
    I.EndChild()
    if wide then same() end
    if I.BeginChild('##farm_targets',I.vector(0,here==((p.zones[ui.selected] or {}).zone) and 338 or 305),true) then
        bosses(s,p.zones[ui.selected],here)
    end
    I.EndChild()
end

local function schedule(f)
    if I.SmallButton(ui.schedule and 'Hide respawn schedule' or 'Show respawn schedule') then
        ui.schedule=not ui.schedule
    end
    if not ui.schedule then return end
    local wall=os.time()
    if not Timers.fresh(f.timerFeed,wall) then
        I.TextWrapped('Waiting for fresh Raid Timers data. Saved deadlines and rechecks still apply.')
    end
    if I.BeginChild('##farm_schedule',I.vector(0,170),true) then
        for _,z in ipairs(f.plan.zones) do
            I.TextDisabled('%s',z.zone)
            for _,b in ipairs(z.bosses) do
                local at,why=Schedule.when(f,b,wall)
                local label=at>wall and why..' in '..Schedule.remaining(at-wall) or at>0 and 'Due now' or why
                I.TextWrapped('%s    %s',label,b.name)
            end
        end
    end
    I.EndChild()
end

function M.draw(s,cfg)
    local p,f=cfg.farm,s.farm
    summary(s,cfg)
    local enabled,changed=I.Checkbox('Enable boss farming',p.enabled)
    if changed then
        p.enabled=enabled
        if not enabled and f then s.uiCommand='stop' end
    end
    if f then
        same()
        if I.Button(s.paused and 'Resume route' or 'Pause route') then s.uiCommand='pause' end
        same()
        if I.Button('Stop route') then s.uiCommand='stop' end
        local entry=f.plan.zones[f.i]
        I.SeparatorText(('Circuit %d   /   %s'):format(f.lap,f.phase:upper()))
        I.TextWrapped('%s',s.pauseReason or f.note)
        if entry and f.phase~='wait' then I.Text('Destination %d / %d   %s    %s',f.i,#f.plan.zones,entry.zone,f.boss or '') end
        if f.batch and f.batch.total and f.batch.total>0 then
            local pending=f.batch.queue[1]
            I.TextWrapped('Drops checked %d / %d    %s',f.batch.checked,f.batch.total,pending and pending.name or '')
        end
        if f.request then I.TextWrapped('%s',s.gear.note) end
        if f.plan.repeatRoute then schedule(f) end
    else
        same()
        if I.Button('Save route') then s.uiCommand='save' end
        same()
        if I.Button('Check setup') then
            local plan,why=Plan.build(cfg)
            if plan then
                why=Plan.hasGate(plan.gate) and 'Route and gate item verified. Check raid and Nav mesh in game.' or 'Missing gate item - '..plan.gate
            end
            s.farmNote=why
        end
        if p.enabled and not s.engaged then
            same()
            if I.Button('Start route') then s.uiCommand='farmstart' end
        end
        if s.farmNote then I.TextWrapped('%s',s.farmNote) end
        if s.saveNotice then I.TextDisabled('%s',s.saveNotice) end
        if not p.enabled then I.TextDisabled('Disabled. Enable here to unlock Start route. Regular Start runs your normal setup.')
        elseif s.engaged then I.TextWrapped('Stop normal hunting before starting a route.')
        else I.TextWrapped('Uses EQEmu bots and your combat rotation. '..(p.give and 'Auto-equip is ON.' or 'Equipment stays in bags.')) end
        if I.RadioButton('Route',ui.page=='Route') then ui.page='Route' end
        same()
        if I.RadioButton('Travel and gear',ui.page=='Travel') then ui.page='Travel' end
        if ui.page=='Travel' then settings(p) else importer(s,p) route(s,p) end
        if ui.note then I.TextWrapped('%s',ui.note) end
    end
    local last=f or s.farmReport
    if last then
        I.SeparatorText('Route history')
        for _,msg in ipairs(last.history) do I.TextWrapped('%s',msg) end
    end
end
return M
