-- One outstanding item request at a time. No delays or busy loops: combat
-- can interrupt between any two actions, including a no-drop confirmation.
local mq = require('mq')
local Rules = require('loot_rules')
local Session = require('session')
local T = mq.TLO
local M = {}

local function bagCount(id)
    return tonumber(T.FindItemCount(id)())
end

local function inspect(slot)
    local item = T.Corpse.Item(slot)
    local id = tonumber(item.ID()) or 0
    if id <= 0 then return nil end
    local name = item.Name()
    if not name or name == '' then return nil end
    return {
        id = id, name = name, slot = slot, noDrop = item.NoDrop(),
        value = tonumber(item.Value()) or 0, lore = item.Lore(),
        size = tonumber(item.Size()) or 0, stack = tonumber(item.Stack()) or 1,
        freeStack = item.Stackable() and tonumber(item.FreeStack()) or 0,
    }
end

local function eligible(cfg, item)
    local keep, why = Rules.decide(cfg, item)
    if not keep then return false, why end
    item.before = bagCount(item.id)
    if not item.before or item.lore == nil then return false, 'Unknown inventory' end
    if item.lore and (item.before > 0 or (tonumber(T.FindItemBankCount(item.id)()) or 1) > 0) then
        return false, 'Already own lore'
    end
    if item.freeStack < item.stack and cfg.pauseLow and (tonumber(T.Me.FreeInventory()) or 0) <= cfg.reserve then
        return false, 'Bag reserve'
    end
    if item.freeStack < item.stack and (tonumber(T.Me.FreeInventory(item.size)()) or 0) < 1 then
        return false, 'No bag space'
    end
    return true
end

local function matchingPrompt(cfg, item)
    if not item.noDrop or not Rules.decide(cfg, item) then return false end
    local dialog = T.Window('ConfirmationDialogBox')
    local text = (dialog.Child('CD_TextOutput').Text() or ''):lower():gsub('<[^>]*>', '')
    local _, verb = text:find('%f[%a]loot%f[%A]')
    if not verb then return false end
    local first, last = text:find(item.name:lower(), verb + 1, true)
    if not first then return false end
    -- A short name must not approve a prompt for a longer, similar item.
    local prefix = Rules.trim(text:sub(verb + 1, first - 1):gsub('["\']', ''))
    local suffix = Rules.trim(text:sub(last + 1))
    return (prefix == '' or prefix == 'the') and (suffix == '' or suffix:match('^%p'))
        and tonumber(T.Corpse.Item(item.slot).ID()) == item.id
end

local function record(state, item, result)
    Rules.remember(state, item.name, result)
    Session.drop(state, item, result)
    if result == 'Looted' then
        state.addLog('info', 'Looted ' .. item.name)
    end
end

-- Returns a completion reason only on failure. Successful transfers advance
-- on a later tick, after the inventory and corpse slots have updated.
local function transfer(state, cfg, job, now, sameWindow,interrupted)
    local item = job.pending
    local cursor = tonumber(T.Cursor.ID()) or 0
    if cursor ~= 0 and cursor ~= item.id then
        record(state, item, 'Cursor occupied')
        return 'Unexpected item on cursor'
    end
    if interrupted and cursor==0 and not T.Window('ConfirmationDialogBox').Open() and not item.received then
        local count=bagCount(item.id)
        if count and count>item.before then item.received=count-item.before
        elseif count==item.before and (item.declined or now>=item.deadline) then
            -- Combat can close the window before EQ accepts the click.
            -- Re-read what remains on the corpse once the fight is over.
            job.pending=nil
            return
        end
    end
    if now >= item.deadline and (not item.received or cursor~=0 or T.Window('ConfirmationDialogBox').Open()) then
        record(state, item, 'Unverified')
        local err = 'Transfer timed out for ' .. item.name
        if sameWindow and cursor == 0 and not T.Window('ConfirmationDialogBox').Open() then
            -- A rejected item must not prevent us from checking lower slots.
            job.retry, job.pending, job.readyAt = err, nil, now + 250
            return
        end
        return err
    end
    if T.Window('ConfirmationDialogBox').Open() then
        if not item.confirmed and not item.declined and sameWindow and matchingPrompt(cfg, item) then
            if interrupted then
                item.declined=true
                mq.cmd('/nomodkey /notify ConfirmationDialogBox No_Button leftmouseup')
            else
                item.confirmed = true
                mq.cmd('/nomodkey /notify ConfirmationDialogBox Yes_Button leftmouseup')
            end
        end
        return
    end
    if cursor == item.id then
        if not item.stowing then
            item.stowing = true
            mq.cmd('/autoinv')
        end
        return
    end
    local received = item.received or ((bagCount(item.id) or 0) - item.before)
    if received > 0 then
        item.received = received
        -- FindItemCount can update before the individual pack slots do.
        -- Finish this receipt before clicking another copy of the same drop.
        if job.boss and not job.boss.received(item,now) then return end
        record(state, item, 'Looted')
        job.pending = nil
        job.readyAt = now + 150
    end
end

-- The classic loot window can leave holes or compact its list. Work from
-- the highest slot down so removal never invalidates a lower pending slot.
function M.tick(state, cfg, job, now, sameWindow,interrupted)
    if job.pending then
        local err = transfer(state, cfg, job, now, sameWindow,interrupted)
        state.transfer = not err and job.pending ~= nil
        return err ~= nil, err
    end
    if not sameWindow then return true, job.retry end
    if now < job.readyAt then return false end
    if not job.slot then
        -- Boss loot can arrive in multiple packets. A partial count would
        -- otherwise permanently exclude the later slots from this pass.
        if job.boss and now<job.deadline then return false end
        local count = tonumber(T.Corpse.Items())
        if not count or count == 0 then
            if now < job.deadline then return false end
            if not count then return true, 'Could not read corpse items' end
        end
        job.slot = count
    end
    if job.slot < 1 then return true, job.retry end
    local item = inspect(job.slot)
    job.slot = job.slot - 1
    if not item then return false end
    item.source = job.name or tostring(job.id)
    if job.boss then
        local take,note=job.boss.inspect(item,T.Corpse.Item(item.slot))
        if not take then record(state,item,note) return false end
    end
    local keep, reason = eligible(cfg, item)
    if not keep then
        if job.boss and (reason=='Bag reserve' or reason=='No bag space') then
            return true,reason..' - make room before looting.'
        end
        if job.boss and reason=='Already own lore' then job.boss.lore[item.id]=true end
        record(state, item, reason)
        return false
    end
    item.deadline = now + 4500
    job.pending = item
    state.transfer = true
    state.modules.loot.status = 'Taking ' .. item.name
    mq.cmdf('/nomodkey /shift /itemnotify loot%d rightmouseup', item.slot)
    return false
end

return M
