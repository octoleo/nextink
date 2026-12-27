-- Read open tasks using the same CalDAV home as Calendar. Directory
-- refreshes check current permissions even when the tasks have not changed.
local DAV=require("lib.caldav")
local A=require("lib.agenda")
local D=require("lib.dates")
local T=require("lib.todo")
local S={}
local function digest(c,s)
    return c.hex:encode(c.hash:sha256(s)):sub(1,32)
end
local function revision(c,book)
    if book.listsLimited then return end
    local parts={}
    for _,list in ipairs(book.lists) do
        local v=list.revision
        if not v or v=="" or #v>512 then return end
        parts[#parts+1]=list.path.."="..v
    end
    table.sort(parts)
    return digest(c,table.concat(parts,"\0"))
end
local function errorText(r)
    if r.status==403 or r.status==401 then return "Access to Tasks was denied." end
    if r.status==429 then return "Server busy. Retrying later." end
    if r.large then return "Task list too large for this reader." end
    if r.temporary then return "Offline. Retrying automatically." end
    return "Could not load tasks. Try Refresh."
end

-- On oversized responses, get only the resource names first and split
-- multiget into small batches. Never write a partial report back to DAV.
local function multiget(base,list,paths)
    local root=base:match("^https://[^/]+(.*)$")
    local xml={'<c:calendar-multiget xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">',
        '<d:prop><d:getetag/><c:calendar-data/></d:prop>'}
    for _,path in ipairs(paths) do
        xml[#xml+1]="<d:href>"..(root..path):gsub("&","&amp;").."</d:href>"
    end
    xml[#xml+1]="</c:calendar-multiget>"
    return {method="REPORT",depth="1",path=list.path,body=table.concat(xml)}
end

function S.load(ctx,account,book,old,send,defer,done)
    local now=ctx.clock:now()
    local minute=D.now(now)
    if not minute then return done(ctx,nil,"Sync the reader clock.") end
    local rev=revision(ctx,book)
    local canReuse=old and not old.limited and old.checked and old.checked<=minute and minute-old.checked<360
        and old.day==D.today(now) and old.offset==now.offset_minutes and old.discovered==book.discovered
    local function meta()
        return {day=D.today(now),minute=minute,checked=minute,offset=now.offset_minutes,revision=rev,
            discovered=book.discovered,items={},tags={},limited=book.listsLimited}
    end
    if canReuse and old.preview and rev and old.revision==rev then
        local copy={}
        for k,v in pairs(old) do copy[k]=v end
        copy.minute=minute
        return done(ctx,copy)
    end
    local result=meta()
    local queue,seen,reuse={}, {}, {}
    local requests,bytes=0,0
    local function record(t)
        if seen[t.path] then return true end
        if #result.items>=192 or bytes>110000 then result.limited=true return false end
        seen[t.path]=true
        bytes=bytes+#t.path+#t.uid+#t.title+#(t.tag or "")+200
        result.items[#result.items+1]=t
        return true
    end
    for i=#book.lists,1,-1 do
        local list=book.lists[i]
        local tag=list.revision
        if tag and tag~="" and #tag<=512 then result.tags[list.path]=tag end
        if canReuse and not old.preview and old.tags and result.tags[list.path] and old.tags[list.path]==tag then
            reuse[list.path]=list
            result.checked=old.checked
        else queue[#queue+1]={list=list} end
    end
    if next(reuse) then
        for _,t in ipairs(old.items) do
            if reuse[t.list.path] then record(t) end
        end
    end
    local function nextBatch(c)
        if #queue==0 or requests>=48 or #result.items>=192 or bytes>110000 then
            if #queue>0 then result.limited=true end
            for _,t in ipairs(result.items) do
                t.list=reuse[t.list.path] or t.list
            end
            table.sort(result.items,T.order)
            return done(c,result)
        end
        local batch=table.remove(queue)
        local list=batch.list
        local req=batch.paths and multiget(account.base,list,batch.paths) or T.query(list.path)
        if batch.index then req.body=req.body:gsub("<c:calendar%-data>.-</c:calendar%-data>","") end
        requests=requests+1
        send(c,"davTasks",req,function(x,r)
            local function later()
                if defer then return defer(x,nextBatch) end
                return nextBatch(x)
            end
            if r.large and not batch.index then
                if not batch.paths then queue[#queue+1]={list=list,index=true}
                elseif #batch.paths>1 then
                    local half=#batch.paths//2
                    queue[#queue+1]={list=list,paths={table.unpack(batch.paths,half+1)}}
                    queue[#queue+1]={list=list,paths={table.unpack(batch.paths,1,half)}}
                else result.limited=true end
                return later()
            end
            if r.error then
                if not r.temporary and r.status~=401 and #book.lists>1 then
                    result.limited=true
                    return later()
                end
                return done(x,nil,errorText(r),r)
            end
            local paths,count={},0
            local pause=defer and #r.data>12000
            local function visit(path,tag,raw)
                count=count+1
                if pause and count%(x.lock and 7 or 16)==0 then coroutine.yield() end
                if batch.index then
                    if #paths>=192 then result.limited=true return false end
                    paths[#paths+1]=path
                    return true
                end
                local task=T.parse(raw,result.offset)
                if not task then result.limited=true
                elseif not task.done and not task.cancelled then
                    task.list,task.path,task.tag=list,path,tag
                    return record(task)
                end
                return true
            end
            local function read() return DAV.each(account.base,list.path,r.data,visit,batch.index) end
            local function finish(cc,ok,valid)
                r.data=nil
                if not ok then return done(cc,nil,"Could not read task data.") end
                if not valid then result.limited=true end
                if batch.index then
                    for n=(#paths-1)//12,0,-1 do
                        queue[#queue+1]={list=list,paths={table.unpack(paths,n*12+1,math.min(n*12+12,#paths))}}
                    end
                end
                if pause then return defer(cc,nextBatch) end
                return nextBatch(cc)
            end
            if not pause then return finish(x,pcall(read)) end
            local thread=coroutine.create(read)
            local function step(cc)
                local ok,valid=coroutine.resume(thread)
                if ok and coroutine.status(thread)=="suspended" then defer(cc,step)
                else finish(cc,ok,valid) end
            end
            step(x)
        end)
    end
    nextBatch(ctx)
end
function S.sync(ctx,account,remember,book,old,send,defer,done)
    A.directory(ctx,account,ctx.state.hidden,book,remember,send,function(c,fresh,msg,r)
        if not fresh then return done(c,nil,msg,r) end
        S.load(c,account,fresh,old,send,defer,function(x,data,err,reply)
            return done(x,data,err,reply,fresh)
        end)
    end)
end
return S
