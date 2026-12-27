-- A section owns its pending request and timers, including any keyboard
-- callback. Switching sections drops private content and invalidates work.
local tr = require("lib.locale").t
local U=require("lib.section_ui")
local modules={tasks="lib.tasks",notes="lib.notes",files="lib.files",mail="lib.mail"}
local labels={{"chats","app.talk"},{"calendar","app.cal"},{"tasks","app.tasks"},{"notes","app.notes"},
    {"files","app.files"},{"mail","app.mail"}}
local S={}
local function leave(a,c)
    local from=a.panel.from
    a:stop()
    a.panel=nil
    if from=="home" and c.system:is_home() then return require("lib.home").start(a,c) end
    if from=="calendar" or a.calOnly then return a:openCalendar(c,c.state.mode) end
    return a:showList(c,false,true)
end
function S.open(a,c,kind,from,seed)
    if not a.account or not a.account.authorization then return end
    if not modules[kind] and kind~="apps" then return end
    from=from or a.panel and a.panel.from or (a.view=="calendar" or a.calendarAccount) and "calendar" or "chats"
    a:stop()
    c.budget:extend()
    a.room,a.messages,a.draft,a.reaction,a.connection=nil,{},nil,nil,nil
    a.cal,a.calendarAccount,a.browsing=nil,nil,false
    -- Do not hold a large month while laying out long notes or mail.
    if a.remember and a.calCache and #a.calCache.events>72 then a.calCache=nil end
    if a.remember and a.savedMonth and #a.savedMonth.data.events>72 then a.savedMonth=nil end
    if a.remember and a.savedTasks and #a.savedTasks.data.items>96 then a.savedTasks=nil end
    local b={kind=kind,index=1,from=from,page="list",seed=seed}
    a.view,a.panel,a.notice=kind,b,nil
    a.focus=kind=="apps" and (a.calOnly and "calendar" or "chats") or "refresh"
    if kind=="apps" then return a:render(c) end
    b.controller=require(modules[kind])
    b.controller.start(a,c,b)
end
function S.act(a,c,id)
    local b=a.panel
    if b.typing then
        if id=="keep" or id=="cancelText" or id=="back" then U.finish(a,c,b,id~="cancelText") end
        return
    end
    if id=="backFooter" then id="back" end
    if b.downloading and id=="back" then
        return require("lib.transfer").cancel(a,c,b)
    end
    if b.writing or b.keyboard then return end
    if id=="taskFrom" and b.page=="read" and (b.kind=="mail" or b.kind=="notes") then
        -- Transfer only the visible title. No body, address or notes category
        -- is sent to a potentially shared list. Wait for an explicit save.
        local text=b.kind=="mail" and b.current.subject or b.selected.title
        S.open(a,c,"tasks",b.from,require("lib.talk").line(text,256))
        a.panel.returnApps=true
        return
    end
    if id=="apps" then return S.open(a,c,"apps") end
    if id=="back" or id=="closeApps" then
        if b.controller and b.controller.back(a,c,b) then return end
        if b.returnApps then
            local select=b.kind
            S.open(a,c,"apps")
            a.focus=select
            return a:render(c)
        end
        return leave(a,c)
    end
    if b.kind=="apps" then
        if modules[id] then
            S.open(a,c,id)
            a.panel.returnApps=true
        elseif id=="account" then
            a.panel=nil
            a.calendarAccount=a.calOnly or b.from=="calendar"
            a:accountPage(c)
        elseif id=="calendar" or id=="settings" then
            a.panel=nil
            a:openCalendar(c,id=="settings" and "settings" or c.state.mode)
        elseif id=="chats" and not a.calOnly then
            a.panel=nil
            a:showList(c,false,true)
        end
        return
    end
    b.controller.act(a,c,b,id)
