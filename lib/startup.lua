-- The chat list remains interactive during a cold start. A failed first
-- request releases the HTTP slot and schedules a new, cancellable attempt.
local Talk = require("lib.talk")

local function elapsed(ctx, since)
    return (ctx.clock:millis() - since) & 0x7fffffff
end

return function(Client)
function Client:beginConnection(ctx)
    local link = self.connection or {failures = 0}
    link.online = ctx.device:radios().wifi_connected
    link.settings = ctx.system and ctx.system:can_open("settings.wifi")
    self.connection = link
    if link.hold then
        local remaining = link.hold - elapsed(ctx, link.since)
        if remaining > 0 then
            self.busy = false
            self:later(ctx, remaining, function(c) self:loadList(c, false) end)
            self:render(ctx)
            return false
        end
    end
    link.hold, link.waiting = nil, false
    return true
end

function Client:connectionFailed(ctx, reply)
    local link = self.connection
    self.busy = false
    link.failures = math.min(99, link.failures + 1)
    link.online = ctx.device:radios().wifi_connected
    link.code, link.waiting, link.since = reply.code, true, ctx.clock:millis()
    local pause = math.min(30000, 800 * (1 << math.min(6, link.failures - 1)))
    if reply.retry or reply.status == 429 then
        pause = (reply.retry or 60) * 1000
        link.hold = pause
    end
    link.pause = pause
    self:render(ctx)
    self:later(ctx, pause, function(c) self:loadList(c, false) end)
end

function Client:checkConnection(ctx, online)
    local link = self.connection
    if not link or self.view ~= "list" or self.browsing or online == link.online then return end
    link.online = online
    if online and link.waiting and not link.hold and not self.job then
        self:loadList(ctx, false)
    else
        self:render(ctx)
    end
end

function Client:retryConnection(ctx)
    local link = self.connection
    if not link or link.hold or self.view ~= "list" then return end
    if self.job and self.job.op == "rooms" then
        self:stop()
        link.failures = math.max(1, link.failures)
    end
    self:loadList(ctx, true)
end

function Client:wifiSettings(ctx)
    if not self.connection or self.view ~= "list" then return end
    if ctx.system and ctx.system:can_open("settings.wifi") then
        -- Opening settings ends this session. Only offer it for saved
        -- accounts, before there are messages or drafts to lose.
        local _, err = ctx.system:open("settings.wifi")
        if not err then return end
    end
    self.connection.settings = false
    self:render(ctx)
end

-- A saved account can read conversations even if capabilities is slow.
-- Once the list is usable, refresh optional features without blocking input.
-- If a tap cancels this GET, pick it up again after the next successful read.
function Client:featuresLater(ctx, resume)
    if not self.features.pending or self.job or self.edit or self.link or self.picker then
        return resume(ctx)
    end
    local retry = self.featureRetry
    if retry and elapsed(ctx, retry.since) < retry.pause then return resume(ctx) end
    self:fetch(ctx, "caps", {optional = true}, function(c, r)
        local features = Talk.features(r.data)
        if features then
            self.features, self.featureRetry = features, nil
            for _, room in ipairs(self.rooms) do Talk.configure(room, features) end
            if self.room then Talk.configure(self.room, features) end
            self:render(c)
        else
            self.featureRetry = {since = c.clock:millis(), pause = (r.retry or 60) * 1000}
        end
        resume(c)
    end)
end
end
