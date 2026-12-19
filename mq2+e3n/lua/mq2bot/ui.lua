-- ui.lua
-- ImGui window for MQ2 Bot. This file only renders and queues actions; it never
-- calls mq.delay or runs automation work inside the render callback.

local mq = require('mq')
local imgui = require('window_ui')
local ImVec2=imgui.vector

local Config = require('config')
local Nav = require('nav')
local Camp = require('camp')
local Rules = require('loot_rules')
local Panels = require('panels')
local Update = require('update')
local Moon = require('moon_shell')
local RadarPanel = require('moon_radar')
local Desk = require('bot_desk')
local FarmView=require('boss_view')
local TimerView=require('timer_view')
local Bags=require('bags')
local Monitor = require('monitor_view')

local M = {}
M.openRadar=Moon.openRadar
M.openBots=Desk.open
function M.openTimers(s,cfg)
    s.uiOpen=true
    if cfg.ui.classic or not Moon.supported() then s.selectTimers=true else Moon.timers() end
end
function M.openFarm(s,cfg)
    s.uiOpen=true
    if Moon.supported() then cfg.ui.classic=false Moon.farm() end
end
M.monitor=Monitor.open

local VERSION = Update.version
local editor = { name = '', search = '', recent = false }
local MODULES = {
    { id = 'combat', label = 'Combat' },
    { id = 'nav', label = 'Navigation' },
    { id = 'loot', label = 'Looting' },
    { id = 'buffs', label = 'Buffs' },
}

function M.reset()
    imgui.reset()
    editor={ name='', search='', recent=false }
    Panels.reset()
    Moon.reset()
    RadarPanel.reset()
    Desk.reset()
    FarmView.reset()
    Monitor.reset()
end

local function tloString(fn, fallback)
    local ok, value = pcall(fn)
    if ok and value ~= nil then
        local text = tostring(value)
        if text ~= '' and text ~= 'NULL' then
            return text
        end
    end
    return fallback
end

local function tloNumber(fn, fallback)
    local ok, value = pcall(fn)
    if not ok or value == nil then
        return fallback
    end
    local converted, number = pcall(tonumber, value)
    if converted and number then
        return number
    end
    return fallback
end

local function statusInfo(state)
    if state.engaged and not state.paused then
        return 'RUNNING', 0.45, 0.90, 0.50
    elseif state.paused then
        return 'PAUSED', 1.00, 0.80, 0.35
    end
    return 'IDLE', 0.65, 0.65, 0.65
end

local function drawCharacter()
    local name = tloString(function() return mq.TLO.Me.Name() end, '')
    if name == '' then
        imgui.TextDisabled('Waiting for character...')
        return
    end

    local level = tloNumber(function() return mq.TLO.Me.Level() end, 0)
    local class = tloString(function() return mq.TLO.Me.Class.ShortName() end, '')
    imgui.Text('%s  |  Level %d %s', name, level, class)

    local hp = tloNumber(function() return mq.TLO.Me.PctHPs() end, 0)
    local mana = tloNumber(function() return mq.TLO.Me.PctMana() end, 0)
    local endurance = tloNumber(function() return mq.TLO.Me.PctEndurance() end, 0)
    imgui.ProgressBar(hp / 100, ImVec2(260, 0), string.format('HP  %d%%', hp))
    imgui.ProgressBar(mana / 100, ImVec2(260, 0), string.format('Mana  %d%%', mana))
    imgui.ProgressBar(endurance / 100, ImVec2(260, 0), string.format('Endurance  %d%%', endurance))
end

