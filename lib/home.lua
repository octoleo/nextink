-- An explicitly chosen system home is an active foreground session.
-- It can sync without opening the full app. Only a privacy-filtered
-- projection can be drawn here, even when the reader is PIN protected.
local Session=require("lib.session")
local D=require("lib.dates")
local Faces=require("lib.faces")
local Live=require("lib.live")
local Home={}
local panels={"updates","day","week","month","tasks"}
local titles={"Updates","Day","Week","Month","Tasks"}
local function panel(id)
    for _,v in ipairs(panels) do if v==id then return v end end
    return "updates"
end
function Home.start(a,ctx)
    a:stop()
    a:forgetContent()
    local active=ctx.system:is_home()
    a.homeTarget=nil
    a.returnHome=active
    a.account=active and Session.restore(ctx) or nil
    a.home={sheet=a.account and Faces.read(ctx) or nil,mode=panel(ctx.state.homeView),active=active}
    if a.account and (ctx.state.tasksOn or a.home.mode=="tasks") then
        a.home.tasks=require("lib.task_faces").read(ctx,a.account)
    end
    a.view,a.focus,a.notice="home","openApp",nil
    if a.account then a:wakeWifi(ctx) end
    a:render(ctx)
    Home.refresh(a,ctx)
end
function Home.refresh(a,ctx,disconnected)
    local h=a.home
    if not h or a.job or a.calParse or a.view~="home" or not a.account then return end
    if h.hold and ((ctx.clock:millis()-h.since)&0x7fffffff)<h.hold then return end
    if disconnected and h.stale and a.wake then return end
    if a.wake then a.wake:cancel() a.wake=nil end
    local skip=h.alertWait and ((ctx.clock:millis()-h.alertSince)&0x7fffffff)<h.alertWait
    local function show(c,sheet)
        h.stale,h.sheet=false,sheet
        a:render(c)
        Faces.schedule(a,c,sheet,h)
    end
    local send=a:calendarSender(ctx)
    if h.mode=="tasks" then
        ctx.state.tasksOn=true
        return require("lib.task_faces").live(ctx,a.account,h.book,h.tasks,send,a:calendarBatch(),function(c,sheet,book,r,discard)
            if discard then h.tasks=nil end
            h.tasks,h.book,h.stale=sheet or h.tasks,book or h.book,not sheet
            if sheet then h.failures=nil else h.failures=math.min(5,(h.failures or 0)+1) end
            local hold=r and (r.retry or r.status==429 and 60)
            h.hold,h.since=hold and hold*1000,c.clock:millis()
            local wait=h.hold or (h.failures and math.min(60000,5000*(1<<(h.failures-1))) or 60000)
            a:render(c)
            a:later(c,wait,function(x) Home.refresh(a,x) end)
        end)
    end
    Live.sync(ctx,a.account,send,h.sheet,h.book,function(c,sheet,book,pause,alerts,discard)
        if discard then
            h.sheet=nil
            if a.tileTimer then a.tileTimer:cancel() a.tileTimer=nil end
        end
        h.book,h.stale=book,not sheet
        h.hold,h.since=pause and pause*1000,c.clock:millis()
        if alerts then
            h.alertWait=alerts.error and (alerts.retry or (alerts.status==404 and 900 or 60))*1000 or nil
            h.alertSince=h.since
        end
        if sheet then
            if h.sheet~=sheet then show(c,sheet) end
            h.failures=nil
        else
            h.failures=math.min(5,(h.failures or 0)+1)
            a:render(c)
        end
        local wait=h.hold or (h.failures and math.min(60000,5000*(1<<(h.failures-1))) or 60000)
        local function again(cc)
            a:later(cc,wait,function(x) Home.refresh(a,x) end)
        end
        if sheet and c.state.tasksOn and not c.state.noWidgets and c.widget and not pause
            and not (h.taskWait and ((c.clock:millis()-h.taskSince)&0x7fffffff)<h.taskWait) then
            -- Share the calendar directory. A task error never blanks Home.
            require("lib.task_faces").live(c,a.account,book,h.tasks,send,a:calendarBatch(),function(x,t,_,reply,discard)
                if discard then h.tasks=nil end
                h.tasks=t or h.tasks
                h.taskSince=x.clock:millis()
                h.taskWait=reply and (reply.retry or 60)*1000
                again(x)
            end,true)
        else again(c) end
    end,show,skip,a:calendarBatch())
