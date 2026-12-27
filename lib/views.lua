local Canvas = require("lib.canvas")
local Talk = require("lib.talk")
local Icons = require("lib.icons")
local Transcript = require("lib.transcript")
local Overlays = require("lib.overlays")
local V = {}
local pages = {}

local function domainPrompt(s, y)
    local p = s.p
    s:text("Enter your Nextcloud domain", s.x, y, s.inner, p(36), "body", true)
    s:text("HTTPS is added automatically.", s.x, y + p(36), s.inner, p(30), "small")
end

local function editor(s, a)
    local p, x, w = s.p, s.x, s.inner
    local address = a.edit == "address"
    local bottom = s.h - s.keyboard
    local fieldHeight = address and p(76) or p(111)
    local fieldY = bottom - p(106) - fieldHeight
    s:header(address and "Nextcloud address" or a.room.name, nil, true)
    if address then
        domainPrompt(s, p(96))
        s:text("Example   cloud.example.com/nextcloud", x, p(175), w, p(60), "small", false, nil, nil, true)
    else
        local top = a.messages[1]
        if top then
            s:text(top.author, x, p(87), w, p(39), "meta", true)
            s:text(Talk.cut(top.text, 512), x, p(128), w,
                fieldY - p(150), "meta", false, nil, nil, true)
        else
            s:text("Write a message", x, p(109), w, p(50), "body", true)
        end
    end
    s:rect(x, fieldY, w, fieldHeight, p(9))
    s.editor = {x = x + p(12), y = fieldY + p(9), w = w - p(24), h = fieldHeight - p(18)}
    local half = (w - p(14)) // 2
    s:button("closeEdit", address and "Cancel" or "Keep draft", x, bottom - p(87), half, p(66), false, "meta")
    s:button("finishEdit", address and "Show QR" or "Send", x + w - half, bottom - p(87), half, p(66), true)
end

function pages.setup(s, a)
    local p, x, w, h = s.p, s.x, s.inner, s.h
    if a.logo then s:add("image", a.logo, s.mid - p(75), p(17), {w = p(150), h = p(150)}) end
    s:center("Nextink", p(163), p(68), "brand", true)
    s:center("Connect your Xteink to Nextcloud", p(232), p(44), "meta")
    local y = h - p(481)
    domainPrompt(s, y - p(30))
    local selected = s:hit("address", x, y + p(48), w, p(72))
    s:rect(x, y + p(48), w, p(72), p(9), selected)
    local ink = selected and 0 or 15
    s:text(a.address ~= "" and a.address or "cloud.example.com", x + p(17), y + p(48),
        w - p(74), p(72), "body", false, nil, ink)
    local px, py = x + w - p(45), y + p(87)
    s:line(px + p(4), py + p(4), px + p(21), py - p(13), p(7), ink)
    s:line(px, py + p(12), px + p(26), py + p(12), p(2), ink)
    s:check("remember", "Stay signed in on this reader", y + p(139), a.remember)
    s:text(a.remember and "This saves access to your Nextcloud account." or "Sign in again after locking or exiting.",
        x + p(43), y + p(198), w - p(43), p(58), "small", false, nil, nil, true)
    s:button("connect", "Show QR code", x, h - p(198), w, p(72), true)
    s:center(a.notice or "Scan with your phone and approve in your browser. Your password stays off the reader.",
        h - p(112), p(98), "small", a.notice ~= nil)
end

