-- Shared checks for emergency and rotation actions.
local mq=require('mq')
local T=mq.TLO
local M={}

function M.validName(name)
    return type(name)=='string' and #name>0 and #name<=120 and name:find('%a')
        and name:match("^[%w '.(),:+%-]+$")~=nil
end

function M.resolve(e)
    local me=T.Me
    local name=e.name:match('^%s*(.-)%s*$')
    if not M.validName(name) then return nil,'Enter an exact name' end
    if e.kind=='Item' then
        local item=T.FindItem('='..name)
        if (item.Name() or ''):lower()~=name:lower() then return nil,'Item missing' end
        if me.ItemReady('='..name)() then return ('/useitem "%s"'):format(name) end
    elseif e.kind=='AA' then
        local aa=me.AltAbility(name)
        local id=tonumber(aa.ID())
        if not id or id<=0 or (tonumber(aa.Rank()) or 0)<=0 then return nil,'AA unavailable' end
        if me.AltAbilityReady(name)() then return ('/alt activate %d'):format(id) end
    elseif e.kind=='Skill' then
        if me.AbilityReady(name)() then return ('/doability "%s"'):format(name) end
    elseif e.kind=='Disc' then
        if me.CombatAbilityReady(name)() then return '/disc '..name end
    elseif e.kind=='Self spell' then
        for i=1,13 do
            local spell=me.Gem(i)
            if (spell.Name() or ''):lower()==name:lower() then
                if spell.Beneficial()~=true or spell.TargetType()~='Self' then return nil,'Requires a beneficial self spell' end
                if me.SpellReady(i)() then return '/cast '..i end
                return nil,'Spell on cooldown'
            end
        end
        return nil,'Memorize the configured spell'
    end
    return nil,'Action unavailable or on cooldown'
end

return M