end
function Home.action(a,ctx,id)
    if id=="shelf" or id=="apps" or id=="menu" then
        if ctx.system:can_open(id) then ctx.system:open(id) end
    elseif id=="homeToggle" then
        if ctx.system:is_home() then
            ctx.system:clear_home()
            a:stop()
            a:forgetContent()
            a.account,a.home.active,a.returnHome=nil,false,false
            a.home.sheet,a.home.book,a.home.tasks=nil,nil,nil
            a:render(ctx)
        else
            a.homeTarget="settings"
            Home.enter(a,ctx)
        end
    elseif id=="homeRefresh" then
        if not a.account then return Home.enter(a,ctx) end
        Home.refresh(a,ctx)
    elseif id:sub(1,5)=="tile_" then
        local h=a.home
        local prior=h.mode
        h.mode=panel(id:sub(6))
        ctx.state.homeView=h.mode
        a.focus="tile_"..h.mode
        if (prior=="tasks")~=(h.mode=="tasks") and a.account then
            if not h.hold or ((ctx.clock:millis()-h.since)&0x7fffffff)>=h.hold then
                a:stop()
                h.stale,h.failures=nil,nil
                Home.refresh(a,ctx)
            end
        end
        a:render(ctx)
    else
        a.homeTarget=id=="openApp" and "chats" or panel(a.home.mode)
        Home.enter(a,ctx)
    end
end
function Home.enter(a,ctx)
    a:stop()
    a:forgetContent()
    a.home,a.account=nil,nil
    if not require("lib.guard").load(a,ctx) then a:startSession(ctx) end
