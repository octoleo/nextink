local Icons = require("lib.icons")
local R = {}
local defaults = {
    "👍", "❤️", "😂", "😮", "😢", "🙏", "🎉", "👎",
    "😊", "👏", "🔥", "✅", "😍", "🤔", "👀", "💯",
    "🙌", "🤝", "🤗", "😁", "🚀", "👌", "💪", "😱",
    "🙂", "🤩", "😡", "😴", "🤷", "⭐", "☕", "🎯"
}

local function key(s) return (s:gsub("\239\184\143", "")) end
local function valid(s)
    return type(s) == "string" and #s > 0 and #s <= 64 and not s:find("[%s%c]") and Icons.has(s)
end

-- Talk includes counts on messages and arrays of actors on reaction API
-- responses. Retain only counts and the signed-in user's selections.
function R.parse(map, mine, user)
    if type(map) ~= "table" or not next(map) then return nil end
    local list, own, byKey = {}, {}, {}
    if type(mine) == "table" then
        for _, emoji in ipairs(mine) do if valid(emoji) then own[key(emoji)] = true end end
    end
    for icon, value in pairs(map) do
        if valid(icon) then
            local count, me = 0, own[key(icon)] == true
            if type(value) == "table" then
                count = #value
                for _, actor in ipairs(value) do
                    if type(actor) == "table" and actor.actorType == "users" and actor.actorId == user then
                        me = true
                        break
                    end
                end
            else count = math.tointeger(value) or 0 end
            if count > 0 then
                local item = {icon = icon, count = count, me = me}
                list[#list + 1] = item
                byKey[key(icon)] = item
                if #list >= 32 then break end
            end
        end
    end
    if #list == 0 then return nil end
    table.sort(list, function(a, b)
        if a.me ~= b.me then return a.me end
        if a.count == b.count then return a.icon < b.icon end
        return a.count > b.count
    end)
    local parts = {}
    for i, item in ipairs(list) do
        parts[i] = item.icon .. (item.me and "+" or "-") .. item.count
    end
    return {list = list, byKey = byKey, signature = table.concat(parts, "|")}
end

function R.mine(reactions, icon)
    local item = reactions and reactions.byKey[key(icon)]
    return item and item.me or false
end

-- Talk's room summary omits reactionsSelf. Show counts without implying
-- that any specific person reacted. Keep the preview short on large lists.
function R.summary(map)
    local reactions = R.parse(map)
    if not reactions then return "" end
    local parts = {}
    for i = 1, math.min(2, #reactions.list) do
        local r = reactions.list[i]
        parts[i] = r.icon .. " " .. (r.count > 99 and "99+" or r.count)
    end
    if #reactions.list > 2 then parts[3] = "+" .. (#reactions.list - 2) end
    return table.concat(parts, "  ") .. "  ·  "
end

function R.same(a, b)
    return (a and a.signature) == (b and b.signature)
end

function R.choices(message)
    local list, seen = {}, {}
    local function add(icon)
        local k = key(icon)
        if seen[k] then return end
        local item = message.reactions and message.reactions.byKey[k]
        list[#list + 1] = item or {icon = icon, count = 0, me = false}
        seen[k] = true
    end
    for _, emoji in ipairs(defaults) do add(emoji) end
    if message.reactions then
        for _, item in ipairs(message.reactions.list) do add(item.icon) end
    end
    return list
end

return R
