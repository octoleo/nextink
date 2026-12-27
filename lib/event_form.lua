local D=require("lib.dates")
local I=require("lib.ical")
local DAV=require("lib.caldav")
local Writer=require("lib.ical_write")
local function open(a,ctx,page,focus,message)
    a.cal.page,a.focus,a.notice=page,focus,message
    a:render(ctx)
end
local function writable(book)
    local list={}
    for _,v in ipairs(book and book.calendars or {}) do
        if v.enabled and v.create then list[#list+1]=v end
    end
    return list
end
local function dates(d)
    return d.start//1440,(d.finish-(d.all and 1 or 0))//1440
end
local function keyboard(a,ctx,field)
    local c=a.cal
    local d=c.draft
    local title=({title="Event title",location="Location",notes="Notes"})[field]
    if #d[field]>256 then
        a.notice="Long field. Edit it in Nextcloud."
        a:render(ctx)
        return
    end
    local _,err=ctx.input:text({title=title,text=d[field],max_bytes=256},function(cc,value)
        if value and a.cal==c then
            value=value:gsub("[%z\r]","")
            if field~="notes" then value=value:gsub("\n"," ") end
            if d[field]~=value then d[field],d.unsaved=value,true end
            a.notice=nil
            a.focus="saveEvent"
            a:render(cc)
        end
    end)
    if err then a.notice="Keyboard unavailable." a:render(ctx) end
end
local function validate(d)
    if not d.title:find("%S") then return "Enter a title." end
    if not d.calendar then return "Choose a calendar." end
    if d.finish<=d.start then return "End must come after start." end
    if d.finish-d.start>366*1440 then return "Choose dates within a year." end
end
local function timed(d,start,value)
    if start then
        local length=d.finish-d.start
        d.start,d.finish=value,value+length
    else d.finish=value end
    d.unsaved=true
end
local function failed(a,ctx,reason,stale)
    local c=a.cal
    c.writing=false
    if stale then
        c.pending=nil
        require("lib.cache").drop(a,ctx,"month")
        c.requireSync=true
        if c.data then c.data.tags=nil end
    end
    local screen=c.draft and "form" or "detail"
    open(a,ctx,screen,stale and "refreshEvent" or "back",reason)
end
local function saved(a,ctx,notice,day)
    local c=a.cal
    c.writing,c.requireSync=false,nil
    c.draft,c.pending,c.current,c.previous=nil,nil,nil,nil
    c.page,c.mode,c.day,c.index="board","day",D.clamp(day),1
    require("lib.cache").drop(a,ctx,"month")
    c.data,c.counts,c.invites,a.calCache=nil,{},{},nil
    a.focus,a.notice="event1",notice
    if a.remember then ctx.state.mode="day" end
    a:syncCalendar(ctx,false)
end
local function httpProblem(a,c,r)
    if r.status==412 or r.status==409 or r.status==404 then
        failed(a,c,"Event changed. Refresh first.",true)
    elseif r.status==403 or r.status==401 then failed(a,c,"No permission to change this event.")
    elseif r.status==429 then failed(a,c,"Server busy. Try later.")
    elseif not r.notStarted and (not r.status or r.status>=500 or r.status<300) then
        failed(a,c,"Unconfirmed. Refresh before retrying.",true)
    else failed(a,c,"Not saved. Check your calendar.") end
end
local function write(a,ctx)
    local c=a.cal
    local d=c.pending
    if not d or c.writing or c.requireSync then return end
    a:stop()
    c.loading,c.writing=false,true
    a:render(ctx)
    local function commit(x,args)
        a:fetch(x,"davSave",args,function(cc,r)
            if r.error then return httpProblem(a,cc,r) end
            local message=d.delete and "Event removed." or d.part and "Response saved." or "Event saved."
            saved(a,cc,message,(d.start or c.current.start)//1440)
        end)
    end
    local e=c.current
    if not e then
        if not d.calendar.create then return failed(a,ctx,"This calendar is read only.") end
        d.uid=d.uid or (ctx.hex:encode(ctx.random:bytes(16)).."@nextink")
        return commit(ctx,{path=d.calendar.path..d.uid..".ics",method="PUT",create=true,
            body=Writer.create(d.uid,d,ctx.clock:now())})
    end
    if (d.delete and not e.calendar.delete) or (not d.delete and not e.calendar.edit) then
        return failed(a,ctx,"This calendar is read only.")
    end
    -- Re-fetch the unexpanded original and verify its revision twice. A
    -- concurrent phone edit at either stage must not be overwritten.
    a:fetch(ctx,"davOriginal",{method="GET",path=e.path,optional=true},function(cc,r)
        if r.error then return failed(a,cc,"Could not load original. Try again.") end
        local tag=DAV.tag(r.headers.etag)
        if not tag or not e.tag or tag~=e.tag then return failed(a,cc,"Event changed. Refresh first.",true) end
        if e.calendar~=nil and d.part and (not e.attendee or e.external) then
            return failed(a,cc,"Reply to this event in Nextcloud.")
        end
        local ok,method,body=pcall(Writer.change,r.data,e,d,cc.clock:now())
        if not ok or not method then return failed(a,cc,"Edit this event in Nextcloud.") end
        commit(cc,{path=e.path,method=method,tag=tag,body=body})
    end)
end
return function(Client)
function Client:beginEvent(ctx,edit)
    local c=self.cal
    self:stop()
    c.loading,c.requireSync=false,nil
    local e=edit and c.current
    if e then
        c.draft={title=e.title,location=e.location,notes=e.notes,calendar=e.calendar,
            start=e.start,finish=e.finish,all=e.all}
    else
        c.current=nil
        local t=D.now(ctx.clock:now())
        if not t then self.notice="Sync your reader clock." self:render(ctx) return end
        local nextHour=t//1440==c.day and (t//60%24+1) or 9
        local start=c.day*1440+nextHour*60
        c.writable=writable(c.book)
        c.draft={title="",location="",notes="",calendar=c.writable[1],start=start,finish=start+60,all=false}
    end
    open(self,ctx,"form","title")
end

function Client:formBack(ctx)
    local c=self.cal
    if c.writing then return end
    if c.page=="form" and c.draft.unsaved then return open(self,ctx,"discard","back") end
    if c.page=="form" then
        c.draft=nil
        open(self,ctx,c.current and "detail" or "board",c.current and "editEvent" or "add")
        return self:calendarLater(ctx)
    elseif c.page=="confirm" and not c.draft then
        c.pending=nil
        open(self,ctx,"detail","back")
    elseif c.page=="respond" then open(self,ctx,"detail","respond")
    else
        c.pending=nil
        open(self,ctx,"form",c.field or "title")
    end
end
function Client:formAction(ctx,id)
    local c=self.cal
    local d=c.draft
    if c.page=="confirm" and id=="confirmWrite" then return write(self,ctx) end
    if id=="refreshEvent" then
        c.current,c.draft,c.pending,c.requireSync=nil,nil,nil,nil
        c.page,c.index="board",1
        self.notice=nil
        return self:syncCalendar(ctx,true)
    elseif id=="discardChanges" then
        c.draft.unsaved=nil
        c.page="form"
        return self:formBack(ctx)
    elseif id=="editEvent" then return self:beginEvent(ctx,true)
    elseif id=="deleteEvent" then
        c.pending={delete=true}
        return open(self,ctx,"confirm","back")
    elseif id=="respond" then return open(self,ctx,"respond","acceptInvite")
    elseif id=="notesNext" or id=="notesPrev" then
        c.detailPage=math.max(1,c.detailPage+(id=="notesNext" and 1 or -1))
        return self:render(ctx)
    elseif c.page=="respond" then
        local part=({acceptInvite="ACCEPTED",maybeInvite="TENTATIVE",declineInvite="DECLINED"})[id]
        if part then c.pending={part=part} return open(self,ctx,"confirm","back") end
    elseif c.page=="form" then
        c.field=id
        if id=="saveEvent" then
            local issue=validate(d)
            if issue then self.notice=issue return self:render(ctx) end
            c.pending=d
            return write(self,ctx)
        elseif id=="title" or id=="notes" or id=="location" then return keyboard(self,ctx,id)
        elseif id=="chooseCalendar" then
            c.index=1
            return open(self,ctx,"calendarPick","pickCal1")
        elseif id=="allDay" then
            local first,last=dates(d)
            d.all=not d.all
            if d.all then
                d.hours={d.start%1440,d.finish%1440,midnight=d.finish%1440==0}
                d.start,d.finish=first*1440,((d.finish-1)//1440+1)*1440
            else
                d.start=first*1440+(d.hours and d.hours[1] or 540)
                d.finish=math.max(d.start+1,last*1440+(d.hours and (d.hours.midnight and 1440 or d.hours[2]) or 600))
            end
            d.unsaved=true
        elseif id=="startDate" or id=="endDate" then
            local first,last=dates(d)
            c.pick=id=="startDate" and first or last
            return open(self,ctx,"pickDate","date"..c.pick)
        elseif id=="startTime" or id=="endTime" then
            c.minute=(id=="startTime" and d.start or d.finish)%1440
            return open(self,ctx,"pickTime","hour"..(c.minute//60))
        end
    elseif c.page=="calendarPick" and id:match("^pickCal%d+$") then
        d.calendar=c.writable[(c.index-1)*7+tonumber(id:sub(8))]
        d.unsaved=true
        return open(self,ctx,"form","chooseCalendar")
    elseif c.page=="pickDate" and (id=="today" or id:match("^date%-?%d+$")) then
        local day=id=="today" and D.today(ctx.clock:now()) or tonumber(id:sub(5))
        local start=c.field=="startDate"
        local minute=start and d.start%1440 or d.all and 1440 or d.finish%1440
        timed(d,start,day*1440+minute)
        return open(self,ctx,"form",c.field)
    elseif c.page=="pickTime" then
        if id:match("^hour%d+$") then
            c.minute=tonumber(id:sub(5))*60+c.minute%60
            if self.keys then self.focus="minute"..(c.minute%60//5*5) end
        elseif id:match("^minute%d+$") then
            c.minute=c.minute//60*60+tonumber(id:sub(7))
            if self.keys then self.focus="applyTime" end
        elseif id=="minutePlus" then c.minute=(c.minute+1)%1440
        elseif id=="minuteMinus" then c.minute=(c.minute+1439)%1440
        elseif id=="applyTime" then
            local first,last=dates(d)
            local start=c.field=="startTime"
            timed(d,start,(start and first or last)*1440+c.minute)
            return open(self,ctx,"form",c.field)
        end
    end
    self.notice=nil
    self:render(ctx)
end
end