function pages.pair(s, a)
    local p, h = s.p, s.h
    s:header("Nextink")
    s:center("Scan with your phone", p(95), p(53), "title", true)
    s:center(a.account.base:sub(9), p(151), p(54), "meta")
    if a.qr then
        s:add("qr", a.qr, s.mid - a.qr.width // 2, p(210) + (p(352) - a.qr.height) // 2)
    end
    s:center(a.notice or "Sign in to Nextcloud in your browser and approve Nextink.", h - p(226), p(85), "body", false)
    s:center("Waiting for approval  ·  " .. a.minutes .. " min left", h - p(139), p(42), "small", true)
    local half = (s.inner - p(14)) // 2
    s:button("back", "Cancel", s.x, h - p(83), half, p(62))
    s:button("newCode", "New code", s.x + s.inner - half, h - p(83), half, p(62))
end

function pages.wait(s, a)
    local p = s.p
    s:header("Nextink")
    if a.logo then s:add("image", a.logo, s.mid - p(75), p(177), {w = p(150), h = p(150)}) end
    s:center(a.reconnecting or a.title, p(350), p(84), "title", true)
    s:center(a.notice or "", p(437), p(120), "meta")
    if a.cancel or a.reconnecting then
        s:button("back", a.cancel and "Cancel" or "Exit Nextink", s.x, s.h - p(103), s.inner, p(68))
    end
end

function pages.confirm(s, a)
    local p, y, w = s.p, s.p(153), s.inner
    local dialog = a.dialog
    s:header("Nextink")
    s:center(dialog.title, y, p(100), "title", true)
    s:center(dialog.message, y + p(109), p(214), "body")
    if dialog.accept then
        s:button("accept", dialog.accept, s.x, s.h - p(201), w, p(70), true)
    end
    s:button("back", dialog.cancel or "Cancel", s.x, s.h - p(108), w, p(68))
end

function pages.account(s, a)
    local p, x, w = s.p, s.x, s.inner
    s:header("Account", nil, true)
    s:text(Talk.line(a.account.name), x, p(97), w, p(55), "chat", true)
    s:text(a.account.base:sub(9), x, p(153), w, p(63), "meta", false, nil, nil, true)
    s:rule(p(234))
    s:check("saveLogin", "Stay signed in", p(246), a.remember)
    s:text(a.remember and (a.guard and "App lock is on. Choose preview privacy in Widgets and sleep." or
        "Anyone with the reader can open this account.") or "Locking or exiting ends this local session.",
        x, p(305), w, p(58), "small", false, nil, nil, true)
    s:check("previews", "Show message previews", p(378), a.previews)
    s:rule(p(456))
    local half=(w-p(14))//2
    s:button("guard","App lock",x,p(482),half,p(64),false,"meta")
    s:button("calendar","Calendar",x+w-half,p(482),half,p(64),false,"meta")
    s:button("clearCache","Clear cache",x,p(563),half,p(64),false,"meta")
    s:button("logout","Sign out",x+w-half,p(563),half,p(64),false,"meta")
    s:center(a.notice or "To revoke a lost reader, open Security in your Nextcloud account settings.", p(637), p(85), "small", false)
    s:button("back", a.calendarAccount and "Back to Calendar" or "Back to chats", x, s.h - p(74), w, p(57), true, "meta")
end

local function silhouette(s, x, y, group, ink)
    local p = s.p
    local function person(cx, cy)
        s:add("circle", cx, cy - p(7), p(6), {line_width = p(2), color = ink})
        s:add("arc", cx, cy + p(13), p(11), 180, 360, {line_width = p(2), color = ink})
        s:line(cx - p(11), cy + p(13), cx + p(11), cy + p(13), p(2), ink)
    end
    if group then
        person(x - p(5), y)
        s:add("arc", x + p(7), y - p(7), p(6), -80, 80, {line_width = p(2), color = ink})
        s:add("arc", x + p(6), y + p(13), p(11), -72, 0, {line_width = p(2), color = ink})
        s:line(x + p(12), y + p(13), x + p(17), y + p(13), p(2), ink)
    else
        person(x, y)
    end
end

local function roomRow(s, room, id, y, h)
    local p, x, w = s.p, s.x, s.inner
    local selected = s:hit(id, x - p(7), y, w + p(14), h)
    if selected then s:rect(x - p(7), y + 1, w + p(14), h - 2, p(8), true) end
    local ink, paper = selected and 0 or 15, selected and 15 or 0
    if not Icons.avatar(s, room, x, y + h // 2 - p(24), p(48), selected) then
        silhouette(s, x + p(19), y + h // 2, room.group, ink)
    end
    local nameX = x + p(60)
    local stamp = Talk.stamp(s.now, room.when)
    local corner = #stamp > 6 and p(113) or p(78)
    s:text(room.name, nameX, y + p(12), w - p(60) - corner, p(40), "body", true, nil, ink)
    s:text(stamp, x + w - corner, y + p(13), corner, p(36), "small", false, "right", ink)
    local sub = room.preview or (room.group and "Group" or "Direct message")
    if room.readonly then sub = "Read only  ·  " .. sub end
    if room.listed and room.password then sub = "Group password required" end
    local count = room.unread
    s:text(sub, nameX, y + p(54), w - p(64) - (count > 0 and p(63) or 0), p(38), "meta", false, nil, ink)
    if count > 0 then
        local ww = count > 9 and p(55) or p(36)
        s:rect(x + w - ww, y + p(54), ww, p(36), p(18), true, ink)
        s:text(count > 99 and "99+" or tostring(count), x + w - ww, y + p(54), ww, p(36), "small", true, "center", paper)
    end
    s:rule(y + h)
end

local function opening(s, a)
    local p, x, w, link = s.p, s.x, s.inner, a.connection
    s:button("apps","Apps",x,p(94),p(144),p(55),false,"meta")
    s:button("calendar","Calendar",x+w-p(160),p(94),p(160),p(55),false,"meta")
    local label = link.online and "Wi-Fi connected" or "Waiting for Wi-Fi"
    local status
    if link.hold then
        status = "Nextcloud asked us to wait. Retrying automatically."
    elseif not link.online then
        status = "Trying your saved network. Chats will appear when connected."
    elseif link.code == "io_error" then
        status = "Secure connection failed. Retrying automatically."
    elseif link.failures > 0 then
        status = "Waiting for Nextcloud to respond. Retrying automatically."
    else
        status = "Loading your conversations…"
    end
    local cx = s.mid - p(38)
    for i = 0, 3 do
        local height = p(18 + 13 * i)
        s:rect(cx + p(20 * i), p(258) - height, p(14), height, p(3), link.online)
    end
    if not link.online then
        s:line(cx - p(4), p(195), cx + p(79), p(262), p(9), 0)
        s:line(cx - p(4), p(195), cx + p(79), p(262), p(4))
    end
    s:center(label, p(278), p(54), "title", true)
    s:center(status, p(343), p(86), "meta")
    if link.failures > 0 then
        local stage = link.waiting and ("Retry in " .. ((link.pause + 999) // 1000) .. " s")
            or ("Attempt " .. (link.failures + 1))
        s:center(stage, p(438), p(39), "small", true)
    end
    if not link.hold then
        s:button("retryConnection", "Try again", x, p(500), w, p(66), true, "body")
    end
    if a.remember and link.settings then
        s:button("wifiSettings", "Wi-Fi settings", x, p(583), w, p(66), false, "body")
    else
        s:center("Check Wi-Fi in the reader settings.", p(581), p(70), "small")
    end
    s:button("back", "Exit Nextink", x, s.h - p(93), w, p(63), false, "meta")
end

function pages.list(s, a)
    local p, x, w, h = s.p, s.x, s.inner, s.h
    local browse = a.browsing
    s:header(browse and "Find groups" or "Nextink", not browse and "account" or nil, browse)
    if not browse and a.connection and not a.savedRooms then return opening(s, a) end
    local rooms = browse and a.listed or a.rooms
    local count, start = #rooms, (a.listPage - 1) * 5
    if browse then
        s:text("Open groups", x, p(92), w - p(157), p(55), "chat", true)
    else
        s:text("Chats",x,p(92),p(82),p(55),"body",true)
        s:button("calendar","Calendar",x+p(87),p(92),w-p(310),p(55),false,"small")
        s:button("apps","Apps",x+w-p(213),p(92),p(86),p(55),true,"small")
    end
    s:button("refresh", a.busy and "Syncing" or "Refresh", x+w-p(117),p(92),p(117),p(55),false,"small")
    if count > 0 then
        for i = 1, 5 do
            if not rooms[i + start] then break end
            roomRow(s, rooms[i + start], "room" .. i, p(161) + (i - 1) * p(105), p(105))
        end
    else
        s:center(a.reconnecting or a.busy and "Connecting…" or (browse and "No open groups found" or "No conversations yet"),
            p(289), p(78), "chat", true)
        if not a.busy then
            s:center(browse and "Private groups require an invitation." or "Your existing Talk conversations will appear here.",
                p(370), p(95), "meta")
            if not browse and a.features.discover then s:button("discover", "Find groups", x, p(513), w, p(66), true) end
        end
    end
    local saved=not browse and a.savedRooms and (a.busy and "Saved chats  ·  Checking" or "Saved chats  ·  Waiting for connection")
    if a.notice or saved or a.reconnecting and count > 0 then
        s:center(a.reconnecting or a.notice or saved, h - p(109), p(54), "small", true)
    elseif count > 5 then
        s:center(a.listPage .. " / " .. ((count + 4) // 5), h - p(99), p(36), "small")
    end
    local y = h - p(61)
    if count > 5 then
        if start > 0 then s:button("prev", "Previous", x, y, p(125), p(50), false, "small") end
        if not browse and a.features.discover then
            s:button("discover", "Find groups", s.mid - p(79), y, p(158), p(50), false, "small")
        end
        if count > start + 5 then s:button("next", "Next", x + w - p(125), y, p(125), p(50), false, "small") end
    else
        s:text(count == 1 and "1 conversation" or (count .. " conversations"), x, y, w - p(173), p(51), "small")
        if browse or a.features.discover then
            s:button(browse and "back" or "discover", browse and "Chats" or "Find groups", x + w - p(160), y, p(160), p(50), false, "small")
        end
    end
end

function pages.chat(s, a)
    local p, x, w, h = s.p, s.x, s.inner, s.h
    local fresh = a.pos.row == 1 and a.pos.byte == 1 and not a.window
    local pending = a.newCount > 0
    s:header(a.room.name, "chats")
    local state = a.savedChat and (a.reconnecting or a.notice or "Saved  ·  Checking") or a.reconnecting or a.notice or (a.sending and "Sending…") or (a.busy and "Checking…")
    if not state and a.otherUnread > 0 then
        local n = a.otherUnread > 99 and "99+" or tostring(a.otherUnread)
        s:button("otherChats", n .. " unread in Chats", x, p(88), w - p(146), p(52), true, "small")
    else
        s:text(state or (fresh and "Newest first" or "Earlier messages"),
            x, p(83), w - p(143), p(62), "small", a.notice ~= nil, nil, nil, true)
    end
    local label = pending and (math.min(a.newCount, 99) .. " new") or (fresh and "Refresh" or "Latest")
    s:button("latest", label, x + w - p(131), p(88), p(131), p(52), pending, "small")
    if #a.messages > 0 then
        Transcript.draw(s, a)
        if fresh and a.loaded and not a.savedChat and not pending and not a.busy and not a.sending then s.seen = s.topId end
    else
        s:center(a.reconnecting and "Waiting for messages…" or a.busy and "Loading messages…" or (a.loaded and "No messages yet" or "Chat unavailable"),
            p(291), p(98), "chat", true)

    end
    local y = h - p(154)
    if not fresh then s:button("prev", "Newer", x, y, p(151), p(54), false, "meta") end
    if s.more or a.older then
        s:button("next", (s.more and s.more.byte > 1) and "Continue" or "Older",
            x + w - p(151), y, p(151), p(54), false, "meta")
    elseif a.loaded and #a.messages > 0 then
        s:text("Start of chat", x + w - p(210), y, p(210), p(54), "small", false, "right")
    end
    s:rule(h - p(86), 2)
    if a.room.readonly then
        s:center("Read-only conversation", h - p(79), p(68), "meta", true)
    elseif a.sending then
        s:center("Sending your message…", h - p(79), p(68), "meta", true)
    elseif a.loaded then
        local draft = a.draft.text
        local field = w - p(128)
        local yy = h - p(73)
        local fill = s:hit("reply", x, yy, field, p(60))
        s:rect(x, yy, field, p(60), p(8), fill)
        s:text(draft ~= "" and Talk.line(draft, 400) or "Write a reply…",
            x + p(13), yy, field - p(26), p(60), "meta", false, nil, fill and 0 or 15)
        if draft:find("%S") then
            s:button("send", "Send", x + w - p(116), yy, p(116), p(60), true, "meta")
        else
            s:button("replyPlus", "Reply", x + w - p(116), yy, p(116), p(60), true, "meta")
        end
    else
        s:button("chatsBack", "Back to chats", x, h - p(73), w, p(60), false, "meta")
    end
end

function V.initialize(ctx, a)
    a.fonts = Canvas.fonts(ctx)
    a.images = Icons.load(ctx)
    a.icon = ctx.package:image("cloud")
    a.logo = ctx.package:image("wordmark")
end

function V.build(ctx, a)
    local s = Canvas.new(ctx, a)
    if a.panel then require("lib.sections").draw(s,a,ctx)
    elseif a.view=="home" then require("lib.home").draw(s,a)
    elseif a.view=="calendar" then require("lib.calendar_views").draw(s,a,ctx)
    elseif a.view=="locked" or a.view=="guard" then require("lib.guard").view(s,a,ctx)
    elseif a.link then Overlays.link(s, a.link)
    elseif a.picker then Overlays.picker(s, a.picker)
    elseif a.edit then editor(s, a)
    else pages[a.view](s, a) end
    return s
end

return V
