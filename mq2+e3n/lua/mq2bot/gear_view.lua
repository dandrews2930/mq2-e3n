-- Paged gear views render cached snapshots only. Controller owns every command.
local I=require('window_ui')
local mq=require('mq')
local D=require('moon_skin')
local Keys=require('bot_keys')
local Data=require('bot_data')
local Items=require('gear_items')
local BagUpgrades=require('bag_upgrades')
local M={}
local function group(r)
    if not r.group then return '--' end
    return (r.group==0 and 'None' or ('G'..r.group))..(r.source=='plan' and '*' or '')
end
local function buttonRow(x,y,w,id,selected,tip)
    local hit,over=D.hit('gear_'..id,x,y,w,32,tip)
    D.box(x,y,w,32,over and D.hover or selected and D.sel or D.panel,4)
    if selected then D.border(x,y,w,32,D.gold,4) end
    return hit
end
local function match(ui,r)
    local query=ui.find:lower()
    return (not ui.raid or r.source=='live') and
        (query=='' or r.name:lower():find(query,1,true) or (Keys.short[r.class] or ''):lower()==query
        or group(r):lower()==query or (r.slot or ''):lower():find(query,1,true))
end
local function page(ui,n,reserved)
    local width=I.GetContentRegionAvail()
    local count=math.max(3,(width<710 and 5 or 7)-(reserved or 0))
    local pages=math.max(1,math.ceil(n/count))
    ui.page=math.min(ui.page,pages)
    if I.SmallButton('<##gear') then ui.page=math.max(1,ui.page-1) end
    I.SameLine() I.TextDisabled('%d / %d',ui.page,pages)
    I.SameLine()
    if I.SmallButton('>##gear') then ui.page=math.min(pages,ui.page+1) end
    I.SameLine() I.TextDisabled(reserved and '%d bot slots' or '%d matches',n)
    return (ui.page-1)*count+1,math.min(ui.page*count,n)
end

local function equipment(s,ui)
    local b=s.botCache[ui.bot]
    if not b then ui.bot=nil return end
    if I.Button('Back to roster') then ui.bot=nil ui.page=1 end
    I.SameLine()
    if I.Button('Scan '..b.name) and not s.gear.job then
        s.gear.request={mode='one',name=b.name,details=ui.details}
    end
    I.SameLine() I.TextDisabled('%s',b.scanned and os.date('Scanned %b %d, %H:%M',b.scanned) or 'Imported from EmuBot')
    local x,y,w=D.canvas()
    if w<240 then return end
    local half=(w-8)/2
    for slot=0,22 do
        local item=b.items[slot] or {}
        local xx,yy=x+math.floor(slot/12)*(half+8),y+(slot%12)*25
        local value=item.name or (item.empty and 'Empty' or 'Not scanned')
        local note=value
        if item.id then
            note=('%s\nAC %s   HP %s   Mana %s   End %s\nDamage %s   Delay %s'):format(value,
                item.ac or '-',item.hp or '-',item.mana or '-',item.endurance or '-',item.damage or '-',item.delay or '-')
        end
        local _,hot=D.hit('inspect_'..slot,xx,yy,half,23,note)
        D.box(xx,yy,half,23,hot and D.hover or D.panel,3)
        D.text(xx+6,yy+12,Items.slots[slot],D.muted,12,72)
        D.text(xx+82,yy+12,value,item.empty and D.amber or item.id and D.ink or D.muted,12,half-87)
    end
    D.finish(x,y,w,300)
