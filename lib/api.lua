-- Nextcloud Login Flow v2 and Talk OCS requests. No shared network service.
local M = {}
local TALK = "/ocs/v2.php/apps/spreed/api"
local ROOM = TALK .. "/v4/room"
local CHAT = TALK .. "/v1/chat/"
local PUBLIC = { login = true, poll = true }
local USER_AGENT = "Nextink/0.3.2 (Xteink reader)"

local function route(op, o)
    if op == "login" then return "POST", "/index.php/login/v2" end
    if op == "poll" then return "POST", nil, {token = o.token} end
    if op == "logout" then return "DELETE", "/ocs/v2.php/core/apppassword" end
    if op == "caps" then return "GET", "/ocs/v1.php/cloud/capabilities" end
    if op == "reminders" then return "GET", "/ocs/v2.php/apps/notifications/api/v2/notifications" end
    if op == "rooms" or op == "inbox" then
        return "GET", ROOM, {includeLastMessage = o.compact and 0 or 1, noStatusUpdate = 1}
    end
    if op == "discover" then return "GET", TALK .. "/v4/listed-room" end
    if op == "join" then
        return "POST", ROOM .. "/" .. o.room .. "/participants/active", {force = 0, password = o.password}
    end
    if op == "react" or op == "unreact" or op == "reactions" then
        local method = op == "reactions" and "GET" or op == "react" and "POST" or "DELETE"
        local endpoint = TALK .. "/v1/reaction/" .. o.room .. "/" .. o.id
        return method, endpoint, o.emoji and {reaction = o.emoji} or nil
    end
    if op == "reactionMessage" then
        -- Confirm through the chat endpoint when the reaction endpoint
        -- cannot supply a usable actor list. This is a read-only lookup.
        return "GET", CHAT .. o.room, {lookIntoFuture = 0, lastKnownMessageId = o.id,
            includeLastKnown = 1, limit = 1, setReadMarker = 0, markNotificationsAsRead = 0, noStatusUpdate = 1}
    end
    if op == "send" then
        return "POST", CHAT .. o.room, {message = o.text, referenceId = o.reference}
    end
    if op == "read" then return "POST", CHAT .. o.room .. "/read", {lastReadMessage = o.id} end
    if op == "history" or op == "updates" then
        return "GET", CHAT .. o.room, {
            lookIntoFuture = op == "updates" and 1 or 0,
            lastKnownMessageId = o.cursor or "0", limit = o.limit or 10,
            timeout = 0, lastCommonReadId = o.common, setReadMarker = o.autoRead and 1 or 0,
            markNotificationsAsRead = o.notify and 1 or 0, noStatusUpdate = 1
        }
    end
    error("Unknown request")
end

function M.request(ctx, account, op, o)
    if op:sub(1,3)=="dav" then return require("lib.caldav").request(account,o,USER_AGENT) end
    local method, path, data = route(op, o)
    local url = op == "poll" and o.endpoint or (account.base .. path)
    local headers = {
        ["Accept"] = "application/json", ["User-Agent"] = USER_AGENT,
        ["Cache-Control"] = "no-cache, no-store", ["Accept-Encoding"] = "gzip"
    }
    if not PUBLIC[op] then
        headers["Authorization"] = account.authorization
        headers["OCS-APIRequest"] = "true"
        url = url .. "?format=json"
    end
    local req = {url = url, headers = headers, method = method, timeout_ms = 20000}
    -- Connecting to a sleeping radio is part of the request deadline.
    if op == "updates" or op == "read" then req.timeout_ms = 15000 end
    if o.initial then
        req.timeout_ms = 30000
        if o.fresh then headers["Connection"] = "close" end
    elseif o.optional then
        req.timeout_ms = 8000
    end
    if op=="reminders" then req.timeout_ms=3500 end
    if op == "react" or op == "unreact" or op == "reactions" or op == "reactionMessage" then
        -- A reaction is a small response. Avoid a stale poll connection
        -- and avoid a second copy of the reply in the decompressor.
        headers["Accept-Encoding"], headers["Connection"] = "identity", "close"
        req.timeout_ms = method == "GET" and 8000 or 15000
    end
    if method == "POST" or (method == "DELETE" and data) then
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        req.body = data and ctx.url:query(data) or ""
    elseif method == "GET" and data then
        req.url = url .. "&" .. ctx.url:query(data)
    end
    return req
end