end
function S.input(a,c,ev)
    local b=a.panel
    if b.typing and (ev.type=="key" and ev.key~="back" or ev.type=="pointer" and ev.gesture~="tap") then return true end
    if b.downloading then
        if ev.key=="back" or ev.key=="ok" then S.act(a,c,"back") return true end
        return ev.gesture~="tap"
    end
    if b.writing or b.keyboard then return true end
    if b.controller and b.controller.input and b.controller.input(a,c,b,ev) then return true end
    local dir
    if ev.type=="key" then
        if ev.key=="left" then dir=-1 elseif ev.key=="right" then dir=1 end
    elseif ev.type=="pointer" and ev.gesture~="tap" then
        a.keys=false
        if ev.gesture=="swipe_down" and b.page=="list" then
            if b.controller then S.act(a,c,"refresh") end
            return true
        end
        dir=(ev.gesture=="swipe_up" or ev.gesture=="swipe_left") and 1 or -1
    end
    if not dir then return false end
    if b.kind=="apps" then
        local hits=a.frame.hits
        a.focus=hits[((a.frame.active or 1)-1+dir)%#hits+1].id
        a:render(c)
    else
        local id=dir==1 and "nextPage" or "prevPage"
        for _,hit in ipairs(a.frame.hits) do if hit.id==id then S.act(a,c,id) break end end
    end
    return true
end
local function icon(s,id,x,y,ink)
    local p=s.p
    local function line(a,b,c,d)
        s:line(x+p(a),y+p(b),x+p(c),y+p(d),p(3),ink)
    end
    local function box(a,b,w,h,r)
        s:rect(x+p(a),y+p(b),p(w),p(h),p(r or 3),false,ink,p(3))
    end
    if id=="chats" then
        box(3,4,46,34,9)
        line(12,38,12,47) line(12,47,25,38)
        for i=0,2 do s:rect(x+p(13+i*11),y+p(18),p(5),p(5),p(2),true,ink) end
    elseif id=="account" then
        box(16,3,20,20,10) box(5,28,42,20,10)
    elseif id=="calendar" then
        box(5,8,42,39,5)
        line(5,20,46,20) line(15,3,15,13) line(36,3,36,13)
        for i=0,2 do line(14+i*10,29,18+i*10,29) line(14+i*10,37,18+i*10,37) end
    elseif id=="tasks" then
        for i=0,2 do
            local n=8+i*16
            line(5,n,10,n+5) line(10,n+5,19,n-5) line(26,n,48,n)
        end
    elseif id=="notes" then
        box(8,3,36,45,5)
        for i=0,2 do line(15,15+i*9,i==2 and 29 or 37,15+i*9) end
    elseif id=="files" then
        line(3,16,3,7) line(3,7,19,7) line(19,7,25,15)
        box(3,15,46,29,4)
        line(30,34,41,34)
    elseif id=="mail" then
        box(3,10,46,32,4) line(5,13,26,29) line(26,29,47,13)
    end
end
function S.draw(s,a,c)
    local b=a.panel
    if b.controller then return b.controller.draw(s,a,b,c) end
    local p,x,w=s.p,s.x,s.inner
    s:header("Nextink",not a.calOnly and "account" or nil,true)
    s:text(tr("app.menu"),x,p(90),w//2,p(54),"chat",true)
    s:text(a.account.base:sub(9),x+w//2,p(90),w-w//2,p(54),"small",false,"right")
    local gap=p(14)
    local width=(w-gap)//2
    for i,v in ipairs(labels) do
        local id,name=v[1],tr(v[2])
        if id=="chats" and a.calOnly then id,name="account",tr("app.account") end
        local xx=x+(i-1)%2*(width+gap)
        local y=p(158+(i-1)//2*151)
        local focused=s:hit(id,xx,y,width,p(136))
        s:rect(xx,y,width,p(136),p(12),focused)
        icon(s,id,xx+width//2-p(26),y+p(19),focused and 0 or 15)
        s:text(name,xx,y+p(79),width,p(44),"body",true,"center",focused and 0 or 15)
    end
    s:button("settings",tr("app.widgets"),x,p(623),w,p(64),false,"meta")
    s:button("closeApps",b.from=="calendar" and tr("cal.back") or tr("ui.back"),x,s.h-p(88),w,p(66),true,"meta")
end
return S
