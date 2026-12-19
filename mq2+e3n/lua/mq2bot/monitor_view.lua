-- Session tools share the Moonlit Keep and Classic controllers.
local I=require('window_ui')
local D=require('moon_skin')
local Moon=require('moon_shell')
local M={}
local ui
function M.reset()
    ui={tab='Summary',filter='',page=1,history=1,webhook='',rare='',help=false}
end
M.reset()
local names={dps='Live DPS',alerts='Alerts',history='History',zones='Zones',discord='Discord'}
function M.open(s,cfg,name)
    ui.tab=names[name] or 'Summary'
    if Moon.supported() then
        cfg.ui.classic=false
        Moon.session()
    end
    s.uiOpen=true
end
local function save(s)
    if I.Button('Save settings') then s.uiCommand='save' end
    if s.saveNotice then I.SameLine() I.TextDisabled('%s',s.saveNotice) end
end
local function number(n)
    n=n or 0
    if n>=1000000 then return ('%.2fm'):format(n/1000000) end
    if n>=10000 then return ('%.1fk'):format(n/1000) end
    return ('%.0f'):format(n)
end
local function clock(ms)
    local n=math.floor(ms/1000)
    return ('%02d:%02d:%02d'):format(math.floor(n/3600),math.floor(n/60)%60,n%60)
end
local function pages(key,n,size)
    local last=math.max(1,math.ceil(n/size))
    ui[key]=math.min(last,ui[key])
    if I.SmallButton('<##meter_'..key) then ui[key]=math.max(1,ui[key]-1) end
    I.SameLine() I.TextDisabled('%d / %d',ui[key],last)
    I.SameLine()
    if I.SmallButton('>##meter_'..key) then ui[key]=math.min(last,ui[key]+1) end
    return (ui[key]-1)*size+1,math.min(n,ui[key]*size)
end
local function cards(t)
    if not Moon.supported() then
        for _,v in ipairs(t) do I.Text('%s  %s',v[1],v[2]) end
        return
    end
    local x,y,w=D.canvas()
    local cw=(w+6)/#t
    for i,v in ipairs(t) do
        local bx=x+(i-1)*cw
        D.box(bx,y,cw-6,56,D.panel,5)
        D.border(bx,y,cw-6,56,D.line,5)
        D.text(bx+11,y+14,v[1],D.muted,12,cw-19)
        D.text(bx+11,y+37,v[2],v[3] or D.gold,19,cw-19)
    end
    D.finish(x,y,w,56)
end
local function bar(row,i,me,compact)
    if not Moon.supported() then
        I.Text('%d. %s  %s DPS  %s damage  %.1f%%',i,row.name,number(row.dps),number(row.damage),row.share*100)
        return
    end
    local x,y,w=D.canvas()
    local h=compact and 20 or 26
    if compact then w=315 end
    local c=row.name==me and D.green or (i==1 and D.gold or D.blue)
    local tip=('%s   /   %d hits   /   Best %s\nMelee %s   /   Spells %s\n%.1f DPS   /   %d total'):format(
        row.name,row.hits,number(row.best),number(row.melee),number(row.spell),row.dps,row.damage)
    local _,hot=D.hit((compact and 'miniDps' or 'dps')..i,x,y,w,h,tip)
    D.box(x,y,w,h,hot and D.hover or D.panel,4)
    D.box(x,y,w*row.share,h,c,4,45)
    D.box(x,y,3,h,c,2)
    D.text(x+8,y+h/2,i,D.muted,12,22)
    D.text(x+31,y+h/2,row.name,c,13,w*.42-36)
    if not compact then
        D.text(x+w*.42,y+h/2,row.group and row.group>0 and 'G'..row.group or '-',D.muted,12,w*.08)
        D.text(x+w*.50,y+h/2,number(row.damage)..' dmg',D.ink,13,w*.16,'right')
    end
    D.text(x+w*.68,y+h/2,('%.1f%%'):format(row.share*100),c,12,w*.12,'right')
    D.text(x+w*.80,y+h/2,number(row.dps)..(compact and '' or ' DPS'),D.ink,13,w*.2-8,'right')
    D.finish(x,y,w,h)
