-- Only one HTTP request may be active on an XTApp reader. A receipt waits
-- between regular checks, so a rejected receipt never blocks incoming text.
local Talk = require("lib.talk")

local function roomFor(a, token)
    if a.room and a.room.token == token then return a.room end
    for _, room in ipairs(a.rooms) do if room.token == token then return room end end
end

local function remove(a, entry)
    for i, other in ipairs(a.pendingReads) do
        if other == entry then table.remove(a.pendingReads, i) return end
    end
end

local function due(c, item)
    return not item.since or ((c.clock:millis() - item.since) & 0x7fffffff) >= item.pause
end

return function(Client)
-- XTApp section 14. The first real request wakes the saved network.
-- A session lease keeps it up without competing heartbeat requests.
function Client:wakeWifi(ctx)
    ctx.net:keep_wifi(-1)
    if self.radioTimer then self.radioTimer:cancel() self.radioTimer = nil end
    if not self.account or not self.account.authorization then return end
    local connected=ctx.device:radios().wifi_connected
    local function check(c)
        if not self.account or not self.account.authorization then return end
        local online = c.device:radios().wifi_connected
        if self.connection and self.view == "list" then
            self:checkConnection(c, online)
        elseif online and not connected and not self.job then
            if self.panel and self.panel.controller and self.panel.controller.resume then self.panel.controller.resume(self,c,self.panel)
            elseif self.view=="calendar" and self.cal.failed then self:calendarReconnect(c,true)
            elseif self.view=="home" and self.home.stale then require("lib.home").refresh(self,c) end
        elseif not online and not self.job and not self.probe then
            if self.panel and self.panel.controller and self.panel.controller.resume then
                self.panel.controller.resume(self,c,self.panel,true)
            elseif self.view == "chat" and self.loaded then
                self:updates(c)
            elseif self.view == "list" and not self.browsing then
                self:loadList(c, false)
            elseif self.view == "home" then
                require("lib.home").refresh(self,c,true)
            elseif self.view == "calendar" and self:calendarReconnect(c) then
                -- The scheduled Calendar read takes priority, even on backoff.
            else
                -- Static screens have no poll of their own. Send no credentials.
                local job
                job = c.net:request({method = "HEAD", url = self.account.base .. "/status.php",
                    timeout_ms = 9000}, function() if self.probe==job then self.probe=nil end end)
                self.probe = job
            end
        end
        connected=online
        self.radioTimer = c:after(4000, check)
    end
    self.radioTimer = ctx:after(4000, check)
end

function Client:resume(ctx)
    if not self.account or not self.account.authorization then return end
    self:wakeWifi(ctx)
    if self.panel and self.panel.controller and self.panel.controller.resume then
        self.panel.controller.resume(self,ctx,self.panel)
    elseif self.view=="home" then
        require("lib.home").refresh(self,ctx)
    elseif self.view=="calendar" then
        self:render(ctx)
        if not self.job then self:calendarReconnect(ctx,true) end
    end
end

-- This query only counts unread messages in other conversations. It never
-- loads their histories, marks them read or changes the open room.
local function unread(count) return math.max(0, math.min(1000, math.tointeger(count) or 0)) end

function Client:startInbox(ctx, current)
    self.inboxSince, self.inboxPause, self.otherUnread = ctx.clock:millis(), 12000, 0
    for _, room in ipairs(self.rooms) do
        if room.token ~= current.token then self.otherUnread = self.otherUnread + unread(room.unread) end
    end
end

