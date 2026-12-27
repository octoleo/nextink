-- Keep just the current month's grid (including its boundary weeks) and
-- the open task list. Visiting a different month cannot evict this one.
local C=require("lib.cache")
local D=require("lib.dates")
local DAV=require("lib.caldav")
local M={}
local kind={
    month={field="savedMonth",groups="calendars",rows="events",ref="calendar",max=320},
    tasks={field="savedTasks",groups="lists",rows="items",ref="list",max=192}
}
local function current(key,t,data)
    local minute=D.now(t)
    if not minute or not data or data.offset~=t.offset_minutes or not data.checked or
        data.checked>minute or minute-data.checked>31*1440 then return false end
    if key=="month" then
        local first,last=D.window(D.today(t))
        return data.first==first and data.last==last
    end
    return data.day<=D.today(t)
end
local function filter(c,key)
    if key=="month" then return require("lib.faces").selection(c) end
end
-- Encode shared calendar/list objects once. Keep the server revision
-- hints, resource hrefs and ETags so edits still use a fresh conditional
-- request. Never persist an entire raw iCalendar response.
local function pack(item,k)
    local data,book=item.data,item.book
    local indices,groups={},book[k.groups]
    for i,v in ipairs(groups) do indices[v.path]=i end
    local rows={}
    for i,e in ipairs(data[k.rows]) do
        local parent=e[k.ref].path
        local rec={g=assert(indices[parent]),path=e.path:sub(#parent+1)}
        for name,v in pairs(e) do if name~="path" and name~=k.ref then rec[name]=v end end
        rows[i]=rec
    end
    return {at=item.at,filter=item.filter,groups=groups,rows=rows,home=book.home,
        meta={first=data.first,last=data.last,day=data.day,offset=data.offset,minute=data.minute,
            checked=data.checked,discovered=data.discovered,revision=data.revision,tags=data.tags}}
end
local function unpack(c,a,key,k)
    local item=C.read(c,a,key)
    if not item or not current(key,c.clock:now(),item.meta) or item.filter~=filter(c,key)
        or #item.rows>k.max or #item.groups>32 or not DAV.validHome(a.account.base,item.home) then return end
    for _,g in ipairs(item.groups) do
        if g.path:sub(1,#item.home)~=item.home or not DAV.safe(g.path) or g.path:sub(-1)~="/" then return end
    end
    for _,e in ipairs(item.rows) do
        local parent=item.groups[e.g]
        if not parent or not DAV.validSegment(e.path) then return end
        e[k.ref],e.path,e.g=parent,parent.path..e.path,nil
    end
    item.meta[k.rows]=item.rows
    return {data=item.meta,at=item.at,filter=item.filter,
        book={cached=true,home=item.home,[k.groups]=item.groups}}
end
function M.get(a,c,key)
    local k=kind[key]
    local item=a[k.field]
    if not item and a.remember then
        c.budget:extend()
        local ok,v=pcall(unpack,c,a,key,k)
        if ok then item=v end
    end
    if item and current(key,c.clock:now(),item.data) and item.filter==filter(c,key) then
        a[k.field]=item
        return item
    end
    a[k.field]=nil
end
local function same(old,new)
    if not old or #old~=#new then return false end
    for i,g in ipairs(new) do
        local v=old[i]
        if v.path~=g.path or v.name~=g.name or v.enabled~=g.enabled or v.edit~=g.edit
            or v.delete~=g.delete or v.create~=g.create then return false end
    end
    return true
end
function M.save(a,c,key,data,book)
    local t=c.clock:now()
    if not current(key,t,data) then return end
    local k=kind[key]
    if data.limited then return C.drop(a,c,key) end
    local old=a[k.field]
    local item={book=book,data=data,at=D.now(t),filter=filter(c,key)}
    a[k.field]=item
    if not a.remember then return end
    if old and data.revision and old.data.revision==data.revision and old.data.checked==data.checked
        and old.filter==item.filter and same(old.book[k.groups],book[k.groups]) then return end
    C.queue(a,c,key,function() return pack(item,k) end)
end
return M
