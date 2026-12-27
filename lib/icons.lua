-- 1-bit Noto Emoji cells. Font installation, color and image_decode are
-- unnecessary. A cluster consumes one cell even with a modifier or joiner.
local tr = require("lib.locale").t
local map = require("lib.emoji_map")
local I = {}
-- Defer decoding the four large sheets until a visible symbol needs one.
-- Each key resolves once per session. The host can evict unused images.
function I.load(ctx)
    return {avatars = ctx.package:image("avatars")}
end

local function cell(s, key, index, side, columns, x, y, size, inverse)
    local image = s.images[key]
    if image == nil then
        image = s.resources:image(key)
        if image then s.images[key] = image end
    end
    if not image then return false end
    s:add("image", image, x, y, {w = size, h = size, invert = inverse == true,
        src = {x = (index % columns) * side, y = (index // columns) * side, w = side, h = side}})
    return true
end

function I.avatar(s, room, x, y, size, inverse)
    return cell(s, "avatars", room.badge, 48, 4, x, y, size, inverse)
end

local function isRegion(cp)
    return cp >= 0x1f1e6 and cp <= 0x1f1ff
end

local function modifier(cp)
    return cp == 0xfe0f or cp == 0xfe0e or (cp >= 0x1f3fb and cp <= 0x1f3ff)
        or (cp >= 0xe0020 and cp <= 0xe007f)
end

local function special(cp)
    return map[cp] ~= nil or (cp >= 0x1f000 and cp <= 0x1faff)
        or modifier(cp) or cp == 0x200d or cp == 0x20e3
end

local function nextIcon(text, pos)
    local i = text:find("[\226\227\239\240\243]", pos)
    while i do
        local cp = utf8.codepoint(text, i)
        if special(cp) then return i, cp end
        i = text:find("[\226\227\239\240\243]", i + 1)
    end
end

function I.has(text)
    return nextIcon(text, 1) ~= nil
end

local function cluster(text, i, cp)
    local code, j = map[cp], utf8.offset(text, 2, i)
    local label
    if isRegion(cp) then
        label = string.char(cp - 0x1f1e6 + 65)
        if j <= #text and isRegion(utf8.codepoint(text, j)) then
            label = label .. string.char(utf8.codepoint(text, j) - 0x1f1e6 + 65)
            j = j + 4
        end
        label = "[" .. label .. "]"
    elseif modifier(cp) or cp == 0x200d or cp == 0x20e3 then
        label = ""
    end
    while j <= #text do
        local c = utf8.codepoint(text, j)
        if modifier(c) then
            j = utf8.offset(text, 2, j)
        elseif c == 0x200d then
            j = j + 3
            if j <= #text and special(utf8.codepoint(text, j)) then
                j = utf8.offset(text, 2, j)
            else break end
        else break end
    end
    return code, label or tr("chat.icon"), j
end

local function draw(s, index, x, y, size, inverse)
    if index == nil then return false end
    local mini = size <= s.p(23)
    return cell(s, (mini and "mini" or "emoji") .. (1 + index // 1024),
        index % 1024, mini and 22 or 28, 32, x, y, size, inverse)
end

function I.symbol(s, text, x, y, size, inverse)
    local index, label = cluster(text, 1, utf8.codepoint(text, 1))
    if not draw(s, index, x, y, size, inverse) then
        s:text(label == tr("chat.icon") and "?" or label, x, y, size, size, "small", true, "center", inverse and 0 or 15)
    end
end

-- Layout mixed text and graphics with the reader's real font metrics.
-- Return the original UTF-8 byte count, so page turns never split a glyph.
function I.flow(s, text, x, y, w, h, font, bold, ink, gap, single)
    local f, p = s.f[font], s.p
    local size = math.min(f.line_height, font == "chat" and p(28) or p(22))
    local line = f.line_height
    local step = line + gap
    local lines = single and 1 or math.max(0, (h + gap) // step)
    if single then y = y + (h - line) // 2 end
    local row, i, dx, used = 1, 1, 0, 0
    local iconAt, cp = nextIcon(text, 1)
    while i <= #text and row <= lines do
        local yy, width = y + (row - 1) * step, w - dx
        local wrap = false
        if i == iconAt then
            local index, label, j = cluster(text, i, cp)
            local iw = index and size + p(2) or f:measure(label) or size
            if iw > width and dx > 0 then
                wrap = true
            else
                if not draw(s, index, x + dx, yy + (line - size) // 2, size, ink == 0) and label ~= "" then
                    s:add("text_box", x + dx, yy, math.max(1, width), line, label,
                        {font = f, color = ink, wrap = "none", overflow = "clip"})
                end
                dx, i, used = dx + iw, j, row
                iconAt, cp = nextIcon(text, i)
            end
        elseif text:byte(i) == 10 then
            i, wrap, used = i + 1, true, row
        elseif width <= 0 then
            wrap = true
        else
            local last = (iconAt or #text + 1) - 1
            local nl = text:find("\n", i, true)
            if nl and nl <= last then last = nl - 1 end
            local run = text:sub(i, last)
            local span = f:measure(run, {bold = bold})
            local fallback = not span
            if fallback then run, span = tr("ui.unsupported"), width end
            local n = #run
            if span > width then
                local _, _, take = f:layout(run, width, line, {wrap = "word", bold = bold})
                n = take or 0
                wrap = true
                if n == 0 and dx == 0 then n = utf8.offset(run, 2) - 1 end
            end
            if n > 0 then
                s:add("text_box", x + dx, yy, width, line, single and run or run:sub(1, n),
                    {font = f, bold = bold, color = ink, wrap = "none", overflow = single and "ellipsis" or "clip"})
                dx, i, used = dx + span, fallback and last + 1 or i + n, row
            end
        end
        if wrap then row, dx = row + 1, 0 end
    end
    return math.max(0, used * step - gap), i - 1
end

return I