local function drawDashboard(state, cfg, session)
    if not session then
        imgui.SeparatorText('Character')
        drawCharacter()
    end

    imgui.SeparatorText('Modules')
    for _, entry in ipairs(MODULES) do
        local settings = cfg[entry.id]
        local moduleState = state.modules[entry.id]
        local enabled = settings and settings.enabled
        imgui.Text('%s: %s', entry.label, enabled and 'On' or 'Off')
        imgui.SameLine(150)
        imgui.TextDisabled('%s', moduleState and moduleState.status or 'Idle')
    end

    if not session then
        imgui.SeparatorText('Session')
        if state.hold then imgui.TextWrapped('New pulls on hold - %s',state.hold) end
        imgui.Text('Kills: %d   Looted: %d   Deaths: %d',
            state.stats.kills or 0, state.stats.loots or 0, state.stats.deaths or 0)
        local seconds = math.floor(state.stats.elapsed / 1000)
        imgui.Text('Active %02d:%02d:%02d   XP %+.2f%%   AA %+.2f   Cash %+.2f pp',
            math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60,state.stats.xp,state.stats.aa,state.stats.cash/1000)
        imgui.Text('Hostiles %d   Free slots %s', state.addCount,tostring(state.freeSlots or '-'))
    end

    imgui.SeparatorText('Recent activity')
    if #state.log == 0 then
        imgui.TextDisabled('No activity yet.')
    else
        local first = math.max(1, #state.log - 7)
        for i = first, #state.log do
            local entry = state.log[i]
            local line = string.format('%s  %s', entry.time, entry.message)
            if entry.level == 'error' then
                imgui.TextColored(1.00, 0.45, 0.45, 1.00, '%s', line)
            elseif entry.level == 'warn' then
                imgui.TextColored(1.00, 0.80, 0.35, 1.00, '%s', line)
            else
                imgui.TextDisabled('%s', line)
            end
        end
    end
end

local function huntRadius(label, value, minimum)
    local radius = imgui.SliderInt(label, value, minimum, Config.maxHuntRadius, '%d ft')
    -- Ctrl-clicking a slider lets ImGui accept numbers beyond its bounds.
    return math.max(minimum, math.min(Config.maxHuntRadius, radius))
end

local function drawCombatTab(state, cfg)
    imgui.TextWrapped(Nav.following(cfg) and 'Following a leader. Combat uses manual targets, assist and defense only.'
        or 'Combat approaches the selected NPC and faces it. With auto-target enabled, an unanswered assist falls back to a nearby eligible NPC.')
    imgui.Spacing()

    cfg.combat.enabled = imgui.Checkbox('Enable combat module', cfg.combat.enabled)
    cfg.combat.assistName = imgui.InputText('Assist / tank name', cfg.combat.assistName)
    cfg.combat.autoTarget = imgui.Checkbox('Auto-target nearby enemies', cfg.combat.autoTarget)
    if cfg.camp.enabled then
        imgui.TextWrapped('Camp limits apply. Change the radius and height on the Camp tab.')
    else
        cfg.combat.targetRadius = huntRadius('Target search radius', cfg.combat.targetRadius, 20)
        imgui.TextDisabled('Ctrl-click the radius to enter up to 10,000 ft.')
        cfg.combat.targetZRadius = imgui.SliderInt('Target search Z radius', cfg.combat.targetZRadius, 10, 2000, '%d ft')
    end
    cfg.combat.meleeRange = imgui.SliderInt('Melee range', cfg.combat.meleeRange, 5, 60, '%d ft')
    imgui.TextWrapped('MQ2Bot moves within melee reach of the NPC. Set a timed warp fallback under Navigation.')
    imgui.TextWrapped('Configure combat actions, casting range and burns under Rotation. Change recovery and pull limits under Readiness.')
    imgui.Text('Rotation - %s',cfg.rotation.enabled and state.rotationStatus or 'Off')

    imgui.Spacing()
    imgui.TextWrapped('EQEmu bots receive ^summon all in engagement range, with a half-second wait after travel. The bot sends ^attack half a second later for the same living NPC.')
    local f=cfg.mobs
    imgui.SeparatorText('Smart pulling')
    f.smartPull=imgui.Checkbox('Enable smart pulling',f.smartPull==true)
    if f.smartPull then
        f.pullRadius=math.max(5,math.min(250,(imgui.SliderInt('Check around each NPC',f.pullRadius or 40,5,250,'%d ft'))))
        f.pullNeighbors=math.max(0,math.min(20,(imgui.SliderInt('Nearby NPC limit',f.pullNeighbors or 0,0,20))))
        f.pullSight=imgui.Checkbox('Require line of sight',f.pullSight==true)
        f.bringHome=imgui.Checkbox('Bring pulls back to camp',f.bringHome==true)
        imgui.TextWrapped('Auto-target favors isolated NPCs. Zero allows singles only. Ignored neighbors count too. Manual targets and attackers bypass this check.')
        if f.bringHome then
            imgui.TextWrapped(cfg.camp.enabled and 'Once the NPC attacks, return to camp and wait for it before ordering bots. Extra attackers end the pull.'
                or 'Set and enable a camp to bring pulls home.')
        end
    end
    imgui.Separator()
    imgui.Text('Module status: %s', state.modules.combat.status)
end

local function drawCampTab(state, cfg)
    local camp, point = cfg.camp, cfg.camp.point
    imgui.TextWrapped('Stand where you want to wait between fights. Set Camp Here marks that spot and enables camp mode.')
    imgui.Spacing()
    if imgui.Button('Set Camp Here') then state.uiCommand = 'camp' end
    if point then
        imgui.SameLine()
        if imgui.Button('Clear Camp') then state.uiCommand = 'clearcamp' end
        imgui.SameLine()
        camp.enabled = imgui.Checkbox('Use camp', camp.enabled)
        imgui.TextWrapped('%s in %s (instance %d)', point.character, point.name, point.instance)
        imgui.Text('Y %.1f   X %.1f   Z %.1f', point.y, point.x, point.z)
    end
    if camp.enabled then
        local ok, err = Camp.check(cfg)
        if ok then
            imgui.Text('Distance from camp - %.1f ft', Camp.distance(cfg))
        else
            imgui.TextColored(1.00, 0.80, 0.35, 1.00, '%s', err)
        end
    end
    imgui.SeparatorText('Hunting area')
    camp.radius = huntRadius('Camp radius', camp.radius, 10)
    imgui.TextDisabled('Ctrl-click the radius to enter up to 10,000 ft.')
    camp.height = imgui.SliderInt('Max height difference', camp.height, 1, 1000, '%d ft')
    imgui.TextWrapped('Both limits are measured from camp. Looting stays inside this area and also uses the corpse radius.')
    cfg.combat.enabled = imgui.Checkbox('Enable combat module', cfg.combat.enabled)
    cfg.combat.autoTarget = imgui.Checkbox('Auto-target nearby enemies', cfg.combat.autoTarget)
    if cfg.combat.assistName ~= '' then
        imgui.TextWrapped('Assisting %s. Clear the assist name under Combat to hunt automatically.', cfg.combat.assistName)
    end
    imgui.SeparatorText('Return after combat')
    if Nav.following(cfg) then
        imgui.TextWrapped('Following your leader inside camp limits. Disable follow for normal camp returns.')
    else
        imgui.TextWrapped('After fighting and looting, %s returns you to camp. You wait there for in-range respawns.', cfg.nav.useWarp and 'MQ2RWarp' or 'MQ2Nav')
    end
    cfg.recovery.returnCamp=imgui.Checkbox('Return to camp after resurrection',cfg.recovery.returnCamp)
    if cfg.recovery.returnCamp then
        imgui.TextWrapped('Requires Accept incoming resurrection in Settings. Hunting stays paused at camp.')
    end
    imgui.TextWrapped('Status - %s', state.modules.combat.status)
    Panels.camps(state,cfg)
    Panels.areas(state,cfg)
    if imgui.Button('Save settings') then state.uiCommand, editor.notice = 'save', nil end
    if state.saveNotice then imgui.TextWrapped('%s', state.saveNotice) end
end

local function drawNavTab(state, cfg)
    local ready, reason = Nav.ready(cfg.nav.useWarp)
    imgui.Text('Combat and loot movement - %s', cfg.nav.useWarp and 'MQ2RWarp' or 'MQ2Nav')
    if not ready then imgui.TextWrapped('%s', reason) end
    imgui.TextWrapped('MQ2Nav needs a zone mesh. MQ2RWarp checks arrival before combat or looting.')
    imgui.Spacing()

    cfg.nav.stuckTimeout = imgui.SliderInt('Nav stuck timeout', cfg.nav.stuckTimeout, 1, 30, '%d s')
    imgui.SeparatorText('Melee recovery')
    cfg.nav.warpOnStall = imgui.Checkbox('Warp if melee stalls', cfg.nav.warpOnStall)
    local seconds = imgui.SliderInt('Warp delay', cfg.nav.warpDelay, 3, 60, '%d s')
    cfg.nav.warpDelay = math.max(3, math.min(60, seconds))
    imgui.TextWrapped('With normal Nav movement, try one warp to the same NPC if the approach stalls, sight stays blocked or melee makes no HP progress. Looting and camp returns stay on Nav.')
    if cfg.nav.warpOnStall then
        if cfg.nav.useWarp then
            imgui.TextWrapped('Turn off Use MQ2RWarp above for Nav with a timed fallback.')
        elseif not Nav.isAvailable(true) then
            imgui.TextColored(1, 0.8, 0.35, 1, 'Fallback unavailable - load MQ2RWarp.')
        end
    end
    imgui.SeparatorText('Follow mode')
    cfg.nav.followName=imgui.InputText('Leader name',cfg.nav.followName or '')
    if imgui.Button('Follow target') then state.uiCommand='followtarget' end
    imgui.SameLine()
    cfg.nav.enabled=imgui.Checkbox('Enable follow',cfg.nav.enabled)
    cfg.nav.followDistance=math.max(5,math.min(100,(imgui.SliderInt('Follow distance',cfg.nav.followDistance,5,100,'%d ft'))))
    imgui.TextWrapped('Press Start to follow a player or bot in this zone. Following suspends new hunts and routine camp returns. Camp boundaries still apply. Combat and loot take priority.')
    if cfg.nav.useWarp then imgui.TextWrapped('Warp moves directly to the leader once beyond follow distance.') end
    if cfg.nav.enabled and cfg.nav.followName=='' then imgui.TextWrapped('Choose a leader. New pulls are on hold.') end

    imgui.Separator()
    imgui.Text('Module status: %s', state.modules.nav.status)
end

local function ruleButtons(state, loot, name, adding)
    local changed, pressed = false, false
    if imgui.SmallButton('Keep') then pressed, changed = true, Rules.set(loot, name, 'Keep') end
    imgui.SameLine()
    if imgui.SmallButton('Ignore') then pressed, changed = true, Rules.set(loot, name, 'Ignore') end
    if not adding and Rules.action(loot, name) then
        imgui.SameLine()
        if imgui.SmallButton('Clear') then pressed, changed = true, Rules.set(loot, name, nil) end
    end
    if changed then
        -- Every rule change is written to disk right away.
        state.uiCommand = 'save'
        editor.notice = (Rules.action(loot, name) or 'Cleared') .. ' - ' .. name .. ' (saved)'
        if adding then editor.name, editor.search, editor.recent = '', '', false end
    elseif pressed and adding then
        -- Only complain when a button was actually clicked, not every frame.
        editor.notice = 'Enter an exact item name first.'
    end
end

local function drawRuleList(state, loot)
    local rows = {}
    for _, rule in pairs(loot.rules) do rows[#rows+1] = rule end
    if imgui.RadioButton(('Rules (%d)'):format(#rows), not editor.recent) then editor.recent = false end
    imgui.SameLine()
    if imgui.RadioButton(('Recent drops (%d)'):format(#state.lootRecent), editor.recent) then
        editor.recent = true
    end
    imgui.SameLine()
    imgui.SetNextItemWidth(140)
    editor.search = imgui.InputTextWithHint('##find_rule', 'Search items', editor.search)
    if editor.recent then
        rows = state.lootRecent
    else
        table.sort(rows, function(a, b) return a.name:lower() < b.name:lower() end)
    end
    local filter = Rules.trim(editor.search):lower()
    local flags = ImGuiTableFlags.ScrollY + ImGuiTableFlags.RowBg
    if imgui.BeginTable('loot_rules', 3, flags, ImVec2(0, 182)) then
        imgui.TableSetupColumn('Item', ImGuiTableColumnFlags.WidthStretch)
        imgui.TableSetupColumn('Rule', ImGuiTableColumnFlags.WidthFixed, 55)
        imgui.TableSetupColumn('Set rule', ImGuiTableColumnFlags.WidthFixed, 160)
        imgui.TableSetupScrollFreeze(0, 1)
        imgui.TableHeadersRow()
        for _, entry in ipairs(rows) do
            if entry.name:lower():find(filter, 1, true) then
                imgui.PushID(entry.name)
                imgui.TableNextRow()
                imgui.TableNextColumn()
                imgui.TextWrapped('%s', entry.name)
                if entry.result then imgui.TextDisabled('%s', entry.result) end
                imgui.TableNextColumn()
                local rule = Rules.action(loot, entry.name)
                if rule == 'Keep' then
                    imgui.TextColored(0.45, 0.90, 0.50, 1.00, 'Keep')
                else
                    imgui.TextDisabled('%s', rule or '-')
                end
                imgui.TableNextColumn()
                ruleButtons(state, loot, entry.name, false)
                imgui.PopID()
            end
        end
        imgui.EndTable()
    end
end

local function drawCopyRules(state, cfg)
    if not editor.profiles then
        editor.profiles, editor.profilesNote = Config.otherProfiles(cfg)
    end
    local label
    for _, p in ipairs(editor.profiles) do
        if p.key == editor.copyFrom then label = p.label end
    end
    if not label then editor.copyFrom, editor.confirm = nil, false end
    if #editor.profiles == 0 then
        imgui.TextDisabled('%s', editor.profilesNote or 'No other character profiles found.')
    else
        imgui.SetNextItemWidth(300)
        if imgui.BeginCombo('Copy from', label or 'Select a character') then
            for _, p in ipairs(editor.profiles) do
                local _, pressed = imgui.Selectable(p.label, p.key == editor.copyFrom)
                if pressed then editor.copyFrom, editor.confirm = p.key, false end
            end
            imgui.EndCombo()
        end
    end
    imgui.SameLine()
    if imgui.SmallButton('Refresh list') then editor.profiles = nil end
    if not label then return end
    editor.copyFilters = imgui.Checkbox('Also copy filters (Only Keep, no-drop, minimum pp, name)', editor.copyFilters == true)
    local function copy(mode)
        local ok, added, kept = Config.copyLootRules(cfg, editor.copyFrom, mode, editor.copyFilters)
        if not ok then
            editor.notice = added
        else
            state.uiCommand = 'save'
            editor.notice = mode == 'replace'
                and ('Replaced your loot rules with %d from %s (saved).'):format(added, label)
                or ('Added %d rules from %s. %d items already had a rule here and were kept (saved).'):format(added, label, kept)
        end
        editor.confirm = false
    end
    if imgui.Button('Add their rules') then copy('merge') end
    imgui.SameLine()
    if not editor.confirm then
        if imgui.Button('Replace my rules') then editor.confirm = true end
    else
        if imgui.Button('Click again to replace all my rules') then copy('replace') end
        imgui.SameLine()
        if imgui.SmallButton('Cancel') then editor.confirm = false end
    end
end

local function drawLootTab(state, cfg)
    local loot = cfg.loot
    loot.enabled = imgui.Checkbox('Enable looting module', loot.enabled)
    imgui.SameLine()
    loot.lootCorpses = imgui.Checkbox('Loot NPC corpses', loot.lootCorpses)
    imgui.SameLine()
    loot.ignoreCombat = imgui.Checkbox('Ignore combat', loot.ignoreCombat)
    if loot.ignoreCombat then
        imgui.TextWrapped('Loot even with aggro. The looter can switch targets and turn off auto-attack. Leave Combat off for a loot-only alt.')
    else
        imgui.TextDisabled('Wait for combat to end before looting.')
    end
    loot.radius = imgui.SliderInt('Corpse radius', loot.radius, 10, Config.maxHuntRadius, '%d ft')
    imgui.TextWrapped('Status - %s', state.modules.loot.status)
    loot.listedOnly = imgui.Checkbox('Only loot items marked Keep', loot.listedOnly)
    loot.lootNoDrop = imgui.Checkbox('Allow no-drop items marked Keep', loot.lootNoDrop)
    if not loot.listedOnly then
        imgui.TextWrapped('Unlisted tradeable items are taken if they pass both filters.')
        imgui.SetNextItemWidth(120)
        local minValue = imgui.InputInt('Minimum pp', loot.minValue)
        loot.minValue = math.max(0, minValue)
        imgui.SameLine()
        imgui.SetNextItemWidth(175)
        loot.filter = imgui.InputText('Name contains', loot.filter)
    end
    imgui.SeparatorText('Copy from another character')
    drawCopyRules(state, cfg)
    imgui.SeparatorText('Item rules')
    imgui.SetNextItemWidth(300)
    editor.name = imgui.InputTextWithHint('##new_rule', 'Exact item name', editor.name)
    imgui.SameLine()
    ruleButtons(state, loot, editor.name, true)
    drawRuleList(state, loot)
    if imgui.Button('Save settings') then
        state.uiCommand = 'save'
        editor.notice = nil
    end
    imgui.SameLine()
    if imgui.Button('Rescan corpses') then
        state.lootRescan = true
        editor.notice = 'Rescan requested for the next safe opportunity.'
    end
    imgui.SameLine()
    imgui.TextDisabled('Looted this session - %d', state.stats.loots)
    imgui.TextWrapped('%s', (state.saveFailed and state.saveNotice) or editor.notice or state.saveNotice
        or 'Keep and Ignore use exact names. Rule changes save automatically.')
end

local function drawSettingsTab(state, cfg)
    Moon.appearance(cfg.ui)
    imgui.SeparatorText('Active profile')
    local _,label=Config.identity()
    imgui.TextWrapped('%s',label or 'Waiting for character')
    imgui.TextWrapped('Save settings writes this character and class on this server. Save changes before switching characters.')
    imgui.SeparatorText('Death and inventory')
    imgui.TextWrapped('Death pauses hunting until you resume manually. Return requires an accepted resurrection and the same active camp and instance.')
    cfg.recovery.acceptRez = imgui.Checkbox('Accept incoming resurrection after death',cfg.recovery.acceptRez)
    cfg.recovery.returnCamp=imgui.Checkbox('Return to camp after resurrection',cfg.recovery.returnCamp)
    cfg.loot.pauseLow = imgui.Checkbox('Pause when free slots reach the reserve',cfg.loot.pauseLow)
    cfg.loot.reserve = imgui.SliderInt('Reserve slots',cfg.loot.reserve,0,30,'%d')
    imgui.TextWrapped('Zero pauses on full bags. The bot finishes combat and any pending transfer before pausing.')
    imgui.SeparatorText('Window')
    cfg.debug = imgui.Checkbox('Verbose debug logging', cfg.debug)
    cfg.ui.openOnStart = imgui.Checkbox('Open window when the script starts', cfg.ui.openOnStart)

    imgui.Spacing()
    if imgui.Button('Save settings', ImVec2(130, 0)) then
        state.uiCommand, editor.notice = 'save', nil
    end
    imgui.SameLine()
    if imgui.Button('Reload saved', ImVec2(130, 0)) then
        state.uiCommand, editor.notice = 'reload', nil
    end

    imgui.Spacing()
    imgui.TextWrapped('Settings file: %s', Config.settingsPath(cfg))
    if state.saveNotice then imgui.TextWrapped('%s', state.saveNotice) end

    imgui.SeparatorText('About')
    imgui.Text('MQ2 Bot v%s', VERSION)
    imgui.TextWrapped('EQEmu combat, rotations, group support and corpse looting with MQ2Nav or MQ2RWarp.')
end

local function drawHeader(state, cfg)
    local label, r, g, b = statusInfo(state)
    imgui.TextColored(0.55, 0.82, 1.00, 1.00, 'MQ2 Bot')
    imgui.SameLine()
    imgui.TextDisabled('v%s', VERSION)
    imgui.SameLine()
    imgui.TextColored(r, g, b, 1.00, '%s', label)
    imgui.SameLine()
    if Update.busy then
        if imgui.Button('Cancel update') then state.uiCommand='cancelupdate' end
    elseif imgui.Button('Update',ImVec2(90,0)) then
        state.uiCommand='update'
    end
    if Update.status then imgui.TextWrapped('%s',Update.status) end

    if state.engaged then
        if imgui.Button(state.paused and 'Resume' or 'Pause', ImVec2(90, 0)) then
            state.uiCommand = 'pause'
        end
        imgui.SameLine()
        if imgui.Button('Stop', ImVec2(90, 0)) then
            state.uiCommand = 'stop'
        end
    else
        if imgui.Button('Start', ImVec2(90, 0)) then
            state.uiCommand = 'start'
        end
    end
    imgui.SameLine()
    local corner=Bags.corner(state,cfg.ui)
    if imgui.Button(corner and 'Expand' or 'Corner',ImVec2(90,0)) then
        Bags.toggleCorner(state,cfg.ui)
    end
    cfg.nav.useWarp = imgui.Checkbox('Use MQ2RWarp', cfg.nav.useWarp)
    imgui.SameLine()
    cfg.combat.useBots = imgui.Checkbox('Use EQEmu bots', cfg.combat.useBots)
    imgui.SameLine()
    cfg.ui.hud = imgui.Checkbox('Compact HUD',cfg.ui.hud)
    if cfg.camp.enabled then
        imgui.SameLine()
        imgui.TextColored(0.55, 0.82, 1.00, 1.00, 'Camp %d ft', cfg.camp.radius)
    end
    if cfg.nav.useWarp and not Nav.isAvailable(true) then
        imgui.TextColored(1.00, 0.80, 0.35, 1.00, 'Load MQ2RWarp with /plugin MQ2RWarp to enable warping.')
    end
    if state.pauseReason then imgui.TextWrapped('%s',state.pauseReason) end
end

local function openDrop(name)
    editor.search,editor.recent=name,true
end

local sections={
    ['Raid Timers']=TimerView.draw,
    ['Boss Farm']=FarmView.draw,
    Radar=RadarPanel.draw,
    Combat=drawCombatTab, Rotation=Panels.rotation, Readiness=Panels.readiness, Mobs=Panels.mobs,
    Camp=drawCampTab, Navigation=drawNavTab, Looting=drawLootTab, Inventory=Panels.inventory,
    Bots=Desk.draw, ['Bot Auto']=function(state,cfg) Desk.auto(state,cfg) end,
    Buffs=Panels.buffs, Settings=drawSettingsTab,
    Session=function(state,cfg)
        if Monitor.draw(state,cfg) then return end
        drawDashboard(state,cfg,true)
        Panels.session(state)
    end,
}

function M.draw(state, cfg)
    if state.timers then state.timers.seen=nil end
    Monitor.float(state,cfg)
    if cfg.botKeys.open and Moon.supported() then Desk.bar(state,cfg) end
    if not cfg.ui.classic and Moon.supported() then
        return Moon.draw(state,cfg,sections,openDrop)
    end
    Panels.hud(state,cfg)
    if not state.uiOpen then
        return
    end

    local flags=imgui.prepare(cfg.ui,true,state.autoCorner)
    local open, visible = imgui.Begin('MQ2 Bot', state.uiOpen, flags)
    imgui.enter(visible)
    if not open then
        state.uiOpen = false
    end

    if visible then
        drawHeader(state, cfg)
        imgui.Separator()

        if imgui.BeginTabBar('mq2bot_tabs', ImGuiTabBarFlags.FittingPolicyScroll) then
            if imgui.BeginTabItem('Dashboard') then
                drawDashboard(state, cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Combat') then
                drawCombatTab(state, cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Rotation') then
                Panels.rotation(state,cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Readiness') then
                Panels.readiness(state,cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Mobs') then
                Panels.mobs(state,cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Camp') then
                drawCampTab(state, cfg)
                imgui.EndTabItem()
            end
            if Moon.supported() and imgui.BeginTabItem('Radar') then
                RadarPanel.classic(state,cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Navigation') then
                drawNavTab(state, cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Looting') then
                drawLootTab(state, cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Inventory') then
                Panels.inventory(state,cfg)
                imgui.EndTabItem()
            end
            local flags=state.selectTimers and ImGuiTabItemFlags and ImGuiTabItemFlags.SetSelected or 0
            state.selectTimers=nil
            if imgui.BeginTabItem('Raid Timers',nil,flags) then
                TimerView.draw(state,cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Boss Farm') then
                FarmView.draw(state,cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Bots') then
                if Moon.supported() then Desk.draw(state,cfg) else Panels.bots(state,cfg) end
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Bot Auto') then
                Desk.auto(state,cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Buffs') then
                Panels.buffs(state,cfg)
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Session') then
                if not Monitor.draw(state,cfg) then Panels.session(state) end
                imgui.EndTabItem()
            end
            if imgui.BeginTabItem('Settings') then
                drawSettingsTab(state, cfg)
                imgui.EndTabItem()
            end
            imgui.EndTabBar()
        end
    end

    imgui.leave()
end

return M
