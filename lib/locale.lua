-- XTApp resolves the active system language, Traditional Chinese fallback
-- and English. The main app and lock screen have separate Lua sessions.
local L = {}
local messages, resources, json, guide

function L.init(ctx)
    messages, resources, json, guide = ctx.i18n, ctx.package, ctx.json, nil
    local order = ctx.clock:now().date_order
    -- CJK month/day and year order are carried by the translated suffixes.
    local cjk = messages.locale == "zh" or messages.locale == "zh-TW" or messages.locale == "ja"
    L.monthFirst = not cjk and (order == "mdy" or order == "ymd")
    L.yearFirst = not cjk and order == "ymd"
end

-- XTApp limits each TSV to 32 KiB. Keep longer instructions separate
-- and decode just the active language, once, when a screen needs them.
local function loadGuide(locale)
    local raw = resources:read("guide." .. locale .. ".json")
    if raw then return json:decode(raw) end
end

function L.t(key, params)
    if key:sub(1, 5) == "help." then
        if not guide then
            guide = loadGuide(messages.locale) or loadGuide("en") or {}
        end
        return guide[key] or messages:t("ui.na")
    end
    if params then return messages:t(key, params) end
    return messages:t(key)
end

-- All counts shown in Nextink are non-negative integers. In Russian, use
-- the additional two forms for e.g. 2/22 and 5/11/25. French groups 0 and 1.
function L.count(key, n, display)
    local form = (n == 1 or (messages.locale == "fr" and n == 0)) and "one" or "other"
    if messages.locale == "ru" then
        local last, pair = n % 10, n % 100
        if last == 1 and pair ~= 11 then form = "one"
        elseif last >= 2 and last <= 4 and (pair < 12 or pair > 14) then form = "few"
        else form = "many" end
    end
    return messages:t(key .. "." .. form, {n = display or n})
end

return L
