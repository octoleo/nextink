-- Shared by the interactive reader and the optional lock-screen sync.
-- Every stage releases its one HTTP slot before starting the next stage.
local DAV = require("lib.caldav")
local Dates = require("lib.dates")
local ICal = require("lib.ical")
local Session = require("lib.session")
local A = {}
local function try(fn,...)
    local ok,a,b,c,d = pcall(fn,...)
    if ok then return a,b,c,d end
end
local function fail(r, fallback)
    if r.status==401 or r.status==403 then return "Calendar access denied. Check this login." end
    if r.status==404 or r.status==405 then return "CalDAV is unavailable at this address." end
    if r.large then return "Calendar data exceeds reader capacity." end
    if r.status==429 or r.retry then return "Server busy. Retrying later." end
    if r.code=="no_network" then return "Wi-Fi disconnected. Retrying…" end
    if r.code=="timeout" then return "Calendar timed out. Retrying…" end
    if r.temporary then return "Cannot reach Calendar. Retrying…" end
    return fallback or "Cannot read the calendar response."
end
-- A collection tag lets an unchanged calendar answer a refresh without
-- downloading an entire month. Absence of a reliable tag falls back to REPORT.
function A.collections(ctx,base,hidden,home,addresses,send,done)
    send(ctx,"davList",DAV.list(home),function(x,reply)
        local calendars,limited,lists,listsLimited = try(DAV.getList,base,home,reply.data)
        if reply.error or not calendars then return done(x,nil,fail(reply),reply) end
        local parts,tags,complete={},{},not limited
        for _,cal in ipairs(calendars) do
            cal.key=x.hex:encode(x.hash:sha256(cal.path)):sub(1,24)
            if hidden and hidden[cal.key]~=nil then cal.enabled=not hidden[cal.key] end
            if cal.enabled then
                if not cal.revision or #cal.revision==0 or #cal.revision>512 then complete=false
                else
                    parts[#parts+1]=cal.key.."="..cal.revision
                    tags[cal.path]=cal.revision
                end
            end
            cal.revision=nil
        end
        local revision
        if complete and #parts>0 then
            table.sort(parts)
            revision=x.hex:encode(x.hash:sha256(table.concat(parts,"\0"))):sub(1,32)
        end
        return done(x,{calendars=calendars,addresses=addresses,limited=limited,home=home,revision=revision,tags=tags,
            lists=lists,listsLimited=listsLimited})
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

-- Principal and home-set discovery are stable across refreshes. Recheck
-- membership, privileges and collection tags on every explicit sync.
function A.directory(ctx,account,hidden,book,remember,send,done)
    local base,now=account.base,Dates.now(ctx.clock:now())
    local route=book and not book.cached and book or (remember and Session.route(ctx,account))
    local function discover(c)
        A.discover(c,base,hidden,send,function(x,fresh,err,r)
            if fresh and now then
                fresh.discovered=now
                if remember then
                    Session.saveRoute(x,account,{home=fresh.home,addresses=fresh.addresses,discovered=now})
                end
            end
            done(x,fresh,err,r)
        end)
    end
    if type(route)~="table" or not DAV.validHome(base,route.home)
        or type(route.addresses)~="table" or type(route.discovered)~="number"
        or not now or now<route.discovered or now-route.discovered>=360 then
        return discover(ctx)
    end
    A.collections(ctx,base,hidden,route.home,route.addresses,send,function(c,fresh,err,r)
        if fresh then
            fresh.discovered=route.discovered
        elseif r and not r.retry and (r.status==404 or r.status==410 or r.status==403
            or r.status==301 or r.status==308 or not r.error) then
            -- Never follow a redirect with credentials. Start again at
            -- this installation's root, once, if the old route is stale.
            return discover(c)
        end
        done(c,fresh,err,r)
    end)
end

-- For a large calendar split only the requested range. Event resources can
-- overlap adjacent slices. Deduplicate by calendar, resource and recurrence.
function A.load(ctx,base,book,day,send,done,options)
    options=options or {}
    local old,defer=options.previous,options.defer
    local first,last = Dates.window(day)
    local clock=ctx.clock:now()
    local offset,now=clock.offset_minutes,Dates.now(clock)
    local result={first=first,last=last,offset=offset,events={},limited=book.limited,revision=book.revision,
        tags=book.tags,checked=now,discovered=book.discovered,retained=options.retained}
    -- Tags are usable once, directly after PROPFIND. Never attach a stale
    -- tag to a range fetched after a write, selection change or month turn.
    book.revision,book.tags=nil,nil
    local todo,seen,requests,spent = {},{},0,0
    local reuse={}
    local usable=old and not old.limited and old.first==first and old.last==last and old.offset==offset
        and old.discovered==book.discovered and old.checked and now and now>=old.checked
        and now-old.checked<360 and old.tags and result.tags
    local enabled=false
    for i=#book.calendars,1,-1 do
        local cal=book.calendars[i]
        if cal.enabled then
            enabled=true
            if usable and result.tags[cal.path] and result.tags[cal.path]==old.tags[cal.path] then
                reuse[cal.path]=cal
                result.checked=old.checked
            elseif not (options.retained and options.retained[cal.key]) then
                todo[#todo+1]={cal=cal,a=first,b=last}
            end
        end
    end
    if not enabled then return done(ctx,nil,#book.calendars==0 and "No event calendars found." or "Choose a calendar to display.",{noAccess=true}) end
    local function size(e)
        return #e.path+#(e.recurrence or e.uid)+1+#e.title+#e.notes+#e.location+240
    end
    if next(reuse) then
        -- Keep the previous view intact if another calendar now fails.
        for _,e in ipairs(old.events) do
            local cal=reuse[e.calendar.path]
            if cal then
                result.events[#result.events+1]=e
                spent=spent+size(e)
            end
        end
    end
    local function nextPage(c)
        if #todo==0 or requests>=48 or #result.events>=320 or spent>215000 then
            if #todo>0 then result.limited=true end
            -- A rename or permission change may leave getctag unchanged.
            -- Rebind only at commit, after every report has succeeded.
            for _,e in ipairs(result.events) do
                local current=reuse[e.calendar.path]
                if current then e.calendar=current end
            end
            if requests>0 then table.sort(result.events, Dates.order) else result.reused=true end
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
                if r.temporary or r.status==401 or r.status==403 or #book.calendars==1 then return done(cc,nil,fail(r),r) end
                result.limited=true
                result.problem=fail(r,"Some calendars could not load.")
                return nextPage(cc)
            end
            local big=#r.data>24000
            if big and cc.gc then cc.gc:collect() end
            local batch=0
            local pause=big and defer or nil
            if cc.lock then pause=function(x,fn) x:after(1,fn) end end
            local batchSize=cc.lock and 8 or 20
            local function visit(path,tag,raw)
                local valid=ICal.each(raw,offset,book.addresses,function(e)
                    -- Preserve the last complete frame during a large parse.
                    -- Sleep callbacks have a shorter, one-second budget.
                    if pause then
                        batch=batch+1
                        if batch>batchSize then batch=1 coroutine.yield() end
                    end
                    if e.start>=last*1440 or e.finish<=first*1440 then return end
                    local key=path.."\n"..(e.recurrence or e.uid)
                    if seen[key] then return end
                    if #result.events>=320 or spent>215000 then return false end
                    seen[key]=true
                    e.path,e.tag,e.calendar=path,tag,cal
                    if cc.lock then e.notes="" end
                    spent=spent+size(e)
                    result.events[#result.events+1]=e
                end)
                if not valid then result.limited=true end
                return #result.events<320 and spent<=215000
            end
            local function finish(x,ok)
                r.data=nil
                if not ok then result.limited=true end
                if big and x.gc then x.gc:collect() end
                if big and pause then pause(x,nextPage)
                else nextPage(x) end
            end
            if not pause then
                return finish(cc,try(DAV.each,base,cal.path,r.data,visit))
            end
            local work=coroutine.create(function() return DAV.each(base,cal.path,r.data,visit) end)
            local function step(x)
                local running,ok=coroutine.resume(work)
                if running and coroutine.status(work)=="suspended" then pause(x,step)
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
