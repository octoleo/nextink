-- Bounded, display-only records. No chat text or drafts go into ctx.state.
local T = {}
local function obj(v) return type(v) == "table" and v or {} end
local function str(v) return type(v) == "string" and v or "" end

function T.cut(v, limit)
    local s = str(v)
    if #s <= limit then return s end
    return s:sub(1, (utf8.offset(s, 0, limit + 1) or limit + 1) - 1)
end

function T.line(v, limit)
    return (T.cut(v, limit or 180):gsub("[%c%s]+", " "):match("^%s*(.-)%s*$"))
end

function T.id(v)
    if math.type(v) == "integer" and v > 0 then return tostring(v) end
    if type(v) == "string" and #v <= 20 and v:match("^[1-9]%d*$") then return v end
end

function T.after(a, b)
    if not b then return a ~= nil end
    if not a then return false end
    if #a ~= #b then return #a > #b end
    return a > b
end

function T.features(data)
    local talk = obj(obj(obj(data).capabilities).spreed)
    local flags = {}
    for _, flag in ipairs(obj(talk.features)) do
        if type(flag) == "string" then flags[flag] = true end
    end
    if not flags["conversation-v4"] or not flags["chat-v2"] then return nil end
    local maximum = tonumber(obj(obj(talk.config).chat)["max-length"]) or 512
    return {
        discover = flags["listable-rooms"], references = flags["chat-reference-id"],
        permissions = flags["chat-permission"], read = flags["chat-read-marker"],
        maxChars = math.max(1, math.min(512, math.floor(maximum)))
    }
end

local function label(p)
    local name = T.line(p.name, 192)
    if p.type == "user" or p.type == "guest" or p.type == "group" then
        return "@" .. (name ~= "" and name or T.line(p.id))
    elseif p.type == "file" then
        if p["mime-type"] and str(p["mime-type"]):match("^audio/") then return "[Audio]" end
        return "[File] " .. name
    elseif p.type == "call" then
        return "[Call] " .. name
    end
    return name ~= "" and name or "[Item]"
end

local function body(raw, limit)
    if raw.messageType == "comment_deleted" then return "[Message deleted]" end
    local params = obj(raw.messageParameters)
    local budget = limit * 2
    local text = T.cut(raw.message, limit):gsub("\r\n", "\n"):gsub("[%z\1-\8\11-\31]", " ")
    if next(params) then
        text = text:gsub("{([%w_.%-]+)}", function(k)
            if budget <= 0 then return "" end
            local item = params[k]
            if type(item) == "table" then
                local value = label(item)
                budget = budget - #value
                return value
            end
        end)
    end
    if #text > limit or #str(raw.message) > limit then text = T.cut(text, limit) .. "…" end
    if text:find("%S") then return text end
    if raw.messageType == "system" then return "[Conversation update]" end
    return "[Non-text message]"
end

local function expired(t, now)
    return now and t and t > 0 and now >= t
end

function T.room(raw, features, previews, now)
    if type(raw) ~= "table" or type(raw.token) ~= "string" or #raw.token > 128
       or not raw.token:match("^[%w_%-]+$") then return nil end
    local name = T.line(raw.displayName)
    if name == "" then name = T.line(raw.name) end
    if name == "" then name = "Conversation" end
    local permissions = math.tointeger(raw.permissions) or 0
    local readonly = raw.readOnly == true or tonumber(raw.readOnly) == 1
        or (features.permissions and permissions > 0 and permissions & 128 == 0)
    local last = obj(raw.lastMessage)
    local preview
    local expires = tonumber(last.expirationTimestamp)
    if previews and not expired(expires, now) and last.messageType ~= "comment_deleted"
       and type(last.message) == "string" then preview = T.line(body(last, 240)) end
    return {token = raw.token, name = name, group = tonumber(raw.type) ~= 1,
        readonly = readonly, password = raw.hasPassword == true or raw.hasPassword == 1,
        when = math.tointeger(raw.lastActivity) or 0, preview = preview, expires = expires,
        unread = math.max(0, math.tointeger(raw.unreadMessages) or 0)}
end

function T.rooms(data, features, previews, now, exclude)
    local result, seen = {}, {}
    for _, item in ipairs(exclude or {}) do seen[item.token] = true end
    for _, raw in ipairs(data) do
        local room = T.room(raw, features, previews, now)
        if room and not seen[room.token] then
            if #result == 400 then return nil end
            result[#result + 1], seen[room.token] = room, true
        end
    end
    table.sort(result, function(a, b)
        if a.when == b.when then return a.token < b.token end
        return a.when > b.when
    end)
    return result
end

function T.message(raw, user, now)
    if type(raw) ~= "table" then return nil end
    local id = T.id(raw.id)
    local expires = tonumber(raw.expirationTimestamp)
    if not id or expired(expires, now) then return nil end
    local author = T.line(raw.actorDisplayName)
    if raw.actorType == "users" and raw.actorId == user then author = "You"
    elseif author == "" then author = raw.messageType == "system" and "Talk" or "Participant" end
    return {id = id, author = author, text = body(raw, 128000), when = math.tointeger(raw.timestamp) or 0,
        expires = expires, reference = T.cut(raw.referenceId, 128)}
end

function T.messages(data, user, now)
    local items, seen = {}, {}
    for i = 1, math.min(#data, 40) do
        local msg = T.message(data[i], user, now)
        if msg and not seen[msg.id] then
            items[#items + 1], seen[msg.id] = msg, true
        end
    end
    table.sort(items, function(a, b) return T.after(a.id, b.id) end)
    return items
end

-- An echoed POST can also be returned by the next poll. Never let it move
-- the poll cursor past a concurrent message from a different participant.
function T.merge(existing, incoming)
    local out, ids, added = {}, {}, 0
    for _, m in ipairs(existing) do ids[m.id] = m end
    for _, m in ipairs(incoming) do
        if not ids[m.id] then added = added + 1 end
        ids[m.id] = m
    end
    for _, m in pairs(ids) do out[#out + 1] = m end
    table.sort(out, function(a, b) return T.after(a.id, b.id) end)
    local bytes = 0
    for i, m in ipairs(out) do
        bytes = bytes + #m.text
        if i > 20 or bytes > 160000 then
            for j = #out, i, -1 do out[j] = nil end
            return out, added, true
        end
    end
    return out, added, false
end

local days = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"}
local months = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}
function T.stamp(now, when)
    if not when or when <= 0 then return "" end
    local localTime = when + (now.offset_minutes or 0) * 60
    local day = localTime // 86400
    local diff = (now.local_sec or now.epoch_sec or localTime) // 86400 - day
    if diff <= 0 then return string.format("%02d:%02d", (localTime // 3600) % 24, localTime // 60 % 60) end
    if diff < 7 then return days[(day + 4) % 7 + 1] end
    local year = 1970
    local function leap(y) return y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0) end
    while day >= (leap(year) and 366 or 365) do
        day, year = day - (leap(year) and 366 or 365), year + 1
    end
    for m, n in ipairs({31, leap(year) and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}) do
        if day < n then
            return (day + 1) .. " " .. months[m] .. (diff > 365 and (" '" .. year % 100) or "")
        end
        day = day - n
    end
    return ""
end

return T
