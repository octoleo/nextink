local tr=require("lib.locale").t
local U=require("lib.section_ui")
local DAV=require("lib.file_dav")
local Preview=require("lib.file_preview")
local M={}
local function size(n)
    if not n then return tr("file.no_size") end
    if n<1048576 then return tr("file.kb",{n=(n+1023)//1024}) end
    return tr("file.mb",{n=string.format("%.1f",n/1048576)})
end
local function icon(s,x,y,f)
    local p=s.p
    local function stroke(points,weight)
        for i=1,#points,2 do
            points[i],points[i+1]=x+p(points[i]),y+p(points[i+1])
        end
        s:add("polyline",points,{line_width=p(weight or 2)})
    end
    if f.folder then
        stroke({1,13,1,6,14,6,20,12,34,12,34,32,1,32,1,13,34,13},3)
    elseif f.dest=="Pushed Images" or f.mime and f.mime:match("^image/") then
        s:rect(x,y+p(5),p(34),p(28),p(3))
        stroke({2,28,10,20,16,26,24,15,33,24})
        s:rect(x+p(7),y+p(10),p(5),p(5),p(2),true)
    elseif f.dest=="Pushed Books" and not f.text then
        s:rect(x+p(4),y+p(2),p(27),p(33),p(3))
        stroke({10,2,10,34}) stroke({15,10,25,10})
    else
        stroke({21,2,4,2,4,35,30,35,30,11,21,2,21,11,30,11})
        stroke({10,19,24,19}) stroke({10,26,21,26})
    end
end
local function row(s,b,id,y,h,f)
    local p,x,w=s.p,s.x,s.inner
    if s:hit(id,x,y,w,h) then s:rect(x-p(4),y+p(2),w+p(8),h-p(4),p(8),false,15,p(3)) end
    icon(s,x+p(7),y+(h-p(37))//2,f)
    local xx=x+p(53)
    local right=p((f.folder or f.star) and 40 or 8)
    s:text(f.name,xx,y+p(4),w-p(53)-right,p(40),"body",true)
    local sub=f.folder and tr("file.folder") or (f.ext and #f.ext<=12 and f.ext:upper().."  ·  " or "")..size(f.bytes)
    if (b.mode=="recent" or b.mode=="stars") and f.path then
        local parent=DAV.relative(b.root,DAV.parent(f.path))
        if parent~="/" then sub=parent end
    end
    if f.installed then sub=sub.."  ·  "..tr("file.saved")
    elseif f.edit==false or f.folder and f.create==false then sub=sub.."  ·  "..tr("ui.readonly") end
    s:text(sub,xx,y+p(42),w-p(53)-right,h-p(46),"small")
    local cx,cy=x+w-p(19),y+h//2
    if f.star then
        local points={}
        for i=0,10 do
            local angle=(i-2.5)*math.pi/5
            local radius=p(i%2==0 and 13 or 6)
            points[#points+1]=cx+math.floor(radius*math.cos(angle)+0.5)
            points[#points+1]=cy+math.floor(radius*math.sin(angle)+0.5)
        end
        s:add("polyline",points,{line_width=p(3)})
    elseif f.folder then
        s:add("polyline",{cx-p(4),cy-p(11),cx+p(6),cy,cx-p(4),cy+p(11)},{line_width=p(3)})
    end
    s:rule(y+h)
end
local function list(s,a,b)
    local p,x,w=s.p,s.x,s.inner
    local nested=b.mode=="all" and b.path and b.path~=b.root
    s:header(nested and b.caption or tr("app.files"),"apps",true)
    if b.offline then
        s:text(tr("file.saved_books"),x,p(92),w,p(54),"body",true)
    elseif b.root then
        if nested then
            U.buttons(s,{{"up",tr("file.up"),"small"},{"root",tr("file.all"),"small"},
                {"folderInfo",tr("file.info"),"small"}},p(92),p(53))
        else
            U.buttons(s,{{"root",tr("file.all"),"small"},{"stars",tr("file.stars"),"small"},
                {"recent",tr("file.recent"),"small"}},p(92),p(53),b.mode=="all" and "root" or b.mode)
        end
    end
    s.entries={}
    local total=b.total and math.max(1,(b.total+4)//5)
    local start=U.pages(s,b,#b.items,5,p(599),b.more,b.loaded and (b.offset or 0)//5 or 0,total)
    for i=1,5 do
        local f=b.items[start+i]
        if not f then break end
        s.entries[i]=f
        row(s,b,"row"..i,p(154)+(i-1)*p(87),p(87),f)
    end
    if #b.items==0 then
        local empty=b.mode=="stars" and tr("file.no_stars") or b.mode=="recent" and tr("file.no_recent") or tr("file.empty_dir")
        s:center(b.loading and tr("file.checking") or b.offline and tr("file.no_books") or
            a.notice and "Nextcloud Files" or empty,p(275),p(103),"chat",true)
        if not b.loading and not b.offline and not b.loaded and b.path and not nested then
            s:button("folderInfo",tr("auth.code"),x+p(48),p(423),w-p(96),p(60),false,"meta")
        end
    end
    local buttons=b.offline and {{"back","Nextcloud"},{"refresh",tr("ui.refresh")}} or
        {{"offline",tr("file.books"),"small"},{"refresh",tr("ui.refresh"),"small"}}
    if b.loaded and b.mode=="all" and (b.folder.create~=false or b.folder.mkdir~=false) then
        buttons[3]={"new",tr("file.add"),"small"}
    end
    local hint=b.offline and tr("file.available") or nested and DAV.relative(b.root,b.path)
        or b.mode=="recent" and tr("help.file.recent") or b.mode=="stars" and tr("file.stars") or "Nextcloud Files"
    U.footer(s,buttons,"new",a.notice or not b.loading and hint)
end

local labels={["Pushed Books"]="file.book",["Pushed Images"]="media.image",["Pushed Fonts"]="file.font"}
local actions={["Pushed Books"]="file.read",["Pushed Images"]="app.files",["Pushed Fonts"]="file.fonts",Downloads="app.files"}
local function detail(s,a,b)
    local p,x,w=s.p,s.x,s.inner
    local f=b.current
    local saved,kind=f.installed,Preview.kind(f)
    local category=f.folder and tr("file.folder") or f.text and tr("file.text") or
        kind=="document" and tr("file.document") or kind=="image" and tr("media.image") or
        labels[f.dest] and tr(labels[f.dest]) or f.ext=="xtapp" and "InkApp" or tr("file.info")
    s:header(category,nil,true)
    s:text(f.name,x,p(94),w,p(96),"title",true,nil,nil,true)
    local description=f.folder and DAV.relative(b.root,f.path) or
        (f.ext and #f.ext<=12 and f.ext:upper().."  ·  " or "")..size(f.bytes)
    s:text(description,x,p(197),w,p(47),"meta",true)
    s:rule(p(253),2)
    local permitted=f.read~=false
    if not b.writing and f.path then
        if kind and permitted then
            s:button("preview",tr("file.preview"),x,p(276),w,p(67),true,"body")
        elseif not permitted or not (f.dest or f.text or f.folder) then
            s:center(not permitted and tr("help.file.denied") or tr("help.file.unsupported"),p(259),p(96),"meta",true)
        elseif not f.folder then
            local parent=DAV.relative(b.root,DAV.parent(f.path))
            s:text(parent=="/" and tr("file.all") or parent,x,p(268),w,p(78),"small",false,nil,nil,true)
        end
        local shortcuts={{"fileQR",tr("auth.code"),"small"}}
        if f.star~=nil and f.path~=b.root then
            shortcuts[2]={"star",f.star and tr("file.unstar") or tr("file.star"),"small"}
        end
        U.buttons(s,shortcuts,p(365),p(60))
    end
    local prompt=b.previewError
    if f.dest and permitted then
        s:text(saved and tr("file.here") or tr("file.keep_here"),x,p(444),w,p(40),"small",false,"center")
        s:text(f.dest,x,p(484),w,p(48),"body",true,"center")
        local message=tr("help.file.privacy")
        if f.ext=="xtapp" then message=tr("help.file.trust")
        elseif saved and f.dest=="Pushed Images" then message=tr("help.file.sleep") end
        s:center(message,p(534),p(110),"small")
    elseif f.path then
        local message=kind=="document" and tr("help.file.first") or tr("help.file.scan")
        s:center(message,p(461),p(159),"meta")
    end
    local buttons={{"back",tr("ui.back"),"small"}}
    if f.text and f.path and permitted then
        if not f.bytes or f.bytes<=131072 then buttons[#buttons+1]={"readText",tr("file.read"),"small"}
        else prompt=tr("file.over") end
    end
    if b.downloading then buttons={{"back",tr("file.cancel")}}
    elseif b.writing then buttons={{"back",b.starring and tr("ui.saving") or tr("file.copying")}}
    elseif saved then buttons[#buttons+1]={"openFile",tr(actions[f.dest]),"small"}
    elseif f.dest and permitted then
        if not f.bytes or f.bytes<=134217728 then
            buttons[#buttons+1]={"download",tr("ui.save"),"small"}
        else prompt=tr("file.limit") end
    end
    U.footer(s,buttons,saved and "openFile" or "download",a.notice or prompt)
end
function M.draw(s,a,b)
    if b.page=="detail" then return detail(s,a,b) end
    list(s,a,b)
end
return M
