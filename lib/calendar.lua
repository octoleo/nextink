local D = require("lib.dates")
local A = require("lib.agenda")
local Faces = require("lib.faces")
local Cache = require("lib.dav_cache")
local Art = require("lib.calendar_art")
local modes={month=true,week=true,day=true}
local function updateState(ctx,a)
    if a.remember then
        ctx.state.mode=a.cal.mode
        ctx.state.resumeCalendar=true
    end
    a.cal.desk=ctx.widget~=nil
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
local function elapsed(ctx,since)
    return (ctx.clock:millis()-since)&0x7fffffff
end
local function remaining(ctx,hold)
    return hold and math.max(0,hold.wait-elapsed(ctx,hold.since)) or 0
end
local function persist(a,ctx,cal)
    local data,account=cal.data,a.account
    if not a.remember or not data or data.limited then return end
    if a.saveTimer then a.saveTimer:cancel() end
    a.saveTimer=ctx:after(20,function(c)
        a.saveTimer=nil
        if not a.remember or a.account~=account or cal.data~=data then return end
        c.budget:extend()
        local old=cal.snapshot
        local sheet=data.reused and Faces.reuse(c,old,data.revision,data.discovered) or Faces.project(c,data,old)
        if sheet then
            sheet.alerts=cal.alerts or sheet.alerts
            cal.snapshot=sheet
            cal.faceProblem=nil
            if not Faces.store(c,sheet,old) then
                sheet.saved=0
                cal.faceProblem="Could not save the preview."
            end
            Faces.schedule(a,c,sheet,cal)
        end
    end)
end
local function reminders(a,ctx,cal,send)
    if not a.remember and cal.page~="updates" then return end
    if remaining(ctx,a.alertHold)>0 or (cal.page~="updates" and cal.notified and
        elapsed(ctx,cal.notified)<55000) then return end
    -- This optional feed must never block a usable calendar or erase it.
    send(ctx,"reminders",{},function(c,r)
        if a.cal~=cal then return end
        if r.error then
            local pause=r.retry or (r.status==404 and 900 or 60)
            a.alertHold={since=c.clock:millis(),wait=pause*1000}
            return
        end
        a.alertHold=nil
        cal.notified=c.clock:millis()
        local alerts=Faces.alerts(c,r.data)
        if not alerts then return end
        local before=cal.alerts or cal.snapshot and cal.snapshot.alerts or {}
        cal.alerts=alerts
        if Faces.sameAlerts(before,alerts) then return end
        persist(a,c,cal)
        if cal.page=="updates" then a:render(c) end
    end)
end

return function(Client)
function Client:openCalendar(ctx,mode)
    if mode=="tasks" then return require("lib.sections").open(self,ctx,"tasks",self.returnHome and "home" or "calendar") end
    self.panel=nil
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
        invites={},counts={},nextEvent=nextEvent,book=self.calBook,snapshot=self.remember and Faces.read(ctx)}
    self.focus,self.notice=page=="settings" and "homeToggle" or
        (page=="updates" and "refresh" or self.cal.mode=="week" and "week"..day or
        self.cal.mode=="day" and "day" or "date"..day),nil
    updateState(ctx,self)
    local localMonth=t.valid and Cache.get(self,ctx,"month")
    if localMonth then
        self.calCache=localMonth.data
        self.cal.book=self.cal.book or localMonth.book
        self.cal.asOf=localMonth.at
    elseif not A.contains(self.calCache,day,t.offset_minutes) then self.calCache=nil end
    renderData(self)
    local cached=Faces.present(self.cal.snapshot,t)
    if not self.cal.data and cached then
        self.cal.counts=cached.counts
        self.cal.asOf=cached.minute
    end
    if not t.valid then self.notice="Sync the reader clock first." self:render(ctx) return end
    self:syncCalendar(ctx,true)
end

function Client:calendarLater(ctx,wait)
    local cal=self.cal
    -- Moving between views must not replace a short recovery timer
    -- with the normal two-minute interval.
    if not wait and cal.retry then wait=math.max(1,remaining(ctx,cal.retry)) end
    self:later(ctx,wait or (cal.page=="updates" and 60000 or 120000),function(c)
        if self.view~="calendar" or self.cal~=cal then return end
        if self.job or self.calParse or not canSync(cal) then return self:calendarLater(c,15000) end
        self:syncCalendar(c,true,true)
    end)
end

function Client:calendarReconnect(ctx,resuming)
    local cal=self.cal
    if not cal or cal.writing or self.job or self.calParse or remaining(ctx,self.calHold)>0 then return true end
    if not canSync(cal) then return false end
    if cal.failed and not resuming then return true end
    self:syncCalendar(ctx,true,true)
    return true
end

