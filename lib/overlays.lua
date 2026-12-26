local Icons = require("lib.icons")
local Talk = require("lib.talk")
local M = {}

local function controls(s, page, pages, forward)
    local x, p, w = s.x, s.p, s.inner
    local y = s.h - p(153)
    if page > 1 then s:button("prev", "Previous", x, y, p(138), p(51), false, "small") end
    if forward then s:button("next", "Next", x+w-p(138), y, p(138), p(51), false, "small") end
    if forward or page > 1 then
        s:center(pages and page .. " / " .. pages or "Page " .. page, y, p(51), "small")
    end
    s:button("closeEdit", "Back to chat", x, s.h - p(82), w, p(64), true)
end

function M.link(s, box)
    local x, p, w = s.x, s.p, s.inner
    s:header("Open on phone", nil, true)
    s:center(box.origin, p(84), p(56), "meta", true)
    if box.qr then
        s:add("qr", box.qr, s.mid - box.qr.width // 2, p(144) + (p(400)-box.qr.height) // 2)
    else
        s:center("The QR code could not be created.", p(233), p(100), "body", true)
    end
    local text = box.url:sub(box.offsets[box.page])
    local _, _, take = s.f.small:layout(text, w, p(88), {wrap = "char", line_gap = p(3)})
    take = take and take > 0 and take or #text
    s:add("text_box", x, p(549), w, p(88), text:sub(1,take),
        {font = s.f.small, wrap = "char", align = "center", line_gap = p(3)})
    if take < #text then box.offsets[box.page+1] = box.offsets[box.page] + take end
    controls(s, box.page, nil, take < #text)
end

function M.picker(s, box)
    local x, p, w = s.x, s.p, s.inner
    s:header("Reactions", nil, true)
    s:text(box.message.author, x, p(85), w, p(35), "meta", true)
    s:text(Talk.line(box.message.text, 400), x, p(122), w, p(67), "meta", false, nil, nil, true)
    local status = box.saving and "Saving reaction…" or box.checking and "Checking reaction…"
    if status then
        s:center(status, p(300), p(90), "chat", true)
        if box.checking then controls(s, 1, 1, false) end
        return
    end
    local cw, gap = (w - p(30)) // 4, p(10)
    for slot = 0, 15 do
        local index = (box.page-1) * 16 + slot + 1
        local item = box.choices[index]
        if not item then break end
        local xx = x + (slot % 4) * (cw + gap)
        local yy = p(199) + (slot // 4) * p(91)
        local focus = s:hit("pick" .. index, xx, yy, cw, p(81))
        s:rect(xx, yy, cw, p(81), p(12), item.me, 15, focus and p(4) or p(2))
        if focus then s:rect(xx+p(5), yy+p(5), cw-p(10), p(71), p(8), false, item.me and 0 or 15) end
        local size = p(42)
        Icons.symbol(s, item.icon, xx + (cw - size) // 2, yy + (item.count > 0 and p(7) or p(19)), size, item.me)
        if item.count > 0 then
            s:text(tostring(item.count), xx, yy + p(49), cw, p(28), "small", true, "center", item.me and 0 or 15)
        end
    end
    s:center(box.error or "Choose an emoji. Select a black tile to remove your reaction.",
        p(563), p(77), "small", box.error ~= nil)
    local pages = (#box.choices + 15) // 16
    controls(s, box.page, pages, box.page < pages)
end

return M
