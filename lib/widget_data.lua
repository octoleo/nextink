-- The Desk runs no app code. Advance the labels with host timelines while
-- closed, then refresh the underlying events on the next app/home sync.
local tr = require("lib.locale").t
local D=require("lib.dates")
local I=require("lib.ical")
local Art=require("lib.calendar_art")
local W={}
local function text(v,n) return I.cut(v or "",n or 42) end
local function epoch(t,offset)
    local minute=t-offset
    if minute>0 and minute<=35791394 then return minute*60 end
end
local function put(s,key,at,v)
    if not at then s[key]={text=v,timeline={}}
    elseif not s[key] then s[key]={text="",timeline={{at=at,text=v}}}
    else
        local times=s[key].timeline
        local last=times[#times]
        if (last and last.text or s[key].text)~=v then times[#times+1]={at=at,text=v} end
    end
end
local function cleanup(snapshot)
    for name,field in pairs(snapshot) do
        if type(field)=="table" and field.timeline and #field.timeline==0 then snapshot[name]=field.text end
    end
    return snapshot
end
local function nextItems(sheet,t)
    local timed,all={},{}
    for _,e in ipairs(sheet.events) do
        if e.finish>t then
            local list=e.all and all or timed
            list[#list+1]=e
        end
    end
    if #timed==0 or (#all>0 and all[1].start//1440<timed[1].start//1440) then return all[1] end
    return timed[1]
end
local function nextTile(sheet,now)
    local s={open={page="day"}}
    local at,t=nil,sheet.minute
    for i=1,24 do
        local e=nextItems(sheet,t)
        local day=t//1440
        local label=tr("tile.next")
        if e and e.start<=t then label=tr("time.now")
        elseif e and e.start//1440~=day then label=D.label(e.start//1440) end
        put(s,"caption",at,label)
        put(s,"time",at,e and (e.all and tr("time.all") or D.time(e.start,now)) or tr("tile.free"))
        put(s,"event",at,e and text(e.title,48) or tr("tile.empty"))
        if not e then break end
        t=e.start>t and e.start or e.finish
        at=epoch(t,sheet.offset)
        if not at then break end
        s.expires_at=at
        if i<24 then s.expires_at=nil end
    end
    s.expires_at=math.min(s.expires_at or 2147483647,epoch((sheet.day+7)*1440,sheet.offset) or 2147483647)
    return cleanup(s)
end
local function dayTile(sheet,now)
    local s={open={page="day"}}
    local at,t=nil,sheet.minute
    for k=1,16 do
        local day=t//1440
        local left,change={},(day+1)*1440
        for _,e in ipairs(D.events(sheet.events,day)) do
            if e.finish>t then
                left[#left+1]=e
                change=math.min(change,e.finish)
            end
        end
        put(s,"date",at,D.label(day))
        put(s,"count",at,#left==0 and tr("tile.free") or tr("tile.left",{n=#left}))
        for i=0,2 do
            local e=left[i+1]
            put(s,"t"..i,at,e and D.when(e,day,now) or "")
            put(s,"e"..i,at,e and text(e.title,32) or (i==0 and tr("tile.done") or ""))
        end
        t=change
        at=epoch(t,sheet.offset)
        if not at then break end
        s.expires_at=at
        if t>=(sheet.day+7)*1440 then break end
    end
    return cleanup(s)
end
local function weekTile(sheet,now)
    local first=D.week(sheet.day)
    local s={open={page="week"},date=D.weekLabel(first),expires_at=epoch((first+7)*1440,sheet.offset)}
    for i=0,6 do
        local d=first+i
        local _,_,date=D.parts(d)
        local list=D.events(sheet.events,d)
        s["d"..i]=D.weekday(i+1).." "..date
        s["e"..i]=#list>0 and (D.when(list[1],d,now).."  "..text(list[1].title,38)) or "–"
        s["n"..i]=#list>1 and "+"..(#list-1) or ""
        local start,finish=epoch(d*1440,sheet.offset),epoch((d+1)*1440,sheet.offset)
        if start and finish then
            s["mark"..i]={text="",timeline={{at=start,text="yes"},{at=finish,text=""}}}
        end
    end
    return s
end
local function feedTile(sheet,now,F)
    local s={open={page="updates"}}
    local at,t=nil,sheet.minute
    for step=1,18 do
        local clock={valid=true,local_sec=epoch(t,0),hour12=now.hour12}
        if not clock.local_sec then break end
        local rows=F.stream(sheet,clock)
        for j=0,2 do
            local r=rows[j+1]
            local name=r and r.label or ""
            if r and r.kind=="soon" then name=tr("tile.soon") end
            put(s,"t"..j,at,name)
            put(s,"e"..j,at,r and text(r.title,32) or (j==0 and tr("tile.now") or ""))
        end
        local change=(t//1440+1)*1440
        for _,e in ipairs(sheet.events) do
            if e.finish>t then change=math.min(change,e.finish) end
            if e.start>t then change=math.min(change,e.start) end
            if e.start-15>t then change=math.min(change,e.start-15) end
        end
        for _,a in ipairs(sheet.alerts or {}) do if a.at+181>t then change=math.min(change,a.at+181) end end
        for _,a in ipairs(sheet.changes) do if a.at+121>t then change=math.min(change,a.at+121) end end
        t=change
        at=epoch(t,sheet.offset)
        if not at then break end
        s.expires_at=at
        if t>=(sheet.day+7)*1440 then break end
    end
    s.date=tr("cal.updates")
    s.count=D.time(sheet.minute,now)
    return cleanup(s)
end
-- Keep as many whole changes as fit. If long or escaped titles fill
-- the host limit, expire at the first omitted transition instead of showing
-- yesterday's data or leaving an older snapshot in place.
local function fit(ctx,tile)
    for pass=1,8 do
        local raw=ctx.json:encode(tile)
        if raw and #raw<=3740 then return tile end
        local cuts,seen={},{}
        for _,v in pairs(tile) do
            if type(v)=="table" and v.timeline then
                for _,entry in ipairs(v.timeline) do
                    if not seen[entry.at] then
                        cuts[#cuts+1]=entry.at
                        seen[entry.at]=true
                    end
                end
            end
        end
        if #cuts==0 then break end
        table.sort(cuts)
        local n=math.max(1,math.min(#cuts,raw and #cuts*3500//#raw or #cuts//2))
        local stop=cuts[n]
        for _,v in pairs(tile) do
            if type(v)=="table" and v.timeline then
                local entries=v.timeline
                while #entries>0 and entries[#entries].at>=stop do entries[#entries]=nil end
            end
        end
        tile.expires_at=math.min(tile.expires_at or stop,stop)
        cleanup(tile)
    end
    return tile
end
function W.publish(ctx,sheet,F)
    local now=ctx.clock:now()
    local ok=true
    local function publish(id,value)
        local accepted=ctx.widget:publish(id,value)
        if not accepted then ok=false end
    end
    publish("next",fit(ctx,nextTile(sheet,now)))
    publish("day",fit(ctx,dayTile(sheet,now)))
    publish("week",weekTile(sheet,now))
    publish("updates",fit(ctx,feedTile(sheet,now,F)))
    local tile=Art.tile(ctx,{day=sheet.day,counts=F.counts(sheet)})
    if tile then
        local first,last=D.month(sheet.day)
        local snapshot={open={page="month"},images={grid=tile},picture="grid",
            expires_at=epoch(last*1440,sheet.offset)}
        local monday=D.week(first)
        for d=sheet.day,last-1 do
            local start,finish=epoch(d*1440,sheet.offset),epoch((d+1)*1440,sheet.offset)
            if start and finish then
                snapshot["d"..(d-monday)]={text="",timeline={{at=start,text="1"},{at=finish,text=""}}}
            end
        end
        publish("month",snapshot)
        tile:release()
    else ok=false end
    return ok
end
return W
