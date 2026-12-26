-- Links are for display and local QR encoding. Never fetch a message URL,
-- send credentials to it, or shorten it via a third-party service.
local L = {}

local function destination(text)
    if #text == 0 or #text > 1024 or text:find("[%s%c\\<>\"]") then return end
    if text:find("\226\128[\139-\143\170-\174]") or text:find("\226\129[\166-\169]") then return end
    local lower = text:lower()
    if lower:sub(1, 4) == "www." then text, lower = "https://" .. text, "https://" .. lower end
    if #text > 1024 then return end
    local scheme, host = lower:match("^(https?)://([^/?#]+)")
    if not host or #host > 261 then return end
    local name, port = host:match("^(.+):(%d+)$")
    if port and (#port > 5 or tonumber(port) < 1 or tonumber(port) > 65535) then return end
    name = name or host
    if not name:match("^%[[%x:%.]+%]$") then
        if not name:match("^[%w%.%-]+$") or name:find("%.%.") or name:match("^[.%-]") or name:match("[.%-]$") then return end
    end
    return text, scheme .. "://" .. host
end
L.destination = destination

local matchClose = {[")"] = "(", ["]"] = "[", ["}"] = "{"}
local function strip(raw)
    local counts = {}
    for ch in raw:gmatch("[%(%)%[%]{}]") do counts[ch] = (counts[ch] or 0) + 1 end
    local n = #raw
    while n > 0 do
        local ch = raw:sub(n, n)
        local open = matchClose[ch]
        if open and counts[ch] > (counts[open] or 0) then
            counts[ch] = counts[ch] - 1
        elseif not ch:find("[.,!?:;']") then break end
        n = n - 1
    end
    return raw:sub(1, n)
end

-- Offsets reference the unmodified UTF-8 transcript. Limit detection work
-- and the amount of URL data kept with a very large message.
function L.scan(text, exact)
    if not text:find("://", 1, true) and not text:find("[Ww][Ww][Ww]%.") then return end
    local items, pos = {}, 1
    local lower = text:lower()
    local http, www
    while pos <= #text and #items < 32 do
        if not http or http < pos then http = lower:find("https?://", pos) or #text + 1 end
        if not www or www < pos then www = lower:find("www%.", pos) or #text + 1 end
        local first = math.min(http, www)
        if first > #text then break end
        local last = (text:find("[%s%c<>\"\\]", first) or #text + 1) - 1
        local before = first > 1 and text:sub(first-1, first-1) or ""
        if last - first <= 1032 and not before:find("[%w_@/%%%-]") and text:sub(last+1,last+1) ~= "\\" then
            local raw = text:sub(first, last)
            local visible = exact and exact[raw] and raw or strip(raw)
            local url, origin = destination(visible)
            if url then
                local finish = first + #visible - 1
                local a, b = first, finish
                if before == "(" and text:sub(b+1,b+1) == ")" then a, b = a-1, b+1 end
                if before == "<" and text:sub(b+1,b+1) == ">" then a, b = a-1, b+1 end
                if not text:sub(b+1, last):find("[^%p]") and not text:sub(b+1,last):find("://",1,true) then
                    b = math.max(b, last)
                end
                items[#items + 1] = {first = a, last = b, url = url, origin = origin}
            end
        end
        pos = last + 1
    end
    return #items > 0 and items or nil
end

return L
