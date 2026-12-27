-- Optional entry lock. This gates the UI before a saved account is opened.
-- A reader PIN is not a replacement for physical control of the card.
local Session = require("lib.session")
local G = {}
local file = "entry-lock.bin"
local function verifier(ctx,secret,salt)
    -- A per-installation salt and the device's own per-app context. The
    -- credential itself is kept only in the system's masked input callback.
    return ctx.hash:hmac_sha256(secret,"nextink entry 1\0"..ctx.device.id_for_app..salt)
end
local function same(a,b)
    if #a~=#b then return false end
    local diff=0
    for i=1,#a do diff=diff | (a:byte(i) ~ b:byte(i)) end
    return diff==0
end
local function masked(a,ctx,title,cb)
    local _,err=ctx.input:text({title=title,secret=true,max_bytes=64},function(c,value)
        if value then cb(c,value) end
    end)
    if err then a.notice="Keyboard unavailable." a:render(ctx) end
end
local function pause(a,ctx)
    if a.wait then
        local elapsed=((ctx.clock:millis()-a.since)&0x7fffffff)//1000
        if elapsed<a.wait then return a.wait-elapsed end
        a.wait=nil
    end
    local now=ctx.clock:now().epoch_sec
    return now and math.max(0,math.min(300,(ctx.state.waitUntil or 0)-now)) or 0
end
local function check(a,ctx,thenDo)
    local delay=pause(a,ctx)
    if delay>0 then a.notice="Try again in "..delay.." s." a:render(ctx) return end
    if not a.guard or #a.guard~=48 then
        a.notice="Cannot read app lock. Reset to sign in again."
        a:render(ctx)
        return
    end
    masked(a,ctx,"Enter your PIN or password",function(c,secret)
        if same(a.guard:sub(17),verifier(c,secret,a.guard:sub(1,16))) then
            c.state.misses,c.state.waitUntil=nil,nil
            thenDo(c)
        else
            local misses=math.min(9,(c.state.misses or 0)+1)
            c.state.misses=misses
            local seconds=misses>=3 and math.min(300,5*(1 << (misses-3))) or 0
            local now=c.clock:now().epoch_sec
            c.state.waitUntil=now and now+seconds or nil
            a.since,a.wait=c.clock:millis(),seconds
            c:save_state()
            a.notice=seconds>0 and ("Incorrect. Wait "..seconds.." s.") or "Incorrect PIN or password."
            a:render(c)
        end
    end)
end

