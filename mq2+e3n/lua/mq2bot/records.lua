-- Separate from settings and loot rules. A checkpoint includes the active
-- run so a reload never needs to reconstruct it by counting history rows.
local mq=require('mq')
local M={}
local fields={'elapsed','xp','aa','cash','kills','deaths','loots','units','value','named','skips','damage','personal'}
function M.reset(s)
    s.records={runs={},learned={},nextSave=0}
end
local function path(profile) return 'mq2bot/records/'..profile..'.lua' end
function M.load(s,cfg)
    local r=s.records
    r.profile=cfg.profile
    if not r.profile or not mq.configDir then return end
    local file=mq.configDir..'/'..path(r.profile)
    local f=loadfile(file)
    if not f then
        local existing=io.open(file,'rb')
        if existing then
            existing:close()
            r.error='Could not read history. Existing file preserved.'
            r.readOnly=true
        end
        return
    end
    setfenv(f,{})
    local ok,t=pcall(f)
    if not ok or type(t)~='table' or t.profile~=r.profile or type(t.history)~='table'
        or type(t.runs)~='table' or type(t.learned)~='table' then
        r.error='Could not read history. Existing file preserved.'
        r.readOnly=true
        return
    end
    s.history,r.runs,r.learned=t.history,t.runs,t.learned
end
local function snapshot(s)
    local data={}
    for _,k in ipairs(fields) do data[k]=s.stats[k] or 0 end
    return data
end
function M.begin(s)
    local r=s.records
    if r.run then return end
    r.run={at=os.date('%Y-%m-%d %H:%M'),zone=mq.TLO.Zone.ShortName() or '?'}
    r.base=snapshot(s)
end
local function update(s)
    local r=s.records
    if not r.run then return end
    for _,k in ipairs(fields) do r.run[k]=(s.stats[k] or 0)-r.base[k] end
    if not r.listed and (r.run.elapsed>0 or r.run.kills>0 or r.run.loots>0 or r.run.deaths>0) then
        table.insert(r.runs,1,r.run)
        if #r.runs>50 then table.remove(r.runs) end
        r.listed=true
    end
    if r.listed then r.dirty=true end
end
function M.flush(s,now)
    local r=s.records
    update(s)
    r.nextSave=now+15000
    if not r.dirty or r.readOnly or not r.profile or not mq.configDir then return end
    local ok=pcall(function()
        local target=path(r.profile)
        local dest=mq.configDir..'/'..target
        local win=require('update_win')
        -- pickle can return normally on a write failure. Verify the new
        -- checkpoint before replacing the last readable history.
        local stamp=tostring(now)..'/'..tostring(os.time())
        mq.pickle(target..'.pending',{profile=r.profile,runs=r.runs,learned=r.learned,history=s.history,stamp=stamp})
        local f=assert(loadfile(dest..'.pending'))
        setfenv(f,{})
        assert(f().stamp==stamp)
        win.replace(dest..'.pending',dest)
    end)
    if ok then r.error=nil r.dirty=nil
    else
        if not r.error then s.addLog('warn','Could not save session history.') end
        r.error='Could not save history. Retrying.'
    end
end
function M.finish(s)
    M.flush(s,mq.gettime())
    local r=s.records
    r.run,r.listed,r.base=nil,nil,nil
end
function M.tick(s,now)
    local r=s.records
    if s.engaged and not r.run then M.begin(s) end
    if r.readOnly or not r.profile or not mq.configDir then return end
    if r.run and not s.engaged then M.finish(s) return end
    local paused=s.paused and not r.paused
    r.paused=s.paused
    if r.dirty and not r.due then r.due=now+1400 end
    if paused or (r.due and now>=r.due) or (now>=r.nextSave and s.engaged and not s.paused) then
        M.flush(s,now)
        r.due=nil
    end
end
return M
