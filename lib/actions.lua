local tr = require("lib.locale").t
local Reactions = require("lib.reactions")
local Links = require("lib.links")
local Talk = require("lib.talk")

local function findMessage(messages, id)
    for _, m in ipairs(messages) do if m.id == id then return m end end
end

return function(Client)
function Client:closeOverlay()
    if self.link and self.link.qr then self.link.qr:release() end
    self.link, self.picker = nil, nil
end

function Client:openAction(ctx, id, action)
    if self.busy or self.sending or self.view ~= "chat" then return end
    -- A silent refresh can replace an identical message without redrawing.
    -- Apply the action to the current copy, never an old frame's snapshot.
    local message = findMessage(self.messages, action.message.id)
    if not message then return end
    if action.link then
        local span = action.link
        if not Links.destination(span.url) then return end
        ctx.budget:extend()
        local side = math.min(ctx.screen.width * 400 // 480, ctx.screen.height * 400 // 800)
        local qr = ctx.qr:encode(span.url, {size = side, ecc = "medium"})
        self.link = {message = message, url = span.url, origin = span.origin, qr = qr,
            focus = id, page = 1, offsets = {1}}
        self.focus = "back"
    elseif self.room.canReact and message.reactable then
        if self.reaction and self.reaction.active then return end
        if self.reaction and self.reaction.id == message.id then self.reaction = nil end
        self.picker = {message = message, focus = id, page = 1, choices = Reactions.choices(message)}
        self.focus = "pick1"
    else return end
    self:render(ctx)
end

function Client:resolveReaction()
    local pending = self.reaction
    if not pending or pending.active then return end
    local message = findMessage(self.messages, pending.id)
    if message and Reactions.mine(message.reactions, pending.icon) ~= pending.removing then
        self.reaction = nil
    end
end

function Client:refreshPicker()
    local box = self.picker
    if not box then return end
    box.choices = Reactions.choices(box.message)
    box.page = math.min(box.page, (#box.choices + 15) // 16)
end

function Client:backToMessage(ctx)
    local popup = self.link or self.picker
    if not popup then return end
    self.focus = popup.focus
    self:closeOverlay()
    self:render(ctx)
    self:arrangeExpiry(ctx)
    if not self.job then self:schedule(ctx, nil, true) end
end

function Client:overlayPage(ctx, dir)
    local box = self.link or self.picker
    if not box then return end
    local num = box.page + dir
    if num < 1 then return end
    if self.link then
        if not box.offsets[num] then return end
    else
        if num > (#box.choices + 15) // 16 then return end
        self.focus = "pick" .. ((num - 1) * 16 + 1)
    end
    box.page = num
    self:render(ctx)
end

-- Read one specific message. Never acknowledge a hidden message or use
-- the state of a newer one to verify this user's choice.
local function readOriginal(a, ctx, id, done)
    a:fetch(ctx, "reactionMessage", {room = a.room.token, id = id, optional = true}, function(c, r)
        if not r.error then
            for _, raw in ipairs(r.data) do
                if Talk.id(raw.id) == id and type(raw.reactions) == "table" then
                    local reactions = Reactions.parse(raw.reactions, raw.reactionsSelf, a.room.accountId or a.user)
                    return done(c, true, reactions)
                end
            end
        end
        done(c, false)
    end)
end

function Client:lookupReaction(ctx, id)
    if not findMessage(self.messages, id) or self.job then return false end
    readOriginal(self, ctx, id, function(c, found, reactions)
        local m = findMessage(self.messages, id)
        if found and m and not Reactions.same(m.reactions, reactions) then
            m.reactions = reactions
            if self.remember then require("lib.chat_cache").capture(self,c) end
            self:refreshPicker()
            self:render(c)
        end
        self:schedule(c)
    end)
    return true
end

function Client:react(ctx, index)
    local box = self.picker
    if not box or not self.room.canReact then return end
    local choice = box.choices[index]
    if not choice then return end
    self:stop()
    self.focus = box.focus
    self:closeOverlay()
    local id, token = box.message.id, self.room.token
    local pending = {id = id, icon = choice.icon, removing = choice.me, active = true,
        status = choice.me and tr("ui.removing") or tr("ui.saving")}
    self.reaction = pending
    self:render(ctx)
    self:arrangeExpiry(ctx)

    local function finish(c, known, reactions, problem)
        if self.reaction ~= pending then return end
        local m = findMessage(self.messages, id)
        if m and known then
            m.reactions=reactions
            if self.remember then require("lib.chat_cache").capture(self,c) end
        end
        if problem then
            pending.status, pending.active = problem, false
        else
            self.reaction = nil
        end
        self:render(c)
        self:schedule(c, nil, true)
    end
    local function verified(c, known, reactions)
        if not known then return finish(c, false, nil, tr("ui.unconfirmed")) end
        if Reactions.mine(reactions, choice.icon) == choice.me then
            return finish(c, true, reactions, choice.me and tr("ui.kept") or tr("ui.unsaved"))
        end
        finish(c, true, reactions)
    end
    local function check(c, result)
        if self.reaction ~= pending then return end
        if result.status == 403 then return finish(c, false, nil, tr("ui.denied")) end
        if result.status == 404 then return finish(c, false, nil, tr("ui.na")) end
        if result.status == 429 then return finish(c, false, nil, tr("ui.slow")) end
        if not result.error then
            local reactions = Reactions.parse(result.data, nil, self.room.accountId or self.user)
            if Reactions.mine(reactions, choice.icon) ~= choice.me then return finish(c, true, reactions) end
        end
        readOriginal(self, c, id, verified)
    end
    local args = {room = token, id = id, emoji = choice.icon}
    self:fetch(ctx, choice.me and "unreact" or "react", args, function(c, result)
        if self.reaction ~= pending then return end
        if not result.error then
            -- A 200/201 add confirms our selection, including when the
            -- login name differs from the actor ID in the returned list.
            local mine = not choice.me and {choice.icon} or nil
            local reactions = Reactions.parse(result.data, mine, self.room.accountId or self.user)
            if Reactions.mine(reactions, choice.icon) ~= choice.me then return finish(c, true, reactions) end
        elseif result.notStarted or result.status == 400 then
            return finish(c, false, nil, tr("ui.unsaved"))
        elseif result.status == 403 or result.status == 404 or result.status == 429 then
            return check(c, result)
        end
        -- Never repeat an uncertain write. Bound both readbacks so a
        -- connection failure cannot leave a full-screen wait or block sync.
        pending.status = tr("ui.check")
        self:render(c)
        self:fetch(c, "reactions", {room = token, id = id, optional = true}, check)
    end)
end
end
