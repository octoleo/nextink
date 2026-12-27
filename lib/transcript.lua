local tr = require("lib.locale").t
local Talk = require("lib.talk")
local Icons = require("lib.icons")
local M = {}

local function linkRow(s, m, link, y)
    local p, x, w = s.p, s.x, s.inner
    local id = "url" .. m.id .. "_" .. link.first
    local selected = s:hit(id, x, y, w, p(54))
    s.actions[id] = {message = m, link = link}
    local ink = selected and 0 or 15
    if selected then s:rect(x, y, w, p(54), p(6), true) end
    Icons.symbol(s, "🔗", x + p(2), y + p(13), p(28), selected)
    s:add("text_box", x + p(38), y, w - p(98), p(54), link.url, {
        font = s.f.meta, underline = true, wrap = "none", overflow = "ellipsis",
        valign = "middle", color = ink
    })
    s:rect(x + w - p(51), y + p(9), p(50), p(36), p(7), false, ink)
    s:text("QR", x + w - p(51), y + p(9), p(50), p(36), "small", true, "center", ink)
end

local function paragraph(s, text, y, h)
    local gap, font = s.p(4), s.f.chat
    if Icons.has(text) then
        return Icons.flow(s, text, s.x, y, s.inner, h, "chat", false, 15, gap)
    end
    local _, used, take = font:layout(text, s.inner, h, {wrap = "word", line_gap = gap})
    if not take or take <= 0 then
        s:text(tr("chat.omit"), s.x, y, s.inner, font.line_height, "meta")
        return font.line_height, #text
    end
    s:add("text_box", s.x, y, s.inner, used, text:sub(1, take), {
        font = font, wrap = "word", line_gap = gap, overflow = "clip"
    })
    return used, take
end

local function drawBody(s, m, y, bottom, start)
    local pos, idx = start, 1
    local links = m.links or {}
    while links[idx] and links[idx].first < pos do idx = idx + 1 end
    while pos <= #m.text and y + s.f.chat.line_height <= bottom do
        local span = links[idx]
        if span and span.first == pos then
            if y + s.p(54) > bottom then break end
            linkRow(s, m, span, y)
            y, pos, idx = y + s.p(54), span.last + 1, idx + 1
            if m.text:sub(pos, pos) == "\n" then pos = pos + 1 end
        else
            local stop = span and span.first - 1 or #m.text
            local part = Talk.cut(m.text:sub(pos, math.min(stop, pos + 8195)), 8188)
            if not part:find("%S") and span then
                pos = span.first
            else
                local height, take = paragraph(s, part, y, bottom - y)
                if not take or take <= 0 then break end
                y, pos = y + height, pos + take
                if take < #part then break end
            end
        end
    end
    return y, pos
end

local function receipt(s, x, y, read)
    local p = s.p
    for i = 0, read and 1 or 0 do
        local xx = x + p(10 * i)
        s:add("polyline", {xx,y, xx + p(6),y+p(6), xx + p(18),y-p(8)}, {line_width=p(3)})
    end
end

-- Keep a stable footer for every reactable message. The first reaction
-- shares the button row instead of making the message spill onto a new
-- page. A long message gets the same footer on each continuation.
local function reactionBar(s, a, m, y, canReact, height)
    local p, x, w = s.p, s.x, s.inner
    local pending = a.reaction and a.reaction.id == m.id and a.reaction
    local list = m.reactions and m.reactions.list or {}
    if canReact then
        w = w - p(98)
        if #list > 0 then
            local id = "counts" .. m.id
            s.actions[id] = {message = m}
            if s:hit(id, x, y, w, height) then s:rect(x, y, w, height, p(9)) end
        end
        local id = "react" .. m.id
        s.actions[id] = {message = m}
        if a.reaction and a.reaction.active then
            if pending then s:text(tr("ui.pending"), x + w, y, p(98), height, "small", false, "right") end
        else
            s:button(id, tr("chat.react"), x + w + p(6), y, p(92), height, false, "small")
        end
    end
    if pending then
        Icons.symbol(s, pending.icon, x, y + p(7), p(30), false)
        s:text(pending.status, x + p(36), y, p(148), height, "small", true)
        x, w = x + p(187), w - p(187)
    end
    local width = p(76)
    local count = #list
    if count * width > w then count = math.max(0, (w - p(41)) // width) end
    for i = 1, count do
        local r = list[i]
        s:rect(x + p(2), y + p(3), width - p(6), p(38), p(12), r.me)
        Icons.symbol(s, r.icon, x + p(7), y + p(8), p(28), r.me)
        s:text(r.count > 99 and "99+" or tostring(r.count), x+p(35), y, width-p(39),
            height, "small", true, "center", r.me and 0 or 15)
        x = x + width
    end
    if #list > count then s:text("+" .. (#list-count), x, y, p(41), height, "small", true) end
end

function M.draw(s, a)
    local p, x, w = s.p, s.x, s.inner
    local y, bottom = p(150), s.h - p(163)
    local height = math.max(44, p(44))
    local i, start = a.pos.row, a.pos.byte
    s.actions = {}
    while i <= #a.messages do
        local m = a.messages[i]
        local canReact = a.room.canReact and m.reactable
        local headHeight = p(38)
        local reserve = (canReact or m.reactions) and (height + p(5)) or 0
        if bottom - y - headHeight - reserve < s.f.chat.line_height then break end
        -- Roll back a partial *second* message instead of splitting it just
        -- above the page controls. Long first messages continue by byte.
        local ops, hits, active = #s.ops, #s.hits, s.active
        local author = m.author .. (start > 1 and "  " .. tr("chat.tail") or "")
        local stampX = x + w - p(112)
        local status
        if start == 1 and m.reactable then
            if m.mine then
                status = a.features.readStatus and not Talk.after(m.id, a.room.common) and "chat.read" or "chat.sent"
            elseif a.features.read and Talk.after(m.id, a.room.lastRead)
                and (a.room.lastRead or a.room.unread > 0) then
                status = "chat.unseen"
            end
        end
        s:text(author, x, y, stampX - x - p(status and 110 or 6), headHeight, "meta", true)
        if status == "chat.unseen" then
            s:rect(stampX-p(99), y+p(2), p(92), p(34), p(8), true)
            s:text(tr(status), stampX-p(99), y, p(92), headHeight, "small", true, "center", 0)
        elseif status then
            receipt(s, x + p(60), y + headHeight // 2, status == "chat.read")
            s:text(tr(status), x+p(95), y, p(145), headHeight, "small")
        end
        s:text(Talk.stamp(s.now, m.when), stampX, y, p(108), headHeight, "small", false, "right")
        local used, after = drawBody(s, m, y + headHeight, bottom - reserve, start)
        if after == start or (after <= #m.text and i > a.pos.row) then
            for k = #s.ops, ops + 1, -1 do s.ops[k] = nil end
            for k = #s.hits, hits + 1, -1 do
                s.actions[s.hits[k].id], s.hits[k] = nil, nil
            end
            s.active = active
            break
        end
        if i == 1 and start == 1 then s.topId = m.id end
        y = used + p(5)
        if reserve > 0 then
            reactionBar(s, a, m, y, canReact, height)
            y = y + height
        end
        if after <= #m.text then start = after break end
        i, start = i + 1, 1
        y = y + p(9)
        if i <= #a.messages and y < bottom then s:rule(y) end
        y = y + p(6)
    end
    if i <= #a.messages then s.more = {row = i, byte = start} end
end

return M
