local tr = require("lib.locale").t
local D=require("lib.dates")
local T=require("lib.todo")
local F=require("lib.task_faces")
local U=require("lib.section_ui")
local V={}
local function drawList(s,a,b)
    local p,x,w=s.p,s.x,s.inner
    s:header(tr("app.tasks"),"apps",true)
    U.buttons(s,{{"today",tr("time.today")},{"all",tr("task.all")}},p(94),p(54),b.tab)
    local day=D.today(s.now)
    local list,late={},0
    for _,t in ipairs(b.data and b.data.items or {}) do
        if day and (b.tab=="all" or T.today(t,day)) then
            list[#list+1]=t
            if T.overdue(t,day) then late=late+1 end
        end
    end
    local count=#list
    s:text(b.tab=="today" and day and D.label(day) or tr("task.lists"),x,p(156),w*4//10,p(46),"meta",true)
    local info=tr("tile.left",{n=count})..(late>0 and " · "..tr("task.late",{n=late}) or "")
    if b.data then s:text(info,x+w*4//10,p(156),w*6//10,p(46),"small",true,"right") end
    s:rule(p(205),p(2))
    local start=U.pages(s,b,count,5,p(604))
    s.entries={}
    if count==0 then
        local empty=b.data and not b.data.limited and not b.error
        F.check(s,s.mid-p(30),p(292),p(60),empty)
        local text=b.loading and tr("task.check") or empty and
            (b.tab=="all" and tr("task.empty") or tr("task.done")) or tr("task.na")
        s:center(text,p(375),p(65),"chat",true)
        if empty then
            s:center(#b.writable==0 and tr("task.first") or tr("task.hint"),p(445),p(64),"meta")
        end
    end
    for i=1,5 do
        local t=list[start+i]
        if not t then break end
        s.entries[i]=t
        local y=p(206)+(i-1)*p(78)
        local width=p(58)
        local tick=s:hit("tick"..i,x,y,width,p(78))
        local row=s:hit("row"..i,x+width,y,w-width,p(78))
        if tick or row then
            s:rect(tick and x or x+width,y+p(3),tick and width or w-width,p(72),p(8),false,15,p(3))
        end
        F.check(s,x+p(12),y+p(22),p(34),t.path==b.pending)
        s:text(t.title,x+p(65),y+p(4),w-p(70),p(39),"body",true)
        local sub=T.label(t,day,s.now).."  ·  "..(not t.list.edit and tr("ui.readonly").."  ·  " or t.series and tr("event.repeat").."  ·  " or "")..t.list.name
        s:text(sub,x+p(65),y+p(42),w-p(70),p(32),"small",T.overdue(t,day))
        s:rule(y+p(78))
    end
    local status=b.writing and tr("ui.saving") or b.error or a.notice or b.loading and (b.saved and tr("help.task.cached") or tr("task.check"))
    if b.undo and not b.writing and not b.error then
        F.check(s,x,p(673),p(26),true)
        s:text(b.undo.task.title,x+p(40),p(661),w-p(158),p(49),"small",true)
        s:button("undo",tr("task.undo"),x+w-p(106),p(662),p(106),p(49),false,"small")
        status=nil
    elseif not status and b.data then status=tr("sync.at",{time=D.time(b.data.minute,s.now)}).."  ·  "..tr("task.tip") end
    local actions={{"refresh",tr("ui.refresh")}}
    if b.book then actions[2]={"addTask",#b.writable==0 and tr("task.add_list") or tr("task.add")} end
    U.footer(s,actions,"addTask",status)
end
function V.draw(s,a,b)
    local p,x,w=s.p,s.x,s.inner
    local d=b.draft
    local status=b.writing and tr("ui.saving") or a.notice
    if b.page=="list" then drawList(s,a,b)
    elseif b.page=="form" then
        s:header(tr("task.new"),nil,true)
        s:text(tr("task.name"),x,p(102),w,p(48),"meta",true)
        s:button("title",d.title~="" and d.title or tr("task.title"),x,p(156),w,p(76),false,"body")
        s:text(tr("task.due"),x,p(258),w,p(45),"meta",true)
        s:text(D.label(d.day,true),x,p(304),w,p(56),"chat",true)
        local day=D.today(s.now)
        U.buttons(s,{{"today",tr("time.today"),"small"},{"tomorrow",tr("time.tomorrow"),"small"},{"pickDay",tr("task.pick"),"small"}},
            p(367),p(58),day==d.day and "today" or day and day+1==d.day and "tomorrow" or "pickDay")
        s:text(tr("task.list"),x,p(458),w,p(45),"meta",true)
        s:button("chooseList",d.list.name,x,p(510),w,p(70),false,"body")
        U.footer(s,{{"back",tr("ui.cancel")},{"saveTask",tr("task.create")}},"saveTask",status)
    elseif b.page=="pick" then
        s:header(tr("task.due"),nil,true)
        s:button("prevDate","‹",x,p(99),p(60),p(55),false,"chat")
        s:button("nextDate","›",x+w-p(60),p(99),p(60),p(55),false,"chat")
        s:text(D.monthLabel(b.pick),x+p(65),p(99),w-p(130),p(55),"body",true,"center")
        require("lib.calendar_art").grid(s,b.pick,D.today(s.now),{},p(178),p(487),true)
        U.footer(s,{{"back",tr("ui.cancel")}})
    elseif b.page=="lists" then
        s:header(tr("task.choose"),nil,true)
        local start=U.pages(s,d,#b.writable,7,p(613))
        for i=1,7 do
            local l=b.writable[start+i]
            if not l then break end
            s:button("list"..i,l.name,x,p(109+(i-1)*70),w,p(58),l==d.list,"meta")
        end
        U.footer(s,{{"back",tr("task.back")}})
    elseif b.page=="detail" then
        local t=b.current
        s:header(tr("task.name"),nil,true)
        s:text(t.list.name,x,p(98),w,p(56),"meta",true)
        s:rule(p(167))
        s:text(t.title,x,p(184),w,p(300),"chat",true,nil,nil,true)
        s:rule(p(506))
        local date=t.due or t.start
        s:text(date and tr(t.due and "task.when" or "task.begins",{date=D.label(date//1440,true)}) or tr("task.no_date"),
            x,p(526),w,p(49),"body",true)
        if date and (t.due and not t.all or not t.due and not t.startAll) then
            s:text(D.time(date,s.now),x,p(578),w,p(42),"meta")
        end
        local buttons={{"back",tr("ui.back")}}
        if t.series then status=tr("help.task.series")
        elseif not t.list.edit or not t.tag then status=tr("ui.readonly")
        else buttons[2]={"completeTask",tr("task.finish")} end
        U.footer(s,buttons,"completeTask",status)
    elseif b.page=="discard" then
        s:header(tr("task.new"),nil,true)
        s:center(tr("task.drop"),p(275),p(110),"chat",true)
        U.footer(s,{{"back",tr("ui.editing")},{"discard",tr("ui.discard")}},"back")
    elseif b.page=="makeList" then
        s:header(tr("task.list"),nil,true)
        s:center(tr("task.ask"),p(190),p(90),"chat",true)
        s:center(tr("help.task.make"),p(293),p(161),"meta")
        U.footer(s,{{"back",tr("ui.cancel")},{"createList",tr("task.make_list")}},"createList",status)
    end
end
return V
