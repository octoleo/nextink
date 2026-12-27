-- The lock screen is a separate, bounded session with no access to widgets.
local Faces=require("lib.faces")
local Art=require("lib.calendar_art")
local D=require("lib.dates")
local display
local function prepare(ctx,sheet,stale)
    display=Art.sleep(ctx,Faces.present(sheet,ctx.clock:now()),ctx.state.sleepView or "updates",stale)
end

function on_load(ctx)
    local now=ctx.clock:now()
    local interval=ctx.state.sleepNet or 900
    if interval~=300 and interval~=900 and interval~=3600 then interval=0 end
    ctx.lock:set_interval(interval>0 and interval or 900)
    local sheet=Faces.read(ctx)
    local time=D.now(now)
    local stale=not sheet or not time or time-sheet.minute>math.max(15,interval//60+2)
    prepare(ctx,sheet,stale)
    if not ctx.lock.net or interval==0 or not time then return end
    local account=require("lib.session").restore(ctx)
    if not account then return end
    local Api=require("lib.api")
    local Live=require("lib.live")
    local started=ctx.clock:millis()
    local function send(c,op,args,cb)
        local req=Api.request(c,account,op,args)
        local function attempt(x,retry)
            local left=25900-((x.clock:millis()-started)&0x7fffffff)
            if not req or left<1200 then return cb(x,Api.failure(x,"timeout")) end
            -- The first actual CalDAV request wakes Wi-Fi for this session.
            -- No keep_wifi setting or desktop widget methods run in sleep.
            local online=x.device:radios().wifi_connected
            local limit=op=="reminders" and 3200 or not online and 14000 or req.timeout_ms
            req.timeout_ms=math.min(limit,left)
            local job,err=x.net:request(req,function(cc,result)
                local reply=Api.response(cc,op,result)
                if not retry and op~="reminders" and reply.code=="io_error" and reply.temporary
                    and ((cc.clock:millis()-started)&0x7fffffff)<22000 then
                    req.headers.Connection="close"
                    cc:after(300,function(y) attempt(y,true) end)
                else cb(cc,reply) end
            end)
            if job then return end
            if err=="busy" and not retry then
                x:after(250,function(y) attempt(y,true) end)
            else cb(x,Api.failure(x,err or "io_error")) end
        end
        attempt(c,false)
    end
    Live.sync(ctx,account,send,sheet,nil,function(c,fresh)
        prepare(c,fresh or sheet,not fresh)
        c.lock:done()
    end)
end
function on_draw(ctx,g)
    display:draw(ctx,g)
end
