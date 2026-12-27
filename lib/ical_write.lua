-- Preserve the resource returned by GET, including alarms, time zones and
-- extension properties. Never write a calendar-query expansion back to DAV.
local D = require("lib.dates")
local I = require("lib.ical")
local W = {}

local function escape(s)
    return (s:gsub("\r\n","\n"):gsub("\r","\n"):gsub("\\","\\\\"):gsub("\n","\\n"):gsub("([;,])","\\%1"))
end
local function fold(s)
    if #s<=75 then return s end
    local out={}
    while #s>75 do
        local part=I.cut(s,75)
        out[#out+1]=part
        s=" "..s:sub(#part+1)
    end
    out[#out+1]=s
    return table.concat(out,"\r\n")
end
local function encode(lines)
    local out={}
    for _,v in ipairs(lines) do out[#out+1]=fold(v) end
    return table.concat(out,"\r\n") .. "\r\n"
end
local function period(d, offset)
    if d.all then
        return "DTSTART;VALUE=DATE:"..D.ymd(d.start//1440), "DTEND;VALUE=DATE:"..D.ymd(d.finish//1440)
    end
    return "DTSTART:"..D.utc(d.start,offset),"DTEND:"..D.utc(d.finish,offset)
end
local function stamp(clock)
    return D.utc(D.now(clock),clock.offset_minutes,clock.second or 0)
end
W.escape,W.encode,W.stamp=escape,encode,stamp
function W.create(uid,d,clock)
    local a,b=period(d,clock.offset_minutes)
    local rows={"BEGIN:VCALENDAR","VERSION:2.0","PRODID:-//Nextink//Calendar//EN","BEGIN:VEVENT",
        "UID:"..uid,"DTSTAMP:"..stamp(clock),a,b,"SUMMARY:"..escape(d.title)}
    if d.location~="" then rows[#rows+1]="LOCATION:"..escape(d.location) end
    if d.notes~="" then rows[#rows+1]="DESCRIPTION:"..escape(d.notes) end
    rows[#rows+1]="END:VEVENT"
    rows[#rows+1]="END:VCALENDAR"
    return encode(rows)
end
local function attendee(head, who, part)
    local i, quoted, fields = 1,false,{}
    for pos=1,#head+1 do
        local c=head:sub(pos,pos)
        if c=='"' then quoted=not quoted end
        if (c==";" and not quoted) or c=="" then
            local value=head:sub(i,pos-1)
            local name=value:match("^([^=]+)")
            if name and name:upper()~="PARTSTAT" and name:upper()~="RSVP" then fields[#fields+1]=value end
            i=pos+1
        end
    end
    return table.concat(fields,";")..";PARTSTAT="..part..";RSVP=FALSE:"..who
end
local function inspect(lines)
    local info={first=0}
    I.blocks(table.concat(lines,"\n"),function(block)
        for _,line in ipairs(block) do
            local key,v,h=I.property(line)
            if key=="UID" then info.uid=v
            elseif key=="RECURRENCE-ID" then info.id=v
            elseif key=="RRULE" or key=="RDATE" then info.repeatRule=true
            elseif key=="SEQUENCE" then info.sequence=tonumber(v)
            elseif key=="DTSTART" then info.start=v
            elseif key=="ATTENDEE" or key=="ORGANIZER" then info.meeting=true end
        end
    end)
    return info
end
local function modify(block,e,d,clock,info,isNew)
    local changed,extra={},{}
    local function field(name,value)
        changed[name]=true
        if value~="" then extra[#extra+1]=name..":"..escape(value) end
    end
    if d.part then
        if not e.attendee or not ({ACCEPTED=true,DECLINED=true,TENTATIVE=true})[d.part] then return end
    else
        if info.meeting then return end
        if e.title~=d.title then field("SUMMARY",d.title) end
        if e.location~=d.location then field("LOCATION",d.location) end
        if e.notes~=d.notes then field("DESCRIPTION",d.notes) end
        if isNew or d.start~=e.start or d.finish~=e.finish or d.all~=e.all then
            changed.DTSTART,changed.DTEND,changed.DURATION=true,true,true
            local first,last=period(d,clock.offset_minutes)
            extra[#extra+1]=first
            extra[#extra+1]=last
        end
        if isNew then
            changed.RRULE,changed.RDATE,changed.EXRULE,changed.EXDATE=true,true,true,true
            extra[#extra+1]="RECURRENCE-ID"..(#e.recurrence==8 and ";VALUE=DATE" or "")..":"..e.recurrence
        end
        field("SEQUENCE",tostring((info.sequence or 0)+1))
        field("LAST-MODIFIED",stamp(clock))
    end
    field("DTSTAMP",stamp(clock))
    local out,depth,replaced={},0,0
    for _,row in ipairs(block) do
        local name,v,h=I.property(row)
        if name=="END" then depth=depth-1 end
        if depth==1 and name=="ATTENDEE" and d.part and v:lower()==e.attendee:lower() then
            replaced=replaced+1
            out[#out+1]=attendee(h,v,d.part)
        elseif depth~=1 or not changed[name] then out[#out+1]=row end
        if name=="BEGIN" then
            depth=depth+1
            if depth==1 then for _,s in ipairs(extra) do out[#out+1]=s end end
        end
    end
    if d.part and replaced~=1 then return end
    return out
end

-- Single personal occurrences are exceptions on the master resource.
-- Deleting one occurrence adds an exclusion and leaves the series in place.
-- A meeting reply applies to the invitation as a whole.
function W.change(raw,e,d,clock)
    if #raw>64000 or raw:find("%z") then return end
    local pieces,blocks,master,target,inside={},{},nil,nil,nil
    local body=I.unfold(raw)
    if not body:match("^BEGIN:VCALENDAR\n") or not body:match("\nEND:VCALENDAR%s*$") then return end
    for row in body:gmatch("[^\n]+") do
        if row:upper()=="BEGIN:VEVENT" then
            if inside then return end
            inside={}
            pieces[#pieces+1]=inside
        end
        if inside then inside[#inside+1]=row else pieces[#pieces+1]=row end
        if row:upper()=="END:VEVENT" then
            if not inside then return end
            local info=inspect(inside)
            if info.uid~=e.uid or not info.start then return end
            blocks[inside]=info
            if not info.id then
                if master then return end
                master=inside
            elseif info.id==e.recurrence then target=inside
            elseif not e.recurrence or (not e.all and info.id:sub(-1)~="Z") then
                -- Don't guess which detached local-time exception to change.
                return
            end
            inside=nil
        end
    end
    if not master or inside then return end
    if not e.recurrence and blocks[master].repeatRule then return end
    if e.recurrence and not D.parse(e.recurrence,clock.offset_minutes) then return end
    if d.delete and not e.recurrence then
        if blocks[master].meeting then return end
        return "DELETE"
    end
    local out={}
    for _,piece in ipairs(pieces) do
        if type(piece)=="string" then out[#out+1]=piece
        else
            local info=blocks[piece]
            local replacement=piece
            if d.delete then
                if info.meeting then return end
                if piece==master then
                    if not info.repeatRule then return end
                    local suffix=#e.recurrence==8 and ";VALUE=DATE" or ""
                    table.insert(piece,2,"EXDATE"..suffix..":"..e.recurrence)
                elseif piece==target then replacement={} end
            elseif d.part or piece==target or not e.recurrence then
                replacement=modify(piece,e,d,clock,info,false)
            end
            if not replacement then return end
            for _,s in ipairs(replacement) do out[#out+1]=s end
            if e.recurrence and not target and piece==master and not d.part and not d.delete then
                if not info.repeatRule then return end
                local exception=modify(piece,e,d,clock,info,true)
                if not exception then return end
                for _,s in ipairs(exception) do out[#out+1]=s end
            end
        end
    end
    local modified=encode(out)
    if #modified>65536 then return end
    return "PUT",modified
end
return W
