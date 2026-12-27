-- Construct a small, immutable display list outside on_draw. Hit targets use
-- exactly the same rectangles as the drawn controls.
local tr = require("lib.locale").t
local Icons = require("lib.icons")
local C = {}
C.__index = C

function C.fonts(ctx)
    ctx.budget:extend()
    local scale = math.min(ctx.screen.width * 100 // 480, ctx.screen.height * 100 // 800)
    local f = {}
    for name, size in pairs({compact = 17, small = 20, meta = 22, body = 25, chat = 27, title = 33, brand = 50}) do
        f[name] = ctx.fonts:size((size * scale + 50) // 100)
    end
    return f
end

function C.new(ctx, a)
    local w, h = ctx.screen.width, ctx.screen.height
    local scale = math.min(w * 100 // 480, h * 100 // 800)
    local function p(n) return (n * scale + 50) // 100 end
    local margin = p(24)
    local inset = ctx.screen.occlusion
    local left = margin + inset.left
    return setmetatable({
        w = w, h = h - inset.bottom, top = inset.top, p = p, x = left,
        inner = w - left - margin - inset.right, mid = w // 2,
        fitLabels = ctx.i18n.locale ~= "en", f = a.fonts, now = ctx.clock:now(), ops = {}, hits = {}, focus = a.focus,
        focused = a.keys, pointer = ctx.input.pointer, keyboard = ctx.input.keyboard_h,
        icon = a.icon, logo = a.logo, images = a.images, resources = ctx.package
    }, C)
end

function C:add(...)
    self.ops[#self.ops + 1] = {...}
end

function C:rect(x, y, w, h, radius, fill, color, thick)
    self:add("rect", x, y, w, h, {radius = radius or 0, fill = fill or false,
        color = color or 15, line_width = thick or self.p(2)})
end

function C:line(x, y, x2, y2, thick, color)
    self:add("line", x, y, x2, y2, {line_width = thick or 1, color = color or 15})
end

function C:rule(y, thick)
    self:line(self.x, y, self.x + self.inner - 1, y, thick)
end

-- Fit translated controls during layout, before on_draw. Use only sizes
-- already opened for this screen. Long user content keeps its reading size.
local smaller = {brand="title", title="chat", chat="body", body="meta", meta="small", small="compact"}
local function fit(s, name, text, w, h, bold, multiline)
    local f = s.f[name]
    if not s.fitLabels or #text > 512 or #text * f.line_height < w then return f end
    local opts = {bold = bold or false, wrap = "word", line_gap = s.p(3)}
    while smaller[name] and s.f[smaller[name]] do
        if multiline then
            local _, _, bytes = f:layout(text, w, h, opts)
            if not bytes or bytes >= #text then break end
        else
            local width = f:measure(text, {bold = opts.bold})
            if not width or width <= w then break end
        end
        name = smaller[name]
        f = s.f[name]
    end
    return f
end

function C:text(text, x, y, w, h, font, bold, align, color, multiline)
    if not text or text == "" or h < 1 or w < 1 then return end
    if (not align or align == "left") and Icons.has(text) then
        return Icons.flow(self, text, x, y, w, h, font or "body", bold or false, color or 15, self.p(3), not multiline)
    end
    self:add("text_box", x, y, w, h, text, {
        font = fit(self, font or "body", text, w, h, bold, multiline), bold = bold or false, color = color or 15,
        align = align or "left", valign = "middle", wrap = multiline and "word" or "none",
        overflow = "ellipsis", line_gap = self.p(3)
    })
end

function C:center(text, y, h, font, bold)
    self:text(text, self.x, y, self.inner, h, font, bold, "center", 15, true)
end

function C:hit(id, x, y, w, h)
    local target = {id = id, x = x, y = y, w = w, h = h}
    self.hits[#self.hits + 1] = target
    if self.focus == id then self.active = #self.hits end
    return self.focused and self.focus == id
end

function C:button(id, text, x, y, w, h, primary, font)
    local focused = self:hit(id, x, y, w, h)
    local p = self.p
    local fill = primary or focused
    self:rect(x, y, w, h, p(10), fill)
    if primary and focused then
        self:rect(x + p(5), y + p(5), w - p(10), h - p(10), p(6), false, 0, 2)
    end
    self:text(text, x + p(6), y, w - p(12), h, font or "body", true, "center", fill and 0 or 15)
end

function C:check(id, text, y, checked)
    local x, p = self.x, self.p
    local focused = self:hit(id, x, y, self.inner, p(58))
    if focused then self:rect(x - p(7), y, self.inner + p(14), p(58), p(7)) end
    self:rect(x, y + p(15), p(28), p(28), p(4), checked)
    if checked then
        self:add("polyline", {x + p(6), y + p(28), x + p(12), y + p(35), x + p(22), y + p(22)},
            {line_width = p(3), color = 0})
    end
    self:text(text, x + p(43), y, self.inner - p(43), p(58), "meta", true)
end

function C:header(text, action, back, detail)
    local p, x, y, w = self.p, self.x, self.top, self.inner
    local offset = 0
    if back then
        if self:hit("back", x - p(10), y + p(8), p(52), p(59)) then
            self:rect(x - p(9), y + p(8), p(50), p(59), p(8))
        end
        self:add("polyline", {x + p(20), y + p(23), x + p(6), y + p(37), x + p(20), y + p(51)},
            {line_width = p(4)})
        offset = p(44)
    elseif self.icon then
        self:add("image", self.icon, x - p(5), y + p(10), {w = p(54), h = p(54)})
        offset = p(59)
    end
    self:text(text, x + offset, y, w - offset - (action and p(61) or detail and p(106) or 0), p(75), "title", true)
    if action then
        local mx = x + w - p(47)
        local selected = self:hit(action, mx - p(7), y + p(7), p(63), p(60))
        if selected then self:rect(mx - p(7), y + p(7), p(63), p(60), p(8), true) end
        for i = 0, 2 do
            local yy = y + p(26 + 11 * i)
            self:line(mx + p(7), yy, mx + p(44), yy, p(4), selected and 0 or 15)
        end
    elseif detail then
        self:text(detail, x+w-p(98), y, p(98), p(75), "small", false, "right")
    end
    self:rule(y + p(76), p(3))
end

function C:find(x, y)
    for _, b in ipairs(self.hits) do
        if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then return b.id end
    end
end

function C:draw(ctx, g)
    g:clear(0)
    for _, op in ipairs(self.ops) do
        if op[1] == "qr" then
            g:image(op[2], op[3], op[4], {invert = ctx.device:display().dark})
        elseif op[1] == "text_box" then
            local _, err = g:text_box(table.unpack(op, 2))
            if err then
                -- The host rejects right-to-left strings on current firmware.
                g:text_box(op[2], op[3], op[4], op[5], tr("ui.unsupported"), op[7])
            end
        else
            g[op[1]](g, table.unpack(op, 2))
        end
    end
end

return C
