local Reactions = require("lib.reactions")
local Links = require("lib.links")

return function(Client)
function Client:closeOverlay()
    if self.link and self.link.qr then self.link.qr:release() end
    self.link, self.picker = nil, nil
end

function Client:openAction(ctx, id, action)
    if self.busy or self.sending or self.view ~= "chat" then return end
    -- A silent refresh can replace an identical message without redrawing.
    -- Apply the action to the current copy, never an old frame's snapshot.
    local message
    for _, candidate in ipairs(self.messages) do
        if candidate.id == action.message.id then message = candidate break end
    end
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
        self.picker = {message = message, focus = id, page = 1, choices = Reactions.choices(message)}
        self.focus = "pick1"
    else return end
    self:render(ctx)
end

function Client:refreshPicker()
    local box = self.picker
    if not box or box.saving or box.checking then return end
    box.choices = Reactions.choices(box.message)
    box.page = math.min(box.page, (#box.choices + 15) // 16)
end

function Client:backToMessage(ctx)
    local popup = self.link or self.picker
    if not popup or popup.saving then return end
    if popup.checking then self:stop() end
    self.focus = popup.focus
    self:closeOverlay()
    self:render(ctx)
    self:arrangeExpiry(ctx)
    if not self.job then self:schedule(ctx, nil, true) end
end

function Client:overlayPage(ctx, dir)
    local box = self.link or self.picker
    if not box or box.saving or box.checking then return end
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

function Client:react(ctx, index)
    local box = self.picker
    if not box or box.saving or box.checking or not self.room.canReact then return end
    local choice = box.choices[index]
    if not choice then return end
    local message, token = box.message, self.room.token
    self:stop()
    box.saving, box.error = true, nil
    self:render(ctx)
    self:arrangeExpiry(ctx)
    local args = {room = token, id = message.id, emoji = choice.icon}
    local function done(c, r)
        if self.picker ~= box then
            -- An expiring message may disappear during the request.
            if self.view == "chat" then self:schedule(c, nil, true) end
            return
        end
        box.saving = nil
        if r.error and not box.checking and not r.notStarted and
           (r.temporary or r.large or not r.status or r.status < 300) and r.status ~= 429 then
            -- Never replay a mutation after an uncertain reply. Read it back.
            box.checking = true
            self:render(c)
            return self:fetch(c, "reactions", {room = token, id = message.id}, done)
        end
        if not r.error then
            message.reactions = Reactions.parse(r.data, nil, self.user)
            if box.checking then
                local current = message.reactions and message.reactions.byKey[choice.icon:gsub("\239\184\143", "")]
                local isMine = current and current.me or false
                if isMine == choice.me then
                    box.checking, box.error = nil, "Reaction unchanged. Try again."
                    box.choices = Reactions.choices(message)
                    self:render(c)
                    return
                end
            end
            box.checking = nil
            self:backToMessage(c)
        else
            box.checking = nil
            box.error = r.status == 404 and "Message or reaction unavailable."
                or r.status == 403 and "Reactions are not allowed here."
                or r.status == 429 and "Please wait before reacting again."
                or "Reaction not confirmed. Check the chat."
            self:render(c)
        end
    end
    self:fetch(ctx, choice.me and "unreact" or "react", args, done)
end
end
