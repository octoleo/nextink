-- Shared by the interactive reader and the optional lock-screen sync.
-- Every stage releases its one HTTP slot before starting the next stage.
local DAV = require("lib.caldav")
local Dates = require("lib.dates")
local ICal = require("lib.ical")
local A = {}
local function try(fn,...)
    local ok,a,b = pcall(fn,...)
    if ok then return a,b end
end
local function fail(r, fallback)
    if r.status==401 or r.status==403 then return "Calendar access denied. Check this login." end
    if r.status==404 or r.status==405 then return "CalDAV is unavailable at this address." end
    if r.large then return "Calendar data exceeds reader capacity." end
    if r.temporary then return "Cannot reach Calendar. Retrying…" end
    return fallback or "Cannot read the calendar response."
end
-- A collection tag lets an unchanged calendar answer a refresh without
-- downloading an entire month. Absence of a reliable tag falls back to REPORT.
function A.collections(ctx,base,hidden,home,addresses,send,done)
    send(ctx,"davList",DAV.list(home),function(x,reply)
        local calendars,limited = try(DAV.getList,base,home,reply.data)
        if reply.error or not calendars then return done(x,nil,fail(reply),reply) end
        if #calendars==0 then return done(x,nil,"No event calendars found.",reply) end
        local parts,complete={},not limited
        for _,cal in ipairs(calendars) do
            cal.key=x.hex:encode(x.hash:sha256(cal.path)):sub(1,24)
            if hidden and hidden[cal.key]~=nil then cal.enabled=not hidden[cal.key] end
            if cal.enabled then
                if not cal.revision or #cal.revision==0 or #cal.revision>512 then complete=false
                else parts[#parts+1]=cal.key.."="..cal.revision end
            end
            cal.revision=nil
        end
        local revision
        if complete and #parts>0 then
            table.sort(parts)
            revision=x.hex:encode(x.hash:sha256(table.concat(parts,"\0"))):sub(1,32)
        end
        return done(x,{calendars=calendars,addresses=addresses,limited=limited,home=home,revision=revision,tagged=revision~=nil})
    end)
end
function A.discover(ctx,base,hidden,send,done)
    send(ctx,"davPrincipal",DAV.principal(),function(c,r)
        local p = not r.error and try(DAV.getPrincipal,base,r.data)
        if not p then return done(c,nil,fail(r),r) end
        send(c,"davHome",DAV.home(p),function(cc,rr)
            local home,addresses = try(DAV.getHome,base,rr.data)
            if rr.error or not home then return done(cc,nil,fail(rr),rr) end
            A.collections(cc,base,hidden,home,addresses,send,done)
        end)
    end)
end

-- For a large calendar split only the requested range. Event resources can
-- overlap adjacent slices. Deduplicate by calendar, resource and recurrence.
function A.load(ctx,base,book,day,send,done)
    local first,last = Dates.window(day)
    local offset = ctx.clock:now().offset_minutes
    local result={first=first,last=last,offset=offset,events={},limited=book.limited,revision=book.revision}
    -- The tag belongs to one discovery. Never attach it to subsequent
    -- reads after a write or a change to the local calendar selection.
    book.revision=nil
    local todo,seen,requests,spent = {},{},0,0
    for i=#book.calendars,1,-1 do
        local cal=book.calendars[i]
        if cal.enabled then todo[#todo+1]={cal=cal,a=first,b=last} end
    end
    if #todo==0 then return done(ctx,nil,"Choose a calendar to display.") end
    local function nextPage(c)
        if #todo==0 or requests>=48 or #result.events>=320 or spent>215000 then
            if #todo>0 then result.limited=true end
            table.sort(result.events, Dates.order)
            return done(c,result)
        end
        local slice=table.remove(todo)
        local cal=slice.cal
        requests=requests+1
        send(c,"davEvents",DAV.query(cal.path,slice.a,slice.b,offset),function(cc,r)
            if r.large and slice.b-slice.a>1 then
                local mid=(slice.a+slice.b)//2
                todo[#todo+1]={cal=cal,a=mid,b=slice.b}
                todo[#todo+1]={cal=cal,a=slice.a,b=mid}
                return nextPage(cc)
            end
            if r.error then
                if r.temporary or r.status==401 or #book.calendars==1 then return done(cc,nil,fail(r),r) end
                result.limited=true
                result.problem=fail(r,"Some calendars could not load.")
                return nextPage(cc)
            end
            local big=#r.data>24000
            if big and cc.gc then cc.gc:collect() end
            local batch=0
            local function visit(path,tag,raw)
                local valid=ICal.each(raw,offset,book.addresses,function(e)
                    -- Networked sleep callbacks have a one-second ceiling.
                    -- Resume a large report in short batches within the same
                    -- sleep session. The last complete frame stays available.
                    if cc.lock then
                        batch=batch+1
                        if batch>8 then batch=1 coroutine.yield() end
                    end
                    if e.start>=last*1440 or e.finish<=first*1440 then return end
                    local key=path.."\n"..(e.recurrence or e.uid)
                    if seen[key] then return end
                    if #result.events>=320 or spent>215000 then return false end
                    seen[key]=true
                    e.path,e.tag,e.calendar=path,tag,cal
                    if cc.lock then e.notes="" end
                    spent=spent+#key+#e.title+#e.notes+#e.location+240
                    result.events[#result.events+1]=e
                end)
                if not valid then result.limited=true end
                return #result.events<320 and spent<=215000
            end
            local function finish(x,ok)
                r.data=nil
                if not ok then result.limited=true end
                if big and x.gc then x.gc:collect() end
                if big and x.lock then
                    x:after(1,nextPage)
                else nextPage(x) end
            end
            if not cc.lock then
                return finish(cc,try(DAV.each,base,cal.path,r.data,visit))
            end
            local work=coroutine.create(function() return DAV.each(base,cal.path,r.data,visit) end)
            local function step(x)
                local running,ok=coroutine.resume(work)
                if running and coroutine.status(work)=="suspended" then x:after(1,step)
                else finish(x,running and ok) end
            end
            step(cc)
        end)
    end
    nextPage(ctx)
end

function A.contains(data,day,offset)
    if not data or data.offset~=offset then return false end
    local first,last=Dates.month(day)
    return data.first<=Dates.week(first) and data.last>=Dates.week(last-1)+7
end
function A.invitations(data,day)
    local list,found={},{}
    local first,last
    if day then first,last=Dates.month(day) end
    if data then
        for _,e in ipairs(data.events) do
            if e.part=="NEEDS-ACTION" and not found[e.path] and
                (not day or e.start<last*1440 and e.finish>first*1440) then
                list[#list+1]=e
                found[e.path]=true
            end
        end
    end
    return list
end
return A
