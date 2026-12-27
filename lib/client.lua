local Session = require("lib.session")
local Api = require("lib.api")
local Talk = require("lib.talk")
local View = require("lib.views")

local Client = {}
Client.__index = Client

local function elapsed(ctx, since)
    return (ctx.clock:millis() - since) & 0x7fffffff
end

local function cancel(timer)
    if timer then timer:cancel() end
end

function Client:render(ctx)
    if self.panel or self.view == "calendar" or self.view == "home" then ctx.budget:extend() end
    if self.view == "chat" then
        ctx.budget:extend()
        self:resolveReaction()
    end
    local frame = View.build(ctx, self)
    if self.keys and not frame.active and #frame.hits > 0 then
        self.focus = frame.hits[1].id
        frame = View.build(ctx, self)
    end
    self.frame = frame
    if frame.seen then self:queueRead(frame.seen) end
    ctx:invalidate()
end

-- There is one HTTP slot, even for a short time after cancellation.
-- Each request owns its callback and retry timer. Moving away invalidates
-- both. A submitted POST is never replayed to recover a network failure.
function Client:stop()
    cancel(self.calFeedback)
    cancel(self.calParse)
    self.calFeedback,self.calParse=nil,nil
    if self.cal then self.cal.loading=false end
    self.reconnecting = nil
    cancel(self.probe)
    self.probe = nil
    cancel(self.wake)
    cancel(self.expiry)
    self.wake, self.expiry = nil, nil
    if self.job then
        cancel(self.job.deadline)
        cancel(self.job.retry)
        cancel(self.job.handle)
        self.job = nil
    end
    if self.reaction and self.reaction.active then
        self.reaction.active, self.reaction.status = false, "Unconfirmed"
    end
    self.busy = false
end

function Client:later(ctx, ms, fn)
    cancel(self.wake)
    self.wake = ctx:after(ms, function(c)
        self.wake = nil
        fn(c)
    end)
end

