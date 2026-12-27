-- One month grid for touch, keys, the desk tile and the sleep page.
local tr = require("lib.locale").t
local D = require("lib.dates")
local Canvas = require("lib.canvas")
local Art = {}

function Art.grid(s,day,today,counts,y,height,interactive)
    local p,x,w=s.p,s.x,s.inner
    local first,last=D.month(day)
    local monday=D.week(first)
    local function cell(col) return x+(w*col)//7 end
    local names=p(38)
    for i=1,7 do
        s:text(D.weekday(i),cell(i-1),y,cell(i)-cell(i-1),names,"small",true,"center")
    end
    y=y+names
    s:rule(y,p(2))
    local size=(height-names)//6
    for date=first,last-1 do
        local column=(date-monday)%7
        local left,top=cell(column),y+(date-monday)//7*size
        local width=cell(column+1)-left
        local active=interactive and s:hit("date"..date,left,top,width,size)
        local current=date==today
        local n=counts and counts[date] or 0
        if current or active or interactive and date==day and not s.focused then
            s:rect(left+p(3),top+p(3),width-p(6),size-p(6),p(9),current,15,active and p(4) or p(2))
            if active and current then
                s:rect(left+p(7),top+p(7),width-p(14),size-p(14),p(6),false,0,p(2))
            end
        end
        local ink=current and 0 or 15
        s:text(tostring(date-first+1),left,top+p(1),width,size-p(10),"body",current,"center",ink)
        n=math.min(3,n)
        for i=1,n do
            local cx=left+width//2+(i*2-n-1)*p(5)
            s:rect(cx-p(3),top+size-p(15),p(6),p(6),p(3),true,ink)
        end
    end
    if interactive then s.gridFirst,s.gridLast=first,last end
end

