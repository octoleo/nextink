local D=require("lib.dates")
local T=require("lib.todo")
local Sync=require("lib.task_sync")
local DAV=require("lib.caldav")
local Face=require("lib.task_faces")
local U=require("lib.section_ui")
local Cache=require("lib.dav_cache")
local M={}
local begin
local function set(a,c,page,focus,msg) U.page(a,c,page,focus,msg) end
local function publish(a,c,b)
    if not a.remember then return end
    local sheet=Face.project(c,b.data)
    if sheet then
        if not Face.store(c,a.account,sheet,b.sheet) then a.notice="Check storage for the task preview." end
        b.sheet=sheet
    elseif b.data and b.data.limited then
        Face.clear(c)
        b.sheet=nil
    end
end
local function schedule(a,c,b,wait)
    a:later(c,wait or 60000,function(x)
        if a.panel==b and b.page=="list" and not b.writing then M.refresh(a,x,b,true) end
    end)
end
local function remaining(a,c)
    local hold=a.taskHold
    if hold then return math.max(0,hold.wait-((c.clock:millis()-hold.since)&0x7fffffff)) end
    return 0
end
local function waitFor(a,c,r)
    local delay=r and (r.retry or r.status==429 and 60)
    if delay then a.taskHold={since=c.clock:millis(),wait=delay*1000} end
    return delay and delay*1000
