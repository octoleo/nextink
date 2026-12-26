local D = require("lib.dates")
local A = require("lib.agenda")
local Faces = require("lib.faces")
local Art = require("lib.calendar_art")
local modes={month=true,week=true,day=true}
local function updateState(ctx,a)
    if a.remember then
        ctx.state.mode=a.cal.mode
        ctx.state.resumeCalendar=true
    end
    a.cal.desk=ctx.widget~=nil
end
local function sender(a)
    return function(c,op,args,cb)
        args.optional=true
        a:fetch(c,op,args,cb)
    end
end
local function setPage(a,ctx,page,focus,notice)
    a.cal.page=page
    a.focus,a.notice=focus,notice
    updateState(ctx,a)
    a:render(ctx)
end
local function renderData(a)
    local c=a.cal
    c.data=a.calCache
    if not c.data then return end
    c.counts=Art.count(c.data.events,c.data.first,c.data.last)
    c.invites=A.invitations(c.data,c.day)
end
local function canSync(c)
    return c.page=="board" or c.page=="updates" or c.page=="invites"
end
local function persist(a,ctx)
    local c=a.cal
    if not a.remember or not c.data or c.data.limited then return end
    local sheet=Faces.project(ctx,c.data,c.snapshot or Faces.read(ctx))
    if sheet then
        sheet.alerts=c.alerts or sheet.alerts
        c.snapshot=sheet
        if not Faces.save(ctx,sheet) or not Faces.publish(ctx,sheet) then
            c.faceProblem="Could not update all widgets."
        else c.faceProblem=nil end
    end
end
return function(Client)
function Client:openCalendar(ctx,mode)
    self:stop()
    self.calendarAccount=nil
    self.room,self.messages,self.draft,self.reaction=nil,{},nil,nil
    local t=ctx.clock:now()
    local day=D.today(t) or D.day(2026,1,1)
    self.view,self.browsing,self.connection="calendar",false,nil
    local nextEvent=mode=="next"
    if nextEvent then mode="day" end
    local page=(mode=="updates" or mode=="settings") and mode or "board"
    self.cal={day=day,mode=modes[mode] and mode or "month",page=page,index=1,
        invites={},counts={},tick=0,nextEvent=nextEvent,book=self.calBook,snapshot=self.remember and Faces.read(ctx)}
    self.focus,self.notice=page=="settings" and "homeToggle" or
        (page=="updates" and "refresh" or self.cal.mode=="week" and "week"..day or
        self.cal.mode=="day" and "day" or "date"..day),nil
    updateState(ctx,self)
    renderData(self)
    if not t.valid then self.notice="Sync the reader clock first." self:render(ctx) return end
    self:syncCalendar(ctx,true)
end

function Client:calendarLater(ctx,wait)
    local c=self.cal
    self:later(ctx,wait or (c.page=="updates" and 60000 or 120000),function(x)
        if self.view~="calendar" or self.cal~=c or self.job then return end
        if canSync(c) then self:syncCalendar(x,false,true) else self:calendarLater(x,60000) end
    end)
