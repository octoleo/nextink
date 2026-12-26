-- Bounded, display-only records. No chat text or drafts go into ctx.state.
local Links = require("lib.links")
local Reactions = require("lib.reactions")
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
        reactions = flags.reactions, reactPermission = flags["react-permission"],
        readStatus = flags["chat-read-status"] and tonumber(obj(obj(talk.config).chat)["read-privacy"]) == 0,
        maxChars = math.max(1, math.min(512, math.floor(maximum)))
    }
end

local mediaTypes = {
    ["voice-message"] = "Audio", ["record-audio"] = "Audio", ["record-video"] = "Video",
    audio = "Audio", video = "Video", image = "Image", voice = "Audio"
}
local extensions = {}
for kind, list in pairs({
    Audio = "mp3 m4a wav ogg oga opus flac amr aac wma aiff mka",
    Video = "mp4 m4v webm avi mov mkv mpg mpeg flv ogv 3gp wmv",
    Image = "jpg jpeg png gif bmp webp tiff heic avif svg"
}) do
    for ext in list:gmatch("%w+") do extensions[ext] = kind end
end

local function attachment(p, raw)
    local kind = mediaTypes[raw.messageType] or mediaTypes[p.type]
    local mime = str(p.mimetype or p["mime-type"] or p.mimeType or p.mime):lower()
    kind = kind or mediaTypes[mime:match("^(%a+)/")]
    if kind then return kind end
    if p.type ~= "file" then return end
    local name = str(p.name or p.path):lower()
    return extensions[name:match("%.([%w]+)$")] or "File"
end

