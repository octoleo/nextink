-- The calendar projection contains no chat text, credentials or descriptions.
-- Saved only for readers with a saved login. Hidden titles never reach a face.
local tr = require("lib.locale").t
local D = require("lib.dates")
local I = require("lib.ical")
local Art = require("lib.calendar_art")
local F = {}
local file,context="calendar-view.bin","nextink.calendar.v1"
local names={"next","day","week","month","updates"}
local function key(ctx)
    local id=ctx.device.id_for_app
    if not ctx.crypto or type(id)~="string" or #id~=32 then return end
    return ctx.hash:sha256(context.."\0"..id)
end
local function selection(ctx)
    local list={}
    for key,hidden in pairs(ctx.state.hidden or {}) do
        list[#list+1]=key..(hidden and "-" or "+")
    end
    table.sort(list)
    return ctx.hex:encode(ctx.hash:sha256(table.concat(list))):sub(1,16)
end
F.selection=selection
function F.save(ctx,sheet)
    local k=key(ctx)
    if not k then return false end
    local nonce=ctx.random:bytes(12)
    local json=ctx.json:encode(sheet)
    if not nonce or not json or #json>65536 then return false end
    local encrypted=ctx.crypto:aes_gcm_encrypt(k,nonce,json,context)
    return encrypted and ctx.storage:write(file,nonce..encrypted)==true
end
function F.read(ctx)
    local k=key(ctx)
    if not k then return end
    local b=ctx.storage:read(file)
    if not b or #b<29 or #b>65564 then return end
    local content=ctx.crypto:aes_gcm_decrypt(k,b:sub(1,12),b:sub(13),context)
    if not content then return end
    local sheet=ctx.json:decode(content)
    if type(sheet)~="table" or type(sheet.events)~="table" or type(sheet.first)~="number"
        or type(sheet.titles)~="boolean" or sheet.titles~=(ctx.state.faceTitles==true) then return end
    if (sheet.locale or "en")~=ctx.i18n.locale then return end
    if sheet.offset~=ctx.clock:now().offset_minutes or sheet.filter~=selection(ctx) then return end
    return sheet
end
function F.clearWidgets(ctx)
    local ok=true
    if ctx.widget then
        for _,name in ipairs(names) do
            local cleared,err=ctx.widget:clear(name)
            if not cleared and err~="not_supported" and err~="not_found" then ok=false end
        end
    end
    return ok
end
function F.erase(ctx)
    local ok=ctx.storage:remove(file)
    return F.clearWidgets(ctx) and ok==true
end
function F.clear(ctx)
    ctx.state.tasksOn,ctx.state.taskTitles,ctx.state.taskList,ctx.state.reopenFiles=nil,nil,nil,nil
    local cleared=require("lib.task_faces").clear(ctx)
    ctx.state.mode,ctx.state.hidden,ctx.state.calendarOnly,ctx.state.resumeCalendar=nil,nil,nil,nil
    ctx.state.faceTitles,ctx.state.sleepNet,ctx.state.noWidgets=nil,nil,nil
    ctx.state.homeView,ctx.state.sleepView=nil,nil
    return F.erase(ctx) and cleared
end
local function hash(ctx,s)
    return ctx.hex:encode(ctx.hash:sha256(s)):sub(1,16)
end

-- The account's address set, selected calendars, day and privacy switch
-- must all agree before a saved preview can participate in a refresh.
local function fresh(ctx,old,discovered)
    local clock=ctx.clock:now()
    local minute=D.now(clock)
    if not minute or not old or old.day~=D.today(clock)
        or old.offset~=clock.offset_minutes or old.titles~=(ctx.state.faceTitles==true)
        or old.filter~=selection(ctx) or not old.checked or minute<old.minute
        or minute-old.checked>=360 or old.discovered~=discovered then return end
    return minute
end

function F.reuse(ctx,old,revision,discovered)
    local minute=fresh(ctx,old,discovered)
    if not minute or not revision or old.revision~=revision then return end
    local sheet={}
    for k,v in pairs(old) do sheet[k]=v end
    sheet.minute,sheet.saved=minute,nil
    return sheet
end

-- Sleep starts a new VM on every wake. Use only privacy-filtered events
-- and per-day counts from intact, tagged calendars. A truncated shortlist
-- must always be rebuilt in full when the calendar set changes.
function F.unchanged(ctx,old,book)
    if not book.revision or not fresh(ctx,old,book.discovered)
        or not old.parts or old.crowded then return end
    local keep={}
    for _,cal in ipairs(book.calendars) do
        local part=cal.enabled and old.parts[cal.key]
        local tag=book.tags and book.tags[cal.path]
        if part and tag and part.tag==hash(ctx,tag) then keep[cal.key]=part end
    end
    if next(keep) then return keep end
end

local function display(ctx,e)
    return ctx.state.faceTitles and not e.private and I.cut(e.title:gsub("%s+"," "),96) or tr("face.busy")
end
-- Reserve space for the first items of every day, then favor upcoming
-- events. A full week of past meetings must not displace today's reminder.
local function shortlist(events,day,t)
    local list,from,through={},D.week(day),day+8
    for _,e in ipairs(events) do
        if e.start<through*1440 and e.finish>from*1440 and e.part~="DECLINED" then list[#list+1]=e end
    end
    if #list<=96 then return list end
    local chosen,total={},0
    local function take(e)
        if not chosen[e] and total<96 then chosen[e],total=true,total+1 end
    end
    for d=from,through-1 do
        local count=0
        for _,e in ipairs(list) do
            if D.covers(e,d) and (d<day or e.finish>t) then
                take(e)
                count=count+1
                if d<day or count>=5 then break end
            end
        end
    end
    for _,e in ipairs(list) do if e.finish>t then take(e) end end
    for i=#list,1,-1 do take(list[i]) end
    local result={}
    for _,e in ipairs(list) do if chosen[e] then result[#result+1]=e end end
    return result,true
end

function F.project(ctx,data,old)
    local clock=ctx.clock:now()
    local day=D.today(clock)
    if not day or not data or data.limited or data.offset~=clock.offset_minutes then return end
    -- Browsing another month can include today in its surrounding week.
    -- Never overwrite the full preview with that small overlap.
    local first,last=D.window(day)
    if data.first>first or data.last<last then return end
    local t=D.now(clock)
    local sheet={day=day,locale=ctx.i18n.locale,minute=t,checked=data.checked or t,revision=data.revision,first=data.first,last=data.last,
        offset=data.offset,discovered=data.discovered,filter=selection(ctx),counts={},events={},invitations=0,
        changes={},known={},titles=ctx.state.faceTitles==true}
    if old and (old.titles~=sheet.titles or old.offset~=sheet.offset or old.filter~=sheet.filter or
        not old.known or old.minute>t or t-old.minute>2880) then old=nil end
    local candidates=data.events
    if data.retained then
        -- A wake that crossed midnight cannot safely merge two days.
        if not fresh(ctx,old,data.discovered) then return end
        sheet.checked=old.checked
        candidates={}
        for _,e in ipairs(data.events) do candidates[#candidates+1]=e end
        for _,e in ipairs(old.events) do
            if data.retained[e.source] then candidates[#candidates+1]=e end
        end
        table.sort(candidates,D.order)
    end
    if data.revision and data.tags then
        -- Store digests, never a calendar URL, account, address, or raw tag.
        local groups={}
        sheet.parts={}
        for path,tag in pairs(data.tags) do
            local key=ctx.hex:encode(ctx.hash:sha256(path)):sub(1,24)
            sheet.parts[key]=data.retained and data.retained[key] or {tag=hash(ctx,tag),counts={}}
        end
        for _,e in ipairs(data.events) do
            local key=e.calendar.key
            groups[key]=groups[key] or {}
            groups[key][#groups[key]+1]=e
        end
        local count=0
        for key,part in pairs(sheet.parts) do
            local group=groups[key]
            if group then
                part.size=#group
                local byDay=Art.count(group,data.first,data.last)
                for d=data.first,data.last-1 do part.counts[d-data.first+1]=byDay[d] or 0 end
            end
            count=count+(part.size or 0)
            for i=1,data.last-data.first do sheet.counts[i]=(sheet.counts[i] or 0)+(part.counts[i] or 0) end
        end
        if count>320 then return end
    else
        local counts=Art.count(data.events,data.first,data.last)
        for n=data.first,data.last-1 do sheet.counts[#sheet.counts+1]=counts[n] or 0 end
    end
    local seen,changed={},{}
    local function change(id,kind,title,start)
        if changed[id] or #sheet.changes>=4 then return end
        changed[id]=true
        sheet.changes[#sheet.changes+1]={id=id,kind=kind,title=title,at=t,start=start}
    end
    local visible,crowded=shortlist(candidates,day,t)
    sheet.crowded=crowded
    for _,e in ipairs(visible) do
        local entry,signature
        if e.id and e.source then
            entry,signature=e,old.known[e.id]
        else
            local id=hash(ctx,e.path.."\0"..(e.recurrence or e.uid))
            signature=hash(ctx,table.concat({e.title,e.start,e.finish,e.location or "",e.part or "",tostring(e.all),tostring(e.private)},"\0"))
            entry={start=e.start,finish=e.finish,all=e.all,title=display(ctx,e),invited=e.part=="NEEDS-ACTION",
                id=id,alarm=hash(ctx,e.uid),source=sheet.parts and e.calendar.key}
        end
        local id=entry.id
        if entry.invited and entry.finish>t and not seen[entry.alarm] then
            sheet.invitations=sheet.invitations+1
            seen[entry.alarm]=true
        end
        sheet.events[#sheet.events+1]=entry
        sheet.known[id]=signature
        if old and not old.crowded and e.finish>t and old.known[id]~=signature
            and e.start<(old.day+8)*1440 and not entry.invited then
            change(id,old.known[id] and "Changed" or "Added",entry.title,e.start)
        end
    end
    if old then
        if not sheet.crowded then
            for _,entry in ipairs(old.events) do
                if entry.id and entry.finish>t and not sheet.known[entry.id] then
                    -- The event may have become private, been removed or
                    -- moved out of view. Never repeat its former title.
                    change(entry.id,"Removed",tr("face.gone"),entry.start)
                end
            end
        end
        for _,entry in ipairs(old.changes or {}) do
            if #sheet.changes<4 and entry.id and not changed[entry.id] and t-entry.at<=120
                and (entry.kind=="Removed" and not sheet.known[entry.id] or
                sheet.known[entry.id] and old.known[entry.id]==sheet.known[entry.id]) then
                sheet.changes[#sheet.changes+1]=entry
            end
        end
        sheet.alerts=old.alerts
    end
    return sheet
end
-- Timelines take care of the clock between changes. Keep Live Home
-- from rewriting the card and rasterizing a month on every minute tick.
function F.same(old,sheet)
    if not old or not sheet or old.day~=sheet.day or old.offset~=sheet.offset
        or old.titles~=sheet.titles or old.filter~=sheet.filter or old.minute>sheet.minute
        or #old.events~=#sheet.events or #old.counts~=#sheet.counts then return false end
    for i,n in ipairs(old.counts) do if sheet.counts[i]~=n then return false end end
    for i,v in ipairs(old.events) do
        local id=sheet.events[i].id
        if v.id~=id or old.known[id]~=sheet.known[id] then return false end
    end
    return F.sameAlerts(old.alerts,sheet.alerts)
end

function F.sameAlerts(first,last)
    local a,b=first or {},last or {}
    if #a~=#b then return false end
    for i,v in ipairs(a) do if v.at~=b[i].at or v.alarm~=b[i].alarm then return false end end
    return true
end

-- Do not touch the SD card every time someone presses Refresh.
function F.store(ctx,sheet,old)
    local saved=old and (old.saved or old.minute)
    if saved and not ctx.lock and old.revision==sheet.revision and old.discovered==sheet.discovered
        and sheet.minute-saved<15 and F.same(old,sheet) then
        sheet.saved=saved
        return true
    end
    return F.save(ctx,sheet)
end

function F.counts(sheet)
    local counts={}
    if sheet then
        for i,n in ipairs(sheet.counts) do counts[sheet.first+i-1]=n end
    end
    return counts
end
-- Only DAV and Calendar notices. Never acknowledge or dismiss a notification.
function F.alerts(ctx,list)
    local out={}
    if type(list)~="table" then return nil end
    for i=1,math.min(80,#list) do
        local item=list[i]
        if type(item)=="table" and (item.app=="calendar" or item.app=="dav" and
            (item.object_type=="dav" or item.object_type=="calendar" or item.object_type=="calendar_event")) then
            local at=type(item.datetime)=="string" and item.datetime or ""
            local y,m,d,h,minute,sign,oh,om=at:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):%d%d([%+%-Z])(%d*):?(%d*)")
            local day=y and D.parseDate(y..m..d)
            if day then
                local diff=((tonumber(oh) or 0)*60+(tonumber(om) or 0))*(sign=="-" and -1 or 1)
                local t=day*1440+tonumber(h)*60+tonumber(minute)-diff+ctx.clock:now().offset_minutes
                local now=D.now(ctx.clock:now())
                if now and now-t>=-2 and now-t<=180 then
                    -- Nextcloud DAV uses the SHA-256 of the event UID for
                    -- reminders. Match only against the permitted projection.
                    -- Never copy raw notification subjects, names or locations.
                    local id=item.object_id
                    local alarm=type(id)=="string" and #id==64 and id:match("^%x+$") and id:sub(1,16):lower() or nil
                    out[#out+1]={at=t,alarm=alarm}
                    if #out==3 then break end
                end
            end
        end
    end
    return out
end
local changes={Added="face.add",Removed="face.remove",Changed="face.change"}
function F.stream(sheet,clock)
    local rows={}
    if not sheet then return rows end
    local t=D.now(clock)
    local used={}
    local function add(label,title,time,id,kind)
        if #rows>=12 or id and used[id] then return end
        if id then used[id]=true end
        rows[#rows+1]={label=label,title=title,time=time,kind=kind}
    end
    for _,a in ipairs(sheet.alerts or {}) do
        if t-a.at<=180 then
            local match
            if a.alarm then
                for _,e in ipairs(sheet.events) do
                    if e.alarm==a.alarm and e.finish>t then match=e break end
                end
            end
            if match then add(tr("cal.remind"),match.title,D.when(match,t//1440,clock),match.id,"reminder")
            elseif not a.alarm then add(tr("cal.remind"),tr("face.alert"),D.time(a.at,clock),nil,"reminder") end
        end
    end
    for _,e in ipairs(sheet.events) do
        if not e.all and e.finish>t and e.start<=t+15 then
            local active=e.start<=t
            add(active and tr("time.now") or tr("face.in",{n=e.start-t}),
                e.title,D.time(e.start,clock),e.id,active and "now" or "soon")
        end
    end
    for _,e in ipairs(sheet.events) do
        if e.invited and e.finish>t then
            add(tr("cal.invitation"),e.title,D.label(e.start//1440),e.id,"invitation")
        end
    end
    for _,e in ipairs(sheet.changes) do
        if t-e.at<=120 and changes[e.kind] then add(tr(changes[e.kind]),e.title,D.label(e.start//1440),e.id) end
    end
    for _,e in ipairs(sheet.events) do
        if not e.invited and (e.all and e.finish>t or e.start>t+15) then
            add(e.start//1440<=t//1440 and tr("time.today") or D.label(e.start//1440),e.title,D.when(e,t//1440,clock),e.id)
        end
    end
    return rows
end
function F.present(sheet,t)
    if sheet and t.valid and sheet.offset==t.offset_minutes and D.today(t)>=sheet.day and D.today(t)<sheet.day+2 then
        return {day=sheet.day,minute=sheet.minute,crowded=sheet.crowded,counts=F.counts(sheet),events=sheet.events,stream=F.stream(sheet,t)}
    end
end
-- Drawing the month bitmap and writing five tiles can cost a whole
-- frame. Publish after the foreground view, and only when it is useful.
function F.schedule(a,ctx,sheet,owner)
    if a.tileTimer then a.tileTimer:cancel() a.tileTimer=nil end
    if ctx.lock or not ctx.widget or ctx.state.noWidgets then return end
    local old=a.published
    if old and sheet.minute-old.minute<15 and F.same(old,sheet) then return end
    local account=a.account
    a.tileTimer=ctx:after(30,function(c)
        a.tileTimer=nil
        if not account or a.account~=account or c.state.noWidgets
            or sheet.titles~=(c.state.faceTitles==true) or sheet.filter~=selection(c) then return end
        if F.publish(c,sheet) then a.published=sheet
        else owner.faceProblem=tr("face.partial") end
    end)
end

function F.publish(ctx,sheet)
    if ctx.lock or not ctx.widget or ctx.state.noWidgets then return true end
    if not sheet then return false end
    ctx.budget:extend()
    return require("lib.widget_data").publish(ctx,sheet,F)
end
return F