end
function Home.turn(a,ctx,dir)
    local mode=panel(a.home.mode)
    for i,v in ipairs(panels) do
        if v==mode then return Home.action(a,ctx,"tile_"..panels[(i-1+dir)%#panels+1]) end
    end
end

local function schedule(s,sheet,mode,day,t)
    local p,x,w=s.p,s.x,s.inner
    local y=p(147)
    if mode=="month" then
        require("lib.calendar_art").grid(s,day,day,sheet.counts,y,p(337),false)
    elseif mode=="week" then
        local monday=D.week(day)
        for i=0,6 do
            local d=monday+i
            local _,_,num=D.parts(d)
            local v=D.events(sheet.events,d)
            local e=v[1]
            if d==day then s:rect(x,y+p(4),p(91),p(39),p(7),true) end
            s:text(D.weekdays[i+1].." "..num,x,y,p(91),p(47),"small",true,"center",d==day and 0 or 15)
            local label=e and D.when(e,d,s.now).."  "..e.title or "–"
            s:text(label,x+p(106),y,w-p(#v>1 and 159 or 110),p(47),"small",e~=nil)
            if #v>1 then s:text("+"..(#v-1),x+w-p(50),y,p(50),p(47),"small",true,"right") end
            y=y+p(47)
            s:rule(y)
        end
    else
        local list=D.events(sheet.events,day)
        if #list==0 then s:center("No events today",p(261),p(98),"chat",true) end
        local start=1
        while start<#list-3 and list[start].finish<=t do start=start+1 end
        for i=start,math.min(#list,start+3) do
            local e=list[i]
            local current=not e.all and e.start<=t and e.finish>t
            s:text(D.when(e,day,s.now)..(current and "  ·  Now" or ""),x,y+p(2),w,p(34),"small",current)
            s:text(e.title,x,y+p(32),w,p(45),"body",true)
            y=y+p(82)
            s:rule(y)
        end
    end
end

local function updates(s,a,sheet,selected)
    local entries=sheet and sheet.stream or {}
    local p,x,w=s.p,s.x,s.inner
    local y=p(150)
    s:rect(x,y,w,p(150),p(14),true)
    if selected then s:rect(x+p(6),y+p(6),w-p(12),p(138),p(10),false,0,p(3)) end
    local first=entries[1]
    s:text(first and first.label or "Calendar updates",x+p(20),y+p(13),w-p(40),p(38),"meta",true,nil,0)
    if first then s:text(first.time,x+w-p(212),y+p(13),p(192),p(38),"meta",false,"right",0) end
    local text=first and first.title or (sheet and "You’re up to date" or a.account and "Checking calendar…" or "Open Nextink to connect")
    s:text(text,x+p(20),y+p(54),w-p(40),p(80),"chat",true,nil,0,true)
    y=p(315)
    for i=2,3 do
        local row=entries[i]
        if row then
            s:text(row.label.."  ·  "..row.time,x,y,w,p(32),"small")
            s:text(row.title,x,y+p(30),w,p(41),"body",true)
            s:rule(y+p(78))
        end
        y=y+p(84)
    end
end
function Home.draw(s,a)
    local h=a.home
    local p,x,w=s.p,s.x,s.inner
    local sheet=Faces.present(h.sheet,s.now)
    local mode=panel(h.mode)
    s:header("Nextink","menu")
    local day=D.today(s.now)
    local date=day and (mode=="month" and D.monthLabel(day) or mode=="week" and D.weekLabel(day) or D.label(day,true))
    s:text(date or "Check clock",x,p(85),w-p(130),p(50),"meta",true)
    s:button("homeRefresh","Refresh",x+w-p(123),p(88),p(123),p(46),false,"small")
    local selected=s:hit("enterCalendar",x,p(144),w,p(340))
    if mode=="tasks" then
        sheet=h.tasks
        if sheet and sheet.day~=day then sheet=nil end
        require("lib.task_faces").draw(s,sheet,p(148),p(332),3,h.stale or not a.account)
        if selected then s:rect(x-p(7),p(141),w+p(14),p(345),p(9),false,15,p(3)) end
    elseif not sheet or mode=="updates" then updates(s,a,sheet,selected)
    else
        schedule(s,sheet,mode,day,D.now(s.now))
        if selected then s:rect(x-p(7),p(141),w+p(14),p(345),p(9),false,15,p(3)) end
    end
    local xx=x
    for i,name in ipairs(panels) do
        local width=({p(102),p(64),p(75),p(86),w-p(351)})[i]
        s:button("tile_"..name,titles[i],xx,p(496),width,p(59),name==mode,"small")
        xx=xx+width+p(6)
    end
    local span=(w-p(20))//3
    local status
    if sheet and sheet.crowded and not h.stale then status="Showing a selection. Open Calendar for all."
    elseif sheet then
        status=(h.stale and "Offline  ·  Last sync " or "Last sync ")..(day==sheet.day and "" or D.label(sheet.day).."  ")..D.time(sheet.minute,s.now)
    elseif not h.active then status="Previous home restored."
    elseif h.stale then status="Offline. Retrying automatically."
    elseif a.account then status="Checking Nextcloud…"
    else status="Stay signed in for live updates." end
    local item=sheet and sheet.stream and sheet.stream[1]
    if not h.stale and mode~="updates" and item and
        (item.label=="Reminder" or item.label=="Invitation" or item.label:find("^In ")) then
        s:button("tile_alert",item.label.."  ·  "..item.title,x,p(564),w,p(48),true,"small")
    else s:center(status,p(562),p(49),"small") end
    local yy=s.h-p(174)
    s:button("shelf","Shelf",x,yy,span,p(60),false,"meta")
    s:button("apps","Apps",x+span+p(10),yy,span,p(60),false,"meta")
    s:button("openApp","Nextink",x+w-span,yy,span,p(60),true,"meta")
    s:button("homeToggle",h.active and "Clear system home screen" or "Set as system home screen",x,s.h-p(90),w,p(61),false,"meta")
end
return Home
