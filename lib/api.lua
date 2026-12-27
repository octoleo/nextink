-- Nextcloud Login Flow v2 and Talk OCS requests. No shared network service.
local M = {}
local TALK = "/ocs/v2.php/apps/spreed/api"
local ROOM = TALK .. "/v4/room"
local CHAT = TALK .. "/v1/chat/"
local PUBLIC = { login = true, poll = true }
local USER_AGENT = "Nextink/0.4.2 (Xteink reader)"

local function cloud(ctx,account,op,o)
    -- A client never follows a response URL with its app password. Only
    -- these installation-relative routes can be used by optional apps.
    local id=require("lib.talk").id(o.id)
    local notes="/index.php/apps/notes/api/v1/notes"
    local mail="/ocs/v2.php/apps/mail"
    local method,path,params,body="GET"
    if op=="ncNotes" then path,params=notes,{exclude="content,internalPath,shareTypes",chunkSize=100,chunkCursor=o.cursor}
    elseif op=="ncNote" and id then path=notes.."/"..id
    elseif op=="ncCreate" or op=="ncUpdate" and id and require("lib.caldav").tag(o.tag) then
        path=notes..(op=="ncUpdate" and "/"..id or "")
        method=op=="ncCreate" and "POST" or "PUT"
        body=ctx.json:encode(o.note)
        if not body or #body>65536 then return end
    elseif op=="ncAccounts" then path=mail.."/account/list"
    elseif op=="ncBoxes" and id then path,params=mail.."/ocs/mailboxes",{accountId=id}
    elseif op=="ncInbox" and id then
        path=mail.."/ocs/mailboxes/"..id.."/messages"
        params={limit=15,view="singleton",cursor=o.cursor}
    elseif op=="ncMessage" and id then path=mail.."/message/"..id
    elseif op=="ncReply" and id then
        -- A response to exactly one reviewed address on a configured
        -- Nextcloud account. Do not pass through arbitrary mail fields.
        method,path="POST",mail.."/message/send"
        local reply=o.reply
        if not reply or not reply.to or not reply.from or not reply.subject or
            type(o.text)~="string" or not o.text:find("%S") or #o.text>4096 then return end
        body=ctx.json:encode({accountId=id,fromEmail=reply.from,subject=reply.subject,
            body=o.text,isHtml=false,to={{email=reply.to}},references=reply.reference})
        if not body or #body>65536 then return end
    elseif op=="ncUser" then path="/ocs/v2.php/cloud/user"
    else return end
    local headers={["User-Agent"]=USER_AGENT,["Cache-Control"]="no-store",["Accept-Encoding"]="gzip",
        Accept="application/json",Authorization=account.authorization}
    if path:sub(1,5)=="/ocs/" then
        headers["OCS-APIRequest"]="true"
        params=params or {}
        params.format="json"
    end
    if body then headers["Content-Type"]="application/json" end
    if op=="ncUpdate" then headers["If-Match"]=o.tag end
    local query=params and ctx.url:query(params)
    if params and not query then return end
    local url=account.base..path..(query and "?"..query or "")
    if #url>1024 then return end
    return {method=method,url=url,headers=headers,body=body,timeout_ms=16000}
end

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
    if op:sub(1,2)=="nc" then return cloud(ctx,account,op,o) end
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
        if op=="davDownload" then
            if not r.saved or (status~=200 and status~=206) then return fail("io_error") end
            return {status=status,bytes=r.bytes,headers=headers,saved=true}
        end
        local raw = r.body or ""
        if op~="davFileRead" and raw:sub(1,2) == "\31\139" then raw = ctx.zlib:decompress(raw) end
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
    if op:sub(1,2)=="nc" then
        if #raw>131072 then return fail("limit_exceeded") end
        for _,name in ipairs({"id","databaseId"}) do
            raw=raw:gsub('("'..name..'"%s*:%s*)(%d%d%d%d%d%d%d%d%d%d+)(%s*[,}])','%1"%2"%3')
        end
    end
    local payload = ctx.json:decode(raw)
    if type(payload) ~= "table" then return fail("invalid_reply") end
    if PUBLIC[op] or op=="ncNotes" or op=="ncNote" or op=="ncCreate" or op=="ncUpdate" then
        return {data=payload,status=status,headers=headers}
    end
    local ocs = payload.ocs
    if type(ocs) ~= "table" or type(ocs.meta) ~= "table" then return fail("invalid_reply") end
    local code = tonumber(ocs.meta.statuscode)
    if ocs.meta.status == "failure" or (code and code ~= 100 and (code < 200 or code >= 300)) then
        local effective = code == 997 and 401 or code
        local failure = fail(effective)
        if effective and effective >= 400 and effective <= 599 then failure.status = effective end
        return failure
    end
    if op~="ncReply" and op ~= "read" and op ~= "logout" and type(ocs.data) ~= "table" then return fail("invalid_reply") end
    return {status = status, headers = headers, data = ocs.data}
end

function M.response(ctx, op, result)
    if not ctx.lock then ctx.budget:extend() end
    local ok, response = pcall(decode, ctx, op, result)
    if ok then return response end
    return M.failure(ctx, "out_of_memory", result.status)
end

return M
