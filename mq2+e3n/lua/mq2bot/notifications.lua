-- Never put webhook URLs in the profile, export, console or diagnostic log.
local mq=require('mq')
local Config=require('config')
local Recovery=require('recovery')
local M={}
local function path(profile)
    if profile and mq.configDir then return mq.configDir..'/mq2bot-webhook-'..profile..'.dat' end
end
function M.load(s,cfg)
    local n=s.notifications
    n.path=path(cfg.profile)
    local f=n.path and io.open(n.path,'rb')
    n.saved=f~=nil
    if f then f:close() end
end
function M.validate(url)
    if type(url)~='string' or #url>400 then return end
    local clean=url:match('^%s*(.-)%s*$'):gsub('^https://discordapp%.com/','https://discord.com/')
        :gsub('^https://discord%.com/api/v10/','https://discord.com/api/')
    local id,token=clean:match('^https://discord%.com/api/webhooks/(%d+)/([%w_%.%-]+)$')
    if id and #id>=15 and #id<=22 and #token>=25 and not token:find('..',1,true) then return clean end
end
local function encode(text)
    local safe=text:gsub('[%c]',' '):gsub('\\','\\\\'):gsub('"','\\"')
    return '{"content":"'..safe..'","allowed_mentions":{"parse":[]}}'
end
local function close(n)
    if n.post then
        pcall(n.win.endPost,n.post)
        n.post=nil
    end
end
function M.stop(s)
    local n=s.notifications
    close(n)
    n.queue={}
end
local function enqueue(n,kind,text)
    if #n.queue>=16 then
        if kind~='death' then return end
        table.remove(n.queue)
    end
    local entry={kind=kind,text=text}
    if kind=='death' then table.insert(n.queue,1,entry) else n.queue[#n.queue+1]=entry end
end
function M.action(s,cfg,op,url)
    local n=s.notifications
    if not n.path or n.path~=path(Config.identity()) then n.status='Wait for your character.' return end
    if op=='hookSave' then
        local clean=M.validate(url)
        if not clean then n.status='Invalid webhook. Copy the URL from Discord.' return end
        M.stop(s)
        local ok=pcall(function() require('webhook_store').write(n.path,clean) end)
        if ok then
            n.saved,n.blocked,n.status=true,nil,'Saved privately. Send a test when ready.'
        else n.status='Save failed. Check Windows and your MQ config folder.' end
    elseif op=='hookRemove' then
        M.stop(s)
        local ok=os.remove(n.path)
        if ok then n.saved,cfg.monitor.discord=false,false end
        n.status=ok and 'Webhook removed from this PC.' or 'Could not remove the saved webhook.'
    elseif op=='hookTest' then
        if not n.saved then n.status='Save a webhook first.' return end
        if n.post or #n.queue>0 then n.status='Already sending. Please wait.' return end
        n.blocked=nil
        enqueue(n,'test','MQ2Bot test notification. Your webhook is working.')
        n.status='Sending test...'
    end
end
local function service(n,now)
    if n.post then
        local code,retry=n.win.postStatus(n.post)
        if not code then
            if now-n.sent>25000 then error('timeout') end
            return
        end
        close(n)
        if code==429 then
            n.next=now+math.max(3,math.ceil(retry or 60))*1000
            n.status='Discord rate limit. Waiting before sending again.'
            if not n.current.retried then
                n.current.retried=true
                table.insert(n.queue,1,n.current)
            end
        elseif code==200 or code==204 then
            n.status='Delivered '..n.current.kind..' notification at '..os.date('%H:%M:%S')
        elseif code==401 or code==403 or code==404 then
            n.blocked,n.queue=true,{}
            n.status='Discord rejected the webhook. Replace it or send a test to retry.'
        else n.status='Discord returned HTTP '..tostring(code)..'.' end
        n.current=nil
    elseif #n.queue>0 and now>=(n.next or 0) and not n.blocked then
        n.current=table.remove(n.queue,1)
        local url=M.validate(require('webhook_store').read(n.path))
        if not url then error('invalid webhook') end
        n.win=require('update_win')
        n.post=n.win.post(url,encode(n.current.text))
        n.sent,n.next=now,now+2500
    end
end
function M.tick(s,cfg,now)
    local n,m=s.notifications,cfg.monitor
    local active=m.discord and n.saved and not n.blocked
    local deathCount=s.stats.deaths
    local dead=s.zoneKey and active and m.death and Recovery.dead()
    local full=s.freeSlots and s.freeSlots<=0 or false
    if not m.discord and n.wasEnabled then M.stop(s) end
    n.wasEnabled=m.discord
    if active and s.zoneKey and n.path==path(cfg.profile) then
        local name=(mq.TLO.Me.Name() or 'Player')..' in '..(mq.TLO.Zone.ShortName() or '?')..' - '
        if m.death and (deathCount>(n.deaths or 0) or (dead and not n.dead))
                and now>=(n.nextDeath or 0) then
            enqueue(n,'death',name..'died.')
            n.nextDeath=now+5000
        end
        if m.full and full and not n.full then enqueue(n,'bags',name..'bags are full.') end
        if m.namedDiscord and n.named then enqueue(n,'named',name..n.named) end
        if m.drops then
            for _,item in ipairs(n.drops) do
                if m.rare[item.name:lower()] then
                    enqueue(n,'loot',name..'looted '..item.qty..' x '..item.name)
                end
            end
        end
    end
    n.deaths,n.full,n.named=deathCount,full and active and m.full,nil
    if s.zoneKey then n.dead=dead end
    if #n.drops>0 then n.drops={} end
    if not n.post and #n.queue==0 then return end
    if n.path~=path(Config.identity()) then M.stop(s) return end
    local ok=pcall(service,n,now)
    if not ok then
        close(n)
        n.queue,n.current,n.next={},nil,now+5000
        n.status='Could not send notification. Check your saved webhook and connection.'
    end
end
return M