end
function M.float(s,cfg)
    local m,d=cfg.monitor,s.meter
    if not m.compact or not Moon.supported() then return end
    local n=D.push(cfg.ui)
    local open,show=I.Begin('MQ2Bot  /  Raid DPS###MQ2BotDPS',true,ImGuiWindowFlags.AlwaysAutoResize)
    if show then
        I.Text('%s   /   %s DPS',d.active and 'Live' or 'Last fight',number(d.rate))
        I.SameLine()
        if I.SmallButton('Full meter') then M.open(s,cfg,'dps') end
        if #d.rows==0 then I.TextDisabled('%s',m.dps and 'Waiting for damage...' or 'Meter disabled') end
        for i=1,math.min(5,#d.rows) do bar(d.rows[i],i,d.me,true) end
    end
    I.End()
    D.pop(n)
    m.compact=open
end
local function dps(s,cfg)
    local m,d=cfg.monitor,s.meter
    m.dps=I.Checkbox('Track damage',m.dps)
    if Moon.supported() then I.SameLine() m.compact=I.Checkbox('Compact meter',m.compact) end
    I.SameLine()
    if I.SmallButton('Clear meter') then d.reset=true end
    I.SameLine() save(s)
    I.SetNextItemWidth(146)
    m.gap=math.max(3,math.min(60,(I.SliderInt('End fight after',m.gap,3,60,'%d s'))))
    I.SameLine() I.TextDisabled('Seconds without a hit')
    local mine=d.byName and d.byName[d.me]
    cards({{d.active and 'LIVE DPS' or 'LAST DPS',number(d.rate),D.gold},
        {'YOUR DPS',number(mine and mine.dps),D.green},{'DAMAGE',number(d.total),D.blue},
        {'ELAPSED',clock((d.seconds or 0)*1000),D.ink}})
    I.Text('%s   /   %d attackers',d.target or 'Waiting for combat',#d.rows)
    I.SetNextItemWidth(184)
    local query=I.InputTextWithHint('##dpsFind','Name or group, e.g. G2',ui.filter)
    if ui.filter~=query then ui.page,ui.filter=1,query end
    local rows={}
    for i,v in ipairs(d.rows) do
        if v.name:lower():find(query:lower(),1,true) or (v.group and 'g'..v.group==query:lower()) then
            rows[#rows+1]=i
        end
    end
    I.SameLine()
    local first,last=pages('page',#rows,8)
    for i=first,last do bar(d.rows[rows[i]],rows[i],d.me,false) end
    I.TextWrapped('Counts visible English damage messages for you, your group and your raid. Hover for melee, spells and best hit. Filtered chat can lower totals.')
end
local function history(s)
    local r=s.records
    local kills,ms,xp=0,0,0
    for _,run in ipairs(r.runs) do kills=kills+run.kills ms=ms+run.elapsed xp=xp+run.xp end
    cards({{'RECENT RUNS',#r.runs},{'ACTIVE',clock(ms),D.ink},{'KILLS',kills,D.green},{'XP GAIN',('%.1f%%'):format(xp),D.blue}})
    I.TextWrapped('Up to 50 runs for this character and class. The starting zone is shown. Summary contains the latest 500 loot decisions and CSV export.')
    if r.error then I.TextWrapped('%s',r.error) end
    local first,last=pages('history',#r.runs,6)
    for i=first,last do
        local run=r.runs[i]
        I.SeparatorText((r.run==run and 'Current  /  ' or '')..run.at..'  /  '..run.zone..'  /  '..clock(run.elapsed))
        I.TextWrapped('%d kills (%d named)   /   %d deaths   /   %d looted   /   %+.2f pp   /   %+.2f%% XP   /   %+.2f AA',
            run.kills,run.named,run.deaths,run.units,run.cash/1000,run.xp,run.aa)
        I.TextDisabled('Damage %s   /   Personal %s   /   Loot value %.2f pp',number(run.damage),number(run.personal),run.value)
    end
end
local function alerts(s,cfg)
    local m=cfg.monitor
    m.named=I.Checkbox('Named spawn alerts',m.named)
    I.SameLine() m.sound=I.Checkbox('Play sound',m.sound)
    I.SameLine() save(s)
    m.radius=math.min(10000,math.max(25,(I.SliderInt('Alert range',m.radius,25,10000,'%d ft'))))
    I.TextWrapped('Watch your surroundings even with Radar closed. The first scan also reports named NPCs already nearby.')
    if s.watch and s.watch.notice then I.TextWrapped('%s',s.watch.notice) end
    I.SeparatorText('Respawn learning')
    cfg.radar.learn=I.Checkbox('Learn respawn timers',cfg.radar.learn)
    I.TextWrapped('Watch while hunting or viewing Radar. Two consistent returns near the same spot enable a learned estimate. Radar uses the zone interval for other timers.')
    local learned=s.records.learned[s.zoneId] or {}
    local list={}
    for _,v in pairs(learned) do list[#list+1]=v end
    table.sort(list,function(a,b) return a.name<b.name end)
    if #list==0 then I.TextDisabled('No samples for this zone yet.') return end
    if I.SmallButton('Clear samples for this zone') then ui.clear=s.zoneId end
    if ui.clear==s.zoneId then
        I.SameLine()
        if I.SmallButton('Confirm clear') then s.monitorRequest={op='forgetTimers',zone=s.zoneId} ui.clear=nil end
    end
    for _,v in ipairs(list) do
        I.Text('%s   /   %s   /   %d samples',v.name,v.seconds and clock(v.seconds*1000) or 'Learning',#v.times)
    end
end
local function discord(s,cfg)
    local n,m=s.notifications,cfg.monitor
    if I.Button(ui.help and 'Hide help' or 'Webhook help') then ui.help=not ui.help end
    I.SameLine() I.TextDisabled('%s',n.saved and 'Webhook saved for this profile' or 'No webhook saved')
    if ui.help then
        I.SeparatorText('Connect a Discord channel')
        I.TextWrapped('1. In Discord on desktop, open Server Settings > Integrations > Webhooks. Ask an admin for Manage Webhooks permission if needed.')
        I.TextWrapped('2. Choose New Webhook, give it a name, select the channel, save, then click Copy Webhook URL.')
        I.TextWrapped('3. Paste the URL below and click Save webhook. Send test should post one short message to the selected channel.')
        I.TextWrapped('4. Enable Discord alerts, choose events, then click Save settings. Alerts include your character and zone. Use exact item names for rare loot.')
        I.TextWrapped('Keep the URL private. It can post to the channel. If exposed, delete it in Discord and create another. Remove here only deletes this local copy.')
        I.TextWrapped('Update leaves the encrypted copy in the MQ config folder. Save again if you move to another computer or Windows account.')
        I.Separator()
    end
    if ImGuiInputTextFlags and ImGuiInputTextFlags.Password then
        I.TextDisabled('Discord webhook URL (masked)')
        I.SetNextItemWidth(280)
        ui.webhook=I.InputText('##discordSecret',ui.webhook,ImGuiInputTextFlags.Password)
        I.SameLine()
        if I.Button('Save webhook') then s.monitorRequest={op='hookSave',url=ui.webhook} ui.webhook='' end
    else I.TextDisabled('A password-capable MQ ImGui build is required to paste a webhook.') end
    if n.saved then
        if I.Button('Send test') then s.monitorRequest={op='hookTest'} end
        I.SameLine()
        if I.SmallButton('Remove webhook') then ui.remove=true end
        if ui.remove then
            I.SameLine()
            if I.SmallButton('Confirm removal') then s.monitorRequest={op='hookRemove'} ui.remove=false end
            I.SameLine() if I.SmallButton('Cancel') then ui.remove=false end
        end
    end
    if n.status then I.TextWrapped('%s',n.status) end
    m.discord=I.Checkbox('Enable Discord alerts',m.discord)
    I.SameLine() save(s)
    m.death=I.Checkbox('Death',m.death)
    I.SameLine() m.full=I.Checkbox('Full bags',m.full)
    I.SameLine() m.drops=I.Checkbox('Rare drops',m.drops)
    I.SameLine() m.namedDiscord=I.Checkbox('Named spawns',m.namedDiscord)
    if m.namedDiscord and not m.named then I.TextWrapped('Turn on Named spawn alerts under Alerts to send them here.') end
    I.SeparatorText('Rare loot watchlist')
    ui.rare=I.InputTextWithHint('##rareItem','Exact item name',ui.rare)
    I.SameLine()
    if I.Button('Watch item') then
        local name=ui.rare:match('^%s*(.-)%s*$')
        if name~='' and #name<=128 and not name:find('[%c#]') then
            m.rare[name:lower()]=name ui.rare='' s.uiCommand='save'
        end
    end
    I.TextWrapped('Alerts go out when you loot an exact match. This list does not change your loot rules.')
    for k,name in pairs(m.rare) do
        if I.SmallButton('Remove##watch_'..k) then m.rare[k]=nil s.uiCommand='save' end
        I.SameLine() I.Text('%s',name)
    end
end
local function zones(s,cfg)
    local z=cfg.zones
    local id=s.zoneId
    if not id then I.TextDisabled('Waiting for zone information.') return end
    local function action(label,op)
        if I.Button(label) then s.monitorRequest={op=op,zone=id} end
    end
    I.SeparatorText((s.zoneName or id)..'   /   '..(z.enabled and 'Automatic switching on' or 'Manual settings'))
    I.TextWrapped('Enable switching to capture your current defaults. Enter a zone, adjust your settings, then save that zone here. Zones without a saved profile use the defaults.')
    local enable=z.base and 'Enable switching' or 'Enable switching and capture defaults'
    action(z.enabled and 'Disable switching' or enable,z.enabled and 'disable' or 'enable')
    if z.enabled then
        I.SameLine() action('Use current as default','base')
        z.pause=I.Checkbox('Pause running bot when zone changes',z.pause)
    end
    action(z.saved[id] and 'Update this zone' or 'Save this zone','store')
    if z.saved[id] then
        I.SameLine()
        if I.SmallButton('Remove this zone') then ui.removeZone=id end
        if ui.removeZone==id then I.SameLine() action('Confirm removal','remove') end
    end
    I.SameLine() save(s)
    if s.zoneProfileNote then I.TextWrapped('%s',s.zoneProfileNote) end
    I.TextWrapped('Includes camp, movement, combat, rotations, mob filters, loot settings, buffs and readiness. Item rules, stored camps, bots, notifications and appearance stay shared. Saving settings also updates an active saved zone.')
    I.SeparatorText('Saved zone profiles')
    for key,entry in pairs(z.saved) do
        local c=entry.settings
        I.Text('%s%s   /   %s   /   %d ft   /   %s',key==id and '* ' or '',entry.name,
            c.camp.enabled and 'Camp' or 'Roaming',c.camp.enabled and c.camp.radius or c.combat.targetRadius,
            c.nav.useWarp and 'Warp' or 'Nav')
    end
end
local pagesByName={['Live DPS']=dps,Alerts=alerts,Discord=discord,History=history,Zones=zones}
function M.draw(s,cfg)
    if Moon.supported() then D.choose(cfg.ui) end
    for i,label in ipairs({'Summary','Live DPS','Alerts','Discord','History','Zones'}) do
        if i>1 then I.SameLine() end
        if I.RadioButton(label,ui.tab==label) then
            ui.tab=label
            if label~='Discord' then ui.webhook='' ui.remove=false end
        end
    end
    I.Separator()
    if ui.tab=='Summary' then return false end
    pagesByName[ui.tab](s,cfg)
    return true
end
return M