function Art.count(events,first,last)
    local counts={}
    for _,e in ipairs(events) do
        if e.part~="DECLINED" then
            for day=math.max(first,e.start//1440),math.min(last-1,(e.finish-1)//1440) do
                counts[day]=(counts[day] or 0)+1
            end
        end
    end
    return counts
end
function Art.tile(ctx,sheet)
    if not ctx.layers then return nil end
    local layer=ctx.layers:create(440,440)
    if not layer then return nil end
    local f={small=ctx.fonts:size(19),body=ctx.fonts:size(24),chat=ctx.fonts:size(29)}
    local s=Canvas.new(ctx,{fonts=f,images={}})
    s.p=function(n) return n end
    s.x,s.inner,s.w,s.h=10,420,440,440
    s:rect(1,1,438,438,8,false,15,2)
    s:text(D.monthLabel(sheet.day),20,8,400,49,"chat",true,"center")
    -- The fixed geometry here is mirrored by the date outlines in
    -- widgets/month.json. The Desk moves one outline each local midnight.
    Art.grid(s,sheet.day,nil,sheet.counts,60,370,false)
    layer:draw(function(g) s:draw(ctx,g) end)
    return layer
end

function Art.sleep(ctx,sheet,mode,stale)
    local f={}
    for name,sz in pairs({compact=17,small=20,meta=22,body=26,chat=29,title=36,brand=56}) do
        f[name]=ctx.fonts:size(math.min(96,sz*math.min(ctx.screen.width*100//480,ctx.screen.height*100//800)//100))
    end
    local s=Canvas.new(ctx,{fonts=f,images={}})
    local p,x,w,now=s.p,s.x,s.inner,s.now
    local day=D.today(now)
    if not day then s:center(tr("time.clock"),s.h//2-p(50),p(100),"chat",true) return s end
    local events=sheet and sheet.events or {}
    local counts=sheet and sheet.counts or {}
    local y=s.top+p(14)
    local label=mode=="tasks" and tr("app.tasks") or mode=="updates" and tr("cal.updates") or mode=="week" and tr("time.week") or mode=="day" and tr("time.today") or tr("time.month")
    s:text("Nextink",x,y,w//2,p(42),"meta",true)
    local warning=sheet and sheet.stream and sheet.stream[1]
    local notice=warning and warning.kind~=nil
    if notice and mode~="updates" then
        s:rect(x+w-p(183),y,p(183),p(42),p(9),true)
        s:text(warning.label,x+w-p(183),y,p(183),p(42),"meta",true,"center",0)
    else s:text(label,x+w//2,y,w//2,p(42),"meta",false,"right") end
    y=y+p(49)
    s:rule(y,p(3))
    s:text(mode=="month" and D.monthLabel(day) or D.label(day,true),x,y+p(6),w,p(81),"title",true)
    y=y+p(96)
    if mode=="tasks" then
        require("lib.task_faces").draw(s,sheet,y,p(550),6,stale or not sheet)
    elseif mode=="updates" then
        local rows=sheet and sheet.stream or {}
        if #rows==0 then s:center(sheet and tr("cal.current") or tr("app.cal"),p(320),p(72),"chat",true) end
        for i=1,math.min(5,#rows) do
            local item=rows[i]
            if i==1 then
                s:rect(x,y+p(4),p(175),p(37),p(8),true)
                s:text(item.label,x+p(5),y+p(4),p(165),p(37),"small",true,"center",0)
            else s:text(item.label,x,y+p(4),p(203),p(37),"meta",true) end
            s:text(item.time,x+w-p(209),y+p(4),p(209),p(37),"small",false,"right")
            s:text(item.title,x,y+p(43),w,p(53),"body",true)
            y=y+p(109)
            s:rule(y)
        end
    elseif mode=="month" then
        Art.grid(s,day,day,counts,y,p(424),false)
        y=y+p(437)
        s:rule(y,2)
        local left=D.now(now)
        local nextEvent
        for _,e in ipairs(events) do if e.finish>left then nextEvent=e break end end
        if notice then
            s:text(warning.label.."  ·  "..warning.time,x,y+p(14),w,p(37),"small",true)
            s:text(warning.title,x,y+p(52),w,p(69),"body",true,nil,nil,true)
        elseif nextEvent then
            local date=math.max(day,nextEvent.start//1440)
            local when=date==day and tr("time.today") or D.label(date)
            s:text(when.."  ·  "..D.when(nextEvent,date,now),x,y+p(14),w,p(37),"small",true)
            s:text(nextEvent.title,x,y+p(52),w,p(69),"body",true,nil,nil,true)
        else
            s:text(sheet and tr("cal.free") or tr("app.cal"),x,y+p(27),w,p(60),"body",true)
        end
    elseif mode=="week" then
        local first=D.week(day)
        for i=0,6 do
            local d=first+i
            local _,_,num=D.parts(d)
            local col=p(91)
            if d==day then s:rect(x,y+p(6),col-p(12),p(62),p(9),true) end
            s:text(D.weekday(i+1),x,y+p(6),col-p(12),p(29),"small",true,"center",d==day and 0 or 15)
            s:text(tostring(num),x,y+p(33),col-p(12),p(34),"body",true,"center",d==day and 0 or 15)
            local item=D.events(events,d)[1]
            if item then
                local more=(counts[d] or 1)-1
                local note=more>0 and ("   "..tr("ui.extra",{n=more})) or ""
                s:text(D.when(item,d,now)..note,x+col,y+p(3),w-col,p(31),"small")
                s:text(item.title,x+col,y+p(32),w-col,p(38),"meta",true)
            else s:text(sheet and tr("cal.none") or "–",x+col,y,w-col,p(71),"meta") end
            y=y+p(78)
            s:rule(y)
        end
    else
        local items=D.events(events,day)
        local n=counts[day] or 0
        if n==0 then
            s:center(sheet and tr("cal.empty") or tr("app.cal"),p(320),p(72),"chat",true)
        else
            local start=1
            local time=D.now(now)
            while start<#items-4 and items[start].finish<=time do start=start+1 end
            for i=start,math.min(#items,start+4) do
                local e=items[i]
                local hours=D.when(e,day,now)
                if not e.all and e.finish<(day+1)*1440 then hours=hours.." – "..D.time(e.finish,now) end
                local current=e.start<=time and time<e.finish and not e.all
                s:text(hours,x,y+p(8),w,p(35),"meta",true)
                if current then
                    s:rect(x+w-p(73),y+p(6),p(73),p(37),p(8),true)
                    s:text(tr("time.now"),x+w-p(73),y+p(6),p(73),p(37),"small",true,"center",0)
                end
                s:text(e.title,x,y+p(45),w,p(48),"body",true)
                y=y+p(101)
                s:rule(y)
            end
            if n>5 then s:text(tr("cal.count",{n=n}),x,y+p(6),w,p(35),"small") end
        end
    end
    local bottom=s.h-p(69)
    s:rule(bottom,p(2))
    local status=mode=="tasks" and tr("task.open") or tr("cal.open")
    if sheet then
        status=tr(stale and "sync.last" or "sync.at",{time=(sheet.day==day and "" or D.label(sheet.day).."  ")..D.time(sheet.minute,now)})
    end
    if sheet and sheet.crowded then status=status.."  ·  "..tr("sync.limit") end
    s:text(status,x,bottom+p(7),w,p(47),"small",false,"left")
    return s
end
return Art
