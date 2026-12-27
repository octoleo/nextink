local trn = require("lib.locale").count
local tr = require("lib.locale").t
local D=require("lib.dates")
local Art=require("lib.calendar_art")
local V={}
local pages={}
local function byId(s,items,x,w,y,height,on,font)
    local gap=s.p(10)
    local step=(w+gap)//#items
    -- The four actions share a row. Give long translated labels the space
    -- left by shorter neighbours, without shrinking a tap target below 44 px.
    local widths,free
    if s.fitLabels and #items==4 then
        widths,free={},w-(#items-1)*gap
        for i,b in ipairs(items) do
            local measured=s.f.compact:measure(b[2],{bold=true})
            widths[i]=math.max(44,math.ceil(measured or 0)+s.p(14))
            free=free-widths[i]
        end
        if free<0 then widths=nil end
    end
    for i,b in ipairs(items) do
        local width=widths and widths[i]+free//#items or step-gap
        s:button(b[1],b[2],x,y,width,height,b[1]==on,font or "meta")
        x=x+width+gap
    end
end
local function bar(s,y,label)
    local x,w,p=s.x,s.inner,s.p
    s:button("prevDate","‹",x,y,p(63),p(56),false,"chat")
    s:button("nextDate","›",x+w-p(63),y,p(63),p(56),false,"chat")
    s:text(label,x+p(70),y,w-p(140),p(56),"meta",true,"center")
end
local function page(s,c,count,size,y)
    local p,x,w=s.p,s.x,s.inner
    local pages=math.max(1,(count+size-1)//size)
    c.index=math.min(c.index,pages)
    if pages>1 then
        s.pageCount=pages
        if c.index>1 then s:button("prevPage",tr("ui.prev"),x,y,p(127),p(50),false,"small") end
        s:text(c.index.." / "..pages,x+p(128),y,w-p(256),p(50),"small",false,"center")
        if c.index<pages then s:button("nextPage",tr("ui.more"),x+w-p(127),y,p(127),p(50),false,"small") end
    end
    return (c.index-1)*size
end
local responses={ACCEPTED="cal.yes",DECLINED="cal.no",TENTATIVE="cal.maybe",["NEEDS-ACTION"]="cal.needed"}
local function rows(s,c,list,y,number,h,withDate)
    local x,w,p=s.x,s.inner,s.p
    local offset=page(s,c,#list,number,y+number*h+p(3))
    s.entries={}
    for i=1,number do
        local event=list[offset+i]
        if not event then break end
        s.entries[i]=event
        local selected=s:hit("event"..i,x,y,w,h)
        if selected then s:rect(x,y+p(2),w,h-p(4),p(8),false,15,p(3)) end
        local left=x+p(6)
        local label=withDate and D.label(event.start//1440) or D.when(event,c.day,s.now)
        local title=event.title
        if event.part=="NEEDS-ACTION" then title="• "..title end
        local col=p(withDate and 160 or 118)
        s:text(label,left,y+p(8),col-p(8),p(38),"small",true)
        local second=withDate and (event.all and tr("time.all") or D.time(event.start,s.now)) or
            not event.all and (event.finish>(c.day+1)*1440 and tr("time.night") or D.time(event.finish,s.now))
        if second then s:text(second,left,y+p(44),col-p(8),p(31),"small") end
        s:text(title,left+col,y+p(7),w-col-p(13),p(38),"body",true)
        local detail=responses[event.part] and tr(responses[event.part]) or event.calendar.name
        if event.part then detail=detail.."  ·  "..event.calendar.name
        elseif event.location~="" then detail=detail.."  ·  "..event.location end
        s:text(detail,left+col,y+p(43),w-col-p(13),p(34),"small")
        s:rule(y+h)
        y=y+h
    end
end
local function week(s,c,data)
    local x,w,p=s.x,s.inner,s.p
    local y=p(229)
    for i=0,6 do
        local day=D.week(c.day)+i
        local entries=D.events(data,day)
        local selected=s:hit("week"..day,x,y,w,p(59))
        if selected then s:rect(x,y,w,p(59),p(7),false,15,p(3)) end
        local today=day==D.today(s.now)
        if today then s:rect(x+p(4),y+p(6),p(94),p(47),p(8),true) end
        local _,_,num=D.parts(day)
        s:text(D.weekday(i+1).." "..num,x+p(4),y,p(94),p(59),"small",true,"center",today and 0 or 15)
        local e=entries[1]
        local title=e and D.when(e,day,s.now).."  "..e.title or "–"
        s:text(title,x+p(113),y,w-p(#entries>1 and 169 or 120),p(59),"meta",e~=nil)
        if #entries>1 then s:text("+"..(#entries-1),x+w-p(55),y,p(51),p(59),"small",true,"right") end
        y=y+p(59)
        s:rule(y)
    end
end
function pages.board(s,a,c)
    local x,w,p=s.x,s.inner,s.p
    s:header(tr("app.cal"),"menu",true)
    byId(s,{{"month",tr("cal.month")},{"week",tr("cal.week")},{"day",tr("cal.day")}},x,w,p(90),p(55),c.mode)
    local caption=c.mode=="month" and D.monthLabel(c.day) or c.mode=="week" and D.weekLabel(c.day) or D.label(c.day,true)
    bar(s,p(158),caption)
    local list=c.data and c.data.events or {}
    local active=c.data and c.day>=c.data.first and c.day<c.data.last
    if c.mode=="month" then
        Art.grid(s,c.day,D.today(s.now),c.counts,p(222),p(421),true)
    elseif c.mode=="week" then week(s,c,list)
    else
        local events=D.events(list,c.day)
        if #events==0 then
            s:center(active and tr("cal.none") or c.loading and tr("cal.load") or tr("cal.na"),p(337),p(76),"chat",true)
            if active and not c.loading then s:center(tr("cal.add_hint"),p(411),p(61),"meta") end
        else rows(s,c,events,p(231),4,p(89),false) end
    end
    local cached=c.asOf and tr("sync.saved",{time=c.asOf//1440==D.today(s.now) and D.time(c.asOf,s.now) or D.label(c.asOf//1440)}) or ""
    local update=c.waking and tr("net.join") or tr("cal.refresh")
    local status=a.notice or c.problem or (c.loading and (cached~="" and cached.."  ·  "..(c.waking and tr("net.join") or tr("sync.check")) or update))
    local n=#c.invites
    if not status and n>0 then
        s:button("invites",trn("cal.invite",n),x,s.h-p(148),w,p(51),true,"small")
    else
        status=status or (c.synced and tr("sync.at",{time=D.time(c.synced,s.now)}).."   ·   "..D.offset(s.now.offset_minutes)
            or cached~="" and cached or tr("cal.select"))
        s:center(status,s.h-p(154),p(63),"small",c.problem~=nil or a.notice~=nil)
    end
    local add=false
    for _,cal in ipairs(c.book and c.book.calendars or {}) do
        if cal.create and cal.enabled then add=true break end
    end
    local actions={{"today",tr("time.today")},{"tasks",tr("app.tasks")},{"refresh",tr("ui.refresh")}}
    if add then actions[4]={"add",tr("cal.add")} else actions[4]={"filters",tr("cal.lists")} end
    byId(s,actions,x,w,s.h-p(78),p(61),"add","small")
end
function pages.menu(s,a,c)
    local x,w,p=s.x,s.inner,s.p
    s:header(tr("cal.menu"),nil,true)
    local buttons={{"apps",tr("app.all")},{"filters",tr("cal.choose")},{"invites",tr("cal.invites").."  ·  "..#c.invites},{"updates",tr("cal.updates")},
        {"settings",tr("app.widgets")},{"account",tr("app.lock")}}
    if not a.calOnly then buttons[#buttons+1]={"chats",tr("app.chats")} end
    for i,b in ipairs(buttons) do
        s:button(b[1],b[2],x,p(100+(i-1)*82),w,p(64),false,"meta")
    end
    s:button("back",tr("cal.back"),x,s.h-p(88),w,p(63),true,"meta")
end
function pages.filters(s,a,c)
    local x,w,p=s.x,s.inner,s.p
    s:header(tr("cal.choose"),nil,true)
    s:center(tr("help.cal.targets"),p(90),p(58),"small")
    local list=c.book.calendars
    local start=page(s,c,#list,7,p(596))
    for i=1,7 do
        local b=list[start+i]
        if not b then break end
        local title=b.name..(b.edit and "" or "  ·  "..tr("ui.readonly"))
        s:check("cal"..i,title,p(151+(i-1)*62),c.choice[b.key])
    end
    if a.notice then s:center(a.notice,p(650),p(48),"small",true) end
    s:button("apply",tr("ui.apply"),x,s.h-p(88),w,p(62),true)
end
function pages.invites(s,a,c)
    local p=s.p
    s:header(tr("cal.invites"),nil,true)
    s:center(tr("cal.await").."  ·  "..D.monthLabel(c.day),p(85),p(68),"small")
    local list=c.invites
    if #list==0 then s:center(tr("cal.clear"),p(275),p(105),"chat",true)
    else rows(s,c,list,p(160),5,p(91),true) end
    s:button("back",tr("app.cal"),s.x,s.h-p(90),s.inner,p(66),true,"meta")
end
function pages.updates(s,a,c)
    local p=s.p
    s:header(tr("cal.updates"),nil,true)
    local items,now={},D.now(s.now) or c.day*1440
    for _,e in ipairs(c.data and c.data.events or {}) do
        if e.finish>now and e.part~="DECLINED" then items[#items+1]=e end
    end
    local alerts=c.alerts or c.snapshot and c.snapshot.alerts or {}
    local status=c.problem or (#alerts>0 and tr("cal.alert").."  ·  "..D.time(alerts[1].at,s.now))
        or (c.loading and tr("ui.updating") or tr("cal.upcoming").."  ·  "..D.monthLabel(c.day))
    s:center(status,p(83),p(70),"small",#alerts>0)
    if #items>0 then rows(s,c,items,p(155),5,p(91),true)
    else s:center(c.loading and tr("ui.check") or tr("cal.no_next"),p(280),p(104),"chat",true) end
    byId(s,{{"refresh",tr("ui.refresh")},{"back",tr("app.cal")}},s.x,s.inner,s.h-p(88),p(64),"back")
end
function V.draw(s,a,ctx)
    local c=a.cal
    if pages[c.page] then pages[c.page](s,a,c)
    elseif c.page=="settings" or c.page=="sleep" or c.page=="preview" then
        require("lib.face_options").draw(s,a,c,byId,ctx)
    else require("lib.event_views").draw(s,a,c,byId,bar,page,responses) end
end
return V