local errors = {
    no_network = "Check Wi-Fi on your reader.",
    io_error = "Check the address, Wi-Fi and HTTPS certificate.",
    timeout = "The server took too long. Check Wi-Fi.",
    busy = "The network is busy. Try again.",
    invalid_argument = "Check the server address and try again.",
    out_of_memory = "Not enough memory for this response.",
    limit_exceeded = "Too much data for the reader.",
    [400] = "The server rejected the request.",
    [401] = "This login is no longer valid.",
    [403] = "The server denied access.",
    [404] = "Check the server address and installation folder.",
    [406] = "This server does not support this chat.",
    [409] = "Another session is active. Try again later.",
    [412] = "This conversation is in the lobby.",
    [413] = "Shorten the message and try again.",
    [426] = "This server requires a newer client.",
    [429] = "Too many requests. Wait and retry.",
    [503] = "Server unavailable or in maintenance."
}

function M.failure(ctx, code, status, headers)
    local msg = errors[code]
    local temporary = code == "no_network" or code == "io_error" or code == "busy" or code == "timeout"
        or code == 408 or code == 425 or code == 429 or (type(code) == "number" and code >= 500 and code <= 599)
    if code == "io_error" and not ctx.clock:now().valid then
        msg, temporary = "Sync the reader clock before using HTTPS.", false
    end
    if type(code) == "number" then
        if code >= 300 and code < 400 then msg = "Redirect blocked. Enter the final HTTPS address." end
        if not msg then msg = "The server returned HTTP " .. code .. "." end
    end
    local retry = headers and tonumber(headers["retry-after"])
    return {error = msg or "Unexpected reply. Check the Nextcloud address.",
        status = status, code = code, temporary = temporary,
        large = code == "limit_exceeded" or code == "out_of_memory",
        retry = retry and math.min(3600, math.max(1, math.floor(retry))) or nil}
end

local function decode(ctx, op, r)
    local status, headers = r.status, r.headers or {}
    local function fail(code) return M.failure(ctx, code, status, headers) end
    if not r.ok or r.err then return fail(r.err or "io_error") end
    if op:sub(1,3)=="dav" then
        if not status or status<200 or status>=300 then return fail(status) end
        local raw = r.body or ""
        if raw:sub(1,2) == "\31\139" then raw = ctx.zlib:decompress(raw) end
        if not raw or #raw > 131072 then return fail("limit_exceeded") end
        return {status=status,headers=headers,data=raw}
    end
    if op == "poll" and status == 404 then return {waiting = true} end
    if (op == "updates" or op == "history") and (status == 304 or status == 204) then
        return {status = status, headers = headers, data = {}}
    end
    if type(status) ~= "number" or status < 200 or status >= 300 then return fail(status) end
    local raw = r.body or ""
    if raw == "" and (op == "read" or op == "logout") then return {status = status, headers = headers} end
    if raw:sub(1, 2) == "\31\139" then
        raw = ctx.zlib:decompress(raw)
        if not raw then return fail("limit_exceeded") end
    end
    -- The reader has 32-bit Lua integers. Quote long message IDs before
    -- decoding so pagination never rounds a decimal ID through a float.
    if op == "history" or op == "updates" or op == "send" or op == "rooms" or op == "read" or op == "reactionMessage" then
        raw = raw:gsub('("id"%s*:%s*)(%d%d%d%d%d%d%d%d%d%d+)(%s*[,}])', '%1"%2"%3')
    end
    if op == "rooms" or op == "inbox" or op == "read" or op == "join" then
        -- Preserve the signed-in user's and the conversation's read cursors too.
        raw = raw:gsub('("last%a-ReadMessage"%s*:%s*)(%d%d%d%d%d%d%d%d%d%d+)(%s*[,}])', '%1"%2"%3')
    end
    local payload = ctx.json:decode(raw)
    if type(payload) ~= "table" then return fail("invalid_reply") end
    if PUBLIC[op] then return {data = payload, status = status, headers = headers} end
    local ocs = payload.ocs
    if type(ocs) ~= "table" or type(ocs.meta) ~= "table" then return fail("invalid_reply") end
    local code = tonumber(ocs.meta.statuscode)
    if ocs.meta.status == "failure" or (code and code ~= 100 and (code < 200 or code >= 300)) then
        local effective = code == 997 and 401 or code
        local failure = fail(effective)
        if effective and effective >= 400 and effective <= 599 then failure.status = effective end
        return failure
    end
    if op ~= "read" and op ~= "logout" and type(ocs.data) ~= "table" then return fail("invalid_reply") end
    return {status = status, headers = headers, data = ocs.data}
end

function M.response(ctx, op, result)
    if not ctx.lock then ctx.budget:extend() end
    local ok, response = pcall(decode, ctx, op, result)
    if ok then return response end
    return M.failure(ctx, "out_of_memory", result.status)
end

return M
