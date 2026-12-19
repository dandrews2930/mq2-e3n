-- Only a button click or /mq2bot update starts a GitHub check. Pin one
-- commit for the entire job, even if main advances during a download.
local mq=require('mq')
local Config=require('config')
local Recovery=require('recovery')
local M={version='2.4.11',repo='dandrews2930/MQ2Bot'}
local api='https://api.github.com/repos/'..M.repo
local raw='https://raw.githubusercontent.com/'..M.repo
local maxFile=1024*1024
local job
local function sha(value)
    return value and #value==40 and value:match('^%x+$') and value:lower()
end

-- GitHub's tree endpoint has flat entries. Only simple, direct children
-- of mq2bot/ are installable. Never follow paths, links or returned URLs.
local function manifest(json)
    assert(json:find('"truncated"%s*:%s*false') and json:find('"tree"%s*:%s*%['),'Incomplete GitHub listing')
    local files,seen,total={},{},0
    for obj in json:gmatch('{[^{}]*}') do
        local name=obj:match('"path"%s*:%s*"mq2bot/([^"]+)"')
        if name then
            local key=name:lower()
            assert((name:match('^[a-z][a-z0-9_]*%.lua$') or name=='README.md') and #name<=80
                and not key:match('^com%d%.') and not key:match('^lpt%d%.') and not key:match('^con%.')
                and not key:match('^nul%.') and not key:match('^aux%.') and not key:match('^prn%.'),
                'Unexpected file in GitHub script folder')
            local id=sha(obj:match('"sha"%s*:%s*"([^"]+)"'))
            local size=tonumber(obj:match('"size"%s*:%s*(%d+)'))
            assert(not seen[key] and id and size and size>0 and size<=maxFile
                and obj:find('"mode"%s*:%s*"100644"') and obj:find('"type"%s*:%s*"blob"'),
                'Unexpected GitHub entry for '..name)
            total=total+size
            assert(total<=8*maxFile and #files<128,'Update exceeds size limit')
            seen[key]=true
            files[#files+1]={name=name,id=id,size=size}
        end
    end
    for _,name in ipairs({'init','bot','ui','state','config','update','update_win'}) do
        assert(seen[name..'.lua'],'Missing module '..name)
    end
    return files,seen
end

local function validate(file,source,seen)
    if not file.name:match('%.lua$') then return end
    assert(not source:find('%z') and source:byte(1)~=27,'Expected Lua source for '..file.name)
    -- Parse only. Downloaded code never runs inside the current session.
    local fn,err=loadstring(source,'@'..file.name,'t')
    assert(fn,err)
    for dep in source:gmatch([[require%s*%(%s*['"]([%w_]+)['"]%s*%)]]) do
        assert(dep=='mq' or dep=='ImGui' or dep=='ffi' or dep=='bit' or seen[dep:lower()..'.lua'],
            'Missing dependency '..dep..' for '..file.name)
    end
end

local function read(path)
    if not job.win.exists(path) then return end
    local f=assert(io.open(path,'rb'))
    local bytes=f:read(maxFile*2+1)
    f:close()
    assert(bytes and #bytes<=maxFile*2,'Unreadable or oversized local file '..path)
    return bytes
end

local function stage(path,body)
    local temp=path..'.mq2bot-new'
    assert(not job.win.exists(temp),'Leftover staging file '..temp..'. Inspect it before retrying.')
    local f=assert(io.open(temp,'wb'))
    job.temps[#job.temps+1]=temp
    local ok=f:write(body)
    local closed=f:close()
    assert(ok and closed and read(temp)==body,'Could not verify staged file '..temp)
    return temp
end

local function install(changes)
    -- Prepare all replacements and recoverable originals before touching
    -- any module. Each rename is on the same volume as the destination.
    for _,file in ipairs(changes) do
        file.temp=stage(file.path,file.new)
        if file.old then
            file.backup=file.path..'.bak'
            job.win.exists(file.backup)
            job.win.replace(stage(file.backup,file.old),file.backup)
        end
    end
    for i,file in ipairs(changes) do
        local ok,err=pcall(job.win.replace,file.temp,file.path)
        if not ok then
            local failed={}
            for k=i-1,1,-1 do
                local prev=changes[k]
                local restored
                if prev.old then restored=pcall(job.win.replace,prev.backup,prev.path)
                else restored=os.remove(prev.path) end
                if not restored then failed[#failed+1]=prev.name end
            end
            if #failed>0 then error('Restore from backup before reloading: '..table.concat(failed,', '),0) end
            error(err,0)
        end
    end
end

local function fetch(url,format,limit)
    local w=job.win
    job.req=w.open(url,format)
    local expiry=mq.gettime()+25000
    while true do
        coroutine.yield()
        assert(mq.gettime()<expiry,'GitHub request timed out')
        local bytes=w.poll(job.req,limit)
        if bytes then
            w.close(job.req)
            job.req=nil
            return bytes
        end
    end
end

local function safe(state,cfg)
    local t=mq.TLO
    return Config.identity()==cfg.profile and not Recovery.dead() and not state.deathEvent
        and not t.Me.Combat() and t.Me.CombatState()~='COMBAT'
        and (tonumber(t.SpawnCount('npc xtarhater')()) or 0)==0
        and not t.Me.Moving() and not t.Me.Casting() and not state.transfer
        and not state.buffWork and not state.buffRestore and not state.autoMem
        and not state.groupJob and not state.groupAction and (tonumber(t.Cursor.ID()) or 0)==0
        and not state.keyJob and not state.raidJob and not state.raidRequest
        and not t.Window('LootWnd').Open() and not t.Window('ConfirmationDialogBox').Open()
end

local function run(state,cfg)
    assert(type(mq.luaDir)=='string' and mq.luaDir~='','Cannot locate the MacroQuest Lua folder')
    local dir=mq.luaDir..'/mq2bot/'
    local w=require('update_win')
    job.win=w
    job.ticket=w.acquire(dir)
    assert(w.exists(dir..'init.lua') and w.exists(dir..'update.lua'),'Install MQ2Bot under lua/mq2bot first')
    local id=sha(fetch(api..'/commits/main','application/vnd.github.sha',1024):match('^%s*(%x+)%s*$'))
    assert(id,'GitHub did not return a valid commit')
    local short=id:sub(1,8)
    M.status='Checking files at '..short..'...'
    local files,seen=manifest(fetch(api..'/git/trees/'..id..'?recursive=1','application/vnd.github+json',maxFile))
    local changes={}
    for i,file in ipairs(files) do
        file.path=dir..file.name
        file.old=read(file.path)
        if not file.old or (w.hash(file.old)~=file.id and w.hash((file.old:gsub('\r\n','\n')))~=file.id) then
            changes[#changes+1]=file
        else validate(file,file.old,seen) end
        if i%6==0 then coroutine.yield() end
    end
    if #changes==0 then return false,'Up to date at '..short..'.' end
    for i,file in ipairs(changes) do
        M.status=('Downloading %d/%d  %s'):format(i,#changes,file.name)
        local body=fetch(raw..'/'..id..'/mq2bot/'..file.name,nil,file.size)
        assert(#body==file.size and w.hash(body)==file.id,'GitHub file verification failed for '..file.name)
        validate(file,body,seen)
        file.new=body
    end
    M.status='Verified '..short..'. Waiting for a safe moment to reload.'
    while not safe(state,cfg) do coroutine.yield() end
    for _,file in ipairs(files) do
        assert(read(file.path)==file.old,file.name..' changed during the download. Retry.')
    end
    local saved,reason=Config.save(cfg)
    assert(saved,'Could not save settings. '..tostring(reason))
    install(changes)
    return true,('Installed %d files from %s. Reloading MQ2Bot.'):format(#changes,short)
end

local function finish(state,level,message)
    local j=job
    job,M.busy,M.status=nil,false,message
    if j.req then j.win.close(j.req) end
    for _,path in ipairs(j.temps) do os.remove(path) end
    if j.ticket then j.win.release(j.ticket) end
    state.addLog(level,message)
end

function M.start(state,cfg)
    if job then return end
    if not cfg.profile or cfg.profile~=Config.identity() then
        M.status='Wait until your character is in game to update.'
        return
    end
    job={profile=cfg.profile,temps={},thread=coroutine.create(run)}
    M.busy,M.status=true,'Checking GitHub for updates...'
    state.addLog('info',M.status)
end

function M.cancel(state)
    if job then finish(state,'info','Update cancelled. No files changed.') end
end

function M.tick(state,cfg)
    if not job then return end
    if cfg.profile~=job.profile then M.cancel(state) return end
    local ok,restart,message=coroutine.resume(job.thread,state,cfg)
    if not ok then
        finish(state,'warn','Update failed - '..tostring(restart):gsub('^.-:%d+: ',''))
    elseif coroutine.status(job.thread)=='dead' then
        finish(state,'info',message)
        return restart
    end
end

return M
