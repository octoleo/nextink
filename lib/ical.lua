-- Parse expanded iCalendar events from CalDAV. The server expands RRULEs
-- and converts named time zones to UTC. All-day dates are never shifted.
local tr = require("lib.locale").t
local D = require("lib.dates")
local I = {}

function I.cut(s, n)
    if #s<=n then return s end
    return s:sub(1,(utf8.offset(s,0,n+1) or n+1)-1)
end
local escapes = {n="\n",N="\n",[","]=",",[";"]=";",["\\"]="\\"}
local function plain(s,max)
    local result = s:gsub("\\(.)",escapes):gsub("[%z\1-\8\11-\31]"," ")
    return I.cut(result,max)
end
I.plain=plain
function I.unfold(raw)
    return raw:gsub("\r\n","\n"):gsub("\r","\n"):gsub("\n[ \t]","")
end
-- A quoted parameter can itself contain colons and semicolons.
function I.property(line)
    local key = line:match("^([%w%-_]+)[:;]")
    if not key then return end
    local quote, i = false, #key+1
    while i<=#line do
        local mark = line:find('[":]',i)
        if not mark then return end
        if line:byte(mark)==34 then quote=not quote
        elseif not quote then
            return key:upper(), line:sub(mark+1), line:sub(1,mark-1)
        end
        i=mark+1
    end
end
function I.attendee(head)
    local s = head:gsub('"(.-)"',function(v) return '"' .. v:gsub(";",",") .. '"' end)
    local state = s:upper():match(';PARTSTAT="?([%a%-]+)') or "NEEDS-ACTION"
    return state
end
function I.blocks(raw, visit)
    local lines, depth, count = nil,0,0
    for row in raw:gmatch("[^\n]+") do
        local tag = row:sub(1,15):upper()
        if tag=="BEGIN:VEVENT" then
            if lines then return false end
            lines,depth,count={},0,count+1
        elseif tag=="END:VEVENT" then
            if not lines or depth~=0 or visit(lines)==false then return false end
            lines=nil
        elseif lines then
            if tag:sub(1,6)=="BEGIN:" then depth=depth+1
            elseif tag:sub(1,4)=="END:" then depth=depth-1
            elseif depth==0 then
                if #lines>=512 then return false end
                lines[#lines+1]=row
            end
        end
    end
    return count>0 and lines==nil
end
local function duration(value)
    local w = tonumber(value:match("^P(%d+)W$"))
    local d = tonumber(value:match("^P(%d+)D")) or 0
    local h = tonumber(value:match("T(%d+)H")) or 0
    local m = tonumber(value:match("(%d+)M")) or 0
    if d>10000 or h>10000 or m>10000 or w and w>1000 then return 0 end
    return (w or 0)*10080+d*1440+h*60+m
end
function I.event(lines, offset, addresses)
    local event = {title="",location="",notes=""}
    local stop,dur
    for _,line in ipairs(lines) do
        local k,v,h = I.property(line)
        if k=="UID" and #v<=512 then event.uid=v
        elseif k=="SUMMARY" then event.title=plain(v,512)
        elseif k=="DESCRIPTION" then event.notes=plain(v,1152)
        elseif k=="LOCATION" then event.location=plain(v,384)
        elseif k=="DTSTART" or k=="DTEND" then
            -- Floating times follow the reader. A named zone should have
            -- been normalized by the server when it expanded this range.
            if h:upper():find(";TZID=",1,true) and v:sub(-1)~="Z" then return nil end
            if k=="DTSTART" then event.start,event.all=D.parse(v,offset)
            else stop=D.parse(v,offset) end
        elseif k=="DURATION" then dur=duration(v)
        elseif k=="ORGANIZER" then
            event.organizer=I.cut(v,384)
            event.host=plain(h:match(';CN="([^"]+)"') or h:match(";CN=([^;]+)") or v:gsub("^[Mm][Aa][Ii][Ll][Tt][Oo]:",""),180)
        elseif k=="STATUS" and v:upper()=="CANCELLED" then return false
        elseif k=="CLASS" and v:upper()~="PUBLIC" then event.private=true
        elseif k=="RECURRENCE-ID" then event.recurrence=v
        elseif k=="RRULE" or k=="RDATE" then event.unexpanded=true
        elseif k=="ATTENDEE" then
            event.attendees=true
            if addresses[v:lower()] then
                event.attendee=v
                event.part=I.attendee(h)
                if h:upper():find(";SCHEDULE-AGENT=CLIENT",1,true) then event.external=true end
            end
        end
    end
    if not event.start or not event.uid or event.uid=="" then return nil end
    if not event.organizer or addresses[event.organizer:lower()] then
        event.part,event.attendee=nil,nil
    end
    event.finish=math.max(event.start+1, stop or (event.start+(dur or (event.all and 1440 or 1))))
    if event.title=="" then event.title=tr("event.blank") end
    return event
end
function I.each(raw,offset,addresses,visit)
    local good=true
    local body=I.unfold(raw)
    if not body:find("BEGIN:VCALENDAR",1,true) or not body:find("END:VCALENDAR",1,true) then return false end
    local valid = I.blocks(body,function(lines)
        local e=I.event(lines,offset,addresses)
        if e==nil then good=false
        elseif e then
            if e.unexpanded then good=false end
            return visit(e)
        end
    end)
    return valid and good
end
return I