end
function Client:syncCalendar(ctx,discover,quiet)
    local cal=self.cal
    if not cal or cal.writing then return end
    if cal.hold and ((ctx.clock:millis()-cal.since)&0x7fffffff)<cal.hold then
        self.notice="Server busy. Retrying later."
        self:render(ctx)
        return
    end
    self:stop()
    cal.loading,cal.problem=true,nil
    cal.tick=cal.tick+1
    if not quiet then self:render(ctx) end
    local send=sender(self)
    local function fail(c,message,r)
        cal.loading,cal.problem=false,message
        if r and (r.retry or r.status==429) then cal.hold,cal.since=(r.retry or 60)*1000,c.clock:millis() else cal.hold=nil end
        self:render(c)
        self:calendarLater(c,cal.hold or (r and r.temporary and 10000 or 60000))
    end
    local function received(c,data,msg,r)
        if not data then return fail(c,msg,r) end
        cal.loading,cal.hold=false,nil
        self.calCache=data
        cal.synced=D.now(c.clock:now())
        if cal.nextEvent and cal.synced then
            cal.nextEvent=nil
            local all
            for _,e in ipairs(data.events) do
                if e.finish>cal.synced and e.part~="DECLINED" then
                    local date=math.max(e.start//1440,cal.synced//1440)
                    if not e.all then
                        cal.day=math.min(date,all or date)
                        all=nil
                        break
                    end
                    all=all or date
                end
            end
            if all then cal.day=all end
        end
        renderData(self)
        if data.limited then cal.problem=data.problem or "Partial results. Select fewer calendars." end
        if self.remember then persist(self,c) end
        if canSync(cal) then self:render(c) end
        self:calendarLater(c)
    end
    local function load(c,book,msg,r)
        if not book then return fail(c,msg,r) end
        self.calBook,cal.book=book,book
        local function fetch(x)
            A.load(x,self.account.base,book,cal.day,send,received)
        end
        if self.remember or cal.page=="updates" then
            send(c,"reminders",{optional=true},function(cc,alerts)
                if alerts.status==429 then return fail(cc,"Retrying after a server limit.",alerts) end
                if not alerts.error then cal.alerts=Faces.alerts(cc,alerts.data) end
                fetch(cc)
            end)
        else fetch(c) end
    end
    if not cal.book or discover or cal.tick%10==0 then
        A.discover(ctx,self.account.base,self.calHidden or ctx.state.hidden,send,load)
    else load(ctx,cal.book) end
end

function Client:calendarGo(ctx,day,mode,focus)
    local c=self.cal
    c.day,c.mode,c.index,c.returnTo=D.clamp(day),mode or c.mode,1,nil
    c.nextEvent=nil
    c.invites=A.invitations(c.data,c.day)
    self.focus=focus or (c.mode=="month" and "date"..c.day or c.mode=="week" and "week"..c.day or "event1")
    c.page,self.notice="board",nil
    updateState(ctx,self)
    if not A.contains(c.data,c.day,ctx.clock:now().offset_minutes) then return self:syncCalendar(ctx,false) end
    self:render(ctx)
    if not self.job then self:calendarLater(ctx) end
end
function Client:calendarTurn(ctx,dir)
    local c=self.cal
    if c.page=="pickDate" then
        c.pick=D.clamp(D.nextMonth(c.pick,dir))
        self.focus="date"..c.pick
        return self:render(ctx)
    end
    if c.page~="board" then return end
    local day=c.mode=="month" and D.nextMonth(c.day,dir) or c.day+dir*(c.mode=="week" and 7 or 1)
    self:calendarGo(ctx,day,c.mode)
end

function Client:calendarExit(ctx)
    self:stop()
    self.cal=nil
    if self.returnHome and ctx.system:is_home() then
        require("lib.home").start(self,ctx)
    elseif self.calOnly then
        self.calendarAccount=true
        self:accountPage(ctx)
    else
        self:showList(ctx,false,true)
    end
end
function Client:calendarBack(ctx)
    local c=self.cal
    if c.writing then return end
    if c.page=="board" then
        if c.mode=="day" and c.previous then
            local v=c.previous
            c.previous=nil
            return self:calendarGo(ctx,c.day,v)
        end
        return self:calendarExit(ctx)
    elseif c.page=="detail" then
        self:stop()
        c.loading=false
        c.current=nil
        setPage(self,ctx,c.returnTo or "board",c.origFocus)
        return self:calendarLater(ctx)
    elseif c.page=="menu" or c.page=="invites" or c.page=="updates" then
        c.index=1
        setPage(self,ctx,"board",c.mode)
        if not self.job then self:calendarLater(ctx) end
    elseif c.page=="filters" or c.page=="settings" or c.page=="sleep" then
        setPage(self,ctx,c.page=="sleep" and "settings" or "menu",c.page=="sleep" and "sleep" or c.page)
    elseif c.page=="preview" then setPage(self,ctx,"sleep","preview")
    else self:formBack(ctx) end
end

local function changeCalendar(a,ctx)
    local c=a.cal
    if not c.book then return end
    local any,hidden=false,{}
    for i,b in ipairs(c.book.calendars) do
        if c.choice[i] then any=true end
        hidden[b.key]=not c.choice[i]
    end
    if not any then a.notice="Select at least one calendar." return a:render(ctx) end
    for i,b in ipairs(c.book.calendars) do b.enabled=c.choice[i] end
    c.book.revision=nil
    a.calHidden=hidden
    local issue
    if a.remember then
        ctx.state.hidden=hidden
        local saved=ctx:save_state()
        if not Faces.erase(ctx) or not saved then issue="Check storage and refresh previews." end
    end
    a.calCache,c.data,c.snapshot,c.invites,c.counts=nil,nil,nil,{},{}
    c.page,c.index="board",1
    a.notice=issue
    a:syncCalendar(ctx,false)
end

function Client:calendarAction(ctx,id)
    local c=self.cal
    if c.writing then return end
    if id=="back" then return self:calendarBack(ctx) end
    if id=="prevDate" or id=="nextDate" then return self:calendarTurn(ctx,id=="nextDate" and 1 or -1) end
    if id=="nextPage" or id=="prevPage" then
        c.index=math.max(1,c.index+(id=="nextPage" and 1 or -1))
        self.focus=({filters="cal1",calendarPick="pickCal1"})[c.page] or "event1"
        return self:render(ctx)
    end
    if c.page=="pickDate" or c.page=="pickTime" or c.page=="form" or c.page=="calendarPick" or
        c.page=="confirm" or c.page=="discard" or c.page=="detail" or c.page=="respond" then
        return self:formAction(ctx,id)
    end
    if id=="homeToggle" or c.page=="sleep" or c.page=="settings" then return self:faceAction(ctx,id) end
    if id=="menu" then return setPage(self,ctx,"menu","filters") end
    if id=="chats" then
        self.cal=nil
        return self:showList(ctx,false,true)
    end
    if id=="account" then
        self.calendarAccount=true
        self.cal=nil
        self:accountPage(ctx)
    elseif id=="refresh" then
        self.notice=nil
        if c.page=="menu" then c.page="board" end
        self:syncCalendar(ctx,true)
    elseif id=="today" then self:calendarGo(ctx,D.today(ctx.clock:now()) or c.day,c.mode)
    elseif modes[id] then c.previous=nil self:calendarGo(ctx,c.day,id)
    elseif id:match("^date%-?%d+") or id:match("^week%-?%d+") then
        c.previous=c.mode
        self:calendarGo(ctx,tonumber(id:sub(5)),"day")
    elseif id:match("^event%d+$") then
        local e=self.frame.entries[tonumber(id:sub(6))]
        if e then
            c.returnTo,c.origFocus,c.current,c.detailPage=c.page,id,e,1
            setPage(self,ctx,"detail",e.part and "respond" or "back")
        end
    elseif id=="invites" or id=="updates" then
        c.index=1
        if id=="updates" then
            c.day=D.today(ctx.clock:now()) or c.day
            c.invites=A.invitations(c.data,c.day)
        end
        setPage(self,ctx,id,"event1")
        if id=="updates" and not A.contains(c.data,c.day,ctx.clock:now().offset_minutes) then
            self:syncCalendar(ctx,true)
        elseif not self.job then self:calendarLater(ctx) end
    elseif id=="settings" then setPage(self,ctx,"settings","sleep")
    elseif id=="filters" then
        if not c.book then
            self.notice=nil
            c.page="board"
            return self:syncCalendar(ctx,true)
        end
        c.choice,c.index={},1
        for i,b in ipairs(c.book.calendars) do c.choice[i]=b.enabled end
        setPage(self,ctx,"filters","cal1")
    elseif id=="apply" then changeCalendar(self,ctx)
    elseif id:match("^cal%d+$") then
        local i=(c.index-1)*7+tonumber(id:sub(4))
        c.choice[i]=not c.choice[i]
        self.notice=nil
        self:render(ctx)
    elseif id=="add" then self:beginEvent(ctx) end
end

-- A directional pad steps across the grid, including whole weeks. Moving
-- beyond the grid returns to the toolbar and actions in normal focus order.
function Client:calendarInput(ctx,ev)
    local c=self.cal
    if c.writing then return true end
    if ev.type=="pointer" and ev.gesture~="tap" then
        self.keys=false
        if ev.gesture=="swipe_down" and canSync(c) then self:calendarAction(ctx,"refresh")
        elseif ev.gesture=="swipe_left" or ev.gesture=="swipe_right" then
            local dir=ev.gesture=="swipe_left" and 1 or -1
            if c.page=="board" or c.page=="pickDate" then self:calendarTurn(ctx,dir)
            elseif self.frame.pageCount then
                c.index=math.min(self.frame.pageCount,math.max(1,c.index+dir))
                self:render(ctx)
            end
        elseif ev.gesture=="swipe_up" and self.frame.pageCount then
            c.index=math.min(self.frame.pageCount,c.index+1)
            self:render(ctx)
        end
        return true
    end
    if ev.type~="key" then return false end
    local key=ev.key
    local focus=self.focus or ""
    if key=="back" or key=="ok" then return false end
    if c.page=="pickTime" and ctx.input.keys.ok then
        local h,m=tonumber(focus:match("^hour(%d+)$")),tonumber(focus:match("^minute(%d+)$"))
        local delta=({left=-1,right=1,up=-6,down=6})[key]
        if delta and (h or m) then
            local n=(h or 24+m//5)+delta
            self.focus=n<0 and "back" or n>=36 and "applyTime" or n<24 and "hour"..n or "minute"..((n-24)*5)
            self.keys=true
            self:render(ctx)
            return true
        end
    end
    local grid=self.frame.gridFirst
    local delta=({left=-1,right=1,up=-7,down=7})[key]
    if grid and delta and ctx.input.keys.ok and focus:match("^date%-?%d+$") then
        local nextDate=tonumber(focus:sub(5))+delta
        if nextDate>=grid and nextDate<self.frame.gridLast then self.focus="date"..nextDate
        elseif key=="up" then self.focus="prevDate"
        elseif key=="down" then self.focus=c.page=="pickDate" and "back" or "today"
        else return self:calendarTurn(ctx,delta) or true end
        self.keys=true
        self:render(ctx)
        return true
    end
    if key=="left" or key=="right" or (delta and not ctx.input.keys.ok) then
        local dir=(key=="left" or key=="up") and -1 or 1
        if c.page=="board" or c.page=="pickDate" then self:calendarTurn(ctx,dir)
        elseif self.frame.pageCount then
            c.index=math.max(1,math.min(self.frame.pageCount,c.index+dir))
            self:render(ctx)
        end
        return true
    end
    return false
end
end
