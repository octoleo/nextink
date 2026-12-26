local D=require("lib.dates")
local Art=require("lib.calendar_art")
local I=require("lib.ical")
local V={}
local function field(s,id,x,y,w,label,value)
    local p=s.p
    local selected=s:hit(id,x,y,w,p(79))
    s:rect(x,y,w,p(79),p(9),selected)
    local color=selected and 0 or 15
    s:text(label,x+p(12),y+p(5),w-p(24),p(30),"small",false,nil,color)
    s:text(value,x+p(12),y+p(32),w-p(24),p(42),"meta",true,nil,color)
end
local function form(s,a,c)
    local p,x,w,d=s.p,s.x,s.inner,c.draft
    s:header(c.current and (c.current.recurrence and "Edit occurrence" or "Edit event") or "New event",nil,true)
    field(s,"title",x,p(90),w,"Title",d.title~="" and d.title or "Enter an event title")
    if not c.current and #c.writable>1 then
        s:button("chooseCalendar",d.calendar.name,x,p(181),w,p(56),false,"meta")
    else s:text(d.calendar.name,x,p(175),w,p(58),"meta",true) end
    s:check("allDay","All day",p(241),d.all)
    local col=d.all and w or w-p(157)
    for i=1,2 do
        local start=i==1
        local value=start and d.start or d.finish-(d.all and 1 or 0)
        local y=p(308+(i-1)*90)
        field(s,start and "startDate" or "endDate",x,y,col,start and "Starts" or (d.all and "Through" or "Ends"),D.label(value//1440,true))
        if not d.all then
            field(s,start and "startTime" or "endTime",x+col+p(12),y,p(145),"Time",D.time(value,s.now))
        end
    end
    field(s,"location",x,p(489),w,"Location",d.location~="" and d.location or "Add location")
    field(s,"notes",x,p(579),w,"Notes",d.notes~="" and d.notes or "Add notes")
    s:center(a.notice or (d.all and "Dates include the last day" or "Reader time  ·  "..D.offset(s.now.offset_minutes)),p(662),p(49),"small",a.notice~=nil)
    s:button(c.requireSync and "refreshEvent" or "saveEvent",c.requireSync and "Refresh calendar" or "Save event",x,s.h-p(83),w,p(63),true)
end
local function timePicker(s,c)
    local p,x,w=s.p,s.x,s.inner
    s:header(c.field=="startTime" and "Start time" or "End time",nil,true)
    s:center(D.time(c.minute,s.now),p(88),p(67),"brand",true)
    s:text("Hour  ·  24-hour clock",x,p(161),w,p(36),"small",true)
    local step=(w+p(5))//6
    for hour=0,23 do
        s:button("hour"..hour,string.format("%02d",hour),x+step*(hour%6),p(203+hour//6*60),step-p(5),p(53),hour==c.minute//60,"meta")
    end
    s:text("Minute",x,p(445),w,p(37),"small",true)
    for j=0,11 do
        s:button("minute"..j*5,string.format("%02d",j*5),x+step*(j%6),p(490+j//6*60),step-p(5),p(53),j*5==c.minute%60,"meta")
    end
    s:button("minuteMinus","− 1 min",x,p(622),(w-p(14))//2,p(55),false,"meta")
    s:button("minutePlus","+ 1 min",x+(w+p(14))//2,p(622),(w-p(14))//2,p(55),false,"meta")
    s:button("applyTime","Use "..D.time(c.minute,s.now),x,s.h-p(88),w,p(64),true)
end
local function detail(s,a,c,byId,responses)
    local p,x,w,e=s.p,s.x,s.inner,c.current
    s:header(e.part and "Invitation" or "Event",nil,true)
    s:text(e.title,x,p(90),w,p(91),"chat",true,nil,nil,true)
    s:text(D.span(e,s.now),x,p(183),w,p(71),"meta",true,nil,nil,true)
    s:rule(p(265))
    local y=p(272)
    local extra=e.recurrence and "  ·  Repeats" or ""
    s:text(e.calendar.name..extra,x,y,w,p(43),"meta",true)
    y=y+p(47)
    if e.host then
        s:text("From  "..e.host,x,y,w,p(38),"small")
        y=y+p(42)
    end
    if e.part then
        s:text("Your reply  ·  "..(responses[e.part] or "Pending"),x,y,w,p(38),"meta",true)
        y=y+p(43)
    end
    local content=(e.location~="" and "Location   "..e.location.."\n" or "")..e.notes
    local limit=p(570)-y
    if #content>0 then
        local pieces={}
        while #content>0 and #pieces<40 do
            local _,_,bytes=s.f.meta:layout(content,w,limit,{wrap="word",line_gap=p(3)})
            if not bytes or bytes<=0 then break end
            pieces[#pieces+1]=content:sub(1,bytes)
            content=content:sub(bytes+1)
        end
        c.detailPage=math.min(c.detailPage,math.max(1,#pieces))
        s:text(pieces[c.detailPage],x,y,w,limit,"meta",false,nil,nil,true)
        if #pieces>1 then
            if c.detailPage>1 then s:button("notesPrev","Earlier",x,p(575),p(132),p(46),false,"small") end
            s:center(c.detailPage.." / "..#pieces,p(575),p(46),"small")
            if c.detailPage<#pieces then s:button("notesNext","More",x+w-p(132),p(575),p(132),p(46),false,"small") end
        end
    end
    local allow=e.calendar.edit and e.tag
    local info=a.notice
    local buttons={}
    if c.requireSync then buttons={{"refreshEvent","Refresh calendar"}}
    elseif e.part and allow and not e.external then
        buttons={{"respond",e.part=="NEEDS-ACTION" and "Respond" or "Change response"}}
        if e.recurrence then info=info or "Your reply applies to the series." end
    elseif not e.attendees and not e.organizer and e.tag then
        if allow then buttons[#buttons+1]={"editEvent","Edit"} end
        if e.calendar.delete and (not e.recurrence or allow) then buttons[#buttons+1]={"deleteEvent","Delete"} end
        if e.recurrence then info=info or "Changes affect this occurrence." end
    else info=info or "Manage this meeting in Nextcloud." end
    if #buttons==0 then
        info=info or "Read-only calendar"
        buttons[1]={"back","Calendar"}
    end
    if info then s:center(info,p(630),p(72),"small",true) end
    byId(s,buttons,x,w,s.h-p(88),p(64),buttons[1][1],"meta")
end
function V.draw(s,a,c,byId,bar,page,responses)
    local p,x,w=s.p,s.x,s.inner
    if c.writing then
        s:header("Calendar")
        s:center(c.pending.delete and "Removing event…" or c.pending.part and "Sending response…" or "Saving event…",p(300),p(120),"chat",true)
        return
    end
    if c.page=="form" then return form(s,a,c) end
    if c.page=="detail" then return detail(s,a,c,byId,responses) end
    if c.page=="pickTime" then return timePicker(s,c) end
    if c.page=="pickDate" then
        s:header(c.field=="startDate" and "Start date" or "End date",nil,true)
        bar(s,p(100),D.monthLabel(c.pick))
        Art.grid(s,c.pick,D.today(s.now),nil,p(185),p(451),true)
        s:button("today","Use today",x,s.h-p(97),w,p(67),false,"meta")
    elseif c.page=="calendarPick" then
        s:header("Save to calendar",nil,true)
        local offset=page(s,c,#c.writable,7,p(647))
        for i=1,7 do
            local b=c.writable[offset+i]
            if not b then break end
            s:button("pickCal"..i,b.name,x,p(105+(i-1)*76),w,p(62),b==c.draft.calendar,"meta")
        end
    elseif c.page=="respond" then
        local e=c.current
        s:header("Respond",nil,true)
        s:center(e.title,p(112),p(109),"chat",true)
        s:center(D.span(e,s.now),p(232),p(90),"meta")
        for i,b in ipairs({{"acceptInvite","Accept"},{"maybeInvite","Maybe"},{"declineInvite","Decline"}}) do
            s:button(b[1],b[2],x,p(351+(i-1)*93),w,p(70),false)
        end
        s:center(e.recurrence and "Reply to the whole series." or "Your response goes to the organizer.",p(665),p(87),"meta")
    elseif c.page=="discard" then
        s:header("Discard changes?",nil,true)
        s:center("Your changes have not been saved.",p(195),p(108),"body",true)
        s:button("discardChanges","Discard changes",x,p(494),w,p(72))
        s:button("back","Keep editing",x,p(595),w,p(72),true)
    elseif c.page=="confirm" then
        local e=c.current
        local reply=c.pending.part
        local title=reply and "Send response?" or e.recurrence and "Delete occurrence?" or "Delete event?"
        s:header(title,nil,true)
        s:center(e.title,p(100),p(98),"chat",true)
        s:center(D.span(e,s.now),p(208),p(80),"meta")
        local msg
        if reply then
            msg="Send “"..responses[reply].."” to "..(e.host or "the organizer")..(e.recurrence and " for the whole series?" or "?")
        elseif e.recurrence then msg="Only this occurrence will be removed from "..e.calendar.name.."."
        else msg="This removes the event from "..e.calendar.name.." on all your devices." end
        s:center(msg,p(319),p(165),"body")
        s:button("confirmWrite",reply and "Send response" or "Delete",x,p(547),w,p(67),false,"meta")
        s:button("back","Cancel",x,p(645),w,p(67),true)
    end
end
return V
