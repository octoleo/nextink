-- Nextcloud Notes v1. List metadata only, then load the requested body.
-- Keep every draft and fetched note in RAM, behind the optional entry lock.
local U=require("lib.section_ui")
local Text=require("lib.talk")
local N={}
local function set(a,c,p,focus,msg) U.page(a,c,p,focus,msg) end
local function errorText(r)
    if r.status==404 then return "Enable Nextcloud Notes on your server." end
    if r.status==401 or r.status==403 then return "This login cannot access Notes." end
    if r.large then return "Note or list too large for the reader." end
    return "Notes unavailable. Try Refresh."
end
local function note(t)
    if type(t)~="table" or not Text.id(t.id) or type(t.title)~="string" then return end
    local token=type(t.etag)=="string" and t.etag
    if token and token:sub(1,1)~='"' then token='"'..token..'"' end
    return {id=Text.id(t.id),title=Text.line(t.title,512),category=Text.line(t.category,512),
        favorite=t.favorite==true,modified=math.tointeger(tonumber(t.modified) or 0) or 0,
        tag=require("lib.caldav").tag(token),readonly=t.readonly==true or t.error==true}
end
local function merge(b,t)
    if not t then return end
    for i,n in ipairs(b.entries) do
        if t.id==n.id then b.entries[i]=t return end
    end
    if #b.entries<384 then b.entries[#b.entries+1]=t else b.limited=true end
end
local function sort(b)
    table.sort(b.entries,function(a,d)
        if a.favorite~=d.favorite then return a.favorite end
        if a.modified~=d.modified then return a.modified>d.modified end
        return Text.after(a.id,d.id)
    end)
