local View = require("lib.views")
local Talk = require("lib.talk")

return function(Client)
local function storeEdit(a, kind, text)
    if not text then return end
    if kind == "address" then
        a.address, a.focus, a.notice = text, "connect", nil
    else
        if text ~= a.draft.text then
            a.draft.text, a.draft.reference, a.draft.uncertain = text, nil, nil
            a.notice = nil
        end
        a.focus = text:find("%S") and "send" or "reply"
    end
end

function Client:closeEditor(ctx, discard)
    if not self.edit then return end
    local edit, kind = self.editor, self.edit
    self.edit, self.editor = nil, nil
    if edit then
        local text = edit:close()
        if not discard then storeEdit(self, kind, text) end
    end
end

function Client:editField(ctx, kind)
    if self.edit or self.sending or self.busy then return end
    local address = kind == "address"
    if not address and (not self.loaded or self.room.readonly) then return end
    local text = address and self.address or self.draft.text
    local limit = address and 256 or self.features.maxChars
    if not ctx.input.pointer then
        limit = math.min(limit, 256)
        local _, err = ctx.input:text({
            title = address and "Nextcloud address" or "Write a reply",
            text = Talk.cut(text, limit), max_bytes = limit
        }, function(c, value)
            storeEdit(self, kind, value)
            self:render(c)
        end)
        if err then self.notice = "Keyboard unavailable." self:render(ctx) end
        return
    end
    self.edit = kind
    local frame = View.build(ctx, self)
    local ed = ctx.input:edit({
        rect = frame.editor, text = text, max_chars = limit, multiline = not address,
        placeholder = address and "cloud.example.com" or "Write a reply…",
        enter = "done", kind = address and "letters" or "text",
        on_end = function(c, value, how)
            self.edit, self.editor = nil, nil
            if not address or how == "enter" then storeEdit(self, kind, value) end
            self:render(c)
        end
    })
    if not ed then
        self.edit, self.notice = nil, "Keyboard unavailable."
    else
        self.editor = ed
    end
    self:render(ctx)
end

function Client:back(ctx)
    if self.panel then require("lib.sections").act(self,ctx,"back") return true end
    if self.view=="home" then return false end
    if (self.view=="list" and not self.browsing or self.view=="locked") and self.returnHome and ctx.system:is_home() then
        require("lib.home").start(self,ctx)
        return true
    end
    if self.view=="calendar" then self:calendarBack(ctx) return true end
    if self.view=="locked" or self.view=="guard" then require("lib.guard").act(self,ctx,"back") return true end
    if self.view=="account" and self.calendarAccount then
        self.calendarAccount=nil
        self:openCalendar(ctx,ctx.state.mode)
        return true
    end
    if self.link or self.picker then
        self:backToMessage(ctx)
    elseif self.edit then
        self:closeEditor(ctx, self.edit == "address")
        self:render(ctx)
    elseif self.sending then
        return true
    elseif self.view == "list" and self.connection then
        self:stop()
        ctx:quit()
    elseif self.view == "chat" or self.view == "account" or (self.view == "list" and self.browsing) then
        self:showList(ctx, false, true)
    elseif self.view == "confirm" then
        self:answer(ctx, false)
    elseif self.view == "pair" or (self.view == "wait" and self.cancel) then
        self:setup(ctx)
    elseif self.view == "wait" and self.reconnecting then
        self:stop()
        ctx:quit()
    elseif self.view == "wait" then
        return true
    else
        return false
    end
    return true
end

function Client:page(ctx, dir)
    if self.view=="home" then return require("lib.home").turn(self,ctx,dir) end
    if self.edit then return end
    if self.link or self.picker then return self:overlayPage(ctx, dir) end
    if self.view == "list" then self:turnList(ctx, dir)
    elseif self.view == "chat" then self:turnChat(ctx, dir) end
end

-- A downward swipe or Previous on the newest page asks for a fresh copy.
-- From older pages the same action still moves one page toward the top.
function Client:refresh(ctx)
    if self.edit or self.picker or self.link or self.sending then return end
    if self.reaction and self.reaction.active then return end
    if self.job and self.job.rateLimited then return end
    if self.view == "list" then
        if self.connection then return self:retryConnection(ctx) end
        if self.job then
            if self.job.op == "rooms" and not self.job.waiting then return end
            self:stop()
        end
        self:loadList(ctx, true)
    elseif self.view == "chat" and (not self.busy or self.job and self.job.waiting) then
        self:history(ctx)
    end
end

function Client:pull(ctx)
    if self.view=="home" then return require("lib.home").refresh(self,ctx) end
    if not self.link and not self.edit and not self.picker then
        if self.view == "list" and self.listPage == 1
           or self.view == "chat" and not self.window and self.pos.row == 1 and self.pos.byte == 1 then
            return self:refresh(ctx)
        end
    end
    self:page(ctx, -1)
end

