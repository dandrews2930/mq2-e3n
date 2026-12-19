-- state.lua
-- Shared runtime state. The controller writes it; the UI reads it.

local M = {}

local MAX_LOG = 100

function M.init(cfg)
    if M.timers then require('raid_timers').stop(M) end
    M.timers,M.selectTimers=nil,nil
    M.farm,M.farmReport,M.farmNote,M.farmList=nil,nil,nil,nil
    require('dps').reset(M)
    require('records').reset(M)
    M.zoneProfileKey,M.zoneName,M.zoneId,M.zoneProfileNote=nil,nil,nil,nil
    M.watch,M.notifications,M.monitorRequest=nil,{drops={},queue={}},nil
    require('bot_keys').reset(M)
    M.botBurn,M.botBurnStatus=nil,'Off'
    require('raid_tools').reset(M)
    M.resting, M.sat, M.seatAt, M.standAt = {},nil,nil,0
    M.hold, M.recovering, M.atLimit, M.checkParty, M.groupHold = nil,nil,false,0,nil
    M.emergencyStatus, M.emergencyCheck, M.emergencyAt = 'Idle',0,0
    M.actionLock, M.rotation, M.rotationStatus = 0,nil,'Idle'
    require('rotation_builder').reset(M)
    M.campRequest, M.campConflict = nil,nil
    M.buffBook, M.buffRestore, M.saveFailed = nil,nil,false
    M.engaged = false
    M.paused = false
    M.terminate = false
    M.startedAt = 0
    M.lootBusy, M.lootCorpse = false, nil
    M.lootRecent = {}
    M.radar,M.radarSeen,M.radarKey,M.radarRetry,M.radarDeaths=nil,nil,nil,nil,{}
    M.history, M.exportNotice = {}, nil
    M.bags, M.nextVitals = nil, 0
    M.lootRescan = false
    M.pauseReason, M.death, M.deathEvent = nil, nil, false
    M.freeSlots, M.addCount, M.blocked = nil, 0, {}
    M.roster, M.groupJob, M.groupAction = {}, nil, nil
    M.nextGroupCheck, M.groupStatus = 0, 'Idle'
    M.rosterPoll, M.lastFailure = 0, nil
    M.maintenance, M.transfer, M.buffWork = false, false, nil
    M.zoneKey, M.saveNotice, M.uiCommand = nil, nil, nil

    local openOnStart = true
    if cfg and cfg.ui and cfg.ui.openOnStart ~= nil then
        openOnStart = cfg.ui.openOnStart
    end
    M.uiOpen = openOnStart
    M.bagsUntil,M.bagsOverride,M.autoCorner=nil,nil,nil

    require('session').reset(M)

    M.modules = {
        combat = { status = 'Idle' },
        nav = { status = 'Idle' },
        loot = { status = 'Idle' },
        buffs = { status = 'Idle' },
    }

    M.log = {}
    M.addLog('info', 'MQ2 Bot loaded.')
end

function M.addLog(level, message)
    table.insert(M.log, {
        time = os.date('%H:%M:%S'),
        level = level,
        message = tostring(message),
    })
    if #M.log > MAX_LOG then
        table.remove(M.log, 1)
    end
end

function M.resetModules()
    for _, module in pairs(M.modules) do
        module.status = 'Idle'
    end
end

return M