local function body(raw, limit, preview)
    if raw.messageType == "comment_deleted" then return "[Message deleted]" end
    local params, exact, used = obj(raw.messageParameters), {}, {}
    local budget, kind = limit * 2, nil
    local function label(p)
        local name = T.line(p.name or p.title, 192)
        if p.type == "user" or p.type == "guest" or p.type == "group" or p.type == "federated-user" then
            return "@" .. (name ~= "" and name or T.line(p.id))
        end
        local tag = attachment(p, raw)
        if tag then
            kind = tag
            name = "[" .. tag .. "]" .. (name ~= "" and (" " .. name) or "")
        elseif p.type == "call" then
            name = "[Call] " .. name
        end
        local link = str(p.link or p.url or p.href)
        if link == "" and (p.type == "link" or p.type == "url" or p.type == "website") then link = str(p.id) end
        if Links.destination(link) and not name:find(link, 1, true) then
            exact[link] = true
            if not preview or name == "" then
                name = name == "" and link or name .. "\n" .. link
            end
        end
        return name ~= "" and name or "[Item]"
    end
    local text = T.cut(raw.message, limit):gsub("\r\n", "\n"):gsub("[%z\1-\8\11-\31]", " ")
    if next(params) then
        text = text:gsub("{([%w_.%-]+)}", function(k)
            if budget <= 0 then return "" end
            local item = params[k]
            if type(item) == "table" then
                used[k] = true
                local value = label(item)
                budget = budget - #value
                return value
            end
        end)
        -- Talk can replace the whole {file} placeholder with its caption.
        for _, field in ipairs({"file", "object"}) do
            local p = params[field]
            if not used[field] and type(p) == "table" then
                local value = label(p)
                if value ~= text then text = value .. (text ~= "" and "\n" .. text or "") end
            end
        end
    end
    if not kind and mediaTypes[raw.messageType] then
        kind = mediaTypes[raw.messageType]
        text = "[" .. kind .. "]" .. (text:find("%S") and " " .. text or "")
    end
    local truncated = #text > limit or #str(raw.message) > limit
    if truncated then text = T.cut(text, limit) .. "…" end
    if not text:find("%S") then
        return raw.messageType == "system" and "[Conversation update]" or "[Non-text message]"
    end
    -- Never present a shortened URL as a scannable destination.
    local links
    if not preview then
        links = Links.scan(text, exact)
        if links and truncated and links[#links].last >= #text - 3 then links[#links] = nil end
    end
    return text, links, kind
end

local function expired(t, now)
    return now and t and t > 0 and now >= t
end

function T.configure(room, features)
    local permissions = room.permissions
    room.readonly = room.locked or (features.permissions and permissions > 0 and permissions & 128 == 0)
    room.canReact = features.reactions and not room.locked and (features.reactPermission
        and (permissions & 256 ~= 0) or not features.reactPermission and not room.readonly)
    if not features.pending then
        room.common = features.readStatus and room.common or nil
    end
    return room
end

function T.room(raw, features, previews, now)
    if type(raw) ~= "table" or type(raw.token) ~= "string" or #raw.token > 128
       or not raw.token:match("^[%w_%-]+$") then return nil end
    local name = T.line(raw.displayName)
    if name == "" then name = T.line(raw.name) end
    if name == "" then name = "Conversation" end
    local last = obj(raw.lastMessage)
    local preview
    local expires = tonumber(last.expirationTimestamp)
    if previews and not expired(expires, now) and last.messageType ~= "comment_deleted"
       and type(last.message) == "string" then
        preview = Reactions.summary(last.reactions) .. T.line((body(last, 240, true)))
    end
    local kind = tonumber(raw.type)
    local badge = kind == 1 and 0 or kind == 6 and 2 or kind == 3 and 3 or 1
    return T.configure({token = raw.token, name = name, group = kind ~= 1, badge = badge,
        locked = raw.readOnly == true or tonumber(raw.readOnly) == 1,
        permissions = math.tointeger(raw.permissions) or 0,
        accountId = raw.actorType == "users" and type(raw.actorId) == "string"
            and raw.actorId ~= "" and #raw.actorId <= 512 and raw.actorId or nil,
        password = raw.hasPassword == true or raw.hasPassword == 1,
        when = math.tointeger(raw.lastActivity) or 0, preview = preview, expires = expires,
        lastRead = T.id(raw.lastReadMessage), lastId = T.id(last.id),
        common = T.id(raw.lastCommonReadMessage),
        unread = math.max(0, math.tointeger(raw.unreadMessages) or 0)}, features)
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
    local text, links, media = body(raw, 128000)
    local deleted = raw.messageType == "comment_deleted"
    return {id = id, author = author, mine = raw.actorType == "users" and raw.actorId == user,
        text = text, links = links, media = media, when = math.tointeger(raw.timestamp) or 0,
        reactable = not deleted and raw.messageType ~= "system" and raw.messageType ~= "command",
        reactions = not deleted and Reactions.parse(raw.reactions, raw.reactionsSelf, user) or nil,
        reactionData = deleted or type(raw.reactions) == "table",
        expires = expires, reference = T.cut(raw.referenceId, 128)}
end

local events = {reaction = true, reaction_deleted = true, reaction_revoked = true}

function T.messages(data, user, now)
    local items, seen = {size = math.min(#data, 40)}, {}
    for i = 1, items.size do
        local raw = obj(data[i])
        local id = T.id(raw.id)
        if id and not seen[id] then
            seen[id] = true
            if T.after(id, items.high) then items.high = id end
            if not items.low or T.after(items.low, id) then items.low = id end
            if events[raw.systemMessage] or events[raw.messageType] then
                local parent = obj(raw.parent)
                local target = T.id(parent.id)
                if target and not parent.deleted then
                    -- A partial event has no counts. Fetch the original
                    -- instead of treating omitted counts as an empty map.
                    if type(parent.reactions) == "table" then
                        items.changes = items.changes or {}
                        items.changes[target] = Reactions.parse(parent.reactions, parent.reactionsSelf, user) or false
                    else
                        items.lookup = target
                    end
                end
            else
                local msg = T.message(raw, user, now)
                if msg then items[#items + 1] = msg end
            end
        end
    end
    table.sort(items, function(a, b) return T.after(a.id, b.id) end)
    return items
end

function T.applyReactions(messages, changes)
    if not changes then return false end
    local changed = false
    for _, m in ipairs(messages) do
        if changes[m.id] ~= nil and not Reactions.same(m.reactions, changes[m.id] or nil) then
            m.reactions, changed = changes[m.id] or nil, true
        end
    end
    return changed
end

-- An echoed POST can also be returned by the next poll. Never let it move
-- the poll cursor past a concurrent message from a different participant.
function T.merge(existing, incoming)
    local out, ids, added, edited = {}, {}, 0, false
    for _, m in ipairs(existing) do ids[m.id] = m end
    for _, m in ipairs(incoming) do
        local old = ids[m.id]
        if old and not m.reactionData then m.reactions = old.reactions end
        if not old then added = added + 1
        elseif old.text ~= m.text or old.author ~= m.author or old.expires ~= m.expires
            or not Reactions.same(old.reactions, m.reactions) then edited = true end
        ids[m.id] = m
    end
    for _, m in pairs(ids) do out[#out + 1] = m end
    table.sort(out, function(a, b) return T.after(a.id, b.id) end)
    local bytes = 0
    for i, m in ipairs(out) do
        bytes = bytes + #m.text
        if i > 20 or bytes > 160000 then
            for j = #out, i, -1 do out[j] = nil end
            return out, added, true, edited
        end
    end
    return out, added, false, edited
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