function Client:act(ctx, id)
    if not id or self.sending then return end
    if self.panel then return require("lib.sections").act(self,ctx,id) end
    if id=="apps" and (self.view=="list" or self.view=="calendar")
        or id=="tasks" and self.view=="calendar" and self.cal.page=="board" then
        return require("lib.sections").open(self,ctx,id)
    end
    if self.view=="home" then return require("lib.home").action(self,ctx,id) end
    if self.view=="calendar" then return self:calendarAction(ctx,id) end
    if self.view=="locked" or self.view=="guard" then return require("lib.guard").act(self,ctx,id) end
    if id=="calendar" then return self:openCalendar(ctx,ctx.state.mode) end
    if id=="guard" then return self:screen(ctx,"guard","changeLock") end
    if id == "back" or id == "closeEdit" or id == "chats" or id == "chatsBack" then
        return self:back(ctx)
    elseif self.link or self.picker then
        if id == "next" or id == "prev" then self:overlayPage(ctx, id == "next" and 1 or -1)
        elseif self.picker and id:match("^pick%d+$") then self:react(ctx, tonumber(id:sub(5))) end
        return
    elseif self.frame.actions and self.frame.actions[id] then
        self:openAction(ctx, id, self.frame.actions[id])
        return
    elseif self.edit then
        if id == "finishEdit" then
            local address = self.edit == "address"
            self:closeEditor(ctx)
            self:render(ctx)
            if address then self:connect(ctx) else self:send(ctx) end
        end
        return
    end
    if id == "next" then self:page(ctx, 1)
    elseif id == "prev" then self:page(ctx, -1)
    elseif id == "address" then self:editField(ctx, "address")
    elseif id == "remember" then self.remember = not self.remember self:render(ctx)
    elseif id == "connect" or id == "newCode" then
        if self.address == "" then self:editField(ctx, "address") else self:connect(ctx) end
    elseif id == "accept" then self:answer(ctx, true)
    elseif id == "account" then self:accountPage(ctx)
    elseif id == "saveLogin" then self:setRemember(ctx)
    elseif id == "previews" then
        self.previews = not self.previews
        ctx.state.previews = self.previews
        if not self.previews then
            require("lib.cache").drop(self,ctx,"talk")
            for _, room in ipairs(self.rooms) do room.preview = nil end
        end
        self:render(ctx)
    elseif id=="clearCache" then
        self:ask(ctx,"Clear cache?","Remove saved chats, calendar, tasks and widget previews. Your login and downloaded files stay on this reader.",
            "Clear cache",function(c)
                self:accountPage(c,self:clearCache(c) and "Cache cleared." or "Check your storage card.")
            end,function(c) self:accountPage(c) end)
    elseif id == "logout" then
        self:confirmLogout(ctx, function(c) self:accountPage(c) end)
    elseif id == "retryConnection" then self:retryConnection(ctx)
    elseif id == "wifiSettings" then self:wifiSettings(ctx)
    elseif id == "refresh" or id == "latest" then self:refresh(ctx)
    elseif id == "otherChats" then
        self.jumpUnread = self.room.token
        self:showList(ctx, false)
    elseif id == "discover" then self:showList(ctx, true)
    elseif id:match("^room%d$") then
        local n = (self.listPage - 1) * 5 + tonumber(id:sub(5))
        local room = (self.browsing and self.listed or self.rooms)[n]
        if room then
            if self.browsing then self:chooseGroup(ctx, room) else self:openRoom(ctx, room) end
        end
    elseif id == "reply" or id == "replyPlus" then self:editField(ctx, "reply")
    elseif id == "send" then self:send(ctx) end
end

function Client:input(ctx, ev)
    if ev.phase ~= "up" then return false end
    self.lastAction = ctx.clock:millis()
    if self.panel and require("lib.sections").input(self,ctx,ev) then return true end
    if self.view=="calendar" and self:calendarInput(ctx,ev) then return true end
    local frame = self.frame
    if ev.type == "key" then
        local key = ev.key
        if key == "back" then return self:back(ctx) end
        if self.edit then return true end
        if key == "left" or key == "right" then
            if key == "left" then self:pull(ctx) else self:page(ctx, 1) end
        elseif key == "up" or key == "down" then
            local step = key == "up" and -1 or 1
            if ctx.input.keys.ok and #frame.hits > 0 then
                self.keys = true
                local nextIndex = ((frame.active or 1) - 1 + step) % #frame.hits + 1
                self.focus = frame.hits[nextIndex].id
                self:render(ctx)
            else
                if step < 0 then self:pull(ctx) else self:page(ctx, step) end
            end
        elseif key == "ok" and frame.active then
            self:act(ctx, frame.hits[frame.active].id)
        else return false end
        return true
    elseif ev.type == "pointer" then
        self.keys = false
        if ev.gesture == "tap" then
            local id = frame:find(ev.x, ev.y)
            if ev.down_x and id ~= frame:find(ev.down_x, ev.down_y) then return true end
            self:act(ctx, id)
        elseif ev.gesture == "swipe_up" or ev.gesture == "swipe_left" then
            self:page(ctx, 1)
        elseif ev.gesture == "swipe_down" then
            self:pull(ctx)
        elseif ev.gesture == "swipe_right" then
            self:page(ctx, -1)
        end
        return true
    end
    return false
end
end