function Client:checkInbox(ctx)
    local now = ctx.clock:millis()
    local interval = self.inboxPause
    if ((now - self.lastAction) & 0x7fffffff) > 120000 then interval = math.max(24000, interval) end
    if ((now - self.inboxSince) & 0x7fffffff) < interval
        or self.edit or self.link or self.picker or self.job or self.sending then return false end
    -- A paused receipt must not suppress the badge while paging through
    -- history or waiting for a retry. Prioritize a fresh visible receipt.
    if not self.window and self.pos.row == 1 and self.pos.byte == 1 then
        for _, entry in ipairs(self.pendingReads) do
            if entry.failures == 0 and due(ctx, entry) then return false end
        end
    end
    self.inboxSince = now
    self:fetch(ctx, "inbox", {compact = true, optional = true}, function(c, reply)
        if reply.error then
            self.inboxPause = reply.retry and reply.retry * 1000 or 60000
            if reply.status == 429 or reply.retry then return self:schedule(c, reply) end
        else
            self.inboxPause = 12000
            local count, changed = 0, false
            for i = 1, math.min(400, #reply.data) do
                local item = reply.data[i]
                if type(item) == "table" and type(item.token) == "string" then
                    if item.token ~= self.room.token then
                        count = count + unread(item.unreadMessages)
                    else
                        local seen = Talk.id(item.lastReadMessage)
                        if Talk.after(seen, self.room.lastRead) then
                            self.room.lastRead, self.marked, changed = seen, seen, true
                            self:checkReceipts()
                        end
                        local common = Talk.id(item.lastCommonReadMessage)
                        if self.features.readStatus and Talk.after(common, self.room.common) then
                            self.room.common, changed = common, true
                        end
                    end
                end
            end
            if self.otherUnread ~= count or changed then
                self.otherUnread = count
                if not self.edit and not self.link and not self.picker then self:render(c) end
            end
        end
        self:schedule(c)
    end)
    return true
end

-- Queue the exact newest message laid out in the foreground. Navigating
-- away may cancel its HTTP slot but must not discard the pending ID.
function Client:queueRead(id)
    if not self.room or not self.features.read or self.room.manualReadDenied
       or not Talk.after(id, self.room.lastRead) then return end
    -- A local send can be newer than unseen replies still in flight.
    if Talk.after(id, self.future) then return end
    for _, entry in ipairs(self.pendingReads) do
        if entry.token == self.room.token then
            if Talk.after(id, entry.id) then entry.id = id end
            return
        end
    end
    if #self.pendingReads >= 16 then table.remove(self.pendingReads, 1) end
    self.pendingReads[#self.pendingReads + 1] = {token = self.room.token, id = id, failures = 0}
end

function Client:checkReceipts()
    for i = #self.pendingReads, 1, -1 do
        local e = self.pendingReads[i]
        local room = roomFor(self, e.token)
        -- Another client may already have advanced past our queued ID.
        if not room or not Talk.after(e.id, room.lastRead) then table.remove(self.pendingReads, i) end
    end
end

function Client:readStatus(r, room)
    if not self.features.readStatus or not r.headers then return false end
    local raw = r.headers["x-chat-last-common-read"]
    local id = Talk.id(raw)
    if (not id and raw ~= "0") or id == room.common then return false end
    room.common = id
    return true
end

function Client:syncLater(ctx, interval, nextCheck)
    local function choose(c)
        if self.edit or self.link or self.picker or self.sending or self.job or self.draft and self.draft.uncertain then return end
        if self.view == "chat" and (self.window or self.pos.row ~= 1 or self.pos.byte ~= 1) then return end
        for _, entry in ipairs(self.pendingReads) do
            if due(c, entry) then return entry end
        end
    end
    if not choose(ctx) then return self:later(ctx, interval, nextCheck) end
    local wait = math.min(650, interval)
    self:later(ctx, wait, function(c)
        if self.job then return end
        local entry = choose(c)
        local room = entry and roomFor(self, entry.token)
        local remaining = math.max(100, interval - wait)
        if not room then return self:later(c, remaining, nextCheck) end
        local id = entry.id
        self:fetch(c, "read", {room = entry.token, id = id}, function(cc, reply)
            local changed = false
            local ack = type(reply.data) == "table" and Talk.id(reply.data.lastReadMessage) or nil
            if not reply.error and (not ack or not Talk.after(id, ack)) then
                room.lastRead = ack or id
                if not Talk.after(room.lastId, room.lastRead) and room.unread > 0 then
                    room.unread = 0
                    changed = self.view == "list"
                end
                if self.room == room then
                    self.marked = room.lastRead
                    if not self.edit and not self.picker and not self.link then changed = true end
                end
                if self:readStatus(reply, room) and self.room == room then changed = true end
                if not Talk.after(entry.id, room.lastRead) then remove(self, entry) end
            elseif reply.status == 403 or reply.status == 404 then
                remove(self, entry)
                room.manualReadDenied = true
            else
                entry.failures = math.min(6, entry.failures + 1)
                entry.since = cc.clock:millis()
                entry.pause = math.min(60000, 1000 * (1 << entry.failures))
                if reply.retry or reply.status == 429 then
                    entry.pause = (reply.retry or 60) * 1000
                    remaining = math.max(remaining, entry.pause)
                end
            end
            if changed then self:render(cc) end
            self:later(cc, remaining, nextCheck)
        end)
    end)
end

-- Talk also supports acknowledging a known cursor on the *next* forward
-- request. Only use that fallback for an ID actually visible to the reader.
function Client:autoRead()
    if self.edit or self.link or self.picker or self.newCount ~= 0 or not self.frame.seen
       or self.frame.seen ~= self.future then return false end
    if not self.features.read or self.room.manualReadDenied then return true end
    for _, entry in ipairs(self.pendingReads) do
        if entry.token == self.room.token and entry.failures > 0 then return true end
    end
    return false
end
end
