-- config.lua
-- Defaults and persistence for MQ2 Bot.
-- Keep this bot's rules separate from other scripts in the shared MQ config dir.

local mq = require('mq')

local M = {maxHuntRadius=10000}
local legacy = 'mq2bot/settings.lua'

-- Encode separators and punctuation to avoid path and name collisions.
local function component(s)
    return (s:lower():gsub('[^a-z0-9]',function(c) return ('_%02x'):format(c:byte()) end))
end

function M.identity()
    local t=mq.TLO
    if t.EverQuest.GameState()~='INGAME' or t.Me.Zoning() or (tonumber(t.Me.ID()) or 0)<=0 then return end
    local server, name, class=t.EverQuest.Server(), t.Me.Name(), t.Me.Class.ShortName()
    if not server or server=='' or not name or name=='' or not class or class==''
        or server=='NULL' or name=='NULL' or class=='NULL' then return end
    return component(server)..'-'..component(name)..'-'..component(class), name..' / '..class..' / '..server
end

local function filename(key)
    return 'mq2bot/profiles/'..key..'.lua'
end

-- Preserve the user's per-server, per-character settings as the migration
-- source. The first profile save creates a separate class-specific file.
local function characterFile()
    local key = mq.TLO.EverQuest.Server()..'_'..mq.TLO.Me.Name()
    return 'mq2bot/settings_'..key:gsub('[^%w_%-]', '_')..'.lua'
end

function M.defaults()
    return {
        version = 3,
        profile = M.identity(),
        rest = {enabled=false, sit=true, hp=60, hpStop=95, mana=30, manaStop=85, endurance=20, enduranceStop=80},
        ready = {enabled=false, healer='', mana=30, tank='', hp=65, roster=false, minimum=1},
        emergency = {enabled=false, hp=25, cooldown=60, kind='Item', name='', pause=false},
        rotation = {enabled=false, ranged=false, range=80, mode='Cycle', burn='Off', delay=750, entries={},
            auto=false, fillEmpty=false, manaFloor=15, excluded={}},
        mobs = {
            rules = {}, listedOnly = false, namedOnly = false, preferNamed = false,
            leveling = false, levelingBelow = 6,
            minLevel = 0, maxLevel = 0, manageAdds = true, skipSeconds = 60,
            noDamageSeconds = 45,
            smartPull = false, pullRadius = 40, pullNeighbors = 0, pullSight = false, bringHome = false,
        },
        recovery = { acceptRez = true, returnCamp = false },
        areas = {},
        farm = {enabled=false,hub='nexus',porter='Nexus Wayfarer',gate="Deletar's Guiding Sigil",zones={},
            give=false,noDrop=false,repeatRoute=false,delay=300,recheckMinutes=15},
        groups = { saved = {}, selected = '', maintain = false },
        botKeys = {open=false,pins={},auto={enabled=false,pins={}},burn={pins={},requireNamed=true},auras={
            {id=8468,name="Champion's Aura"},{id=8477,name='Bloodlust Aura'},
        }},
        raid = {slots={},saved={},selected='',owned={},maintain=false,fillDelay=150,gearBags={}},
        buffs = { enabled = false, spells = {}, book = {}, autoMem = true, swapGem = 0 },
        camp = {
            enabled = false,
            saved = {},
            radius = 100,
            height = 50,
        },
        combat = {
            enabled = false,
            pullLimit = 0,
            useBots = false,
            assistName = '',
            autoTarget = true,
            targetRadius = 100,
            targetZRadius = 50,
            meleeRange = 15,
            useAbilities = false,
            burn = false,
        },
        nav = {
            enabled = false,
            useWarp = false,
            warpOnStall = false,
            warpDelay = 8,
            followDistance = 20, followName = '',
            waypointFile = '',
            stuckTimeout = 5,
        },
        loot = {
            enabled = false,
            lootCorpses = true,
            ignoreCombat = false,
            radius = 100,
            listedOnly = false,
            rules = {},
            lootNoDrop = false,
            pauseLow = false,
            reserve = 0,
            minValue = 0,
            filter = '',
        },
        ui = {
            openOnStart = true,
            scale = 100, opacity = 100, fade = false, idleOpacity = 65,
            corner = false, cornerScale = 50, cornerPosition = 'Top right',
            inventoryCorner = false,
            hud = false,
            classic = false,
            theme = 'Midnight Gold',
            collapsed = false,
            motion = true,
            landscape = true,
            focus = 'Auto',
        },
        radar = {seconds={}, trail=true, learn=true},
        raidTimers = {watch={}},
        monitor = {dps=true, gap=8, compact=false, named=false, sound=true, radius=1000,
            discord=false, death=true, full=true, drops=true, namedDiscord=false, rare={}},
        zones = {enabled=false, pause=true, saved={}},
        debug = false,
    }
end

-- Fill missing keys in dst from src, while letting saved values win.
local function merge(dst, src)
    for k, v in pairs(src) do
        if type(v) == 'table' and type(dst[k]) == 'table' then
            merge(dst[k], v)
        else
            dst[k] = v
        end
    end
end

function M.settingsPath(cfg)
    local key=cfg and cfg.profile or M.identity()
    return key and ((mq.configDir or '.') .. '/' .. filename(key)) or 'Waiting for character'
end

local function read(path)
    local chunk = loadfile(path)
    if chunk then
        setfenv(chunk, {})
        local ok, data = pcall(chunk)
        if ok and type(data) == 'table' then return data end
    end
