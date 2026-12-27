local Talk = require("lib.talk")

local function top()
    return {row = 1, byte = 1}
end

local function latest(a)
    return not a.window and a.pos.row == 1 and a.pos.byte == 1
end

local function parse(c, a, response)
    if response.error then return nil end
    local ok, items = pcall(Talk.messages, response.data, a.user, c.clock:now().epoch_sec)
    if ok then return items end
    response.large, response.error = true, "Too much text for this reader."
end

local function cursor(r)
    return Talk.id(r.headers and r.headers["x-chat-last-given"])
end

local function reconcile(a, items)
    if not a.draft.reference then return false end
    for _, m in ipairs(items) do
        if m.reference == a.draft.reference then
            a.draft.reference, a.draft.uncertain, a.draft.text = nil, nil, ""
            return true
        end
    end
    return false
end

local function shortError(r)
    if r.status == 404 then return "You no longer have access to this chat." end
    if r.status == 403 then return "Read access denied." end
    return r.error
end

return function(Client)
function Client:openRoom(ctx, room)
    self:stop()
    self.view, self.browsing, self.room = "chat", false, room
    self.reaction = nil
    self:startInbox(ctx, room)
    if room.accountId then self.user = room.accountId end
    self.focus, self.notice, self.busy = "latest", nil, true
    self.draft, self.failures, self.newCount = self:draftFor(room), 0, 0
    self.messages, self.pos, self.trail, self.windows = {}, top(), {}, {}
    self.window, self.older, self.future, self.loaded, self.marked = nil, nil, nil, false, nil
    self.headChecks,self.connection=0,nil
    if self.remember then require("lib.chat_cache").restore(self,ctx) end
    self:history(ctx, nil)
end

-- Keep a short foreground cadence on both the latest page and in history.
function Client:schedule(ctx, r, soon)
    if self.view ~= "chat" or self.job or self.sending or not self.loaded then return end
    local delay = self:delay(ctx, r, 3000)
    self:syncLater(ctx, soon and 500 or delay, function(c) self:updates(c) end)
end

function Client:inaccessible(ctx, r)
    if r.status ~= 404 and r.status ~= 403 then return false end
    self:closeOverlay()
    require("lib.cache").drop(self,ctx,"talk")
    for i=#self.rooms,1,-1 do
        if self.rooms[i].token==self.room.token then table.remove(self.rooms,i) end
    end
    self.messages, self.draft.text = {}, ""
    self:ask(ctx, "Chat unavailable", shortError(r), nil, nil,
        function(c) self:showList(c, false) end, "Back to chats")
    return true
end