function Client:fetch(ctx, op, args, done)
    assert(not self.job, "Overlapping request")
    cancel(self.probe)
    self.probe = nil
    local job = {op = op, since = ctx.clock:millis(), failures = 0}
    self.job = job
    local req = Api.request(ctx, self.account, op, args)
    if not req then
        self.job = nil
        local reply = Api.failure(ctx, "invalid_argument")
        reply.notStarted = true
        return done(ctx, reply)
    end
    local readDAV = req.method=="PROPFIND" or req.method=="REPORT"
    local limit
    if readDAV then
        -- Only the first call on a sleeping radio needs the association
        -- allowance. Bound the entire attempt including a busy slot and retry.
        if not ctx.device:radios().wifi_connected then req.timeout_ms=14000 end
        limit=math.min(req.timeout_ms+5000, args.remaining or 19000)
    elseif op=="reminders" then limit=4000 end
    local start
    local function finish(c, reply)
        if self.job ~= job then return end
        if op:sub(1,3)=="dav" or op=="reminders" then c.budget:extend() end
        cancel(job.deadline)
        job.handle, job.deadline, job.attempt = nil, nil, nil
        if readDAV and reply.temporary and not reply.retry and reply.status~=429
            and job.failures==0 and not reply.notStarted and elapsed(c,job.since)+1800<limit then
            -- An idle TLS connection may have been dropped. Retry the same
            -- read once on a fresh connection, never PUT or DELETE.
            req.headers.Connection="close"
            job.failures=1
            job.retry=c:after(400,start)
            return
        end
        -- Retry only safe reads. A message POST can have arrived even when
        -- the response was lost. Explicit read receipts have a separate queue.
        -- Startup handles failures on the list. Optional capability checks
        -- yield immediately. A first-time sign-in gets one automatic retry.
        if req.method == "GET" and reply.temporary and not args.initial and not args.optional
           and (op ~= "caps" or job.failures < 1 and not reply.retry and reply.status ~= 429) then
            job.failures = math.min(7, job.failures + 1)
            local pause = math.min(30000, 800 * (1 << (job.failures - 1)))
            if reply.retry then pause = reply.retry * 1000
            elseif reply.status == 429 then pause = 60000 end
            if reply.code == "io_error" then req.headers["Connection"] = "close" end
            local status
            if reply.status == 429 then status = "Server busy. Retrying…"
            elseif reply.code == "no_network" then
                status = c.device:radios().wifi_connected and "Retrying Nextcloud…" or "Reconnecting to Wi-Fi…"
            elseif job.failures >= 2 then status = "Reconnecting…"
            end
            if status and self.reconnecting ~= status then
                self.reconnecting = status
                self:render(c)
            end
            job.rateLimited = reply.retry ~= nil or reply.status == 429
            job.waiting = true
            job.retry = c:after(pause, function(cc)
                if self.job == job then
                    -- Some networks drop empty (304) responses. Recover
                    -- from a fresh page without blanking the transcript.
                    if op == "updates" and job.failures >= 2 and not reply.retry
                       and (reply.code == "io_error" or reply.code == "timeout")
                       and not self.window and self.pos.row == 1 and self.pos.byte == 1
                       and self.newCount == 0 and not self.link and not self.edit and not self.picker then
                        self.job = nil
                        return self:updates(cc, args.limit, true)
                    end
                    job.since, job.waiting, job.rateLimited = cc.clock:millis(), false, nil
                    start(cc)
                end
            end)
            return
        end
        local recovered = self.reconnecting
        self.job, self.reconnecting = nil, nil
        if op:sub(1,3) ~= "dav" and op:sub(1,2) ~= "nc" and op ~= "reminders" and op ~= "logout" and op ~= "login" and op ~= "poll" and reply.status == 401 then
            self.sending = false
            self:clear(c, "Login expired. Scan a new code to reconnect.")
            return
        end
        if op:sub(1,3) ~= "dav" and reply.headers and self.account and self.account.authorization then
            local uid = reply.headers["x-user-id"]
            if type(uid) == "string" and #uid <= 512 and uid ~= "" then self.user = uid end
        end
        local previous = self.frame
        done(c, reply)
        if recovered and self.frame == previous then self:render(c) end
    end
    start = function(c)
        if self.job ~= job then return end
        if limit then
            local remaining=limit-elapsed(c,job.since)
            if remaining<1000 then
                local failed=Api.failure(c,"timeout")
                failed.notStarted=true
                return finish(c,failed)
            end
            req.timeout_ms=math.min(req.timeout_ms,remaining)
        end
        local attempt = {}
        job.attempt = attempt
        local handle, err = c.net:request(req, function(cc, result)
            if self.job == job and job.attempt == attempt then finish(cc, Api.response(cc, op, result)) end
        end)
        if handle then
            job.handle = handle
            -- A missed completion must not hold the reader's only slot.
            -- For writes, report an uncertain result without replaying it.
            job.deadline = c:after(req.timeout_ms + (limit and 500 or 2000), function(cc)
                if self.job ~= job or job.attempt ~= attempt then return end
                job.attempt = nil
                handle:cancel()
                finish(cc, Api.failure(cc, "timeout"))
            end)
        elseif err == "busy" and elapsed(c, job.since) < (limit and 3000 or 22000) then
            job.retry = c:after(limit and 180 or 350, start)
        else
            local failure = Api.failure(c, err or "io_error")
            failure.notStarted = true
            finish(c, failure)
        end
    end
    start(ctx)
end

-- Only one in-flight calendar cycle per screen. Bound how long a sequence
-- of successful slices can keep the reader busy, including time to wake.
function Client:calendarSender(ctx)
    local started=ctx.clock:millis()
    return function(c,op,args,done)
        args.optional=true
        args.remaining=45000-elapsed(c,started)
        self:fetch(c,op,args,done)
    end
end

