-- Maintain selected beneficial spells on the player.
--   cfg.buffs.spells[gem] - bound to a memorized gem (name kept with the gem so
--                           changing spell sets cannot cast a replacement)
--   cfg.buffs.book[i]     - picked from the spellbook. If it is not memorized
--                           it is memorized into the swap gem, cast, and the
--                           spell that was there is memorized again afterward.
local mq = require('mq')
local T = mq.TLO
local M = {id='buffs', label='Buffs'}

local MEM_TIMEOUT_MS = 30000
local MAX_CAST_TRIES = 3      -- casts per attempt round before backing off
local CAST_START_MS = 1500    -- how long to wait for a sent cast to begin
local LAND_GRACE_MS = 1000    -- after a cast ends, time for the buff to show

local function targetKind(spell)
    if (tonumber(spell.ID()) or 0) <= 0 or spell.Beneficial() ~= true then return end
    local kind = (spell.TargetType() or ''):lower()
    if kind ~= 'self' and kind ~= 'single' and not kind:find('^group') then return end
    return kind
end

local function info(slot)
    local gem = T.Me.Gem(slot)
    local name = gem.Name()
    if not name or name == '' or gem.Beneficial() ~= true then return end
    local kind = (gem.TargetType() or ''):lower()
    if kind ~= 'self' and kind ~= 'single' and not kind:find('^group') then return end
    return name,kind
end

local function inBook(name)
    return (tonumber(T.Me.Book(name)()) or 0) > 0
end

local function gemOf(name)
    return tonumber(T.Me.Gem(name)()) or 0
end

local function swapSlot(cfg)
    local max = tonumber(T.Me.NumGems()) or 8
    local gem = tonumber(cfg.buffs.swapGem) or 0
    if gem < 1 or gem > max then gem = max end
    return gem
end

function M.add(cfg, slot, effect)
    local name = info(slot)
    if not name then return false, 'Choose a memorized beneficial self, single or group spell.' end
    effect = (effect or ''):match('^%s*(.-)%s*$')
    cfg.buffs.spells[slot] = {name=name, effect=effect ~= '' and effect or name}
    return true, 'Maintaining ' .. name
end

