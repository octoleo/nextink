local trn = require("lib.locale").count
-- Only small, same-day previews can leave the private Tasks view. The
-- account-bound file never contains a DAV path, UID, note or list name.
local tr = require("lib.locale").t
local D=require("lib.dates")
local T=require("lib.todo")
local Session=require("lib.session")
local F={}
local file="tasks-view.bin"
function F.read(c,account)
    if not account then return end
    local s=Session.readFor(c,account,file)
    local now=c.clock:now()
    if type(s)=="table" and (s.locale or "en")==c.i18n.locale and s.preview and s.day==D.today(now) and s.offset==now.offset_minutes
        and s.titles==(c.state.taskTitles==true) and type(s.items)=="table" and s.minute<=D.now(now) then return s end
end
function F.clearTile(c)
    if not c.widget or c.lock then return true end
    local ok,why=c.widget:clear("tasks")
    return ok or why=="not_supported" or why=="not_found"
end
function F.clear(c)
    local ok=c.storage:remove(file)
    return F.clearTile(c) and ok
end
function F.project(c,data)
    if not data or data.day~=D.today(c.clock:now()) or data.limited then return end
    local allowed=c.state.taskTitles==true
    if data.preview then
        if data.titles==allowed then return data end
        return
    end
    local sheet={preview=true,locale=c.i18n.locale,day=data.day,minute=data.minute,offset=data.offset,checked=data.checked,
        revision=data.revision,discovered=data.discovered,titles=allowed,total=0,late=0,items={}}
    for _,t in ipairs(data.items) do
        if T.today(t,data.day) then
            sheet.total=sheet.total+1
            if T.overdue(t,data.day) then sheet.late=sheet.late+1 end
            if allowed and #sheet.items<6 then
                sheet.items[#sheet.items+1]={title=t.private and tr("task.private") or require("lib.ical").cut(t.title,104),
                    due=t.due,start=t.start,all=t.all,startAll=t.startAll,localZone=t.localZone,startZone=t.startZone}
            end
        end
    end
    return sheet
end
function F.label(s)
    return trn("task.total",s.total)
end
local function due(s)
    if s.late==0 then return tr("task.range") end
    if s.late==s.total then return tr("task.all_late") end
    return tr("task.late",{n=s.late})
end
function F.publish(c,s)
    if not s or c.lock or not c.widget or c.state.noWidgets or s.titles~=(c.state.taskTitles==true)
        or s.day~=D.today(c.clock:now()) then return true end
    local expiry=(s.day+1)*1440-s.offset
    if expiry<0 or expiry>35791394 then return false end
    local tile={open={page="tasks"},expires_at=expiry*60,title=tr("tile.tasks"),count=tr("tile.left",{n=s.total}),date=D.label(s.day)}
    if s.total==0 then tile.empty=tr("task.done")
    elseif not s.titles then tile.empty=F.label(s).."  ·  "..due(s)
    else
        for i,item in ipairs(s.items) do
            tile["task"..i]=item.title
            if T.overdue(item,s.day) then tile["late"..i]=1 end
        end
        tile.sub=due(s)
        if s.total>#s.items then tile.sub=tile.sub.."  ·  "..tr("ui.extra",{n=s.total-#s.items}) end
    end
    local ok,why=c.widget:publish("tasks",tile)
    return ok or why=="not_supported"
end
function F.store(c,account,s,old)
    if not s or s.titles~=(c.state.taskTitles==true) or s.day~=D.today(c.clock:now()) then return false end
    local same=old and s.revision and s.revision==old.revision and s.titles==old.titles and old.day==s.day
        and old.checked==s.checked and s.minute>=(old.saved or old.minute) and s.minute-(old.saved or old.minute)<10
    local saved=true
    if same then s.saved=old.saved or old.minute
    else
        s.saved=s.minute
        saved=Session.storeFor(c,account,file,s)
    end
    return F.publish(c,s) and saved
end
function F.live(c,account,book,old,send,defer,done,listed)
    local sync=require("lib.task_sync")
    local function accept(x,data,err,r,directory)
        local sheet=F.project(x,data)
        local discard=data and data.limited or r and (r.status==401 or r.status==403)
        if sheet then F.store(x,account,sheet,old)
        elseif discard then
            F.clear(x)
            x.storage:remove("tasks-open.bin")
        end
        done(x,sheet,directory or book,r,discard)
    end
    if listed then return sync.load(c,account,book,old,send,defer,accept) end
    sync.sync(c,account,true,book,old,send,defer,accept)
end

local function check(s,x,y,size,checked)
    local p=s.p
    s:rect(x,y,size,size,p(5),checked,15,p(2))
    if checked then
        s:add("polyline",{x+size//5,y+size//2,x+size*2//5,y+size*7//10,x+size*4//5,y+size*3//10},
            {line_width=p(3),color=0})
    end
end
F.check=check
function F.draw(s,sheet,y,height,max,stale)
    local p,x,w=s.p,s.x,s.inner
    if not sheet or sheet.day~=D.today(s.now) then
        s:center(stale and tr("task.open") or tr("task.check"),y+height//2-p(50),p(100),"body",true)
        return
    end
    if sheet.total==0 or not sheet.titles then
        local cy=y+height//2
        check(s,s.mid-p(26),cy-p(99),p(52),sheet.total==0)
        s:center(sheet.total==0 and tr("task.done") or F.label(sheet),cy-p(35),p(63),"chat",true)
        s:center(sheet.total==0 and tr("task.wait") or due(sheet),cy+p(28),p(45),"meta")
        if sheet.total>0 then s:center(tr("task.show"),cy+p(72),p(50),"small") end
        return
    end
    s:text(F.label(sheet),x,y,w//2,p(52),"body",true)
    if sheet.late>0 then
        s:rect(x+w-p(146),y+p(6),p(146),p(40),p(8),true)
        s:text(tr("task.late",{n=sheet.late}),x+w-p(146),y+p(6),p(146),p(40),"small",true,"center",0)
    end
    local extra=math.max(0,sheet.total-max)
    local h=(height-p(extra>0 and 104 or 62))//max
    y=y+p(58)
    for i=1,math.min(max,#sheet.items) do
        local t=sheet.items[i]
        check(s,x+p(3),y+h//2-p(14),p(28),false)
        s:text(t.title,x+p(51),y+p(2),w-p(55),h//2,"body",true)
        s:text(T.label(t,sheet.day,s.now),x+p(51),y+h//2,w-p(55),h//2-p(2),"small")
        y=y+h
        s:rule(y)
    end
    if extra>0 then s:text(tr("task.more",{n=extra}),x,y+p(2),w,p(41),"small",true) end
end
return F