end
-- Notes v1 returns the oldest cursor first. Gather up to three pages of
-- metadata, then sort them together. Never put newly fetched rows on an
-- already-read page and advance a page number past them.
local function list(a,c,b,more,batch,previous)
    if a.job then return end
    local cursor=more and b.cursor or nil
    if previous then cursor=b.history[#b.history] or nil end
    b.loading,a.notice=true,nil
    if not batch then a:render(c) end
    a:fetch(c,"ncNotes",{optional=true,cursor=cursor},function(x,r)
        b.loading=false
        if r.error then
            a.notice=errorText(r)
            return a:render(x)
        end
        if not batch then
            b.entries,b.index,b.limited={},1,nil
            if previous then table.remove(b.history)
            elseif more then
                if #b.history>=16 then table.remove(b.history,1) end
                b.history[#b.history+1]=b.chunkStart or false
            else b.history={} end
            b.chunkStart=cursor
        end
        for _,raw in ipairs(r.data) do merge(b,note(raw)) end
        sort(b)
        local nextKey=r.headers["x-notes-chunk-cursor"]
        b.cursor=nil
        if type(nextKey)=="string" and #nextKey<=160 and #nextKey>0 and nextKey~=cursor and not b.limited then b.cursor=nextKey end
        if b.cursor and (batch or 1)<3 and #b.entries<284 then
            r.data=nil
            return list(a,x,b,true,(batch or 1)+1)
        end
        a.focus=#b.entries>0 and "row1" or "newNote"
        a:render(x)
    end)
end
function N.start(a,c,b)
    b.entries,b.history={},{}
    b.clips=c.inbox and c.inbox:count() or 0
    list(a,c,b)
end
local function open(a,c,b,item)
    if a.job then return end
    b.loading=true
    a.notice="Opening note…"
    a:render(c)
    a:fetch(c,"ncNote",{optional=true,id=item.id},function(x,r)
        b.loading=false
        local n=not r.error and note(r.data)
        if not n or n.id~=item.id or type(r.data.content)~="string" then
            a.notice=r.status==404 and "Note removed. Refresh the list." or errorText(r)
            return a:render(x)
        end
        merge(b,n)
        b.selected,b.text,b.pos,b.offsets=n,r.data.content,1,nil
        set(a,x,"read","editNote")
    end)
end
local function changed(b)
    local d=b.draft
    return d and (not b.selected and (d.title~="" or d.content~="" or d.category~="") or b.selected and
        (d.title~=b.selected.title or d.content~=b.text or d.category~=b.selected.category))
end
local function body(a,c,b,append)
    local d=b.draft
    local function apply(x,v)
        if append and v:find("%S") then
            v=d.content..(d.content~="" and "\n\n" or "")..v
        elseif append then return end
        if #v>24576 then a.notice="The reader can edit up to 24 KB." return end
        d.content=v
        if d.auto then d.title=Text.line(v:match("[^\n]+") or "",100):gsub("[/\\]","-") end
        a.notice=nil
        a.focus="saveNote"
    end
    local current=append and "" or d.content
    if not U.editable(c,current) then
        a.notice="Use Add text for a longer note."
        return a:render(c)
    end
    U.compose(a,c,b,append and "Add text" or "Note text",current,apply)
end
local function form(a,c,b,n)
    a:stop()
    b.loading=false
    b.draft={title=n and n.title or "",content=n and b.text or "",category=n and n.category or "",auto=not n}
    set(a,c,"form","body")
    if not n then body(a,c,b,false) end
end
-- Read exactly the first pending selection. ack() is cumulative, so
-- never acknowledge a later record at the expense of earlier clippings.
local function clipping(a,c,b)
    a:stop()
    b.loading=false
    local items=c.inbox:list(1)
    local item=items and items[1]
    if not item or item.action~="clip" then
        a.notice="Cannot read this clip."
        return a:render(c)
    end
    local book=Text.line(item.book_title,200)
    local text=item.text
    if item.kind=="word" and item.definition and item.definition~="" then text=text.."\n\n"..item.definition end
    if book~="" then text=text.."\n\n— "..book end
    b.clip={seq=item.seq,content=text,book=book,truncated=item.truncated,
        title=Text.line(item.text,100):gsub("[/\\]","-")}
    b.pos,b.offsets=1,nil
    set(a,c,"clip","useClip")
end
local function acknowledge(c,b)
    if not b.clip then return true end
    local ok=c.inbox:ack(b.clip.seq)
    b.clips=c.inbox:count()
    b.clip=nil
    return ok
end
local function save(a,c,b)
    local d,old=b.draft,b.selected
    if not d.content:find("%S") then a.notice="Write some text first." return a:render(c) end
    if not d.title:find("%S") then a.notice="Give the note a title." return a:render(c) end
    if old and (not old.tag or old.readonly) then a.notice="Read only" return a:render(c) end
    local fields={content=d.content}
    if not old or old.title~=d.title then fields.title=d.title end
    if not old or old.category~=d.category then fields.category=d.category end
    b.writing,a.notice=true,"Saving…"
    a:render(c)
    a:fetch(c,old and "ncUpdate" or "ncCreate",{optional=true,note=fields,id=old and old.id,tag=old and old.tag},function(x,r)
        b.writing=false
        local n=not r.error and note(r.data)
        if not n or old and n.id~=old.id then
            if r.status==412 or r.status==409 or old and r.status==404 then
                return set(a,x,"conflict","back","The note changed on Nextcloud.")
            end
            if not r.notStarted and (not r.status or r.status>=500 or r.status<300) then
                return set(a,x,"uncertain","checkNotes")
            end
            a.notice="Not saved. Check access and title."
            return a:render(x)
        end
        if #b.entries>=384 and not old then table.remove(b.entries) b.limited=true end
        merge(b,n)
        sort(b)
        b.text,b.offsets,b.pos=type(r.data.content)=="string" and r.data.content or d.content,nil,1
        b.selected,b.draft,b.query=n,nil,nil
        for i,entry in ipairs(b.entries) do if entry.id==n.id then b.index=(i+4)//5 break end end
        local ack=acknowledge(x,b)
        set(a,x,"read","editNote",ack and "Saved to Nextcloud." or "Saved, but the clip is still on the reader.")
    end)
end
local function leaveForm(a,c,b)
    b.draft=nil
    if b.selected then set(a,c,"read","editNote")
    elseif b.clip then set(a,c,"clip","useClip")
    else set(a,c,"list","newNote") end
end
function N.back(a,c,b)
    if b.page=="list" then
        if not b.query then
            if b.chunkStart and not b.loading then list(a,c,b,false,nil,true) return true end
            return false
        end
        b.query,b.index=nil,1
        set(a,c,"list","search")
    elseif b.page=="deleteClip" then set(a,c,"clip","useClip")
    elseif b.page=="clip" then
        b.clip,b.offsets=nil,nil
        set(a,c,"list","clips")
    elseif b.page=="read" then
        b.text,b.selected,b.offsets=nil,nil,nil
        set(a,c,"list",b.origin or "row1")
    elseif b.page=="form" then
        if changed(b) then set(a,c,"discard","back") else leaveForm(a,c,b) end
    else set(a,c,"form","body") end
    return true
end
function N.act(a,c,b,id)
    if id=="prevPage" or id=="nextPage" then
        if b.page=="read" or b.page=="clip" then return U.read(a,c,id) end
        return U.turn(a,c,b,id,"row1",b.cursor and function() list(a,c,b,true) end)
    end
    if id=="refresh" then list(a,c,b)
    elseif id=="newNote" then form(a,c,b)
    elseif id=="clips" then clipping(a,c,b)
    elseif id=="useClip" then
        b.draft={title=b.clip.title,category="Reading",content=b.clip.content}
        set(a,c,"form","saveNote","Save this clip to "..Text.line(a.account.name,72).."?")
    elseif id=="deleteClip" then set(a,c,"deleteClip","back")
    elseif id=="confirmDelete" then
        local ok=acknowledge(c,b)
        b.offsets=nil
        set(a,c,"list",b.clips>0 and "clips" or "newNote",ok and "Clip removed." or "Could not remove this clip.")
    elseif id=="search" then
        if b.loading then return end
        U.keyboard(a,c,"Find a note or category",b.query,112,function(_,text)
            local term=Text.line(text)
            b.query,b.index=term~="" and term or nil,1
            a.focus="row1"
        end)
    elseif id:match("^row%d") then
        if a.job then return end
        b.origin=id
        open(a,c,b,a.frame.entries[tonumber(id:sub(4))])
    elseif id=="editNote" then form(a,c,b,b.selected)
    elseif id=="body" or id=="append" then body(a,c,b,id=="append")
    elseif id=="title" or id=="category" then
        local d=b.draft
        U.keyboard(a,c,id=="title" and "Note title" or "Category",d[id],256,function(_,value)
            value=Text.line(value,256)
            if value:find("[/\\]") and id=="title" or id=="category" and ("/"..value.."/"):find("/%.%./") then
                a.notice="Use a simple name."
            else
                d[id]=value
                if id=="title" then d.auto=false end
                a.notice=nil
                a.focus="saveNote"
            end
        end)
    elseif id=="saveNote" then save(a,c,b)
    elseif id=="discard" then leaveForm(a,c,b)
    elseif id=="saveCopy" then
        b.selected=nil
        b.draft.title=Text.cut(b.draft.title,222).." (copy)"
        set(a,c,"form","saveNote","Save this as a separate note.")
    elseif id=="checkNotes" then
        b.draft,b.selected,b.text,b.query,b.clip=nil,nil,nil,nil,nil
        set(a,c,"list","refresh")
        list(a,c,b)
    end
end
function N.draw(...) return require("lib.note_views").draw(...) end
return N