function G.load(a,ctx)
    local data,err=ctx.storage:read(file)
    if type(ctx.device.id_for_app)~="string" and data then data="" end
    if not data and err=="not_found" and not ctx.state.gate then return false end
    a.guard=data or ""
    a:screen(ctx,"locked","unlock",#a.guard~=48 and "Cannot read app lock." or nil)
    return true
end

local function setCode(a,ctx)
    masked(a,ctx,"New PIN or password (6+ characters)",function(c,value)
        if (utf8.len(value) or 0)<6 or not value:find("%S") then
            a.notice="Use at least six characters."
            a:render(c)
            return
        end
        local salt=c.random:bytes(16)
        local v=verifier(c,value,salt)
        masked(a,c,"Confirm PIN or password",function(cc,again)
            if not same(v,verifier(cc,again,salt)) then
                a.notice="Entries did not match. Try again."
            elseif cc.storage:write(file,salt..v) then
                cc.state.gate=true
                a.guard=salt..v
                a.notice="App lock is on."
                cc:save_state()
            else a.notice="Could not save the lock." end
            a:render(cc)
        end)
    end)
end

function G.act(a,ctx,id)
    if a.view=="locked" then
        if id=="unlock" then
            check(a,ctx,function(c) a:startSession(c) end)
        elseif id=="resetLock" then
            a:ask(ctx,"Reset app lock?","This clears the login, caches and previews. Your Nextcloud data and files copied to the card stay in place.",
                "Reset and sign out",function(c)
                    local forgotten=Session.forget(c)
                    local cleared=require("lib.faces").clear(c)
                    if not forgotten or not cleared or not c.storage:remove(file) then
                        a:screen(c,"locked","unlock","Reset failed. Check the card.")
                        return
                    end
                    c.state={}
                    c:save_state()
                    a.guard=nil
                    a:forgetContent()
                    a:setup(c,"Reset complete. Revoke the old login in Nextcloud Security.")
                end,function(c) a:screen(c,"locked","unlock") end)
        elseif id=="back" then
            if a.returnHome and ctx.system:is_home() then require("lib.home").start(a,ctx)
            else ctx:quit() end
        end
    elseif id=="changeLock" then
        if a.guard then check(a,ctx,function(c) setCode(a,c) end) else setCode(a,ctx) end
    elseif id=="removeLock" and a.guard then
        check(a,ctx,function(c)
            if c.storage:remove(file) then
                a.guard,c.state.gate=nil,nil
                c:save_state()
                a.notice=a:clearCache(c) and "App lock is off. Cache cleared." or "Lock is off. Check storage."
            else a.notice="Could not change app lock." end
            a:render(c)
        end)
    elseif (id=="lockNow" or id=="lockSleep") and a.guard then
        a:stop()
        a:forgetContent()
        a.address,a.account,a.remember="",nil,false
        if id=="lockSleep" and ctx.lockscreen:is_default() then
            a:screen(ctx,"locked","unlock")
            ctx.system:act("sleep")
        elseif a.returnHome and ctx.system:is_home() then require("lib.home").start(a,ctx)
        else a:screen(ctx,"locked","unlock") end
        ctx:invalidate("full")
    elseif id=="back" then a:accountPage(ctx) end
end
function G.view(s,a,ctx)
    local p,x,w=s.p,s.x,s.inner
    if a.view=="locked" then
        s:header("Nextink")
        local mid=s.mid
        s:add("arc",mid,p(219),p(32),180,360,{line_width=p(8)})
        s:line(mid-p(32),p(218),mid-p(32),p(243),p(8))
        s:line(mid+p(32),p(218),mid+p(32),p(243),p(8))
        s:rect(mid-p(53),p(238),p(106),p(83),p(13),true)
        s:rect(mid-p(6),p(265),p(12),p(28),p(5),true,0)
        s:center("App locked",p(349),p(52),"title",true)
        s:center(a.notice or "Use your Nextink PIN or password.",p(420),p(74),"meta")
        s:button("unlock","Unlock",x,p(531),w,p(72),true)
        s:button("resetLock","Forgot PIN or password?",x,p(624),w,p(60),false,"meta")
        s:button("back","Exit Nextink",x,s.h-p(87),w,p(60),false,"meta")
        return
    end
    s:header("App lock",nil,true)
    s:text(a.guard and "App lock is on" or "App lock is off",x,p(115),w,p(54),"chat",true)
    s:text("Ask for a PIN or password each time Nextink opens. Use six or more characters.",x,p(180),w,p(123),"meta",false,nil,nil,true)
    s:button("changeLock",a.guard and "Change PIN or password" or "Set PIN or password",x,p(328),w,p(66),true,"meta")
    if a.guard then
        s:button("removeLock","Turn off app lock",x,p(414),w,p(62),false,"meta")
        if a.remember and ctx.lockscreen and ctx.lockscreen:is_default() then
            local half=(w-p(12))//2
            s:button("lockNow","Lock now",x,p(493),half,p(62),false,"small")
            s:button("lockSleep","Lock and sleep",x+w-half,p(493),half,p(62),true,"small")
        else s:button("lockNow","Lock now",x,p(493),w,p(62),false,"meta") end
    end
    s:center(a.notice or "Widgets and sleep screens have their own privacy settings.",p(580),p(104),"meta",a.notice~=nil)
    s:button("back","Account",x,s.h-p(85),w,p(61),false,"meta")
end
return G