function Client:syncCalendar(ctx,check,quiet)
    local cal=self.cal
    if not cal or cal.writing then return end
    local clock=ctx.clock:now()
    local first=D.window(cal.day)
    if cal.loading and (self.job or self.calParse) and first==cal.requestFirst and clock.offset_minutes==cal.requestOffset then
        -- A second tap or swipe joins the existing load. Cancelling it can
        -- leave the firmware's sole HTTP slot busy for several seconds.
        if not quiet then self:render(ctx) end
        return
    end
    local pause=remaining(ctx,self.calHold)
    if pause>0 then
        cal.problem="Server busy. Retrying later."
        self:calendarLater(ctx,pause)
        if not quiet then self:render(ctx) end
        return
    end
    self:stop()
    self.calHold=nil
    cal.requestFirst,cal.requestOffset=first,clock.offset_minutes
    cal.loading,cal.problem=true,nil
    cal.waking=not ctx.device:radios().wifi_connected
    if not quiet then
        if not cal.data or not cal.synced or not A.contains(cal.data,cal.day,clock.offset_minutes) then
            self:render(ctx)
        else
            -- Avoid two slow e-ink refreshes when a warm check takes less
            -- than one display frame.
            self.calFeedback=ctx:after(600,function(c)
                self.calFeedback=nil
                if self.cal==cal and cal.loading and canSync(cal) then self:render(c) end
            end)
        end
    end
    local send=self:calendarSender(ctx)
    local function finish()
        cal.loading=false
        if self.calFeedback then self.calFeedback:cancel() self.calFeedback=nil end
    end
    local function fail(c,message,r)
        finish()
        if r and (r.status==401 or r.status==403 or r.noAccess) then
            require("lib.cache").drop(self,c,"month")
            cal.data,cal.book,cal.asOf,cal.invites,cal.counts=nil,r.noAccess and cal.book or nil,nil,{},{}
            cal.snapshot,self.calBook=nil,nil
            if self.tileTimer then self.tileTimer:cancel() self.tileTimer=nil end
            if self.saveTimer then self.saveTimer:cancel() self.saveTimer=nil end
            Faces.erase(c)
        end
        cal.problem=message
        cal.failed=math.min(6,(cal.failed or 0)+1)
        local delay=60000
        if r and (r.retry or r.status==429) then
            delay=(r.retry or 60)*1000
            self.calHold={wait=delay,since=c.clock:millis()}
        elseif r and r.temporary then
            delay=math.min(60000,2000*(1<<(cal.failed-1)))
        end
        cal.retry={since=c.clock:millis(),wait=delay}
        if canSync(cal) then self:render(c) end
        self:calendarLater(c,delay)
    end
    local function received(c,data,msg,r)
        if not data then return fail(c,msg,r) end
        finish()
        cal.failed,cal.retry=nil,nil
        Cache.save(self,c,"month",data,cal.book)
        self.calCache=data
        cal.asOf=nil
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
        if canSync(cal) then self:render(c) end
        self:calendarLater(c)
        persist(self,c,cal)
        reminders(self,c,cal,send)
    end
    local function load(c,book,msg,r)
        if not book then return fail(c,msg,r) end
        cal.waking=false
        self.calBook,cal.book=book,book
        if cal.page=="filters" then
            -- A rename or new share can reorder the list mid-selection.
            for _,b in ipairs(book.calendars) do
                if cal.choice[b.key]==nil then cal.choice[b.key]=b.enabled end
            end
            self:render(c)
        end
        A.load(c,self.account.base,book,cal.day,send,received,
            {previous=check and cal.data,defer=self:calendarBatch()})
    end
    if check or not cal.book or cal.book.cached then
        A.directory(ctx,self.account,self.calHidden or ctx.state.hidden,cal.book,self.remember,send,load)
    else load(ctx,cal.book) end
end

function Client:calendarGo(ctx,day,mode,focus)
    local c=self.cal
    c.day,c.mode,c.index,c.returnTo=D.clamp(day),mode or c.mode,1,nil
    c.nextEvent=nil
    local t=ctx.clock:now()
    if c.loading and c.requestFirst~=D.window(c.day) then self:stop() end
    if not A.contains(c.data,c.day,t.offset_minutes) and D.today(t) and D.window(c.day)==D.window(D.today(t)) then
        local item=Cache.get(self,ctx,"month")
        if item then
            self.calCache=item.data
            c.book,c.asOf,c.problem,c.synced=c.book or item.book,item.at,nil,nil
            renderData(self)
        end
    end
    c.invites=A.invitations(c.data,c.day)
    self.focus=focus or (c.mode=="month" and "date"..c.day or c.mode=="week" and "week"..c.day or "event1")
    c.page,self.notice="board",nil
    updateState(ctx,self)
    if not A.contains(c.data,c.day,t.offset_minutes) then
        c.asOf,c.synced=nil,nil
        return self:syncCalendar(ctx,false)
    end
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
    for _,b in ipairs(c.book.calendars) do
        if c.choice[b.key] then any=true end
        hidden[b.key]=not c.choice[b.key]
    end
    if not any then a.notice="Select at least one calendar." return a:render(ctx) end
    a:stop()
    if a.saveTimer then a.saveTimer:cancel() a.saveTimer=nil end
    if a.tileTimer then a.tileTimer:cancel() a.tileTimer=nil end
    a.published=nil
    for _,b in ipairs(c.book.calendars) do b.enabled=c.choice[b.key] end
    c.book.revision,c.book.tags=nil,nil
    a.calHidden=hidden
    c.alerts,c.notified=nil,nil
    local issue
    if a.remember then
        ctx.state.hidden=hidden
        local saved=ctx:save_state()
        if not Faces.erase(ctx) or not saved then issue="Check storage and refresh previews." end
    end
    require("lib.cache").drop(a,ctx,"month")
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
        for _,b in ipairs(c.book.calendars) do c.choice[b.key]=b.enabled end
        setPage(self,ctx,"filters","cal1")
    elseif id=="apply" then changeCalendar(self,ctx)
    elseif id:match("^cal%d+$") then
        local i=(c.index-1)*7+tonumber(id:sub(4))
        local key=c.book.calendars[i].key
        c.choice[key]=not c.choice[key]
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