-- Keep only the current window of bodies and a small stack of cursors.
-- Separate the forward poll position from the history offset.
function Client:history(ctx, before, direction, limit, seek)
    if self.sending or self.edit or self.link or self.picker then return end
    self:stop()
    self.busy, self.notice = true, nil
    if not seek then self:render(ctx) end
    limit = limit or 10
    local args = {room = self.room.token, cursor = seek and seek.offset or before, limit = limit,
        notify = false, autoRead = false}
    self:fetch(ctx, "history", args, function(c, r)
        self.busy = false
        if self:inaccessible(c, r) then return end
        local batch = parse(c, self, r)
        local offset = batch and (cursor(r) or batch.low)
        local high = seek and seek.high or batch and batch.high
        -- Talk can return a page consisting solely of reaction events.
        -- Walk past those events without turning them into visible messages.
        if batch and #batch == 0 and offset and offset ~= args.cursor
           and (not seek or seek.pages < 8) then
            return self:history(c, before, direction, limit,
                {offset = offset, high = high, pages = (seek and seek.pages or 0) + 1})
        end
        if not batch then
            if r.large and limit > 1 then return self:history(c, before, direction, math.max(1, limit // 2), seek) end
            self.notice = shortError(r)
        elseif before and #batch == 0 and not offset then
            if direction == 1 then self.older = nil end
            self.notice = "No earlier messages."
        else
            if direction == 1 then
                local history = {before = self.window, pos = self.pos, trail = self.trail,
                    anchor = self.messages[self.pos.row] and self.messages[self.pos.row].id}
                self.windows[#self.windows + 1] = history
                if #self.windows > 20 then table.remove(self.windows, 1) end
            end
            self.pos, self.trail = top(), {}
            if direction == -1 then
                local previous = table.remove(self.windows)
                if previous and batch[previous.pos.row] and batch[previous.pos.row].id == previous.anchor
                   and previous.pos.byte <= #batch[previous.pos.row].text then
                    self.pos, self.trail = previous.pos, previous.trail
                end
            elseif not before then
                self.windows = {}
            end
            Talk.applyReactions(batch, batch.changes)
            batch.high, batch.low, batch.changes, batch.size, batch.lookup = nil, nil, nil, nil, nil
            self.loaded,self.messages,self.window,self.savedChat=true,batch,before,nil
            if not before and self.remember then require("lib.chat_cache").capture(self,c) end
            self:readStatus(r, self.room)
            local last = batch[#batch]
            self.older = offset or (last and last.id)
            if self.older == args.cursor then self.older = nil end
            if not before then
                self.future = high or "0"
                self.newCount = 0
                self.headChecks = 0
            end
            reconcile(self, batch)
            if self.draft.uncertain then self.notice = "Check history before resending." end
            self.focus = self.room.readonly and "latest" or "reply"
        end
        self:render(c)
        self:arrangeExpiry(c)
        if self.loaded then
            self:featuresLater(c, function(cc) self:schedule(cc, r) end)
        end
    end)
end

function Client:turnChat(ctx, direction)
    if not self.savedChat and (not self.loaded or self.busy) or self.sending or self.edit then return end
    if direction > 0 then
        if self.frame.more then
            self.trail[#self.trail + 1] = self.pos
            if #self.trail > 64 then table.remove(self.trail, 1) end
            self.pos = self.frame.more
        elseif self.older then
            return self:history(ctx, self.older, 1)
        end
    elseif #self.trail > 0 then
        self.pos = table.remove(self.trail)
        if latest(self) and self.newCount > 0 then return self:history(ctx) end
    elseif self.window then
        local previous = self.windows[#self.windows]
        if previous then return self:history(ctx, previous.before, -1) end
        return self:history(ctx)
    elseif not latest(self) then
        return self:history(ctx)
    end
    self.focus = direction == 1 and "next" or "prev"
    self:render(ctx)
end

function Client:updates(ctx, limit, checkHead)
    if self.job or not self.loaded or self.view ~= "chat" then return end
    -- Periodically reconcile the latest page even if forward polling
    -- keeps reporting 304, so edits, reactions and missed events recover.
    if not limit then
        self.headChecks = self.headChecks + 1
        checkHead = self.headChecks >= 6 and latest(self) and self.newCount == 0 and not self.link and not self.picker and not self.edit
    end
    limit = limit or 10
    local args = {room = self.room.token, limit = limit, notify = false}
    if checkHead then
        self.headChecks = 0
    else
        args.cursor, args.autoRead = self.future, self:autoRead()
        args.notify = self.frame.seen ~= nil and self.newCount == 0
        if self.features.readStatus then args.common = self.room.common or "1" end
    end
    self:fetch(ctx, checkHead and "history" or "updates", args, function(c, r)
        if r.status == 403 or r.status == 404 then
            self:closeEditor(c)
            self:inaccessible(c, r)
            return
        end
        local items = parse(c, self, r)
        local old, changed = self.notice, false
        local more, lookup = false, nil
        if not items then
            if r.large and limit > 1 then return self:updates(c, math.max(1, limit // 2), checkHead) end
            self.notice = shortError(r)
        else
            self.notice = self.draft.uncertain and "Check history before resending." or nil
            changed = self:readStatus(r, self.room)
            local previous = self.future
            lookup, items.lookup = items.lookup, nil
            Talk.applyReactions(items, items.changes)
            if Talk.applyReactions(self.messages, items.changes) then
                self:refreshPicker()
                changed = true
            end
            local incoming = items.high
            if not checkHead and Talk.after(cursor(r), incoming) then incoming = cursor(r) end
            if Talk.after(incoming, previous) then
                self.future = incoming
                more = not checkHead and items.size >= limit
            end
            items.high, items.low, items.changes, items.size = nil, nil, nil, nil
            if #items > 0 then
                if reconcile(self, items) then
                    self.notice, changed = "Delivery confirmed.", true
                end
                if latest(self) and self.newCount == 0 and not self.link and not self.picker then
                    -- A fresh head entirely beyond the old cursor may
                    -- contain a gap. Continue history from its oldest ID.
                    if checkHead and Talk.after(items[#items].id, previous) then
                        self.messages, self.older = items, cursor(r) or items[#items].id
                        changed = true
                    else
                        local merged, added, trimmed, edited = Talk.merge(self.messages, items)
                        self.messages = merged
                        changed = changed or edited or added > 0
                        if trimmed then self.older = merged[#merged].id end
                    end
                else
                    for _, item in ipairs(items) do
                        if Talk.after(item.id, previous) then
                            self.newCount = math.min(999, self.newCount + 1)
                            changed = true
                        end
                    end
                end
            end
        end
        if changed and self.remember then require("lib.chat_cache").capture(self,c) end
        if changed or self.notice ~= old then
            self:render(c)
            self:arrangeExpiry(c)
        elseif self.frame.seen then
            -- The server cursor may have caught up with a displayed local send.
            self:queueRead(self.frame.seen)
        end
        if lookup and self:lookupReaction(c, lookup) then return end
        if items and not more and self:checkInbox(c) then return end
        if items and self.features.pending then
            self:featuresLater(c, function(cc) self:schedule(cc, r, more) end)
        else
            self:schedule(c, r, more)
        end
    end)
end

function Client:send(ctx, explicitRetry)
    if not self.loaded or self.room.readonly or self.sending or self.busy then return end
    local text = self.draft.text
    if not text:find("%S") then return end
    if self.draft.uncertain and not explicitRetry then
        return self:ask(ctx, "Send again?", "Nextcloud did not confirm the previous message. Check the chat first to avoid sending it twice.",
            "Send again", function(c)
                self.view = "chat"
                self:send(c, true)
            end, function(c)
                self.view = "chat"
                self:history(c)
            end, "Check chat")
    end
    self:stop()
    self.sending, self.notice = true, nil
    local ref
    if self.features.references then ref = ctx.hex:encode(ctx.hash:sha256(ctx.random:bytes(32))) end
    self.draft.reference, self.draft.uncertain = ref, nil
    self:render(ctx)
    self:fetch(ctx, "send", {room = self.room.token, text = text, reference = ref}, function(c, r)
        self.sending = false
        if r.error then
            local maybeSent = not r.notStarted and (not r.status or r.status >= 500 or r.status < 300)
            if maybeSent then
                self.notice, self.draft.uncertain = "Check history before resending.", true
            else
                self.draft.reference = nil
                if r.status == 403 then self.room.readonly = true end
                self.notice = r.status == 403 and "Posting is not allowed." or r.error
            end
        else
            self.draft.text, self.draft.reference, self.draft.uncertain = "", nil, nil
            local msg = Talk.message(r.data, self.user, c.clock:now().epoch_sec)
            if not msg or not latest(self) or self.newCount > 0 then return self:history(c) end
            msg.author, msg.mine = "You", true
            self:readStatus(r, self.room)
            local merged, _, trimmed = Talk.merge(self.messages, {msg})
            self.messages, self.focus = merged, "reply"
            if self.remember then require("lib.chat_cache").capture(self,c) end
            if trimmed then self.older = merged[#merged].id end
        end
        self:render(c)
        self:arrangeExpiry(c)
        self:schedule(c, r, not r.error or self.draft.uncertain)
    end)
end
end
