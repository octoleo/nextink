-- Small UTF-8 Markdown and plain-text resources in Files. For long text,
-- edit the visible page, preserving the prefix and suffix byte for byte.
local U=require("lib.section_ui")
local D=require("lib.caldav")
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
    U.compose(a,c,b,append and "Add text" or "Edit text",b.text:sub(first,last),function(_,v)
        if append and v=="" then return end
        if append and first>1 and b.text:sub(-1)~="\n" then v="\n"..v end
        local value=b.text:sub(1,first-1)..v..b.text:sub(last+1)
        if #value>65536 then a.notice="The file would exceed 64 KB." return end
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
    b.readOnly=not create and (not tag or #text>65536 or content:find("\r",1,true)~=nil)
    b.pageBytes=b.readOnly and 4096 or c.input.pointer and 480 or 192
    U.page(a,c,"text",b.readOnly and "back" or "editText")
    if create then edit(a,c,b) end
end
function E.open(a,c,b)
    local f=b.current
    b.loading=true
    announce(a,c,"Opening file…")
    a:fetch(c,"davFileRead",{path=f.path,textFile=true,method="GET",optional=true},function(x,r)
        b.loading=false
        if r.error then return announce(a,x,r.large and "Text exceeds 128 KB." or "Cannot open file. Try Refresh.") end
        if not utf8.len(r.data) or r.data:find("%z") then return announce(a,x,"Use a UTF-8 text file.") end
        start(a,x,b,r.data,D.tag(r.headers.etag),false)
    end)
end
local function fileName(a,c,b,folder,copy,reload,segment)
    U.keyboard(a,c,folder and "Folder name" or "File name (.md by default)","",120,function(x,name)
        name=name:match("^%s*(.-)%s*$")
        if name=="" or name:find('[/\\:*?"<>|%c]') or name:find("^%.") or name:find("%.$") then
            a.notice="Use a simple name without slashes."
            return
        end
        if not folder and not name:lower():match("%.md$") and not name:lower():match("%.txt$") then name=name..".md" end
        local part=segment(name)
        if not part then a.notice="Use a simpler name." return end
        local path=b.path..part..(folder and "/" or "")
        if not D.safe(path) or #a.account.base+#path>1024 then a.notice="Choose a shorter name." return end
        if folder then
            b.writing=true
            announce(a,x,"Creating folder…")
            return a:fetch(x,"davFolder",{path=path,method="MKCOL",shelf=true,optional=true},function(y,r)
                b.writing=false
                if r.status==201 then return reload(a,y,b,path) end
                announce(a,y,(r.status==405 or r.status==412) and "Name already in use." or "Check Files before retrying.")
            end)
        end
        b.current={name=name,path=path,text=true}
        b.fromFile=nil
        if copy then
            b.create,b.tag=true,nil
            U.page(a,x,"text","saveFile","Save as a separate file.")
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
    if #body>65536 then return announce(a,c,"Shorten the file to 64 KB.") end
    b.writing=true
    announce(a,c,"Saving…")
    a:fetch(c,"davFileSave",{path=b.current.path,textFile=true,tag=b.tag,create=b.create,
        body=body,method="PUT",optional=true},function(x,r)
        b.writing=false
        if not r.error and (r.status==200 or r.status==201 or r.status==204) then
            local saved=b.current.name
            clear(b)
            b.current,b.fromFile=nil,nil
            b.savedName=saved
            return reload(a,x,b,b.path)
        end
        if r.status==412 or r.status==409 or r.status==404 then
            return U.page(a,x,"fileConflict","back","Name in use or file changed elsewhere.")
        end
        if not r.notStarted and (not r.status or r.status>=500 or r.status<300) then
            return U.page(a,x,"fileConflict","back","Save unconfirmed. Check Nextcloud.")
        end
        announce(a,x,"Could not save. Check your access.")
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
    elseif id=="editText" or id=="addText" then edit(a,c,b,id=="addText")
    elseif id=="prevPage" or id=="nextPage" then U.read(a,c,id)
    elseif id=="saveFile" then save(a,c,b,reload)
    elseif id=="dropText" then E.back(a,c,b,true) end
end
function E.draw(s,a,b)
    if b.typing then return U.editor(s,b) end
    local p,x,w=s.p,s.x,s.inner
    if b.page=="new" then
        s:header("New in Files",nil,true)
        s:text("Create in "..b.caption,x,p(116),w,p(74),"meta",true,nil,nil,true)
        s:button("makeText","New text file",x,p(230),w,p(76),true,"body")
        s:center("Markdown by default. End the name in .txt for plain text.",p(316),p(115),"meta")
        s:button("makeFolder","New folder",x,p(474),w,p(76),false,"body")
        U.footer(s,{{"back","Back to Files"}},nil,a.notice)
    elseif b.page=="fileConflict" then
        s:header("Files",nil,true)
        s:center("Keep both versions?",p(230),p(86),"chat",true)
        s:center("Give your draft another name to save a separate copy.",p(341),p(125),"meta")
        U.footer(s,{{"back","Keep editing"},{"copyFile","Save as…"}},"back",a.notice)
    elseif b.page=="dropText" then
        s:header("Files",nil,true)
        s:center("Discard unsaved text?",p(251),p(132),"chat",true)
        U.footer(s,{{"back","Keep editing"},{"dropText","Discard"}},"back")
    else
        s:header(b.create and "New file" or "Text file",nil,true)
        s:text(b.current.name,x,p(92),w,p(53),"body",true)
        s:rule(p(156))
        U.content(s,b,b.text,p(177),p(410))
        if b.text=="" then s:center("Empty file",p(323),p(67),"body",true) end
        local buttons={{"editText","Edit page","small"},{"addText","+ Text","small"}}
        if b.create or b.dirty then buttons[3]={"saveFile","Save","small"} end
        U.footer(s,b.readOnly and {{"back","Back"}} or buttons,"saveFile",a.notice or
            b.readOnly and "Read only on this reader" or b.dirty and "Unsaved changes" or "Edits are saved to Nextcloud Files.")
    end
end
return E
