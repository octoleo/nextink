-- The unlocked client has a separate, account-bound cache. Widgets, Live
-- Home and the sleep screen read only their own privacy-filtered previews.
local Session=require("lib.session")
local C={}
local files={month="calendar-month.bin",tasks="tasks-open.bin",talk="talk-recent.bin"}
local limits={month=245760,tasks=163840,talk=57344}
local function read(c,a,key)
    if not a.remember or not a.account or c.lock then return end
    local ok,v=pcall(Session.readFor,c,a.account,files[key],limits[key])
    -- Cached projections include local display labels such as “You”.
    if ok and type(v)=="table" and v.version==1 and (v.locale or "en")==c.i18n.locale then return v end
end
C.read=read
function C.erase(c)
    local ok=true
    for _,file in pairs(files) do if not c.storage:remove(file) then ok=false end end
    return ok
end
function C.drop(a,c,key)
    if a.cacheTimers and a.cacheTimers[key] then
        a.cacheTimers[key]:cancel()
        a.cacheTimers[key]=nil
    end
    if a.cacheWrites then a.cacheWrites[key]=nil end
    if key=="month" then a.savedMonth,a.calCache=nil,nil
    elseif key=="tasks" then a.savedTasks=nil
    elseif key=="talk" then a.recent,a.savedRooms,a.savedChat=nil,nil,nil end
    return c.storage:remove(files[key])
end
-- Do not put SD-card writes on the path to the first usable frame.
-- Coalesce writes to the same file. Locking or signing out cancels them.
function C.queue(a,c,key,build)
    if not a.remember or not a.account or c.lock then return end
    local account=a.account
    a.cacheTimers=a.cacheTimers or {}
    a.cacheWrites=a.cacheWrites or {}
    if a.cacheTimers[key] then a.cacheTimers[key]:cancel() end
    local wait=20
    if key=="talk" and a.cacheWrites[key] then
        local elapsed=(c.clock:millis()-a.cacheWrites[key]) & 0x7fffffff
        wait=math.max(wait,4000-elapsed)
    end
    local timer
    timer=c:after(wait,function(x)
        if not a.cacheTimers or a.cacheTimers[key]~=timer then return end
        a.cacheTimers[key]=nil
        if not a.remember or a.account~=account then return end
        x.budget:extend()
        local function write()
            local body=build()
            if not body then return end
            body.version,body.locale=1,x.i18n.locale
            return Session.storeFor(x,account,files[key],body,limits[key])
        end
        local ok,saved=pcall(write)
        if ok and saved then a.cacheWrites[key]=x.clock:millis()
        else
            -- A previous version may contain an event or conversation
            -- which has just been removed. Never prefer it to fresh data.
            x.storage:remove(files[key])
        end
    end)
    a.cacheTimers[key]=timer
end
return C
