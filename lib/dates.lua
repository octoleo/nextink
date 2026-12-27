-- Gregorian day numbers and local minutes, all within 32-bit integer range.
-- Never multiply a future date by 86400 for the reader's 32-bit clock.
local tr = require("lib.locale").t
local D = {}
local Locale = require("lib.locale")
local function month(m) return tr("abbr." .. m) end
function D.weekday(i) return tr("week." .. i) end
local fmt = string.format

function D.day(y, m, d)
    if m <= 2 then y = y - 1 m = m + 12 end
    return y*365 + y//4 - y//100 + y//400 + (153*(m-3)+2)//5 + d - 719469
end

function D.parts(day)
    local n = day + 719468
    local era = n // 146097
    local yearDays = n % 146097
    local yy = (yearDays - yearDays//1460 + yearDays//36524 - yearDays//146096) // 365
    local start = yearDays - (yy*365 + yy//4 - yy//100)
    local mm = (5*start + 2)//153
    local d = start - (153*mm+2)//5 + 1
    return yy + era*400 + (mm >= 10 and 1 or 0), (mm+2)%12 + 1, d
end

D.first, D.last = D.day(1901,1,1), D.day(2099,12,31)
function D.clamp(day) return math.max(D.first, math.min(D.last, day)) end
function D.week(day) return day - (day+3)%7 end
function D.nextMonth(day, delta)
    local y,m,d = D.parts(day)
    local n = m - 1 + delta
    y, m = y+n//12, n%12+1
    return math.min(D.day(y,m,d), D.day(y,m+1,1)-1)
end
function D.month(day)
    local y, m = D.parts(day)
    return D.day(y,m,1), D.day(y,m+1,1)
end
function D.window(day)
    local first, last = D.month(day)
    return D.week(first), math.max(D.week(last-1)+7, last+7)
end
function D.today(t)
    if not t.valid then return nil end
    if t.year then return D.day(t.year, t.month, t.day) end
    if t.local_sec then return t.local_sec // 86400 end
end
function D.now(t)
    local day = D.today(t)
    if not day then return nil end
    if t.hour then return day*1440 + t.hour*60 + t.minute end
    return t.local_sec // 60
end
-- Keep full and abbreviated names separate. Byte slicing a translated month
-- can split a glyph and also produces the wrong grammatical form in Russian.
function D.short(day)
    local _, m, d = D.parts(day)
    if Locale.monthFirst then return month(m) .. " " .. d end
    return tr("date.short", {d=d, m=month(m)})
end
local function withYear(text, year)
    if Locale.yearFirst then return year .. " " .. text end
    return tr("date.year", {date=text, y=year})
end
function D.label(day, year)
    local date = D.short(day)
    if year then date = withYear(date, D.parts(day)) end
    return tr("date.name", {w=D.weekday((day+3)%7+1), date=date})
end
function D.monthLabel(day)
    local y,m = D.parts(day)
    return tr("date.title", {m=tr("mon." .. m), y=y})
end
function D.weekLabel(day)
    local first = D.week(day)
    local _,m,d = D.parts(first)
    local yy,mm,dd = D.parts(first+6)
    local text
    if m ~= mm then text = D.short(first) .. " – " .. D.short(first+6)
    elseif Locale.monthFirst then text = month(m) .. " " .. d .. " – " .. dd
    else text = tr("date.range", {d=d, last=dd, m=month(m)}) end
    return withYear(text, yy)
end
function D.time(minutes, clock)
    local h, m = minutes//60%24, minutes%60
    if clock and clock.hour12 then
        return tr("time.format", {time=fmt("%d:%02d",(h+11)%12+1,m), period=h<12 and tr("time.am") or tr("time.pm")})
    end
    return fmt("%02d:%02d", h, m)
end
function D.offset(minutes)
    local a = math.abs(minutes)
    return fmt("UTC%s%02d:%02d", minutes < 0 and "-" or "+", a//60, a%60)
end
function D.ymd(day)
    return fmt("%04d%02d%02d", D.parts(day))
end
function D.utc(localMinute, offset, sec)
    local utc = localMinute - offset
    return D.ymd(utc//1440) .. fmt("T%02d%02d%02dZ", utc//60%24, utc%60, sec or 0)
end
function D.parseDate(date)
    local year, month, day = date:match("^(%d%d%d%d)(%d%d)(%d%d)$")
    if not day then return end
    local y, m, d = tonumber(year), tonumber(month), tonumber(day)
    if y < 1800 or y > 2200 or m < 1 or m > 12 or d < 1 then return end
    local n = D.day(y,m,d)
    if n >= D.day(y,m+1,1) then return end
    return n
end
function D.parse(value, offset)
    local d = value and D.parseDate(value:sub(1,8))
    if not d then return end
    if #value == 8 then return d*1440, true end
    local hh,mm,ss,zone = value:match("^%d+T(%d%d)(%d%d)(%d%d)(Z?)$")
    if not hh or tonumber(hh)>23 or tonumber(mm)>59 or tonumber(ss)>60 then return end
    return d*1440 + tonumber(hh)*60 + tonumber(mm) + (zone == "Z" and offset or 0), false
end
function D.covers(e, day)
    return e.start < (day+1)*1440 and e.finish > day*1440
end
function D.events(list, day)
    local out = {}
    for _,e in ipairs(list) do
        if D.covers(e,day) then out[#out+1] = e end
    end
    return out
end
function D.order(a,b)
    if a.start ~= b.start then return a.start < b.start end
    if a.all ~= b.all then return a.all end
    if a.title ~= b.title then return a.title < b.title end
    return (a.path or "") < (b.path or "")
end
function D.when(e, day, clock)
    if e.all then return tr("time.all") end
    if e.start < day*1440 then return tr("time.ongoing") end
    return D.time(e.start, clock)
end
function D.span(e, clock)
    local date = D.label(e.start//1440)
    local last = (e.finish - (e.all and 1 or 0))//1440
    if e.all then
        return date .. (last ~= e.start//1440 and " – " .. D.label(last) or "") .. "  ·  " .. tr("time.all")
    end
    return date .. "  ·  " .. D.time(e.start,clock) .. " – " ..
        (last ~= e.start//1440 and D.label(last) .. " " or "") .. D.time(e.finish,clock)
end
return D