end
local function lists(c,b,book)
    b.book,b.writable=book,{}
    for _,v in ipairs(book.lists) do
        v.key=c.hex:encode(c.hash:sha256(v.path)):sub(1,24)
        if v.create then b.writable[#b.writable+1]=v end
    end
end
function M.refresh(a,c,b,quiet)
    if b.loading or b.writing or b.page~="list" then return end
    if not D.today(c.clock:now()) then a.notice="Sync the reader clock." return a:render(c) end
    local wait=remaining(a,c)
    if wait>0 then
        a.notice="Server busy. Retrying later."
        schedule(a,c,b,wait)
        return a:render(c)
    end
    a:stop()
    b.loading=true
    if not quiet then a.notice=nil a:render(c) end
    Sync.sync(c,a.account,a.remember,b.book or a.calBook,b.data,a:calendarSender(c),a:calendarBatch(),
        function(x,data,msg,r,book)
            if a.panel~=b then return end
            b.loading=false
            if book then
                a.calBook=book
                lists(x,b,book)
            end
            if data then
                b.data,b.failures,b.error,b.saved=data,nil,nil,nil
                Cache.save(a,x,"tasks",data,book)
                if data.limited then b.error="Partial results. Check Nextcloud." end
                if a.remember then x.state.tasksOn=true end
                if a.focus=="refresh" and not b.initial then
                    a.focus=#data.items>0 and "tick1" or "addTask"
                end
                b.initial=true
                if b.undo then
                    for _,t in ipairs(data.items) do if t.path==b.undo.path then b.undo=nil break end end
                end
                publish(a,x,b)
                if b.seed then return begin(a,x,b) end
            else
                if r and (r.status==403 or r.status==401) then
                    require("lib.cache").drop(a,x,"tasks")
                    Face.clear(x)
                    b.data,b.book,b.undo,b.sheet,a.calBook=nil,nil,nil,nil,nil
                end
                b.error=msg
                b.failures=math.min(5,(b.failures or 0)+1)
            end
            local retry=waitFor(a,x,r) or (b.failures and math.min(60000,3000*(1<<(b.failures-1))))
            schedule(a,x,b,retry)
            a:render(x)
        end)
end
function M.start(a,c,b)
    b.tab="today"
    local recent=Cache.get(a,c,"tasks")
    if recent then
        b.data,b.saved=recent.data,recent.at
        lists(c,b,recent.book)
        if b.seed then return begin(a,c,b) end
    end
    M.refresh(a,c,b)
end
function M.resume(a,c,b,offline)
    if b.page~="list" or b.writing or b.loading or (offline and b.failures) then return end
    M.refresh(a,c,b,true)
end
local function stop(a,b)
    a:stop()
    b.loading=false
end
local function openList(a,c,b,message)
    b.current,b.draft,b.writing,b.pick,b.pending=nil,nil,false,nil,nil
    set(a,c,"list",b.lastFocus or "addTask",message)
    schedule(a,c,b,remaining(a,c)>0 and remaining(a,c) or nil)
end
local function random(c)
    local bytes=c.random:bytes(16)
    return bytes and c.hex:encode(bytes)
end
begin=function(a,c,b)
    if not b.book then return M.refresh(a,c,b) end
    stop(a,b)
    if #b.writable==0 then return set(a,c,"makeList","createList") end
    local day=D.today(c.clock:now())
    if not day then return openList(a,c,b,"Sync your reader clock.") end
    local last=a.lastTaskList or c.state.taskList
    local chosen=b.writable[1]
    for _,v in ipairs(b.writable) do
        if v.key==last then chosen=v break end
        if v.path:match("/personal/$") then chosen=v end
    end
    b.draft={list=chosen,day=day,title=b.seed or ""}
    b.seed=nil
    if b.draft.title~="" then
        return set(a,c,"form","saveTask","Check the task title and list before saving.")
    end
    set(a,c,"form","title")
    M.act(a,c,b,"title")
end
local function createList(a,c,b)
    if remaining(a,c)>0 then a.notice="Server busy. Try again shortly." return a:render(c) end
    local id=random(c)
    if not id then return set(a,c,"makeList","back","Cannot create a list right now.") end
    b.writing=true
    a:render(c)
    a:fetch(c,"davMakeList",T.list(b.book.home,id),function(x,r)
        b.writing=false
        waitFor(a,x,r)
        if r.status==201 or r.status==200 or not r.status and not r.notStarted then
            openList(a,x,b)
            M.refresh(a,x,b)
            a.notice=r.error and "Check for a new list before retrying." or "List ready. Choose + Task."
            a:render(x)
        else set(a,x,"makeList","back","Create a list in Nextcloud Tasks first.") end
    end)
end
local function changed(a,c,b,notice)
    require("lib.cache").drop(a,c,"tasks")
    b.data=nil
    b.undo=nil
    if a.remember then Face.clear(c) end
    openList(a,c,b)
    M.refresh(a,c,b,true)
    a.notice=notice
    a:render(c)
end
local function update(a,c,b,task,operation)
    if remaining(a,c)>0 then a.notice="Server busy. Try again shortly." return a:render(c) end
    if not D.now(c.clock:now()) then a.notice="Sync your reader clock." return a:render(c) end
    if operation=="finish" and (task.series or not task.list.edit or not task.tag) then
        a.notice=task.series and "Complete recurring tasks in Nextcloud." or "This task is read only."
        return a:render(c)
    end
    stop(a,b)
    local new=operation=="create"
    if new then
        local id=task.uid or random(c)
        if not id then a.notice="Cannot create a task right now." return a:render(c) end
        task.uid=id
        task.path=task.list.path..id..".ics"
    end
    b.writing,b.pending,a.notice=true,task.path,nil
    a:render(c)
    local function fail(x,reason)
        b.writing,b.pending=false,nil
        a.notice=reason
        if b.page=="list" then schedule(a,x,b,remaining(a,x)>0 and remaining(a,x) or nil) end
        a:render(x)
    end
    local function applied(x,tag,original)
        local data=b.data
        if not data or (operation~="finish" and #data.items>=192) then return changed(a,x,b,"Saved. Syncing tasks…") end
        local message
        if operation=="finish" then
            for i,t in ipairs(data.items) do
                if t.path==task.path then table.remove(data.items,i) break end
            end
            b.undo=tag and original and {path=task.path,tag=tag,body=original,task=task,uid=task.uid}
            message="Task completed."
        else
            local item=operation=="undo" and task.task or {title=task.title,uid=task.uid,path=task.path,
                list=task.list,due=task.day*1440,all=true}
            item.tag=tag
            if new then
                a.lastTaskList=item.list.key
                if a.remember then x.state.taskList=item.list.key end
                b.tab=T.today(item,D.today(x.clock:now())) and "today" or "all"
            end
            data.items[#data.items+1]=item
            table.sort(data.items,T.order)
            b.undo=nil
            local row=0
            for _,entry in ipairs(data.items) do
                if b.tab=="all" or T.today(entry,D.today(x.clock:now())) then row=row+1 end
                if entry==item then break end
            end
            b.index=math.max(1,(row+4)//5)
            b.lastFocus="tick"..((row-1)%5+1)
            message=new and "Task added." or "Task reopened."
        end
        data.tags,data.revision=nil,nil
        data.minute=D.now(x.clock:now())
        b.saved=nil
        Cache.save(a,x,"tasks",data,b.book)
        publish(a,x,b)
        openList(a,x,b,message)
        -- A later check picks up concurrent edits without delaying a tick.
        schedule(a,x,b,6000)
    end
    local function save(x,body,original)
        if not body or #body>65536 then return fail(x,"Use Nextcloud to update this task.") end
        a:fetch(x,"davTaskSave",{method="PUT",path=task.path,create=new,tag=task.tag,body=body},function(y,r)
            local tag=r.headers and DAV.tag(r.headers.etag)
            if not r.error and (r.status==200 or r.status==201 or r.status==204) and tag then return applied(y,tag,original) end
            if r.status==409 or r.status==412 or r.status==404 then return changed(a,y,b,"Task changed elsewhere. Refreshing…") end
            if waitFor(a,y,r) then return fail(y,"Server busy. Try later.") end
            if r.notStarted or r.status and r.status>=300 and r.status<500 then
                return fail(y,r.status==403 and "This list is read only." or "Task was not saved.")
            end
            -- Do not replay an uncertain PUT. Verify its unique resource.
            a:fetch(y,"davTaskCheck",{method="GET",path=task.path,optional=true},function(z,check)
                local ok,t=pcall(T.parse,check.data,z.clock:now().offset_minutes)
                if not check.error and ok and t and t.uid==task.uid and not t.cancelled and
                    (not not t.done)==(operation=="finish") then
                    -- The current tag could already refer to another edit.
                    -- Do not enable Undo against an unconfirmed version.
                    return applied(z,DAV.tag(check.headers.etag),nil)
                end
                if new and check.status==404 then return fail(z,"Not saved. Try again.") end
                changed(a,z,b,"Save unconfirmed. Check the list.")
            end)
        end)
    end
    if new then return save(c,T.create(task.uid,task.title,task.day,c.clock:now())) end
    if operation=="undo" then return save(c,task.body) end
    a:fetch(c,"davTaskGet",{method="GET",path=task.path,optional=true},function(x,r)
        if r.status==404 then return changed(a,x,b,"Task removed elsewhere.") end
        if r.error then waitFor(a,x,r) return fail(x,"Could not open task. Try again.") end
        if DAV.tag(r.headers.etag)~=task.tag then return changed(a,x,b,"Task changed elsewhere. Refreshing…") end
        local ok,body=pcall(T.complete,r.data,task.uid,x.clock:now())
        if not ok or not body then return fail(x,"Complete this task in Nextcloud.") end
        save(x,body,r.data)
    end)
end

function M.back(a,c,b)
    if b.page=="list" then return false end
    if b.page=="pick" or b.page=="lists" or b.page=="discard" then
        set(a,c,"form","saveTask")
    elseif b.page=="form" and b.draft.title:find("%S") then set(a,c,"discard","back")
    else b.seed=nil openList(a,c,b) end
    return true
end
function M.act(a,c,b,id)
    if id=="refresh" then return M.refresh(a,c,b) end
    if id=="prevPage" or id=="nextPage" then
        return U.turn(a,c,b.page=="lists" and b.draft or b,id,b.page=="lists" and "list1" or "tick1")
    end
    if b.page=="list" then
        local pos=tonumber(id:match("^tick(%d+)$") or id:match("^row(%d+)$"))
        if id=="addTask" then return begin(a,c,b)
        elseif id=="today" or id=="all" then
            b.tab,b.index,a.focus,a.notice=id,1,"tick1",nil
            a:render(c)
        elseif id=="undo" and b.undo then return update(a,c,b,b.undo,"undo")
        elseif pos and a.frame.entries[pos] then
            local item=a.frame.entries[pos]
            b.lastFocus=id
            if id:match("^tick") then return update(a,c,b,item,"finish") end
            stop(a,b)
            b.current=item
            return set(a,c,"detail","completeTask")
        end
    elseif b.page=="detail" and id=="completeTask" then update(a,c,b,b.current,"finish")
    elseif b.page=="makeList" and id=="createList" then createList(a,c,b)
    elseif id=="discard" then openList(a,c,b)
    elseif b.page=="form" then
        local d=b.draft
        if id=="title" then
            U.keyboard(a,c,"Task title",d.title,256,function(_,value)
                d.title=value:gsub("%c"," "):match("^%s*(.-)%s*$")
                a.focus,a.notice="saveTask",nil
            end)
        elseif id=="chooseList" then
            d.index=1
            set(a,c,"lists","list1")
        elseif id=="today" or id=="tomorrow" then
            local day=D.today(c.clock:now())
            if not day then a.notice="Sync your reader clock." return a:render(c) end
            d.day=day+(id=="today" and 0 or 1)
            set(a,c,"form","saveTask")
        elseif id=="pickDay" then b.pick=d.day set(a,c,"pick","date"..d.day)
        elseif id=="saveTask" then
            if not d.title:find("%S") then return M.act(a,c,b,"title") end
            return update(a,c,b,d,"create")
        end
    elseif b.page=="pick" then
        if id=="prevDate" or id=="nextDate" then
            b.pick=D.clamp(D.nextMonth(b.pick,id=="prevDate" and -1 or 1))
            set(a,c,"pick","date"..b.pick)
        elseif id:match("^date%-?%d+$") then
            b.draft.day=tonumber(id:sub(5))
            set(a,c,"form","saveTask")
        end
    elseif b.page=="lists" and id:match("^list%d+$") then
        b.draft.list=b.writable[(b.draft.index-1)*7+tonumber(id:sub(5))]
        set(a,c,"form","saveTask")
    end
end
function M.input(a,c,b,ev)
    if b.page~="pick" then return false end
    if ev.gesture=="swipe_left" or ev.gesture=="swipe_right" then
        M.act(a,c,b,ev.gesture=="swipe_left" and "nextDate" or "prevDate")
        return true
    end
    local step=ev.type=="key" and ({left=-1,right=1,up=-7,down=7})[ev.key]
    local day=(a.focus or ""):match("^date(%-?%d+)$")
    if step and day then
        b.pick=D.clamp(tonumber(day)+step)
        a.keys=true
        set(a,c,"pick","date"..b.pick)
        return true
    end
end
function M.draw(...) return require("lib.task_views").draw(...) end
return M
