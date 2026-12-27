-- VTODO resources share the account and DAV home with calendar events.
-- Ask only for open tasks. The server may return more fields than requested.
local tr = require("lib.locale").t
local D=require("lib.dates")
local I=require("lib.ical")
local W=require("lib.ical_write")
local T={}
local ns=' xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"'
local function props()
    local out={}
    for name in ("UID SUMMARY DTSTART DUE STATUS PERCENT-COMPLETE COMPLETED CLASS RRULE RDATE RECURRENCE-ID"):gmatch("%S+") do
        out[#out+1]='<c:prop name="'..name..'"/>'
    end
    return table.concat(out)
end
function T.query(path,range)
    return {method="REPORT",depth="1",path=path,body="<c:calendar-query"..ns..">"..
        '<d:prop><d:getetag/><c:calendar-data><c:comp name="VCALENDAR"><c:comp name="VTODO">'..
        props()..'</c:comp></c:comp></c:calendar-data></d:prop>'..
        '<c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VTODO">'..
        '<c:prop-filter name="COMPLETED"><c:is-not-defined/></c:prop-filter>'..
        (range or "")..'</c:comp-filter></c:comp-filter></c:filter></c:calendar-query>'}
end
function T.list(home,id)
    -- An extended MKCOL is supported by Nextcloud and by XTApp 2.18.
    return {method="MKCOL",path=home.."nextink-"..id.."/",
        body="<d:mkcol"..ns.."><d:set><d:prop><d:resourcetype><d:collection/><c:calendar/>"..
        "</d:resourcetype><d:displayname>Nextink</d:displayname>"..
        '<c:supported-calendar-component-set><c:comp name="VTODO"/></c:supported-calendar-component-set>'..
        "</d:prop></d:set></d:mkcol>"}
end
function T.create(uid,title,day,now)
    local stamp=W.stamp(now)
    return W.encode({"BEGIN:VCALENDAR","VERSION:2.0","PRODID:-//Nextink//Tasks//EN","BEGIN:VTODO",
        "UID:"..uid,"DTSTAMP:"..stamp,"CREATED:"..stamp,"SUMMARY:"..W.escape(title),
        "DUE;VALUE=DATE:"..D.ymd(day),"STATUS:NEEDS-ACTION","PERCENT-COMPLETE:0","END:VTODO","END:VCALENDAR"})
end

-- Only visit top-level properties of a single VTODO. Alarms may have
-- their own SUMMARY, STATUS and timestamps, which must survive a write.
local function inspect(raw,offset,change)
    if type(raw)~="string" or #raw>131072 or not utf8.len(raw) then return end
    local t,stack,out={}, {}, change and {}
    local found,closed,seq=0,false,0
    for row in I.unfold(raw):gmatch("[^\n]+") do
        local k,v,h=I.property(row)
        if not k or #stack>8 or closed then return end
        local depth=#stack
        local top=depth==2 and stack[2]=="VTODO"
        local keep=true
        if k=="BEGIN" then
            local part=v:upper()
            if depth==0 and part~="VCALENDAR" then return end
            if depth==1 then
                if part=="VTODO" then found=found+1
                elseif part~="VTIMEZONE" then return end
            end
            stack[depth+1]=part
        elseif k=="END" then
            if stack[depth]~=v:upper() then return end
            if top and change then
                local stamp=W.stamp(change)
                out[#out+1]="STATUS:COMPLETED"
                out[#out+1]="PERCENT-COMPLETE:100"
                out[#out+1]="COMPLETED:"..stamp
                out[#out+1]="DTSTAMP:"..stamp
                out[#out+1]="LAST-MODIFIED:"..stamp
                out[#out+1]="SEQUENCE:"..(seq+1)
            end
            stack[depth]=nil
            if depth==1 then closed=true end
        elseif depth==0 then return
        elseif top then
            if k=="UID" then
                if t.uid or #v>512 or v=="" then return end
                t.uid=v
            elseif k=="SUMMARY" then t.title=I.plain(v,384):gsub("%s+"," ")
            elseif k=="DUE" or k=="DTSTART" then
                local stamp,all=D.parse(v,offset)
                if not stamp then return end
                local zone=h:upper():find(";TZID=",1,true)~=nil and v:sub(-1)~="Z"
                if k=="DUE" then t.due,t.all,t.localZone=stamp,all,zone
                else t.start,t.startAll,t.startZone=stamp,all,zone end
            elseif k=="CLASS" and v:upper()~="PUBLIC" then t.private=true
            elseif k=="STATUS" then
                t.cancelled=v:upper()=="CANCELLED"
                t.done=t.done or v:upper()=="COMPLETED"
            elseif k=="COMPLETED" or k=="PERCENT-COMPLETE" and tonumber(v)==100 then t.done=true
            elseif k=="RRULE" or k=="RDATE" or k=="RECURRENCE-ID" then t.series=true
            elseif k=="SEQUENCE" then
                seq=tonumber(v)
                if not seq or seq<0 or seq>2147483646 or not math.tointeger(seq) then return end
            end
            if change and (k=="STATUS" or k=="PERCENT-COMPLETE" or k=="COMPLETED"
                or k=="DTSTAMP" or k=="LAST-MODIFIED" or k=="SEQUENCE") then keep=false end
        end
        if out and keep then out[#out+1]=row end
    end
    if not closed or found~=1 or not t.uid then return end
    if not t.title or not t.title:find("%S") then t.title=tr("task.blank") end
    if change then
        if t.done or t.cancelled or t.series then return end
        return t,W.encode(out)
    end
    return t
end
function T.parse(raw,offset)
    return inspect(raw,offset)
end
function T.complete(raw,uid,clock)
    if #raw>65536 then return end
    local t,body=inspect(raw,clock.offset_minutes,clock)
    if t and t.uid==uid and #body<=65536 then return body end
end
function T.today(t,day)
    return t.due and t.due//1440<=day or t.start and t.start//1440<=day
end
function T.overdue(t,day)
    return t.due and t.due//1440<day
end
function T.label(t,day,clock)
    local stamp=t.due or t.start
    if not stamp then return tr("task.no_date") end
    local d=stamp//1440
    local text=d==day and tr("time.today") or d==day+1 and tr("time.tomorrow") or D.label(d,D.parts(d)~=D.parts(day))
    local timed=t.due and not t.all or not t.due and not t.startAll
    if timed and d==day then
        text=D.time(stamp,clock)
        if t.due and t.localZone or not t.due and t.startZone then text=tr("task.local",{time=text}) end
    end
    if T.overdue(t,day) then return tr("task.over",{date=D.label(d)}) end
    if not t.due then return tr("task.start",{date=text}) end
    return text
end
function T.order(a,b)
    local da,db=a.due or a.start or 2147483647,b.due or b.start or 2147483647
    if da~=db then return da<db end
    if a.title~=b.title then return a.title<b.title end
    return a.path<b.path
end
return T
