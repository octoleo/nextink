-- One directory (or an explicit Recent/Favourites view) at a time. No
-- recursive walk, app-owned cloud folder, or persistent filenames.
local tr=require("lib.locale").t
local DAV=require("lib.file_dav")
local U=require("lib.section_ui")
local Transfer=require("lib.transfer")
local Preview=require("lib.file_preview")
local B={}
local function editor() return require("lib.file_edit") end
local function position(b,focus)
    return {path=b.path,mode=b.mode,index=b.index,focus=focus,offset=b.offset,
        folder=b.folder,token=b.token,total=b.total,compact=b.compact}
end
local function push(b,focus)
    if not b.path or not b.loaded then return end
    if #b.trail>=12 then table.remove(b.trail,1) end
    b.trail[#b.trail+1]=position(b,focus)
end
local function prepare(a,c,b)
    local start=(b.index-1)*5
    -- Checking the card for every item in a large directory is slow. Do
    -- it only for visible rows, outside on_draw, and never for folders.
    for i=start+1,math.min(#b.items,start+5) do
        Transfer.decorate(c,a,b.items[i])
    end
end
local function show(a,c,b,pos,result)
    b.loading,b.loaded,b.items=false,true,result.items
    b.folder=result.self or pos.folder or {path=b.path,name=b.caption,folder=true}
    b.offset,b.total,b.more=result.offset or 0,result.total,result.more
    b.compact,b.token=result.compact,result.token
    b.index=math.min(pos.index or 1,math.max(1,(#b.items+4)//5))
    local focus=pos.focus or (#b.items>0 and "row1" or b.mode=="all" and b.folder.create~=false and "new" or "refresh")
    local notice=result.partial and tr("help.file.partial") or nil
    if b.savedName then
        notice=tr("file.saved_nc")
        for i,entry in ipairs(b.items) do
            if entry.name==b.savedName then b.index=(i+4)//5 focus="row"..((i-1)%5+1) break end
        end
        b.savedName=nil
    end
    prepare(a,c,b)
    U.page(a,c,"list",focus,notice)
end
local function offline(a,c,b)
    local dir=c.files:folder("Pushed Books")
    local files=dir and dir:list()
    if not files then
        b.loading=false
        return U.page(a,c,"list","refresh",tr("file.no_card"))
    end
    local items={}
    for _,f in ipairs(files) do
        local title,ext=f.name:match("^NK %- (.+) %- %x+%.(%w+)$")
        if title and Transfer.destination(f.name)=="Pushed Books" then
            items[#items+1]={name=title.."."..ext,ext=ext,copy=f.name,bytes=f.size,installed=true,dest="Pushed Books"}
        end
        if #items>=512 then break end
    end
    table.sort(items,function(u,v) return u.name:lower()<v.name:lower() end)
    show(a,c,b,{}, {items=items,total=#items})
end
local function cacheKey(b)
    return b.mode..":"..b.offset..":"..b.path
end
local function store(b,c,result)
    -- At most three short-lived batches of metadata, released on leaving
    -- Files. Never cache text, image bytes or QR codes here.
    if #result.items>DAV.batch then return end
    if #b.cache>=3 then table.remove(b.cache,1) end
    b.cache[#b.cache+1]={key=cacheKey(b),time=c.clock:millis(),result=result}
end
local function cached(b,c)
    local key=cacheKey(b)
    for i=#b.cache,1,-1 do
        local entry=b.cache[i]
        if ((c.clock:millis()-entry.time)&0x7fffffff)>45000 then table.remove(b.cache,i)
        elseif entry.key==key then
            table.remove(b.cache,i)
            b.cache[#b.cache+1]=entry
            return entry.result
        end
    end
end
local function problem(a,c,b,r)
    b.loading,b.loaded,b.items,b.cache=false,false,{},{}
    local message=r.status==404 and (b.mode~="all" and tr("help.file.unavailable") or tr("help.file.missing")) or
        (r.status==401 or r.status==403) and tr("file.denied") or r.large and tr("help.file.huge") or
        r.temporary and tr("help.file.offline") or tr("file.unreadable")
    if b.savedName then message=tr("file.saved_nc") b.savedName=nil end
    U.page(a,c,"list","refresh",message)
end
local function browse(a,c,b,pos,refresh)
    local path=pos.path or b.root
    local mode=pos.mode or "all"
    if mode~="offline" and (not DAV.valid(a.account.base,b.root,path) or path:sub(-1)~="/") then
        a.notice=tr("file.path")
        return a:render(c)
    end
    a:stop()
    c.budget:extend()
    b.mode,b.path,b.offset,b.index=mode,path,pos.offset or 0,1
    b.items,b.current,b.fromFile,b.previewError,b.folder={},nil,nil,nil,pos.folder
    b.token,b.total,b.more,b.compact=nil,nil,nil,nil
    b.loading,b.loaded,b.offline=true,false,mode=="offline"
    b.refreshStars=nil
    b.caption=b.offline and tr("file.saved_books") or mode=="recent" and tr("file.recent") or
        mode=="stars" and tr("file.stars") or path==b.root and tr("file.all") or DAV.name(path)
    if b.offline then return offline(a,c,b) end
    if refresh then b.cache={} end
    local hit=cached(b,c)
    if hit then return show(a,c,b,pos,hit) end
    U.page(a,c,"list","refresh")
    local opts={optional=true,root=b.root,path=path,offset=b.offset,favourites=mode=="stars",
        token=pos.token,total=pos.total,compact=pos.compact}
    local function done(x,r)
        if r.error then
            if r.large and mode=="all" and not opts.compact then
                -- A server without X-NC-Paginate can return a huge body.
                -- Request names and types only, then stat the chosen file.
                opts.compact,opts.token=true,nil
                return a:fetch(x,"davFiles",opts,done)
            end
            return problem(a,x,b,r)
        end
        local ok,result
        if mode=="recent" then ok,result=pcall(DAV.recent,a.account.base,b.root,r.data)
        elseif r.status==207 then ok,result=pcall(DAV.parse,a.account.base,opts,r) end
        r.data=nil
        if x.gc then x.gc:collect() end
        if not ok or not result then return problem(a,x,b,{large=not ok and result~=nil}) end
        if b.offset>0 and #result.items==0 and not result.more then
            return browse(a,x,b,{mode=mode,path=path},true)
        end
        store(b,x,result)
        show(a,x,b,pos,result)
    end
    a:fetch(c,mode=="recent" and "ncRecent" or "davFiles",opts,done)
end
function B.start(a,c,b)
    b.items,b.cache,b.trail,b.mode,b.offset={},{},{},"all",0
    if a.filesRoot then
        b.root=a.filesRoot
        return browse(a,c,b,{})
    end
    b.loading=true
    a:render(c)
    a:fetch(c,"ncUser",{optional=true},function(x,r)
        local root=not r.error and DAV.root(r.data.id)
        if not root or not DAV.valid(a.account.base,root,root) then
            b.loading=false
            return U.page(a,x,"list","refresh",tr("file.no_files"))
        end
        b.root,a.filesRoot=root,root
        browse(a,x,b,{})
    end)
end
local function turn(a,c,b,id)
    local back=id=="prevPage"
    if (back and b.index==1 and b.offset>0) or (not back and b.index==a.frame.pages and b.more) then
        local pos=position(b)
        pos.index=back and DAV.batch//5 or 1
        pos.offset=b.offset+(back and -DAV.batch or DAV.batch)
        return browse(a,c,b,pos)
    end
    b.index=math.max(1,math.min(a.frame.pages or 1,b.index+(back and -1 or 1)))
    if c.gc and (not c.gc.count or c.gc:count()>1500000) then c.gc:collect() end
    prepare(a,c,b)
    a.focus="row1"
    a:render(c)
end
-- A folder can contain hundreds of screens. Jump straight to a batch
-- using the server cursor, or stay entirely local for an in-memory list.
local function jump(a,c,b)
    local pages=(b.total+4)//5
    local hint=tr("ui.page",{n="1–"..pages})
    U.keyboard(a,c,hint,"",9,function(x,answer)
        local n=tonumber(answer:match("^%s*(%d+)%s*$") or "")
        if not n or n<1 or n>pages then a.notice=hint return end
        local first=(n-1)*5
        if first>=b.offset and first<b.offset+#b.items then
            b.index=(first-b.offset)//5+1
            prepare(a,x,b)
            a.focus,a.notice="row1",nil
        elseif b.mode=="all" then
            local pos=position(b)
            pos.offset,pos.index=(first//DAV.batch)*DAV.batch,(first%DAV.batch)//5+1
            browse(a,x,b,pos)
        end
    end)
end
local function reload(a,c,b,path)
    if path~=b.path then
        if b.page=="new" then push(b,"new") else b.trail={} end
    end
    b.writing=false
    browse(a,c,b,{path=path},true)
end
local function selectFile(a,c,b,f,origin)
    Transfer.decorate(c,a,f)
    b.current,b.origin,b.previewError=f,origin,nil
    local short=not f.bytes or f.bytes<=131072
    if f.text and not f.dest and short and f.read~=false then return editor().open(a,c,b) end
    local focus=f.installed and "openFile" or f.read==false and "fileQR" or Preview.kind(f) and "preview"
        or f.text and short and "readText" or f.dest and "download" or "fileQR"
    U.page(a,c,"detail",focus)
end
local function open(a,c,b,f,id)
    if f.folder then
        push(b,id)
        return browse(a,c,b,{path=f.path,folder=f})
    end
    if not b.compact then return selectFile(a,c,b,f,id) end
    b.loading,b.origin,a.notice=true,id,tr("file.opening")
    a:render(c)
    local opts={root=b.root,path=f.path,stat=true,optional=true}
    a:fetch(c,"davFiles",opts,function(x,r)
        b.loading=false
        local ok,item=pcall(DAV.parse,a.account.base,opts,r)
        if not ok or not item or item.folder then
            return U.page(a,x,"list",id,tr("help.file.retry"))
        end
        selectFile(a,x,b,item,id)
    end)
end
local function star(a,c,b)
    local f=b.current
    if not f or not f.path or f.path==b.root or f.star==nil then return end
    b.starring,b.writing,a.notice=true,true,tr("ui.saving")
    a:render(c)
    a:fetch(c,"davFileStar",{optional=true,root=b.root,path=f.path,star=not f.star},function(x,r)
        b.writing,b.starring=false,false
        local ok,saved=pcall(DAV.starred,a.account.base,b.root,f,r)
        if ok and saved then
            f.star=not f.star
            b.cache={}
            b.refreshStars=b.mode=="stars"
            a.notice=tr("file.saved_nc")
        else a.notice=tr("help.file.access") end
        a:render(x)
    end)
end

function B.back(a,c,b)
    if b.loading then
        a:stop()
        b.loading=false
        if b.page=="list" and b.loaded then
            b.current=nil
            U.page(a,c,"list",b.origin or "row1")
            return true
        end
    end
    if b.page=="preview" or b.page=="fileQR" then
        Preview.close(b)
        U.page(a,c,"detail",b.page)
    elseif b.page=="detail" or b.page=="new" then
        b.current,b.fromFile,b.previewError=nil,nil,nil
        if b.refreshStars then
            b.refreshStars=nil
            browse(a,c,b,{mode="stars"},true)
        else U.page(a,c,"list",b.origin or "row1") end
    elseif b.page~="list" then editor().back(a,c,b)
    elseif #b.trail>0 then browse(a,c,b,table.remove(b.trail))
    elseif b.offline and not b.root then B.start(a,c,b)
    elseif b.mode~="all" then browse(a,c,b,{})
    elseif b.path and b.path~=b.root then browse(a,c,b,{path=DAV.parent(b.path)})
    else return false end
    return true
end
function B.act(a,c,b,id)
    if b.loading and id~="offline" then return end
    if b.page=="detail" then
        if id=="preview" then Preview.open(a,c,b)
        elseif id=="fileQR" then Preview.qr(a,c,b)
        elseif id=="star" then star(a,c,b)
        elseif id=="readText" then b.fromFile=true editor().open(a,c,b)
        elseif id=="download" then Transfer.install(a,c,b)
        elseif id=="openFile" then Transfer.open(a,c,b) end
        return
    elseif b.page~="list" then
        if id=="fileInfo" and b.page=="text" and not b.create and not b.dirty then
            b.fromFile=true
            return editor().back(a,c,b)
        end
        return editor().act(a,c,b,id,reload,DAV.segment)
    end
    if id=="refresh" then
        if b.offline then offline(a,c,b)
        elseif b.path then browse(a,c,b,{path=b.path,mode=b.mode,index=b.index,offset=b.offset,folder=b.folder},true)
        else B.start(a,c,b) end
    elseif id=="prevPage" or id=="nextPage" then turn(a,c,b,id)
    elseif id=="goPage" and b.total then jump(a,c,b)
    elseif id=="offline" then push(b,id) browse(a,c,b,{mode="offline",path=b.path})
    elseif (id=="root" or id=="stars" or id=="recent") and b.root then
        b.trail={}
        browse(a,c,b,{mode=id=="root" and "all" or id})
    elseif id=="up" and b.path and b.path~=b.root then
        local parent=DAV.parent(b.path)
        local prior=b.trail[#b.trail]
        if prior and prior.path==parent and prior.mode=="all" then B.back(a,c,b)
        else b.trail={} browse(a,c,b,{path=parent}) end
    elseif id=="folderInfo" and b.path then
        selectFile(a,c,b,b.folder or {path=b.path,name=b.caption,folder=true},id)
    elseif id=="new" and b.loaded and b.mode=="all" and (b.folder.create~=false or b.folder.mkdir~=false) then
        b.origin="new"
        U.page(a,c,"new",b.folder.create==false and "makeFolder" or "makeText")
    elseif id:match("^row%d$") and a.frame.entries then
        local f=a.frame.entries[tonumber(id:sub(4))]
        if f then open(a,c,b,f,id) end
    end
end
function B.draw(s,a,b,c)
    if b.page=="preview" or b.page=="fileQR" then return Preview.draw(s,a,b,c) end
    if b.page=="list" or b.page=="detail" then return require("lib.file_views").draw(s,a,b,c) end
    editor().draw(s,a,b,c)
end
return B
