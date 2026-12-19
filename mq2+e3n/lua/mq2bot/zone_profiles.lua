-- Apply settings in memory before the controller chooses a target. Only
-- explicit saves create a zone profile. Raid layouts and item rules stay shared.
local mq=require('mq')
local M={}
local keys={'combat','nav','mobs','rotation','rest','ready','emergency','buffs','camp','loot'}
local function clone(t,omit)
    local out={}
    for k,v in pairs(t) do
        if k~=omit then out[k]=type(v)=='table' and clone(v) or v end
    end
    return out
end
local function snapshot(cfg)
    local out={}
    for _,key in ipairs(keys) do
        out[key]=clone(cfg[key],key=='camp' and 'saved' or key=='loot' and 'rules' or nil)
    end
    return out
end
local function zone()
    local t=mq.TLO
    if t.EverQuest.GameState()~='INGAME' or t.Me.Zoning() then return end
    local id=tonumber(t.Zone.ID())
    if id and id>0 then return tostring(id),t.Zone.ShortName() or tostring(id) end
end
function M.saving(cfg)
    local z=cfg.zones
    if not z or not z.enabled then return end
    local id=zone()
    if id and z.current==id and z.saved[id] then
        local current=snapshot(cfg)
        local previous=z.saved[id].settings.camp
        -- A reload or Update in another instance should not erase a saved camp.
        if previous.enabled and previous.point and not current.camp.point
                and previous.point.instance~=tonumber(mq.TLO.Me.Instance()) then
            current.camp=previous
        end
        z.saved[id].settings=current
    end
end
local function apply(cfg,settings)
    local saved,rules=cfg.camp.saved,cfg.loot.rules
    for _,key in ipairs(keys) do cfg[key]=clone(settings[key]) end
    if cfg.nav.followName==nil then cfg.nav.enabled,cfg.nav.followName=false,'' end
    cfg.camp.saved,cfg.loot.rules=saved,rules
    local p=cfg.camp.point
    if not p or p.zone~=tonumber(mq.TLO.Zone.ID()) or p.instance~=tonumber(mq.TLO.Me.Instance()) then
        cfg.camp.enabled=false
        cfg.camp.point,cfg.camp.selected=nil,nil
    end
end
function M.action(s,cfg,op)
    local z=cfg.zones
    local id,name=zone()
    if not id then return false,'Wait for the zone to load.' end
    if op=='store' then
        z.saved[id]={name=name,settings=snapshot(cfg)}
    elseif op=='remove' then
        z.saved[id]=nil
    elseif op=='enable' then
        z.base=z.base or snapshot(cfg)
        z.enabled=true
        z.current=nil
        s.zoneProfileKey=nil
    elseif op=='disable' then
        z.enabled=false
    elseif op=='base' then
        z.base=snapshot(cfg)
    else return false,'Unknown profile action.' end
    s.zoneProfileNote=nil
    return true,'Zone settings saved.'
end
function M.tick(s,cfg,Bot)
    local id,name=zone()
    if not id then return end
    local z=cfg.zones
    local key=id..'/'..tostring(mq.TLO.Me.Instance())
    s.zoneId,s.zoneName=id,name
    if key==s.zoneProfileKey then return end
    s.zoneProfileKey=key
    if not z.enabled or not z.base then return end
    local chosen=z.saved[id]
    local settings=chosen and chosen.settings or z.base
    local camp=settings.camp
    local wrong=camp.enabled and (not camp.point or camp.point.zone~=tonumber(id)
        or camp.point.instance~=tonumber(mq.TLO.Me.Instance()))
    if s.engaged and not s.paused and (z.pause or wrong) then
        Bot.pause(s,wrong and 'Camp unavailable here. Check zone settings.' or 'Zone profile changed. Review before resuming.')
    end
    apply(cfg,settings)
    z.current=id
    s.blocked,s.rotation,s.resting={},nil,{}
    require('rotation_builder').reset(s)
    s.zoneProfileNote=(chosen and 'Loaded '..name or 'Loaded default settings')..
        (wrong and ' - saved camp is unavailable in this instance' or '')
    s.addLog('info',s.zoneProfileNote)
end
return M
