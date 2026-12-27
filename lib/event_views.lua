local tr = require("lib.locale").t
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
    s:header(c.current and (c.current.recurrence and tr("event.occ") or tr("event.edit")) or tr("event.new"),nil,true)
    field(s,"title",x,p(90),w,tr("ui.title"),d.title~="" and d.title or tr("event.hint"))
    if not c.current and #c.writable>1 then
        s:button("chooseCalendar",d.calendar.name,x,p(181),w,p(56),false,"meta")
    else s:text(d.calendar.name,x,p(175),w,p(58),"meta",true) end
    s:check("allDay",tr("time.all"),p(241),d.all)
    local col=d.all and w or w-p(157)
    for i=1,2 do
        local start=i==1
        local value=start and d.start or d.finish-(d.all and 1 or 0)
        local y=p(308+(i-1)*90)
        field(s,start and "startDate" or "endDate",x,y,col,start and tr("event.start") or (d.all and tr("event.until") or tr("event.end")),D.label(value//1440,true))
        if not d.all then
            field(s,start and "startTime" or "endTime",x+col+p(12),y,p(145),tr("event.time"),D.time(value,s.now))
        end
    end
    field(s,"location",x,p(489),w,tr("event.place"),d.location~="" and d.location or tr("event.where"))
    field(s,"notes",x,p(579),w,tr("app.notes"),d.notes~="" and d.notes or tr("event.notes"))
    s:center(a.notice or (d.all and tr("event.incl") or tr("event.zone").."  ·  "..D.offset(s.now.offset_minutes)),p(662),p(49),"small",a.notice~=nil)
    s:button(c.requireSync and "refreshEvent" or "saveEvent",c.requireSync and tr("event.refresh") or tr("event.save"),x,s.h-p(83),w,p(63),true)
end
local function timePicker(s,c)
    local p,x,w=s.p,s.x,s.inner
    s:header(c.field=="startTime" and tr("event.from") or tr("event.to"),nil,true)
    s:center(D.time(c.minute,s.now),p(88),p(67),"brand",true)
    s:text(tr("event.hour"),x,p(161),w,p(36),"small",true)
    local step=(w+p(5))//6
    for hour=0,23 do
        s:button("hour"..hour,string.format("%02d",hour),x+step*(hour%6),p(203+hour//6*60),step-p(5),p(53),hour==c.minute//60,"meta")
    end
    s:text(tr("event.min"),x,p(445),w,p(37),"small",true)
    for j=0,11 do
        s:button("minute"..j*5,string.format("%02d",j*5),x+step*(j%6),p(490+j//6*60),step-p(5),p(53),j*5==c.minute%60,"meta")
    end
    s:button("minuteMinus",tr("time.minus"),x,p(622),(w-p(14))//2,p(55),false,"meta")
    s:button("minutePlus",tr("time.plus"),x+(w+p(14))//2,p(622),(w-p(14))//2,p(55),false,"meta")
    s:button("applyTime",tr("event.use",{time=D.time(c.minute,s.now)}),x,s.h-p(88),w,p(64),true)
end
local function detail(s,a,c,byId,responses)
    local p,x,w,e=s.p,s.x,s.inner,c.current
    s:header(e.part and tr("cal.invitation") or tr("event.type"),nil,true)
    s:text(e.title,x,p(90),w,p(91),"chat",true,nil,nil,true)
    s:text(D.span(e,s.now),x,p(183),w,p(71),"meta",true,nil,nil,true)
    s:rule(p(265))
    local y=p(272)
    local extra=e.recurrence and "  ·  "..tr("event.repeat") or ""
    s:text(e.calendar.name..extra,x,y,w,p(43),"meta",true)
    y=y+p(47)
    if e.host then
        s:text(tr("event.host",{name=e.host}),x,y,w,p(38),"small")
        y=y+p(42)
    end
    if e.part then
        s:text(tr("event.answer").."  ·  "..(responses[e.part] and tr(responses[e.part]) or tr("ui.pending")),x,y,w,p(38),"meta",true)
        y=y+p(43)
    end
    local content=(e.location~="" and tr("event.place").."   "..e.location.."\n" or "")..e.notes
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
            if c.detailPage>1 then s:button("notesPrev",tr("event.earlier"),x,p(575),p(132),p(46),false,"small") end
            s:center(c.detailPage.." / "..#pieces,p(575),p(46),"small")
            if c.detailPage<#pieces then s:button("notesNext",tr("ui.more"),x+w-p(132),p(575),p(132),p(46),false,"small") end
        end
    end
    local allow=e.calendar.edit and e.tag
    local info=a.notice
    local buttons={}
    if c.requireSync then buttons={{"refreshEvent",tr("event.refresh")}}
    elseif e.part and allow and not e.external then
        buttons={{"respond",e.part=="NEEDS-ACTION" and tr("event.rsvp") or tr("event.update")}}
        if e.recurrence then info=info or tr("event.series") end
    elseif not e.attendees and not e.organizer and e.tag then
        if allow then buttons[#buttons+1]={"editEvent",tr("ui.edit")} end
        if e.calendar.delete and (not e.recurrence or allow) then buttons[#buttons+1]={"deleteEvent",tr("ui.delete")} end
        if e.recurrence then info=info or tr("event.single") end
    else info=info or tr("event.manage") end
    if #buttons==0 then
        info=info or tr("event.ro")
        buttons[1]={"back",tr("app.cal")}
    end
    if info then s:center(info,p(630),p(72),"small",true) end
    byId(s,buttons,x,w,s.h-p(88),p(64),buttons[1][1],"meta")
end
function V.draw(s,a,c,byId,bar,page,responses)
    local p,x,w=s.p,s.x,s.inner
    if c.writing then
        s:header(tr("app.cal"))
        s:center(c.pending.delete and tr("event.deleting") or c.pending.part and tr("event.sending") or tr("event.saving"),p(300),p(120),"chat",true)
        return
    end
    if c.page=="form" then return form(s,a,c) end
    if c.page=="detail" then return detail(s,a,c,byId,responses) end
    if c.page=="pickTime" then return timePicker(s,c) end
    if c.page=="pickDate" then
        s:header(c.field=="startDate" and tr("event.first") or tr("event.last"),nil,true)
        bar(s,p(100),D.monthLabel(c.pick))
        Art.grid(s,c.pick,D.today(s.now),nil,p(185),p(451),true)
        s:button("today",tr("event.today"),x,s.h-p(97),w,p(67),false,"meta")
    elseif c.page=="calendarPick" then
        s:header(tr("event.calendar"),nil,true)
        local offset=page(s,c,#c.writable,7,p(647))
        for i=1,7 do
            local b=c.writable[offset+i]
            if not b then break end
            s:button("pickCal"..i,b.name,x,p(105+(i-1)*76),w,p(62),b==c.draft.calendar,"meta")
        end
    elseif c.page=="respond" then
        local e=c.current
        s:header(tr("event.rsvp"),nil,true)
        s:center(e.title,p(112),p(109),"chat",true)
        s:center(D.span(e,s.now),p(232),p(90),"meta")
        for i,b in ipairs({{"acceptInvite",tr("event.accept")},{"maybeInvite",tr("cal.maybe")},{"declineInvite",tr("event.decline")}}) do
            s:button(b[1],b[2],x,p(351+(i-1)*93),w,p(70),false)
        end
        s:center(e.recurrence and tr("event.all") or tr("event.owner"),p(665),p(87),"meta")
    elseif c.page=="discard" then
        s:header(tr("event.drop"),nil,true)
        s:center(tr("event.unsaved"),p(195),p(108),"body",true)
        s:button("discardChanges",tr("event.discard"),x,p(494),w,p(72))
        s:button("back",tr("ui.editing"),x,p(595),w,p(72),true)
    elseif c.page=="confirm" then
        local e=c.current
        local reply=c.pending.part
        local title=reply and tr("event.send") or e.recurrence and tr("event.delete_one") or tr("event.delete")
        s:header(title,nil,true)
        s:center(e.title,p(100),p(98),"chat",true)
        s:center(D.span(e,s.now),p(208),p(80),"meta")
        local msg
        if reply then
            msg=tr(e.recurrence and "event.confirm_all" or "event.confirm",
                {reply=tr(responses[reply]),name=e.host or tr("event.organizer")})
        elseif e.recurrence then msg=tr("event.only",{cal=e.calendar.name})
        else msg=tr("event.everywhere",{cal=e.calendar.name}) end
        s:center(msg,p(319),p(165),"body")
        s:button("confirmWrite",reply and tr("event.send_now") or tr("ui.delete"),x,p(547),w,p(67),false,"meta")
        s:button("back",tr("ui.cancel"),x,p(645),w,p(67),true)
    end
end
return V
