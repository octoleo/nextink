-- Small UTF-8 Markdown and plain-text resources in Files. For long text,
-- edit the visible page, preserving the prefix and suffix byte for byte.
local tr = require("lib.locale").t
local U=require("lib.section_ui")
local D=require("lib.caldav")
local Files=require("lib.file_dav")
local T=require("lib.talk")
local E={}
local function announce(a,c,text)
    a.notice=text
    a:render(c)
end
local function edit(a,c,b,append)
    local first=b.offsets[b.pos] or 1
    local last=(b.offsets[b.pos+1] or #b.text+1)-1
    if append then first,last=#b.text+1,#b.text end
    U.compose(a,c,b,append and tr("file.append") or tr("file.edit"),b.text:sub(first,last),function(_,v)
        if append and v=="" then return end
        if append and first>1 and b.text:sub(-1)~="\n" then v="\n"..v end
        local value=b.text:sub(1,first-1)..v..b.text:sub(last+1)
        if #value>65536 then a.notice=tr("file.large") return end
        if value~=b.text then
            b.text,b.dirty=value,true
            if first>#value and b.pos>1 then b.pos=b.pos-1 end
            a.focus,a.notice="saveFile",nil
        end
    end)
end
local function start(a,c,b,text,tag,create)
    local bom=text:sub(1,3)=="\239\187\191"
    if bom then text=text:sub(4) end
    local content=text:gsub("\r\n","\n")
    b.text,b.tag,b.dirty,b.create=content,tag,false,create
    b.pos,b.offsets,b.bom,b.crlf=1,{1},bom,content~=text
    b.readOnly=not create and (b.current.edit==false or not tag or #text>65536 or content:find("\r",1,true)~=nil)
    b.pageBytes=b.readOnly and 4096 or c.input.pointer and 480 or 192
    U.page(a,c,"text",b.readOnly and "back" or "editText")
    if create then edit(a,c,b) end
end
function E.open(a,c,b)
    local f=b.current
    if not f.path or f.read==false then return end
    b.loading=true
    announce(a,c,tr("file.opening"))
    a:fetch(c,"davFileRead",{root=b.root,path=f.path,optional=true},function(x,r)
        b.loading=false
        if r.error or r.status~=200 or not utf8.len(r.data) or r.data:find("%z") then
            local error=r.large and tr("file.over") or (r.error or r.status~=200) and tr("help.file.retry") or tr("help.file.utf")
            return U.page(a,x,"detail","fileQR",error)
        end
        start(a,x,b,r.data,D.tag(r.headers.etag),false)
    end)
end
local function fileName(a,c,b,folder,copy,reload,segment)
    U.keyboard(a,c,folder and tr("file.folder_name") or tr("file.name"),"",120,function(x,name)
        name=name:match("^%s*(.-)%s*$")
        if name=="" or name:find('[/\\:*?"<>|%c]') or name:find("^%.") or name:find("%.$") then
            a.notice=tr("help.file.slash")
            return
        end
        if not folder and not name:lower():match("%.md$") and not name:lower():match("%.txt$") then name=name..".md" end
        local part=segment(name)
        if not part then a.notice=tr("file.simple") return end
        local path=(copy and Files.parent(b.current.path) or b.path)..part..(folder and "/" or "")
        if not Files.valid(a.account.base,b.root,path) then a.notice=tr("file.shorter") return end
        if folder then
            b.writing=true
            announce(a,x,tr("file.creating"))
            return a:fetch(x,"davFolder",{root=b.root,path=path,optional=true},function(y,r)
                b.writing=false
                if r.status==201 then return reload(a,y,b,path) end
                announce(a,y,(r.status==405 or r.status==412) and tr("file.used") or tr("help.file.check"))
            end)
        end
        b.current={name=name,path=path,text=true}
        b.fromFile=nil
        if copy then
            b.create,b.tag=true,nil
            U.page(a,x,"text","saveFile",tr("file.separate"))
        else start(a,x,b,"",nil,true) end
    end)
end
local function clear(b)
    b.pos,b.offsets,b.text,b.pageBytes,b.dirty,b.create,b.tag,b.readOnly=nil,nil,nil,nil,nil,nil,nil,nil
end
local function save(a,c,b,reload)
    if b.readOnly or not (b.dirty or b.create) then return end
    local body=b.crlf and b.text:gsub("\n","\r\n") or b.text
    if b.bom then body="\239\187\191"..body end
    if #body>65536 then return announce(a,c,tr("file.shorten")) end
    b.writing=true
    announce(a,c,tr("ui.saving"))
    a:fetch(c,"davFileSave",{root=b.root,path=b.current.path,tag=b.tag,create=b.create,
        body=body,optional=true},function(x,r)
        b.writing=false
        if not r.error and (r.status==200 or r.status==201 or r.status==204) then
            local saved,folder=b.current.name,Files.parent(b.current.path)
            clear(b)
            b.current,b.fromFile=nil,nil
            b.savedName=saved
            return reload(a,x,b,folder)
        end
        if r.status==412 or r.status==409 or r.status==404 then
            return U.page(a,x,"fileConflict","back",tr("help.file.conflict"))
        end
        if not r.notStarted and (not r.status or r.status>=500 or r.status<300) then
            return U.page(a,x,"fileConflict","back",tr("help.file.unsure"))
        end
        announce(a,x,tr("help.file.access"))
    end)
end
function E.back(a,c,b,discard)
    if b.page=="fileConflict" or b.page=="dropText" and not discard then
        return U.page(a,c,"text","editText")
    elseif b.dirty and not discard then return U.page(a,c,"dropText","back") end
    clear(b)
    if b.fromFile then
        b.fromFile=nil
        U.page(a,c,"detail","readText")
    else
        b.current=nil
        U.page(a,c,"list",b.origin or "new")
    end
end
function E.act(a,c,b,id,reload,segment)
    if id=="makeText" or id=="makeFolder" or id=="copyFile" then
        fileName(a,c,b,id=="makeFolder",id=="copyFile",reload,segment)
    elseif (id=="editText" or id=="addText") and not b.readOnly then edit(a,c,b,id=="addText")
    elseif id=="prevPage" or id=="nextPage" then U.read(a,c,id)
    elseif id=="saveFile" then save(a,c,b,reload)
    elseif id=="dropText" then E.back(a,c,b,true) end
end
function E.draw(s,a,b)
    if b.typing then return U.editor(s,b) end
    local p,x,w=s.p,s.x,s.inner
    if b.page=="new" then
        s:header(tr("file.new_in"),nil,true)
        s:text(tr("file.into",{folder=b.caption}),x,p(116),w,p(74),"meta",true,nil,nil,true)
        if b.folder.create~=false then
            s:button("makeText",tr("file.new_text"),x,p(230),w,p(76),true,"body")
            s:center(tr("help.file.markdown"),p(316),p(115),"meta")
        end
        if b.folder.mkdir~=false then s:button("makeFolder",tr("file.new_folder"),x,p(474),w,p(76),false,"body") end
        U.footer(s,{{"back",tr("file.back")}},nil,a.notice)
    elseif b.page=="fileConflict" then
        s:header(tr("app.files"),nil,true)
        s:center(tr("file.keep"),p(230),p(86),"chat",true)
        s:center(tr("help.file.rename"),p(341),p(125),"meta")
        U.footer(s,{{"back",tr("ui.editing")},{"copyFile",tr("file.save_as")}},"back",a.notice)
    elseif b.page=="dropText" then
        s:header(tr("app.files"),nil,true)
        s:center(tr("file.drop"),p(251),p(132),"chat",true)
        U.footer(s,{{"back",tr("ui.editing")},{"dropText",tr("ui.discard")}},"back")
    else
        s:header(b.create and tr("file.new") or tr("file.text"),nil,true)
        s:text(b.current.name,x,p(92),w,p(53),"body",true)
        s:rule(p(156))
        U.content(s,b,b.text,p(177),p(410))
        if b.text=="" then s:center(tr("file.empty"),p(323),p(67),"body",true) end
        local buttons={{"editText",tr("file.page"),"small"},{"addText",tr("file.more"),"small"}}
        if b.readOnly then buttons={{"back",tr("ui.back")}} end
        if b.create or b.dirty then buttons[3]={"saveFile",tr("ui.save"),"small"}
        else buttons[#buttons+1]={"fileInfo",tr("file.info"),"small"} end
        U.footer(s,buttons,"saveFile",a.notice or
            b.readOnly and tr("ui.readhere") or b.dirty and tr("file.dirty") or tr("help.file.edits"))
    end
end
return E
