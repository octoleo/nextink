-- A single, name-based shelf at Files/Nextink. Navigate its subfolders
-- on demand. Do not scan the user's home or download books automatically.
local D=require("lib.caldav")
local U=require("lib.section_ui")
local Transfer=require("lib.transfer")
local B={}
local base="/remote.php/dav/files/"
local function segment(id)
    if type(id)~="string" or id=="" or #id>512 then return end
    local value=id:gsub("[^%w._~%-]",function(x) return string.format("%%%02X",x:byte()) end)
    if D.validSegment(value) then return value end
end
local function name(path)
    local s=path:match("([^/]+)/?$") or ""
    s=s:gsub("%%(%x%x)",function(v) return string.char(tonumber(v,16)) end)
    if utf8.len(s) then return s end
    return "Unknown name"
end
local function valid(root,path)
    return D.safe(root) and root:match("^/remote%.php/dav/files/[^/]+/Nextink/$") and D.safe(path)
        and path:sub(1,#root)==root and path:sub(-1)=="/"
end
local function size(bytes)
    if not bytes then return "Size unknown" end
    if bytes<1048576 then return ((bytes+1023)//1024).." KB" end
    return string.format("%.1f MB",bytes/1048576)
end
local function render(a,c,b,msg)
    b.loading,b.writing=false,false
    a.notice=msg
    a:render(c)
end
local function offline(a,c,b)
    a:stop()
    b.offline,b.loading,b.index,b.items=true,false,1,{}
    local dir=c.files:folder("Pushed Books")
    local files=dir and dir:list()
    if not files then return render(a,c,b,"Could not read the card.") end
    for _,f in ipairs(files) do
        local title,ext=f.name:match("^NK %- (.+) %- %x+%.(%w+)$")
        if title and Transfer.destination(f.name)=="Pushed Books" then
            b.items[#b.items+1]={name=title.."."..ext,ext=ext,copy=f.name,bytes=f.size,installed=true,dest="Pushed Books"}
        end
    end
    table.sort(b.items,function(u,v) return u.name:lower()<v.name:lower() end)
    U.page(a,c,"list","row1")
end
local function browse(a,c,b,path,checked)
    if not valid(b.root,path) then return render(a,c,b,"Check the folder path.") end
    a:stop()
    b.loading,b.offline,b.items,b.index,b.path,b.loaded=true,false,{},1,path,false
    b.caption=path==b.root and "Nextink" or name(path)
    U.page(a,c,"list","refresh")
    a:fetch(c,"davFiles",{optional=true,path=path,method="PROPFIND",depth="1",body=
        '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getetag/></d:prop></d:propfind>'},
        function(x,r)
            if r.status==404 and path==b.root and not checked then
                -- An explicit 404 is the only reason to create. A collision
                -- means another client may already have created the folder.
                a.notice="Creating the Nextink folder…"
                a:render(x)
                return a:fetch(x,"davShelf",{method="MKCOL",path=b.root,shelf=true,optional=true},function(y,res)
                    if res.status==201 or res.status==405 or res.status==412 or res.temporary then
                        return browse(a,y,b,b.root,true)
                    end
                    render(a,y,b,"Create a Nextink folder in Files and refresh.")
                end)
            end
            if r.error then
                return render(a,x,b,r.status==404 and "Folder missing. Check Nextcloud Files." or
                    r.status==403 and "No access to this folder." or
                    r.large and "Folder too large. Try a subfolder." or "Offline. Try saved books or Refresh.")
            end
            local seen={}
            local ok,complete=pcall(D.files,a.account.base,path,r.data,function(href,folder,bytes,tag)
                if seen[href] then return true end
                if #b.items>=192 then return false end
                seen[href]=true
                local f={folder=folder,name=name(href),path=href,bytes=bytes,tag=tag}
                if not folder and not Transfer.decorate(x,a,f) then return true end
                b.items[#b.items+1]=f
                return true
            end)
            if not ok or complete==nil then b.items={} return render(a,x,b,"Could not read this folder.") end
            table.sort(b.items,function(u,v)
                if u.folder~=v.folder then return u.folder end
                return u.name:lower()<v.name:lower()
            end)
            b.loading,b.loaded=false,true
            a.focus=#b.items>0 and "row1" or "new"
            a.notice=not complete and "Partial list. Choose a smaller folder." or nil
            if b.savedName then
                a.notice="Saved to Nextcloud Files."
                for i,entry in ipairs(b.items) do
                    if entry.name==b.savedName then b.index=(i+4)//5 a.focus="row"..((i-1)%5+1) break end
                end
                b.savedName=nil
            end
            a:render(x)
        end)
end
function B.start(a,c,b)
    b.items={}
    if a.filesRoot then
        b.root=a.filesRoot
        return browse(a,c,b,b.root)
    end
    b.loading=true
    a:render(c)
    a:fetch(c,"ncUser",{optional=true},function(x,r)
        local id=not r.error and segment(r.data.id)
        if not id then return render(a,x,b,"Cannot find your Nextcloud files.") end
        b.root=base..id.."/Nextink/"
        a.filesRoot=b.root
        browse(a,x,b,b.root)
    end)
end
local function editor() return require("lib.file_edit") end
function B.back(a,c,b)
    if b.loading then a:stop() b.loading=false end
    if b.page=="detail" or b.page=="new" then
        b.current,b.fromFile=nil,nil
        U.page(a,c,"list",b.origin or "row1")
    elseif b.page~="list" then editor().back(a,c,b)
    elseif b.offline then
        if b.root then browse(a,c,b,b.path or b.root)
        else B.start(a,c,b) end
    elseif b.path and b.path~=b.root then
        browse(a,c,b,b.path:gsub("[^/]+/$",""))
    else return false end
    return true
end
function B.act(a,c,b,id)
    if b.loading and id~="offline" then return end
    if b.page~="list" and b.page~="detail" then return editor().act(a,c,b,id,browse,segment) end
    if id=="refresh" then
        if b.offline then offline(a,c,b)
        elseif b.path then browse(a,c,b,b.path)
        else B.start(a,c,b) end
    elseif id=="prevPage" or id=="nextPage" then U.turn(a,c,b,id)
    elseif id=="offline" then offline(a,c,b)
    elseif id=="root" and b.root then browse(a,c,b,b.root)
    elseif id=="up" and b.path and b.path~=b.root then browse(a,c,b,b.path:gsub("[^/]+/$",""))
    elseif id=="new" and b.loaded and not b.offline then
        b.origin="new"
        U.page(a,c,"new","makeText")
    elseif id:match("^row%d") then
        local f=a.frame.entries[tonumber(id:sub(4))]
        if f.folder then return browse(a,c,b,f.path) end
        b.current,b.origin=f,id
        if not f.dest then return editor().open(a,c,b) end
        U.page(a,c,"detail",f.installed and "openFile" or f.text and "readText" or "download")
    elseif id=="readText" then b.fromFile=true editor().open(a,c,b)
    elseif id=="download" then Transfer.install(a,c,b)
    elseif id=="openFile" then Transfer.open(a,c,b) end
end
local labels={["Pushed Books"]="Book",["Pushed Images"]="Image",["Pushed Fonts"]="Font",Downloads="InkApp"}
local actions={["Pushed Books"]="Read",["Pushed Images"]="Files",["Pushed Fonts"]="Fonts",Downloads="Files"}
local function detail(s,a,b)
    local p,x,w=s.p,s.x,s.inner
    local f=b.current
    local saved=f.installed
    s:header(f.text and "Text file" or labels[f.dest],nil,true)
    s:text(f.name,x,p(106),w,p(145),"title",true,nil,nil,true)
    s:text(size(f.bytes),x,p(266),w,p(48),"body",true)
    s:rule(p(342),2)
    s:text(saved and "On this reader" or "Save to this reader",x,p(366),w,p(54),"meta")
    s:text(f.dest,x,p(424),w,p(56),"chat",true)
    local message="Copies stay on the card after sign-out and can be opened without your PIN."
    if f.ext=="xtapp" then message="Install manually from Downloads. Only install apps you trust."
    elseif saved and f.dest=="Pushed Images" then message="Choose an image from Pushed Images in your reader’s sleep settings." end
    s:text(message,x,p(487),w,p(143),"meta",false,nil,nil,true)
    local buttons={{"back","Back"}}
    if f.text and f.path and (not f.bytes or f.bytes<=131072) then buttons[#buttons+1]={"readText","Text"} end
    if b.downloading then buttons={{"back","Cancel download"}}
    elseif b.writing then buttons={{"back","Copying…"}}
    elseif saved then buttons[#buttons+1]={"openFile",actions[f.dest]}
    elseif not f.bytes or f.bytes<=134217728 then buttons[#buttons+1]={"download",f.ext=="xtapp" and "Save" or "Install"} end
    U.footer(s,buttons,saved and "openFile" or "download",a.notice or not saved and f.bytes and f.bytes>134217728 and "Over the 128 MB limit.")
end
function B.draw(s,a,b,c)
    if b.page=="detail" then return detail(s,a,b) end
    if b.page~="list" then return editor().draw(s,a,b,c) end
    local p,x,w=s.p,s.x,s.inner
    s:header("Files","apps",true)
    local up=not b.offline and b.path and b.path~=b.root
    s:text(b.offline and "Saved books" or b.caption or "Nextink",x,p(92),w-p(up and 211 or 0),p(55),"body",true)
    if up then
        s:button("up","Up",x+w-p(201),p(92),p(72),p(52),false,"small")
        s:button("root","Nextink",x+w-p(119),p(92),p(119),p(52),false,"small")
    end
    local start=U.pages(s,b,#b.items,5,p(599))
    s.entries={}
    for i=1,5 do
        local f=b.items[start+i]
        if not f then break end
        s.entries[i]=f
        local sub=f.folder and "Folder    ›" or f.ext:upper().."  ·  "..size(f.bytes)..(f.installed and "  ·  Saved" or "")
        U.row(s,"row"..i,p(157+(i-1)*86),p(86),f.name,sub)
    end
    if #b.items==0 then
        s:center(b.loading and "Checking files…" or b.offline and "No books saved" or a.notice and "Nextcloud Files" or "No supported files",
            p(277),p(110),"chat",true)
        if not b.offline and not a.notice and not b.loading then
            s:center("Add files to the Nextink folder in Nextcloud, or create a text file here.",p(396),p(143),"meta")
        end
    end
    local buttons=b.offline and {{"back","Nextcloud"},{"refresh","Refresh"}} or {{"offline","Books","small"},{"refresh","Refresh","small"}}
    if b.loaded and not b.offline then buttons[3]={"new","+ New","small"} end
    U.footer(s,buttons,"new",a.notice or (b.offline and "Available on this reader" or
        not b.loading and "Nextcloud Files  ·  Nextink"))
end
return B