end

function M.load()
    local cfg = M.defaults()
    local key=cfg.profile
    if not key then return cfg end
    local saved = read(M.settingsPath(cfg))
    if saved and saved.profile~=key then saved=nil end
    local importing=not saved
    if importing then
        saved=read((mq.configDir or '.')..'/'..characterFile())
            or read((mq.configDir or '.')..'/'..legacy)
    end
    if not saved then
        local old = read((mq.configDir or '.') .. '/settings.lua')
        if old and old.version == 1 and old.combat and old.nav and old.loot and old.ui then
            saved = old
        end
    end
    if saved then
        merge(cfg, saved)
        -- The old placeholder for waypoints did not activate follow.
        if saved.nav and saved.nav.followName==nil then cfg.nav.enabled=false end
        -- An enabled stub in v0.2 never actually took items. Require fresh opt-in.
        if saved.version == 1 then cfg.loot.enabled = false end
        cfg.version, cfg.profile = 3, key
        if importing then
            local owner=mq.TLO.EverQuest.Server()..'/'..mq.TLO.Me.Name()
            for k,g in pairs(cfg.groups.saved) do
                if g.owner~=owner then cfg.groups.saved[k]=nil end
            end
            if not cfg.groups.saved[cfg.groups.selected] then cfg.groups.selected='' end
            local p=cfg.camp.point
            if p and (p.server~=mq.TLO.EverQuest.Server() or p.character~=mq.TLO.Me.Name()) then
                cfg.camp.point,cfg.camp.enabled=nil,false
            end
        end
    end
    return cfg
end

-- Other characters that have a saved profile, for copying settings between them.
-- Returns the list, or an empty list and a note when it cannot be read.
local function decode(s)
    return (s:gsub('_(%x%x)', function(h) return string.char(tonumber(h, 16)) end))
end

function M.otherProfiles(cfg)
    local out = {}
    local okLfs, lfs = pcall(require, 'lfs')
    if not okLfs or type(lfs) ~= 'table' or not lfs.dir then
        return out, 'This MacroQuest build cannot list the profiles folder.'
    end
    local okDir, iter, dir = pcall(lfs.dir, (mq.configDir or '.') .. '/mq2bot/profiles')
    if not okDir then return out, 'No other character profiles have been saved yet.' end
    for file in iter, dir do
        local key = file:match('^(.+)%.lua$')
        if key and key ~= cfg.profile then
            local server, name, class = key:match('^([^-]+)%-([^-]+)%-([^-]+)$')
            if server then
                name = decode(name)
                out[#out + 1] = {
                    key = key,
                    label = ('%s%s (%s) - %s'):format(name:sub(1, 1):upper(), name:sub(2), decode(class):upper(), decode(server)),
                }
            end
        end
    end
    table.sort(out, function(a, b) return a.label:lower() < b.label:lower() end)
    if #out == 0 then return out, 'No other character profiles have been saved yet.' end
    return out
end

-- Copy another character's loot rules into this one.
--   mode 'merge'   adds rules for items this character has no rule for
--   mode 'replace' discards this character's rules first
-- withFilters also copies the Only-Keep, no-drop, minimum value and name filter.
-- Returns true plus counts, or false plus a message.
function M.copyLootRules(cfg, key, mode, withFilters)
    local other = read((mq.configDir or '.') .. '/' .. filename(key))
    if not other or other.profile ~= key or type(other.loot) ~= 'table' then
        return false, 'Could not read that character\'s saved settings.'
    end
    if type(other.loot.rules) ~= 'table' then return false, 'That character has no loot rules saved.' end
    local rules = cfg.loot.rules
    if mode == 'replace' then rules = {} end
    local added, kept = 0, 0
    for _, r in pairs(other.loot.rules) do
        if type(r) == 'table' and type(r.name) == 'string' and r.name ~= ''
                and (r.action == 'Keep' or r.action == 'Ignore') then
            local k = r.name:lower()
            if rules[k] then
                kept = kept + 1
            else
                rules[k] = {name = r.name, action = r.action}
                added = added + 1
            end
        end
    end
    cfg.loot.rules = rules
    if withFilters then
        local l = other.loot
        if type(l.listedOnly) == 'boolean' then cfg.loot.listedOnly = l.listedOnly end
        if type(l.lootNoDrop) == 'boolean' then cfg.loot.lootNoDrop = l.lootNoDrop end
        if type(l.minValue) == 'number' then cfg.loot.minValue = math.max(0, l.minValue) end
        if type(l.filter) == 'string' then cfg.loot.filter = l.filter end
    end
    return true, added, kept
end

function M.save(cfg)
    if not cfg.profile or cfg.profile~=M.identity() then return false,'Wait for the active character profile.' end
    require('zone_profiles').saving(cfg)
    cfg.revision = (cfg.revision or 0)+1
    local ok, err = pcall(mq.pickle, filename(cfg.profile), cfg)
    if not ok then
        return false, tostring(err)
    end
    local saved=read(M.settingsPath(cfg))
    if not saved or saved.profile~=cfg.profile or saved.revision~=cfg.revision then
        return false, 'Cannot verify saved profile.'
    end
    return true
end

-- Replace the live config table in place so existing references stay valid.
function M.reload(cfg)
    local fresh = M.load()
    for k in pairs(cfg) do
        cfg[k] = nil
    end
    for k, v in pairs(fresh) do
        cfg[k] = v
    end
    return cfg
end

return M
