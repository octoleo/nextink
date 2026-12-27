-- A short, read-only first paint. It never supplies read receipts, API
-- cursors, permissions for actions, drafts or links. Live history replaces
-- the whole page. Expiring messages never go to the card.
local Store=require("lib.cache")
local Talk=require("lib.talk")
local C={}
local function now(a,c)
    if not a.remember or not a.previews or c.lock then return end
    local t=c.clock:now()
    if t.valid then return t.epoch_sec end
end
local function fresh(at,t)
    return at and t>=at and t-at<86400
end
local function get(a,c,t)
    if not a.recent then
        local saved=Store.read(c,a,"talk")
        if saved and fresh(saved.at,t) and type(saved.rooms)=="table" and type(saved.chats)=="table" then
            a.recent=saved
        else a.recent={rooms={},chats={}} end
    end
    return a.recent
end
function C.start(a,c)
    local t=now(a,c)
    if not t or a.listReady or #a.rooms>0 then return end
    local r=get(a,c,t)
    if not fresh(r.at,t) then return end
    for _,entry in ipairs(r.rooms) do
        local room={}
        for k,v in pairs(entry) do room[k]=v end
        a.rooms[#a.rooms+1]=Talk.configure(room,a.features)
    end
    a.savedRooms=#a.rooms>0
end
local function save(a,c,r,t)
    if not r.at then r.at=t end
    Store.queue(a,c,"talk",function() return r end)
end
function C.list(a,c,changed)
    local t=now(a,c)
    if not t then return end
    local r=get(a,c,t)
    if not changed and fresh(r.at,t) and t-r.at<1800 then return end
    local available={}
    r.rooms,r.at={},t
    for i,room in ipairs(a.rooms) do
        if not room.password and (not room.expires or room.expires==0) then available[room.token]=true end
        if i<=20 then
            local brief={token=room.token,name=room.name,group=room.group,badge=room.badge,
                password=room.password,locked=room.locked,permissions=room.permissions,
                when=room.when,unread=room.unread,accountId=room.accountId}
            if not room.password and (not room.expires or room.expires==0) then
                brief.preview=room.preview and Talk.cut(room.preview,192)
            end
            r.rooms[i]=brief
        end
    end
    local lost=false
    for i=#r.chats,1,-1 do
        local entry=r.chats[i]
        if not available[entry.token] or not fresh(entry.at,t) then
            table.remove(r.chats,i)
            lost=true
        end
    end
    if lost then Store.drop(a,c,"talk") a.recent=r end
    save(a,c,r,t)
end
function C.restore(a,c)
    local t=now(a,c)
    a.savedChat=nil
    if not t or a.room.password then return end
    for _,entry in ipairs(get(a,c,t).chats) do
        if entry.token==a.room.token and fresh(entry.at,t) then
            a.messages,a.savedChat=entry.items,true
            return
        end
    end
end
function C.capture(a,c)
    local t=now(a,c)
    if not t or not a.loaded or a.window or a.savedChat or a.room.password then return end
    local r=get(a,c,t)
    local token=a.room.token
    local captured=false
    for i,entry in ipairs(r.chats) do
        if entry.token==token then table.remove(r.chats,i) captured=true break end
    end
    if not captured and a.cacheWrites then a.cacheWrites.talk=nil end
    local items={}
    for i=1,math.min(6,#a.messages) do
        local m=a.messages[i]
        if m.expires and m.expires>0 then break end
        local text=Talk.cut(m.text,600)
        if #text<#m.text then text=text.."…" end
        local brief={id=m.id,author=m.author,when=m.when,mine=m.mine,text=text}
        if m.reactions then
            local list={}
            for j=1,math.min(4,#m.reactions.list) do list[j]=m.reactions.list[j] end
            brief.reactions={list=list}
        end
        items[#items+1]=brief
    end
    if #items==0 and captured then Store.drop(a,c,"talk") a.recent=r end
    if #items>0 then
        table.insert(r.chats,1,{token=token,items=items,at=t})
        if #r.chats>4 then table.remove(r.chats) end
    end
    save(a,c,r,t)
end
return C