-- Large REPORTs should leave room for input between batches. The same
-- stop() which cancels a request also cancels its pending decode.
function Client:calendarBatch()
    return function(c,fn)
        self.calParse=c:after(1,function(x)
            self.calParse=nil
            x.budget:extend()
            fn(x)
        end)
    end
end

function Client:delay(ctx, reply, normal)
    if reply and reply.error then
        self.failures = math.min(5, self.failures + 1)
        if reply.retry then return reply.retry * 1000 end
        if reply.status == 429 then return 60000 end
        return math.min(120000, normal * (1 << self.failures))
    end
    self.failures = 0
    if elapsed(ctx, self.lastAction) > 120000 then return normal * 2 end
    return normal
end

function Client:releaseQR(ctx)
    if self.qr then self.qr:release() end
    if self.pair then ctx.device:keep_awake(0) end
    self.qr, self.pair = nil, nil
end

function Client:screen(ctx, view, focus, notice)
    self:stop()
    if view ~= "pair" then self:releaseQR(ctx) end
    self.view, self.focus, self.notice = view, focus, notice
    self.failures = 0
    self:render(ctx)
end

function Client:ask(ctx, title, message, accept, yes, no, cancelText)
    self.dialog = {title = title, message = message, accept = accept,
        yes = yes, no = no, cancel = cancelText}
    self:screen(ctx, "confirm", "back")
end

function Client:answer(ctx, yes)
    local dlg = self.dialog
    self.dialog = nil
    if yes and dlg.yes then dlg.yes(ctx) else dlg.no(ctx) end
end

function Client:setup(ctx, message)
    self.account = nil
    self:screen(ctx, "setup", self.address ~= "" and "connect" or "address", message)
end

function Client:dropCache()
    for _,timer in pairs(self.cacheTimers or {}) do timer:cancel() end
    self.cacheTimers,self.cacheWrites=nil,nil
    self.savedMonth,self.savedTasks,self.recent,self.savedChat,self.savedRooms=nil,nil,nil,nil,nil
end

function Client:forgetContent()
    self:dropCache()
    self.panel,self.taskHold,self.lastTaskList,self.filesRoot=nil,nil,nil,nil
    cancel(self.tileTimer)
    cancel(self.saveTimer)
    self.tileTimer,self.saveTimer,self.published=nil,nil,nil
    self.calHold,self.alertHold=nil,nil
    self.cal,self.calBook,self.calCache,self.calHidden=nil,nil,nil,nil
    self.calOnly,self.calendarAccount=nil,nil
    cancel(self.radioTimer)
    self.radioTimer = nil
    self.rooms, self.listed, self.drafts, self.messages = {}, {}, {}, {}
    self.user, self.draft, self.room, self.features, self.dialog = nil, nil, nil, {}, nil
    self.marked, self.warning, self.pendingReads = nil, nil, {}
    self.previews, self.compact, self.browsing = true, false, false
    self.listPage = 1
    self.listReady, self.connection, self.featureRetry, self.reaction = false, nil, nil, nil
    self.jumpUnread, self.otherUnread = nil, 0
end

function Client:clear(ctx, message)
    self:closeOverlay()
    self:closeEditor(ctx, true)
    self:stop()
    local ok = Session.forget(ctx)
    if not require("lib.faces").clear(ctx) then ok=false end
    self.remember, self.address = false, ""
    self:forgetContent()
    if not ok then message = "Could not erase saved login. Revoke it in Nextcloud Security and check the card." end
    self:setup(ctx, message)
end

function Client:logout(ctx)
    local localOnly = not self.account or not self.account.authorization
    if localOnly then return self:clear(ctx, "Saved login removed. Check your devices in Nextcloud Security.") end
    self.title, self.cancel = "Signing out…", false
    self:screen(ctx, "wait", nil, "Removing this reader from Nextcloud.")
    -- Erase locally first, including if the user powers off mid-request.
    local erased = Session.forget(ctx)
    if not require("lib.faces").clear(ctx) then erased=false end
    self:forgetContent()
    self:fetch(ctx, "logout", {}, function(c, r)
        local success = not r.error or r.status == 401
        local msg = success and "Signed out." or "Signed out here. Revoke Nextink under Security in Nextcloud."
        if not erased then msg = "Check the card and revoke Nextink in Nextcloud Security." end
        self:clear(c, msg)
    end)
