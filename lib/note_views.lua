local trn = require("lib.locale").count
local tr = require("lib.locale").t
local D=require("lib.dates")
local U=require("lib.section_ui")
local I=require("lib.ical")
local V={}
local function noteList(s,a,b)
    local p,x,w=s.p,s.x,s.inner
    s:header(tr("app.notes"),"apps",true)
    local matches={}
    local find=b.query and b.query:lower()
    for _,e in ipairs(b.entries) do
        if not find or (e.title.."\n"..e.category):lower():find(find,1,true) then matches[#matches+1]=e end
    end
    local count=#matches
    local clips=b.clips and b.clips>0
    s:button("search",b.query and tr("note.find",{q=b.query}) or tr("note.search"),x,p(94),w-p(clips and 159 or 0),p(55),false,"meta")
    if clips then s:button("clips",tr("note.clips",{n=b.clips}),x+w-p(148),p(94),p(148),p(55),false,"meta") end
    local start=U.pages(s,b,count,5,p(599),b.cursor)
    s.entries={}
    for i=1,5 do
        local entry=matches[start+i]
        if not entry then break end
        s.entries[i]=entry
        local y=p(162)+(i-1)*p(86)
        local info=entry.category~="" and entry.category or tr("app.notes")
        if entry.modified>0 then info=D.label((entry.modified//60+s.now.offset_minutes)//1440).."  ·  "..info end
        if entry.favorite then info=tr("note.star").."  ·  "..info end
        U.row(s,"row"..i,y,p(86),entry.title~="" and entry.title or tr("note.none"),info,entry.favorite)
    end
    if count==0 then
        s:center(b.loading and tr("note.loading") or a.notice and tr("app.notes") or find and tr("note.empty") or tr("note.no_notes"),p(290),p(92),"chat",true)
        if not a.notice and not b.loading then
            s:center(b.cursor and tr("note.more") or find and tr("note.clear") or
                tr("note.hint"),p(390),p(82),"meta")
        end
    end
    local status=a.notice or b.loading and tr("note.check") or b.limited and tr("note.partial") or
        (b.chunkStart and tr("note.back") or trn("note.total",count,count..(b.cursor and "+" or "")))
    U.footer(s,{{"refresh",tr("ui.refresh")},{"newNote",tr("note.add")}},"newNote",status)
end
function V.draw(s,a,b,c)
    local p,x,w=s.p,s.x,s.inner
    local d=b.draft
    if b.page=="list" then return noteList(s,a,b) end
    if b.typing then U.editor(s,b)
    elseif b.page=="clip" then
        s:header(tr("note.excerpts"),nil,true)
        s:text(b.clip.book~="" and b.clip.book or tr("note.here"),x,p(95),w,p(50),"meta",true)
        s:rule(p(154))
        U.content(s,b,b.clip.content,p(172),p(415))
        U.footer(s,{{"back",tr("ui.back")},{"deleteClip",tr("ui.remove")},{"useClip",tr("note.add")}},"useClip",
            b.clip.truncated and tr("note.cut") or tr("help.note.local"))
    elseif b.page=="deleteClip" then
        s:header(tr("note.excerpts"),nil,true)
        s:center(tr("note.remove"),p(245),p(86),"chat",true)
        s:center(tr("help.note.safe"),p(340),p(128),"meta")
        U.footer(s,{{"back",tr("note.keep")},{"confirmDelete",tr("ui.remove")}},"back")
    elseif b.page=="read" then
        local n=b.selected
        s:header(tr("app.notes"),nil,true)
        s:text(n.title,x,p(89),w,p(77),"chat",true,nil,nil,true)
        s:text(n.category~="" and n.category or tr("app.notes"),x,p(168),w,p(39),"small")
        s:rule(p(212),2)
        U.content(s,b,b.text~="" and b.text or tr("note.blank"),p(232),p(355))
        local writable=n.tag and not n.readonly and #b.text<=24576 and #n.title<=256 and #n.category<=256
        U.footer(s,writable and {{"back",tr("app.notes")},{"taskFrom",tr("task.add")},{"editNote",tr("ui.edit")}} or {{"back",tr("app.notes")},{"taskFrom",tr("task.add")}},"editNote",
            a.notice or not writable and tr("ui.readhere"))
    elseif b.page=="form" then
        s:header(b.selected and tr("note.edit") or tr("note.new"),nil,true)
        s:text(tr("ui.title"),x,p(86),w,p(41),"small",true)
        s:button("title",d.title~="" and d.title or tr("note.first"),x,p(130),w,p(57),false,"meta")
        s:text(tr("ui.text"),x,p(204),w,p(43),"small",true)
        local edit=U.editable(c,d.content)
        local active=edit and s:hit("body",x,p(253),w,p(236))
        s:rect(x,p(253),w,p(236),p(9),false,15,p(active and 4 or 2))
        s:text(d.content~="" and I.cut(d.content,1400) or tr("note.write"),x+p(13),p(262),w-p(26),p(216),"body",false,nil,nil,true)
        s:button("append",tr("note.append"),x,p(501),w,p(54),false,"meta")
        s:button("category",d.category~="" and tr("note.cat",{cat=d.category}) or tr("note.select"),x,p(573),w,p(56),false,"meta")
        U.footer(s,{{"back",tr("ui.cancel")},{"saveNote",tr("note.save")}},"saveNote",
            a.notice or (not edit and tr("help.note.extend")))
    elseif b.page=="discard" then
        s:header(tr("app.notes"),nil,true)
        s:center(tr("event.drop"),p(272),p(84),"chat",true)
        U.footer(s,{{"back",tr("ui.editing")},{"discard",tr("ui.discard")}},"back")
    elseif b.page=="conflict" or b.page=="uncertain" then
        local changed=b.page=="conflict"
        s:header(tr("app.notes"),nil,true)
        s:center(changed and tr("note.changed") or tr("note.unclear"),p(210),p(98),"chat",true)
        s:center(changed and tr("help.note.separate") or
            tr("help.note.confirm"),p(325),p(164),"meta")
        U.footer(s,{{"back",tr("ui.editing")},changed and {"saveCopy",tr("note.make")} or {"checkNotes",tr("note.list")}},"back")
    end
end
return V