end
local function roster(s,cfg,ui)
    if ui.bot then return equipment(s,ui) end
    local list={}
    for k,b in pairs(s.botCache) do
        local g,source=Data.placement(s,cfg,b.name)
        local r={key=k,name=b.name,class=b.class,group=g,source=source,empty=0,filled=0,unknown=0}
        if match(ui,r) then
            for i=0,22 do
                local item=b.items[i]
                if item and item.empty then r.empty=r.empty+1
                elseif item and item.name and not item.locked then r.filled=r.filled+1
                elseif not item or not item.locked then r.unknown=r.unknown+1 end
            end
            list[#list+1]=r
        end
    end
    table.sort(list,function(a,b)
        if a.empty~=b.empty then return a.empty>b.empty end
        if a.group~=b.group then return (a.group or 99)<(b.group or 99) end
        return a.name<b.name
    end)
    if #list==0 then
        I.TextWrapped('Start with Scan raid to read your bots in this zone. Clear filters to see saved bots. Place an item on your cursor for upgrade rankings.')
        return
    end
    local start,last=page(ui,#list)
    local x,y,w=D.canvas()
    if w<240 then return end
    local yy=y
    for i=start,last do
        local r=list[i]
        if buttonRow(x,yy,w,'bot_'..r.key,false,'View all slots for '..r.name) then ui.bot=r.key end
        D.text(x+9,yy+16,group(r),D.gold,12,44)
        D.text(x+53,yy+16,(Keys.short[r.class] or '?')..'  '..r.name,D.ink,14,w*.41-56)
        local bx,bw=x+w*.42,w*.23
        for n=1,23 do
            local color=n<=r.filled and D.green or n<=r.filled+r.empty and D.amber or D.line
            D.box(bx+(n-1)*bw/23,yy+11,math.max(1,bw/23-2),10,color,2)
        end
        local detail=('%d worn   %d empty   %d unknown'):format(r.filled,r.empty,r.unknown)
        D.text(bx+bw+4,yy+16,detail,D.muted,12,w*.35-12,'right')
        yy=yy+35
    end
    D.finish(x,y,w,yy-y)
    I.TextWrapped('Select a bot to inspect gear. Gold marks empty slots. Place an item on your cursor to rank upgrades.')
end

local stats={'ac','hp','mana','endurance','damage','delay'}
local function tint(k,v)
    if not v or v==0 then return D.muted end
    if (k=='delay' and v<0) or (k~='delay' and v>0) then return D.green end
    return D.red
end
local function delta(v)
    return v and (v==0 and '0' or ('%+d'):format(v)) or '-'
end
local function ranking(s,c,ui)
    local rows,best={},nil
    for _,r in ipairs(c.rows) do
        if match(ui,r) and (not ui.gains or (r.score or 0)>0) then
            rows[#rows+1]=r
            if not best and r.score and r.score>0 then best=r end
        end
    end
    local player=c.player
    local own=player and player.rows or {}
    if player and player.reason then
        I.TextWrapped('YOU  /  %s    %s',player.name,player.reason)
    end
    local start,last=1,0
    if #rows>0 then start,last=page(ui,#rows,#own) end
    if Items.piercing(c.item) then
        if #rows>0 then I.SameLine() end
        if I.SmallButton('Read Backstab') then
            local worn=player and player.items[13]
            s.daggerCheck={item=c.item,cursor={},worn={},wornID=worn and worn.id}
        end
        I.SameLine() I.TextDisabled('BS %s',tostring(c.item.backstab or '?'))
    end
    if #rows==0 and #own==0 then
        I.TextWrapped('No matching bot slots. Clear filters or scan with an empty cursor.')
        return
    end
    local x,y,w=D.canvas()
    if w<280 then I.TextWrapped('Widen the window for comparisons.') return end
    local base=x+w*.49
    local cw=w*.51/7
    D.text(x+8,y+10,'NAME  /  SLOT',D.muted,12,w*.25)
    D.text(x+w*.26,y+10,'EQUIPPED',D.muted,12,w*.22)
    for n,h in ipairs({'AC','HP','Mana','End','Dmg','Dly','Score'}) do
        D.text(base+(n-1)*cw,y+10,h,n==7 and D.gold or D.muted,12,cw-3,'right')
    end
    local yy=y+22
    local function drawRow(r,self)
        local key=r.name..'_'..r.number
        local tip=('%s  /  %s  /  %s\n%s\n%s'):format(r.name,r.role,r.slot,r.current or 'No equipment record',
            r.reason or (r.backstab and 'Score is the change in Backstab damage.' or 'Estimated from base stats. Check augments, effects and two-handed gear.'))
        if self then
            if D.hit('gear_self_'..r.number,x,yy,w,32,tip..'\nYour gear is comparison only.') then ui.pick=nil end
            D.box(x,yy,w,32,D.sel,4)
            D.box(x,yy,3,32,D.gold,2)
        elseif buttonRow(x,yy,w,'fit_'..key,ui.pick==key,tip) then ui.pick=key end
        local color=(self or r==best) and D.gold or D.ink
        D.text(x+8,yy+9,(self and 'YOU  /  ' or '')..r.name,color,13,w*.25-8)
        D.text(x+8,yy+24,(self and '' or group(r)..'  ')..(Keys.short[r.class] or '?')..'  '..r.slot,D.muted,11,w*.25-8)
        D.text(x+w*.26,yy+16,r.current or (self and 'Unknown' or 'Not scanned'),r.old.empty and D.amber or D.muted,12,w*.22)
        if r.reason and r.reason~='Stats missing' and r.reason~='Check item types' then
            D.text(base,yy+16,r.reason,D.amber,12,7*cw-8,'right')
        else
            for n,k in ipairs(stats) do
                D.text(base+(n-1)*cw,yy+16,delta(r[k]),tint(k,r[k]),12,cw-3,'right')
            end
            if r.backstab then D.text(base+6*cw,yy+7,'BS',D.gold,10,cw-5,'right') end
            D.text(base+6*cw,yy+(r.backstab and 22 or 16),delta(r.score),tint('score',r.score),13,cw-5,'right')
        end
        yy=yy+35
    end
    for _,r in ipairs(own) do drawRow(r,true) end
    for i=start,last do drawRow(rows[i],false) end
    D.finish(x,y,w,yy-y)
    if #rows==0 then
        I.TextWrapped('No matching bot slots. Your rows are comparison only.')
        return
    end
    local pick
    for _,r in ipairs(rows) do if ui.pick==r.name..'_'..r.number then pick=r end end
    if not pick then
        I.TextWrapped('Select a bot to review a handoff. Your rows are comparison only. Check augments, effects and both hands.')
        return
    end
    local r=pick
    I.TextWrapped('%s   /   %s   /   %s   /   %s   /   %s',r.name,group(r),r.role,r.slot,
        r.old.empty and 'Empty slot' or 'Replaces '..(r.current or 'unknown'))
    local live=s.liveBots.raid[r.name:lower()]
    if r.reason and r.reason~='Stats missing' and r.reason~='Check item types' then I.TextDisabled('%s',r.reason)
    elseif not live or not live.here then I.TextDisabled('Recipient must be here in the live raid.')
    elseif not r.scanned then I.TextDisabled('Scan this bot before giving items.')
    elseif c.item.stack~=1 then I.TextDisabled('Place a single item on the cursor.')
    elseif s.engaged and not s.paused then I.TextDisabled('Pause hunting before giving items.')
    elseif not s.gear.job and not s.gear.request then
        if I.Button('Give to '..r.name..'  /  '..r.slot) then
            s.gear.request={mode='give',name=r.name,spawn=live.id,item=c.item,slot=r.number,old=r.old}
            ui.pick=nil
        end
        I.SameLine() I.TextDisabled('%s',r.reason or 'Rechecks the slot, then sends this item once.')
    end
end

local function bagResults(s,cfg,g)
    local report=g.bagReport
    if not report then return end
    local held=0
    for _,e in ipairs(report.rows) do if e.review then held=held+1 end end
    I.SeparatorText(('Results    %d equipped    %d awaiting review'):format(report.given,held))
    if report.zone~=s.zoneKey or report.profile~=cfg.profile then
        I.TextWrapped('Zone or character changed. Scan again to refresh recommendations.')
        return
    end
    -- Keep player decisions above the activity history, even after a give.
    for _,review in ipairs({true,false}) do
        for i,e in ipairs(report.rows) do
            if (e.player~=nil)==review then
                I.TextWrapped('%s%s   /   Pack %d, slot %d   /   %s',review and 'YOU   ' or '',
                    e.item.name,e.pack.index,e.slot,e.status or 'Checking')
                if review then I.TextWrapped('Your gear   /   %s',e.player) end
                if e.loreReturn then I.TextDisabled('Skipped lore return  /  %s',e.loreReturn) end
                local b=e.bot
                if b then
                    I.TextDisabled('%s   /   %s   /   %+d vs %s',b.name,b.slot,b.score,b.current or '?')
                    if e.review and not g.job and not g.request and BagUpgrades.allowed(cfg,e.pack) then
                        if I.SmallButton(('Give to %s / %s##bag%d'):format(b.name,b.slot,i)) then
                            g.request={mode='bagReview',entry=e,index=i}
                        end
                    end
                end
                I.Separator()
            end
        end
    end
end

local function bagPane(s,cfg,g)
    if g.job then
        if I.Button('Stop bag upgrades') then g.request={mode='cancel'} end
        if g.job.bags then I.SameLine() I.TextDisabled('%s',BagUpgrades.progress(g.job.bags)) end
        I.TextWrapped('%s',g.note)
        bagResults(s,cfg,g)
        return
    end
    if I.Button('Back to upgrades') then g.bagPane=false s.comparison=nil return end
    if g.bagReport then
        I.SameLine()
        if I.Button(g.showPacks and 'Show results' or 'Choose bags') then g.showPacks=not g.showPacks end
    end
    if not g.showPacks then
        I.TextWrapped('%s',g.note)
        if g.bagReport then bagResults(s,cfg,g) return end
    end
    I.SeparatorText('Allowed bags')
    I.TextWrapped('Check bags containing gear for your bots. Selections save by pack number and bag type.')
    if next(cfg.raid.gearBags) and I.SmallButton('Clear bag selections') then
        cfg.raid.gearBags={}
        s.uiCommand='save'
    end
    local n=0
    for _,pack in ipairs(g.packs or {}) do
        local value,change=I.Checkbox(('Pack %d    %s##equipBag%d'):format(pack.index,pack.name,pack.index),
            BagUpgrades.allowed(cfg,pack))
        if change then
            cfg.raid.gearBags[pack.index]=value and {id=pack.id,name=pack.name} or nil
            s.uiCommand='save'
        end
        if value then n=n+1 end
    end
    if not g.packs then I.TextDisabled('Reading pack slots...')
    elseif #g.packs==0 then I.TextDisabled('No carried bags found.') end
    I.Separator()
    local saved=BagUpgrades.saved(s)
    I.TextDisabled('Saved MQ2Bot scans for %d raid bots here. Only recipients are rechecked.',saved)
    I.TextWrapped('Scan and equip sends real items to your raid bots and can replace worn gear. Possible upgrades for you stay in your bags for review under YOU.')
    if s.farm or (s.engaged and not s.paused) then I.TextDisabled('Stop Boss Farm or pause hunting first.')
    elseif saved==0 then I.TextWrapped('Use Back to upgrades, then Scan raid to save gear for the bots here.')
    elseif n==0 then I.TextDisabled('Choose at least one bag.')
    elseif not g.request and I.Button('Scan and equip') then
        g.request={mode='bags'}
        g.showPacks=false
    end
end

function M.draw(s,cfg,ui)
    s.gearSeen=mq.gettime()
    D.choose(cfg.ui)
    local g,c=s.gear,s.comparison
    if g.bagPane then return bagPane(s,cfg,g) end
    local id=c and c.id or 0
    if ui.id~=id or (id~=0 and not Items.sameStack(ui.item,c.item)) then
        ui.id,ui.item,ui.pick,ui.page,ui.bot=id,c and c.item,nil,1,nil
    end
    if g.job then
        if I.Button(g.job.give and 'Stop gear check' or 'Cancel scan') then g.request={mode='cancel'} end
        local j=g.job
        I.SameLine() I.TextDisabled('Completed %d bots   /   %d items read',j.done,j.read)
    elseif id==0 then
        if I.Button('Scan raid') then g.request={mode='raid',details=ui.details} end
        I.SameLine()
        if I.Button('Bag upgrades') then g.bagPane,g.showPacks,g.packs=true,true,nil end
        I.SameLine()
        if I.Button('Read missing stats') then g.request={mode='stats'} end
        I.SameLine()
        ui.details=I.Checkbox('Open item links for stats',ui.details)
    else
        local x,y,w=D.canvas()
        if w<240 then return end
        D.box(x,y,w,42,D.panel,5)
        D.border(x,y,w,42,D.line,5)
        D.jewel('Inventory',x+6,y+5,32,D.gold)
        D.text(x+46,y+13,c.name,D.gold,15,w-55)
        local item=c.item
        local note=('Lv %d   /   AC %s   HP %s   Mana %s   End %s   /   %d bot slots'):format(
            item.req,item.ac or '-',item.hp or '-',item.mana or '-',item.endurance or '-',#c.rows)
        D.text(x+46,y+31,note,D.muted,12,w-55)
        D.finish(x,y,w,42)
    end
    I.TextWrapped('%s',g.note)
    I.SetNextItemWidth(176)
    local search=I.InputTextWithHint('##gear_find','Name, class, G1 or slot',ui.find)
    I.SameLine()
    local raid=I.Checkbox('Raid only',ui.raid)
    local gains=ui.gains
    if id~=0 then I.SameLine() gains=I.Checkbox('Upgrades only',gains) end
    if search~=ui.find or raid~=ui.raid or gains~=ui.gains then
        ui.find,ui.raid,ui.gains,ui.page,ui.pick,ui.bot=search,raid,gains,1,nil,nil
    end
    if id==0 then roster(s,cfg,ui) else ranking(s,c,ui) end
end
return M