end

function Client:connect(ctx)
    local base = Session.base(self.address)
    if not base then
        self.notice = "Check the domain, port or folder. Try a name like cloud.example.com."
        self.focus = "address"
        self:render(ctx)
        return
    end
    self.address = base:sub(9)
    self.account = {base = base}
    self.title, self.cancel = "Getting a code…", true
    self:screen(ctx, "wait", "back", self.address)
    self:fetch(ctx, "login", {}, function(c, r)
        local pair = Session.pair(base, r.data)
        if not pair then return self:setup(c, r.error or "Untrusted login links. Check the exact HTTPS server address.") end
        local side = math.min(c.screen.width * 352 // 480, c.screen.height * 352 // 800)
        local qr = c.qr:encode(pair.login, {size = side, ecc = "medium"})
        if not qr then return self:setup(c, "Approval link is too long for a QR code.") end
        pair.login = nil
        self.qr, self.pair, self.started, self.minutes = qr, pair, c.clock:millis(), 20
        c.device:keep_awake(1200000)
        self:screen(c, "pair", "back")
        self:poll(c)
    end)
end

function Client:poll(ctx)
    local remaining = 1200000 - elapsed(ctx, self.started)
    if remaining <= 0 then
        return self:setup(ctx, "This code expired. Choose Show QR code for a fresh one.")
    end
    self:fetch(ctx, "poll", self.pair, function(c, r)
        if r.waiting or r.error then
            if r.status and r.status < 500 and not r.waiting and r.status ~= 429 and r.error then
                return self:setup(c, r.error)
            end
            local mins = math.max(1, (1200000 - elapsed(c, self.started) + 59999) // 60000)
            local notice = r.error and "Waiting for the network. Retrying…" or nil
            if self.minutes ~= mins or self.notice ~= notice then
                self.minutes, self.notice = mins, notice
                self:render(c)
            end
            local delay = math.min(self:delay(c, r, 2500), math.max(1, 1200000 - elapsed(c, self.started)))
            self:later(c, delay, function(cc) self:poll(cc) end)
            return
        end
        local account = Session.credential(c, self.account.base, r.data)
        if not account then return self:setup(c, "Invalid login response. Verify your Nextcloud installation address.") end
        self.account = account
        self:capabilities(c, true)
    end)
end

function Client:capabilities(ctx, new)
    self:wakeWifi(ctx)
    self.user = self.account.name
    self.title, self.cancel = "Opening chats…", false
    self:screen(ctx, "wait", nil, self.account.base:sub(9))
    self:fetch(ctx, "caps", {}, function(c, r)
        local features = Talk.features(r.data)
        if not features and not r.error and type(r.data)=="table" and
            type(r.data.capabilities)=="table" and r.data.capabilities.spreed==nil then
            self.calOnly=true
            if new and self.remember and not Session.save(c,self.account) then self.remember=false end
            if self.remember then c.state.calendarOnly=true end
            return self:openCalendar(c)
        end
        if not features then
            self:ask(c, "Talk unavailable", r.error or "This account needs Nextcloud Talk with conversation-v4 and chat-v2 support.",
                "Try again", function(cc) self:capabilities(cc, new) end,
                function(cc) self:confirmLogout(cc, function(x) self:capabilities(x, new) end) end, "Sign out")
            return
        end
        self.features = features
        if new and self.remember and not Session.save(c, self.account) then
            self.remember = false
            self.warning = "Login could not be saved. This session only."
        end
        self:showList(c, false)
    end)
end

function Client:confirmLogout(ctx, back)
    self:ask(ctx, "Sign out?", "Remove the login, caches and drafts, then revoke the app password. Files you copied stay on the card.",
        "Sign out", function(c) self:logout(c) end, back)
end

function Client.new(ctx)
    local a = setmetatable({
        address = "", remember = false, keys = not ctx.input.pointer,
        lastAction = ctx.clock:millis(), failures = 0
    }, Client)
    if ctx.state.transfer then ctx.budget:extend() require("lib.transfer").cleanup(ctx) end
    a:forgetContent()
    View.initialize(ctx, a)
    if ctx.launch and ctx.launch.source=="home" then
        require("lib.home").start(a,ctx)
    elseif not require("lib.guard").load(a,ctx) then a:startSession(ctx) end
    return a
end

function Client:startSession(ctx)
    local a=self
    a.notice=nil
    a.previews=ctx.state.previews~=false
    local account, failed = Session.restore(ctx)
    if account then a.account = account end
    a:wakeWifi(ctx)
    if account then
        -- A saved session has already passed the Talk compatibility check.
        -- Show the list immediately and spend the first request on chats.
        a.remember, a.user = true, account.name
        a.features = {pending = true, maxChars = 512, permissions = true}
        local launch=ctx.launch
        local target=a.homeTarget
        a.homeTarget=nil
        if ctx.state.reopenFiles and not launch and not target then
            ctx.state.reopenFiles=nil
            a.calOnly=ctx.state.calendarOnly
            return require("lib.sections").open(a,ctx,"files")
        end
        ctx.state.reopenFiles=nil
        if (launch and launch.source=="widget") or ctx.state.calendarOnly or
            (target and target~="chats") or (not target and ctx.state.resumeCalendar) then
            a.calOnly=ctx.state.calendarOnly
            local view=launch and launch.source=="widget" and launch.widget
            a:openCalendar(ctx,target or view or ctx.state.mode)
        else
            a:showList(ctx, false)
        end
    elseif failed then
        a:ask(ctx, "Login unavailable", "This card's login could not be read on this device. You can remove it and pair again.",
            "Remove saved login", function(c) a:clear(c, "Use a new QR code to connect.") end,
            function(c) c:quit() end, "Exit")
    else
        a:setup(ctx)
    end
    return a
end

local function currentRooms(a) return a.browsing and a.listed or a.rooms end

function Client:arrangeExpiry(ctx)
    cancel(self.expiry)
    self.expiry = nil
    local now = ctx.clock:now().epoch_sec
    if not now then return end
    local soon
    for _, item in ipairs(self.view == "chat" and self.messages or self.rooms) do
        if item.expires and item.expires > 0 and (not soon or item.expires < soon) then soon = item.expires end
    end
    if not soon then return end
    self.expiry = ctx:after(math.min(3600, math.max(1, soon - now)) * 1000, function(c)
        local t = c.clock:now().epoch_sec
        if not t then return end
        local resume = false
        for i = #self.messages, 1, -1 do
            local m = self.messages[i]
            if m.expires and m.expires > 0 and m.expires <= t then
                local popup = self.picker or self.link
                if self.reaction and self.reaction.id == m.id then
                    if self.reaction.active then self:stop() end
                    self.reaction, resume = nil, true
                end
                if popup and popup.message.id == m.id then
                    self:closeOverlay()
                    self.focus, resume = "latest", true
                end
                table.remove(self.messages, i)
                if self.pos.row >= i then
                    if self.pos.row == i then self.pos.byte = 1 end
                    self.pos.row = math.max(1, self.pos.row - 1)
                    self.trail = {}
                end
            end
        end
        for _, room in ipairs(self.rooms) do
            if room.expires and room.expires <= t then room.preview, room.expires = nil, nil end
        end
        self:render(c)
        self:arrangeExpiry(c)
        if resume and not self.job then self:schedule(c, nil, true) end
    end)
end

function Client:showList(ctx, browse, keep)
    self:stop()
    if not browse and self.remember then require("lib.chat_cache").start(self,ctx) end
    if not keep then self.listPage = 1 end
    self.browsing = browse
    self.room, self.messages, self.draft, self.reaction = nil, {}, nil, nil
    self.listPage = math.min(self.listPage, math.max(1, (#currentRooms(self) + 4) // 5))
    if self.keys then self.focus = "room1" end
    self.view, self.failures, self.notice = "list", 0, nil
    ctx.state.resumeCalendar=nil
    self:loadList(ctx, true)
end

local function sameList(a, b)
    if #a ~= #b then return false end
    for i, r in ipairs(a) do
        local s = b[i]
        if r.token ~= s.token or r.name ~= s.name or r.preview ~= s.preview or r.unread ~= s.unread
           or r.expires ~= s.expires or r.when ~= s.when or r.readonly ~= s.readonly or r.password ~= s.password or r.lastId ~= s.lastId or r.badge ~= s.badge then return false end
    end
    return true
end

function Client:loadList(ctx, manual)
    if self.job then return end
    cancel(self.wake)
    local browse = self.browsing
    local op = browse and "discover" or "rooms"
    local initial = not browse and not self.listReady
    if initial and not self:beginConnection(ctx) then return end
    if manual or initial then
        self.busy, self.notice = true, nil
        self:render(ctx)
    end
    self:fetch(ctx, op, {compact = self.compact or not self.previews, initial = initial,
        fresh = initial and self.connection.failures > 0}, function(c, r)
        if initial and r.temporary then return self:connectionFailed(c, r) end
        if r.large and not self.compact and self.previews and not browse then
            self.compact = true
            return self:loadList(c, manual)
        end
        local notice, old = self.notice, currentRooms(self)
        if not browse and (r.status==403 or r.status==404) then
            require("lib.cache").drop(self,c,"talk")
            self.rooms,self.drafts,self.pendingReads={}, {}, {}
        end
        local changed = false
        local rooms
        if not r.error then
            local ok
            ok, rooms = pcall(Talk.rooms, r.data, self.features,
                self.previews and not browse and not self.compact, c.clock:now().epoch_sec, browse and self.rooms)
            if not ok or not rooms then
                r.large, r.error, rooms = true, "Too many chats to display.", nil
            end
        end
        self.busy = false
        if initial then
            self.connection = nil
            self.listReady = rooms ~= nil
        end
        if rooms then
            changed = not sameList(old, rooms)
            if browse then
                for _, room in ipairs(rooms) do room.listed = true end
                self.listed = rooms
            else
                self.rooms,self.savedRooms=rooms,nil
                if self.remember then require("lib.chat_cache").list(self,c,changed) end
                -- The Talk actor can differ from the email used to sign in.
                if rooms[1] and rooms[1].accountId then self.user = rooms[1].accountId end
                self:checkReceipts()
                -- A fresh membership list also invalidates inaccessible drafts.
                local valid = {}
                for _, room in ipairs(rooms) do valid[room.token] = true end
                for i = #self.drafts, 1, -1 do
                    if not valid[self.drafts[i].token] then table.remove(self.drafts, i) end
                end
            end
            self.listPage = math.min(self.listPage, math.max(1, (#rooms + 4) // 5))
            if self.keys and #old == 0 and #rooms > 0 then self.focus = "room1" end
            if self.jumpUnread and not browse then
                for i, item in ipairs(rooms) do
                    if item.token ~= self.jumpUnread and item.unread > 0 then
                        self.listPage = (i - 1) // 5 + 1
                        self.focus = "room" .. ((i - 1) % 5 + 1)
                        break
                    end
                end
                self.jumpUnread = nil
            end
            self.notice = self.warning
            self.warning = nil
            if self.compact and self.previews and not browse then self.notice = self.notice or "Compact view for large accounts." end
        else
            self.notice = r.large and "Room list exceeds reader capacity." or r.error
        end
        if changed or manual or initial or notice ~= self.notice then self:render(c) end
        self:arrangeExpiry(c)
        if not browse and not r.large then
            local function schedule(cc)
                self:syncLater(cc, self:delay(cc, r, 6000), function(x) self:loadList(x, false) end)
            end
            if rooms then self:featuresLater(c, schedule) else schedule(c) end
        end
    end)
end

function Client:accountPage(ctx, notice)
    self:screen(ctx, "account", "saveLogin", notice)
end

function Client:clearCache(ctx)
    self:dropCache()
    cancel(self.tileTimer)
    cancel(self.saveTimer)
    self.tileTimer,self.saveTimer,self.published=nil,nil,nil
    self.calBook,self.calCache,self.filesRoot=nil,nil,nil
    self.rooms,self.listed,self.messages,self.listReady={},{},{},false
    self.listPage=1
    local ok=Session.clearCache(ctx)
    if not require("lib.faces").erase(ctx) then ok=false end
    if not require("lib.task_faces").clear(ctx) then ok=false end
    return ok
end

function Client:setRemember(ctx)
    local ok
    if self.remember then ok = Session.forget(ctx) else ok = Session.save(ctx, self.account) end
    if ok or self.remember then
        -- Stop writing private data even if the card failed halfway
        -- through forgetting the previous login.
        self.remember = not self.remember
        if not self.remember then
            self.filesRoot,self.lastTaskList=nil,nil
            self:dropCache()
            self.calBook,self.calCache=nil,nil
            cancel(self.tileTimer)
            cancel(self.saveTimer)
            self.tileTimer,self.saveTimer,self.published=nil,nil,nil
            if not require("lib.faces").clear(ctx) then ok=false end
        elseif self.calOnly then ctx.state.calendarOnly=true end
    end
    self:accountPage(ctx, not ok and "Could not update storage. Check your card." or nil)
end

function Client:chooseGroup(ctx, room)
    local function back(c) self:showList(c, true, true) end
    local function join(c, password)
        self.title, self.cancel = "Joining group…", false
        self:screen(c, "wait", nil, room.name)
        self:fetch(c, "join", {room = room.token, password = password}, function(cc, r)
            if not r.error then
                local active = Talk.room(r.data, self.features, self.previews, cc.clock:now().epoch_sec)
                self.listPage = 1
                if active and active.token == room.token then
                    return self:openRoom(cc, active)
                end
                return self:showList(cc, false)
            end
            self:ask(cc, "Could not join", r.status == 403 and "Check the group password and your access." or r.error,
                nil, nil, back, "Back to groups")
        end)
    end
    self:ask(ctx, "Join this group?", room.name, "Join group", function(c)
        if not room.password then return join(c) end
        local _, err = c.input:text({title = "Group password", secret = true, max_bytes = 128}, function(cc, v)
            if not v then return back(cc) end
            join(cc, v)
        end)
        if err then back(c) end
    end, back)
end

function Client:turnList(ctx, direction)
    local p = self.listPage + direction
    if p < 1 or (p - 1) * 5 >= #currentRooms(self) then return end
    self.listPage, self.focus = p, "room1"
    self:render(ctx)
end

function Client:draftFor(room)
    local draft = {token = room.token, text = ""}
    for i, item in ipairs(self.drafts) do
        if item.token == room.token then draft = table.remove(self.drafts, i) break end
    end
    table.insert(self.drafts, 1, draft)
    if #self.drafts > 8 then table.remove(self.drafts) end
    return draft
end

require("lib.startup")(Client)
require("lib.sync")(Client)
require("lib.timeline")(Client)
require("lib.actions")(Client)
require("lib.input")(Client)
require("lib.calendar")(Client)
require("lib.event_form")(Client)
function Client:faceAction(ctx,id) return require("lib.face_options").act(self,ctx,id) end
return Client
