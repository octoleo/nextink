local D=require("lib.dates")
local U=require("lib.section_ui")
local I=require("lib.ical")
local V={}
local function noteList(s,a,b)
    local p,x,w=s.p,s.x,s.inner
    s:header("Notes","apps",true)
    local matches={}
    local find=b.query and b.query:lower()
    for _,e in ipairs(b.entries) do
        if not find or (e.title.."\n"..e.category):lower():find(find,1,true) then matches[#matches+1]=e end
    end
    local count=#matches
    local clips=b.clips and b.clips>0
    s:button("search",b.query and "Find · "..b.query or "Find a note",x,p(94),w-p(clips and 159 or 0),p(55),false,"meta")
    if clips then s:button("clips","Clips · "..b.clips,x+w-p(148),p(94),p(148),p(55),false,"meta") end
    local start=U.pages(s,b,count,5,p(599),b.cursor)
    s.entries={}
    for i=1,5 do
        local entry=matches[start+i]
        if not entry then break end
        s.entries[i]=entry
        local y=p(162+(i-1)*86)
        local info=entry.category~="" and entry.category or "Notes"
        if entry.modified>0 then info=D.label((entry.modified//60+s.now.offset_minutes)//1440).."  ·  "..info end
        if entry.favorite then info="Favorite  ·  "..info end
        U.row(s,"row"..i,y,p(86),entry.title~="" and entry.title or "Untitled",info,entry.favorite)
    end
    if count==0 then
        s:center(b.loading and "Loading notes…" or a.notice and "Notes" or find and "No matches" or "No notes yet",p(290),p(92),"chat",true)
        if not a.notice and not b.loading then
            s:center(b.cursor and "Choose More to search the next page." or find and "Use Back to clear your search." or
                "Choose + Note to get started.",p(390),p(82),"meta")
        end
    end
    local status=a.notice or b.loading and "Checking notes…" or b.limited and "Showing a selection of notes." or
        (b.chunkStart and "Back for earlier notes" or count..(b.cursor and "+" or "")..(count==1 and " note" or " notes"))
    U.footer(s,{{"refresh","Refresh"},{"newNote","+ Note"}},"newNote",status)
end
function V.draw(s,a,b,c)
    local p,x,w=s.p,s.x,s.inner
    local d=b.draft
    if b.page=="list" then return noteList(s,a,b) end
    if b.typing then U.editor(s,b)
    elseif b.page=="clip" then
        s:header("Reading clips",nil,true)
        s:text(b.clip.book~="" and b.clip.book or "From this reader",x,p(95),w,p(50),"meta",true)
        s:rule(p(154))
        U.content(s,b,b.clip.content,p(172),p(415))
        U.footer(s,{{"back","Back"},{"deleteClip","Remove"},{"useClip","+ Note"}},"useClip",
            b.clip.truncated and "The reader shortened this selection." or "On this reader until you save a note.")
    elseif b.page=="deleteClip" then
        s:header("Reading clips",nil,true)
        s:center("Remove this clip?",p(245),p(86),"chat",true)
        s:center("Your book and any notes already saved will stay in place.",p(340),p(128),"meta")
        U.footer(s,{{"back","Keep clip"},{"confirmDelete","Remove"}},"back")
    elseif b.page=="read" then
        local n=b.selected
        s:header("Notes",nil,true)
        s:text(n.title,x,p(89),w,p(77),"chat",true,nil,nil,true)
        s:text(n.category~="" and n.category or "Notes",x,p(168),w,p(39),"small")
        s:rule(p(212),2)
        U.content(s,b,b.text~="" and b.text or "(Empty note)",p(232),p(355))
        local writable=n.tag and not n.readonly and #b.text<=24576 and #n.title<=256 and #n.category<=256
        U.footer(s,writable and {{"back","Notes"},{"taskFrom","+ Task"},{"editNote","Edit"}} or {{"back","Notes"},{"taskFrom","+ Task"}},"editNote",
            a.notice or not writable and "Read only on this reader")
    elseif b.page=="form" then
        s:header(b.selected and "Edit note" or "New note",nil,true)
        s:text("Title",x,p(86),w,p(41),"small",true)
        s:button("title",d.title~="" and d.title or "From the first line",x,p(130),w,p(57),false,"meta")
        s:text("Text",x,p(204),w,p(43),"small",true)
        local edit=U.editable(c,d.content)
        local active=edit and s:hit("body",x,p(253),w,p(236))
        s:rect(x,p(253),w,p(236),p(9),false,15,p(active and 4 or 2))
        s:text(d.content~="" and I.cut(d.content,1400) or "Write a note…",x+p(13),p(262),w-p(26),p(216),"body",false,nil,nil,true)
        s:button("append","+ Add text",x,p(501),w,p(54),false,"meta")
        s:button("category",d.category~="" and "Category · "..d.category or "Choose category",x,p(573),w,p(56),false,"meta")
        U.footer(s,{{"back","Cancel"},{"saveNote","Save note"}},"saveNote",
            a.notice or (not edit and "Use Add text to extend a longer note."))
    elseif b.page=="discard" then
        s:header("Notes",nil,true)
        s:center("Discard your changes?",p(272),p(84),"chat",true)
        U.footer(s,{{"back","Keep editing"},{"discard","Discard"}},"back")
    elseif b.page=="conflict" or b.page=="uncertain" then
        local changed=b.page=="conflict"
        s:header("Notes",nil,true)
        s:center(changed and "Note changed elsewhere" or "Save unconfirmed",p(210),p(98),"chat",true)
        s:center(changed and "Your draft is still here. Save it as a separate note to keep both versions." or
            "Check Notes before trying again. Going to the list closes this draft.",p(325),p(164),"meta")
        U.footer(s,{{"back","Keep editing"},changed and {"saveCopy","Make copy"} or {"checkNotes","Check list"}},"back")
    end
end
return V