function M.addBook(cfg, name, effect)
    name = (name or ''):match('^%s*(.-)%s*$')
    if name == '' then return false, 'Choose a spell first.' end
    if not inBook(name) then return false, name .. ' is not in your spellbook.' end
    if not targetKind(T.Spell(name)) then
        return false, 'Choose a beneficial self, single or group spell.'
    end
    effect = (effect or ''):match('^%s*(.-)%s*$')
    local entry = {name=name, effect=effect ~= '' and effect or name}
    local book = cfg.buffs.book
    for i, e in ipairs(book) do
        if e.name == name then book[i] = entry return true, 'Updated ' .. name end
    end
    book[#book+1] = entry
    return true, 'Maintaining ' .. name
end

-- Beneficial buff-style spells in the spellbook, for the Buffs dropdown.
function M.scanBook()
    local out, seen = {}, {}
    for i = 1, 1120 do
        local sp = T.Me.Book(i)
        local name = sp.Name()
        if name and name ~= '' and not seen[name] then
            seen[name] = true
            if targetKind(sp) then
                local ok, secs = pcall(function() return tonumber(sp.Duration.TotalSeconds()) end)
                if not ok or secs == nil or secs > 0 then out[#out+1] = name end
            end
        end
    end
    table.sort(out, function(a, b) return a:lower() < b:lower() end)
    return out
end

local function present(effect)
    return (tonumber(T.Me.Buff(effect).ID()) or 0) > 0 or (tonumber(T.Me.Song(effect).ID()) or 0) > 0
end

local function release(state)
    local job = state.buffWork
    if job and job.targeted and T.Target.ID() == T.Me.ID() then mq.cmd('/target clear') end
    state.buffWork = nil
end

-- True while a spellbook buff still needs the swap gem: it has to be
-- memorized, or it sits in that gem and has not landed yet (for example after
-- a fizzle). The original spell is only restored once nothing needs the gem.
local function holdRestore(state, cfg, now, gem)
    for _, entry in ipairs(cfg.buffs.book) do
        if not present(entry.effect) and now >= (state.buffRetries[entry] or 0) then
            local g = gemOf(entry.name)
            if g == gem then return true end
            if g == 0 and cfg.buffs.autoMem ~= false and inBook(entry.name) then return true end
        end
    end
    return false
end

-- Put the spell that was in the swap gem back. Returns true while busy.
local function restore(state, now, status)
    local rs = state.buffRestore
    local current = T.Me.Gem(rs.gem).Name() or ''
    if rs.name == '' or current == rs.name then
        state.buffRestore = nil
        return false
    end
    if not rs.sent then
        rs.sent, rs.deadline = now, now + MEM_TIMEOUT_MS
        mq.cmdf('/memspell %d "%s"', rs.gem, rs.name)
    elseif now > rs.deadline then
        state.addLog('warn', 'Could not memorize ' .. rs.name .. ' again.')
        state.buffRestore = nil
        return false
    end
    status.status = 'Restoring ' .. rs.name
    return true
end

local function planBook(state, cfg, entry, index, now, status)
    local retries = state.buffRetries
    local spell = T.Spell(entry.name)
    local kind = targetKind(spell)
    if not kind then
        status.status = 'Cannot cast ' .. entry.name
        retries[entry] = now + 60000
        return
    end
    local job = {entry=entry, list=cfg.buffs.book, key=index, single=kind == 'single'}
    local gem = gemOf(entry.name)
    if gem > 0 then
        if not T.Me.SpellReady(gem)() then return end
        job.slot, job.deadline = gem, now + 2000
        return job
    end
    if cfg.buffs.autoMem == false then
        status.status = entry.name .. ' is not memorized'
        return
    end
    if not inBook(entry.name) then
        status.status = entry.name .. ' is not in your spellbook'
        retries[entry] = now + 60000
        return
    end
    if (tonumber(T.Me.CurrentMana()) or 0) < (tonumber(spell.Mana()) or 0) then
        status.status = 'Not enough mana for ' .. entry.name
        retries[entry] = now + 10000
        return
    end
    job.slot, job.swap, job.deadline = swapSlot(cfg), true, now + MEM_TIMEOUT_MS
    return job
end

function M.start(state)
    state.buffNext, state.buffRetries, state.buffTries = 0, {}, {}
    state.modules.buffs.status = 'Ready'
end

function M.stop(state)
    release(state)
    local rs = state.buffRestore
    state.buffRestore = nil
    if rs and rs.name ~= '' and T.EverQuest.GameState()=='INGAME' and not T.Me.Zoning() and not T.Me.Dead()
            and not T.Me.Hovering() and not T.Me.Combat() and not T.Me.Casting()
            and (T.Me.Gem(rs.gem).Name() or '') ~= rs.name then
        mq.cmdf('/memspell %d "%s"', rs.gem, rs.name)
    end
    state.modules.buffs.status = 'Idle'
end

function M.tick(state,cfg)
    local now, status = mq.gettime(), state.modules.buffs
    local job = state.buffWork
    local target = tonumber(T.Target.ID()) or 0
    if state.lootBusy or state.addCount > 0 or T.Me.Combat() or T.Me.CombatState() == 'COMBAT'
            or (target ~= 0 and target ~= T.Me.ID()) or T.Me.Moving()
            or T.Window('LootWnd').Open() or T.Window('ConfirmationDialogBox').Open() then
        release(state)
        status.status = 'Waiting for downtime'
        return
    end
    if job and (job.list[job.key] ~= job.entry or now > job.deadline or present(job.entry.effect)) then
        if present(job.entry.effect) then
            state.buffTries[job.entry] = nil
        else
            state.buffRetries[job.entry] = now + 30000
        end
        release(state)
        -- Give the next ready gem a chance before pulling a new NPC.
        state.maintenance, state.buffNext = true, now
        status.status = 'Checking buffs'
        return
    end
    if T.Me.Casting() then
        if job and job.sent then job.sawCasting = true end
        state.maintenance = true
        return
    end
    if job and job.sent then
        state.maintenance = true
        if not job.sawCasting and now - job.castAt < CAST_START_MS then return end
        job.idleAt = job.idleAt or now
        if now - job.idleAt < LAND_GRACE_MS then return end
        -- The cast ended and the buff never landed: fizzle, interrupt or
        -- resist. Drop the job so the next scan casts it again.
        release(state)
        status.status = 'Cast failed - retrying'
        state.buffNext = now
        return
    end
    if not job and state.buffRestore and (state.recovering or not holdRestore(state, cfg, now, state.buffRestore.gem)) then
        -- Nothing else needs the swap gem, so bring back the original spell.
        if restore(state, now, status) then state.maintenance = true end
        return
    end
    if not job then
        if state.maintenance or state.autoMem or state.recovering or not state.quiet or now < state.buffNext then return end
        state.buffNext = now + 1250
        status.status = (next(cfg.buffs.spells) or cfg.buffs.book[1]) and 'Monitoring' or 'No spells configured'
        for slot=1,13 do
            local entry = cfg.buffs.spells[slot]
            if entry and not present(entry.effect) and now >= (state.buffRetries[entry] or 0) then
                local name, kind = info(slot)
                if name ~= entry.name then
                    status.status = 'Check gem ' .. slot .. ' for ' .. entry.name
                elseif T.Me.SpellReady(slot)() then
                    job = {slot=slot, entry=entry, list=cfg.buffs.spells, key=slot,
                           single=kind=='single', deadline=now+2000}
                    break
                end
            end
        end
        if not job then
            for i, entry in ipairs(cfg.buffs.book) do
                if not present(entry.effect) and now >= (state.buffRetries[entry] or 0) then
                    job = planBook(state, cfg, entry, i, now, status)
                    if job then break end
                end
            end
        end
        if not job then return end
        state.buffWork = job
    end
    state.maintenance = true
    status.status = 'Refreshing ' .. job.entry.effect
    if job.swap and not job.ready then
        if (T.Me.Gem(job.slot).Name() or '') ~= job.entry.name then
            if not job.memSent then
                -- Remember the first original spell only; later swaps chain.
                state.buffRestore = state.buffRestore or {gem=job.slot, name=T.Me.Gem(job.slot).Name() or ''}
                job.memSent, job.deadline = true, now + MEM_TIMEOUT_MS
                mq.cmdf('/memspell %d "%s"', job.slot, job.entry.name)
            end
            status.status = 'Memorizing ' .. job.entry.name
            return
        end
        if not T.Me.SpellReady(job.slot)() then
            status.status = 'Waiting for ' .. job.entry.name .. ' to be ready'
            return
        end
        job.ready, job.deadline = true, now + 2000
    end
    if job.single and target ~= T.Me.ID() then
        if not job.targeted then
            mq.cmdf('/target id %d', T.Me.ID())
            job.targeted = true
        end
        return
    end
    if (T.Me.Gem(job.slot).Name() or '') ~= job.entry.name or not T.Me.SpellReady(job.slot)() then
        release(state)
        return
    end
    job.sent, job.castAt, job.deadline = true, now, now+18000
    local tries = (state.buffTries[job.entry] or 0) + 1
    if tries >= MAX_CAST_TRIES then
        -- Out of quick retries. Back off instead of spamming a failing cast.
        state.buffTries[job.entry] = nil
        state.buffRetries[job.entry] = now + 30000
    else
        state.buffTries[job.entry] = tries
        state.buffRetries[job.entry] = now + 1000
    end
    mq.cmdf('/cast %d', job.slot)
end

return M
