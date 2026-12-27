-- Move a specifically chosen version into a native card folder. Download
-- first to unique temporary names, never directly over a user's file.
local T=require("lib.talk")
local M={}
local formats={epub="Pushed Books",txt="Pushed Books",xtc="Pushed Books",xtch="Pushed Books",
    xtcz="Pushed Books",jpg="Pushed Images",jpeg="Pushed Images",png="Pushed Images",
    bmp="Pushed Images",xtg="Pushed Images",xth="Pushed Images",ttf="Pushed Fonts",xtapp="Downloads"}
local max=128*1048576
local part=4*1048576
function M.destination(path)
    return formats[path:lower():match("%.([%w]+)$")]
end
function M.decorate(c,a,f)
    f.ext=f.name:lower():match("%.([%w]+)$")
    f.text=f.ext=="md" or f.ext=="txt"
    f.dest=formats[f.ext]
    if f.dest then
        local raw=a.account.base.."\0"..f.path.."\0"..(f.tag or tostring(f.bytes))
        local id=c.hex:encode(c.hash:sha256(raw)):sub(1,14)
        local title=f.name:sub(1,-#f.ext-2):gsub('[%c/\\:*?"<>|~]'," "):gsub("%s+"," "):gsub("^[. ]+","")
        local prefix="NK - "..T.cut(title~="" and title or "File",90).." - "..id
        local folder=c.files:folder(f.dest)
        -- Power loss during a multi-block copy can leave an incomplete
        -- public file. Offer a different name without touching that file.
        for i=0,8 do
            f.copy=prefix..(i==0 and "" or tostring(i)).."."..f.ext
            if not folder or not folder:exists(f.copy) then break end
            if not f.bytes or folder:size(f.copy)==f.bytes then f.installed=true break end
        end
    end
    return f.text or f.dest
end
local function valid(ext,h)
    if not h or #h==0 then return false end
    if ext=="epub" then return h:sub(1,4)=="PK\3\4" and h:find("mimetypeapplication/epub+zip",1,true) end
    if ext=="txt" then return not h:find("%z") and not h:lower():find("^%s*<!doctype html") end
    if ext=="png" then return h:sub(1,8)=="\137PNG\r\n\26\n" end
    if ext=="jpg" or ext=="jpeg" then return h:sub(1,3)=="\255\216\255" end
    if ext=="bmp" then return h:sub(1,2)=="BM" end
    if ext=="ttf" then return h:sub(1,4)=="\0\1\0\0" or h:sub(1,4)=="true" end
    if ext=="xtapp" then return #h>=128 and h:sub(1,4)=="XTAP" end
    -- XTC variants share the first two magic bytes. Some e-ink images
    -- have a model-specific header. Leave final decoding to the firmware.
    if ext=="xtc" or ext=="xtch" or ext=="xtcz" then return h:sub(1,2)=="XT" end
    return (ext=="xtg" or ext=="xth") and #h>=16 and h:sub(1,2)=="XT"
end
local function temp(t,i)
    return "nextink-"..t.id.."-"..i..".part"
end
function M.cleanup(c)
    local t=c.state.transfer
    if type(t)~="table" or type(t.id)~="string" or #t.id~=24 or t.id:find("[^%x]") or
        type(t.n)~="number" or t.n<1 or t.n>32 then c.state.transfer=nil return true end
    local ok=true
    for i=1,t.n do
        local file=temp(t,i)
        if c.files:exists(file) and not c.files:remove(file) then ok=false end
    end
    if ok then c.state.transfer=nil end
    return ok
end
local function done(a,c,b,msg)
    b.writing,b.downloading,b.progress=false,false,nil
    c.device:keep_awake(0)
    if not M.cleanup(c) then msg="Check the card for temporary files." end
    a.notice=msg
    a:render(c)
end
function M.cancel(a,c,b)
    if not b.downloading then return end
    a:stop()
    done(a,c,b,"Download cancelled.")
end
function M.install(a,c,b)
    local f=b.current
    local dir=f.dest and c.files:folder(f.dest)
    local function fail(msg) a.notice=msg a:render(c) end
    if not f.path or not f.copy or not dir then return fail("No storage card available.") end
    if dir:exists(f.copy) then return fail("File already exists. Check the card.") end
    local bytes=f.bytes
    if bytes and (bytes<=0 or bytes>max) then return fail("Choose a file of up to 128 MB.") end
    local split=bytes and bytes>8388608
    if split and not f.tag then return fail("This server cannot verify large downloads.") end
    local nonce=c.random:bytes(12)
    if not nonce or not M.cleanup(c) then return fail("Check the storage card.") end
    local t={id=c.hex:encode(nonce),n=split and (bytes+part-1)//part or 1}
    for i=1,t.n do
        if c.files:exists(temp(t,i)) then return fail("Try installing again.") end
    end
    c.state.transfer=t
    if not c:save_state() then c.state.transfer=nil return fail("Check the storage card.") end
    b.writing,b.downloading,a.focus=true,true,"back"
    local function progress(x,s)
        if a.notice==s then return end
        a.notice=s
        a:render(x)
    end
    local function problem(x) done(a,x,b,"Copy interrupted. Check the storage card.") end
    -- Each callback copies at most 128 KB, releasing the heap and
    -- allowing the display to update between blocks.
    local pos=0
    local function copy(x)
        if a.panel~=b or x.state.transfer~=t then return end
        x.budget:extend()
        if pos==0 and dir:exists(f.copy) or pos>0 and dir:size(f.copy)~=pos then return problem(x) end
        -- Keep at most one 64 KB block live. Concatenating four reads
        -- can consume most of a Classic's minimum 2 MB Lua heap.
        for _=1,2 do
            local n=math.min(65536,bytes-pos)
            local src=temp(t,split and pos//part+1 or 1)
            local offset=split and pos%part or pos
            local block=x.files:read(src,offset,n)
            if not block or #block~=n then return problem(x) end
            local ok
            if pos==0 then ok=dir:write(f.copy,block)
            else ok=dir:append(f.copy,block) end
            if not ok then return problem(x) end
            pos=pos+n
            if pos==bytes then break end
        end
        if x.gc and (pos==bytes or pos%524288==0) then x.gc:collect() end
        if pos==bytes then
            if dir:size(f.copy)~=bytes then return problem(x) end
            f.installed=true
            a.focus="openFile"
            return done(a,x,b,f.ext=="xtapp" and "Saved. Install it from Downloads." or "Saved to "..f.dest..".")
        end
        progress(x,"Copying  "..math.floor(pos*10.0/bytes)*10 .."%")
        a:later(x,1,copy)
    end
    local function fetch(x,i)
        x.device:keep_awake(120000)
        progress(x,split and "Downloading  "..i.." / "..t.n or "Downloading…")
        local start=(i-1)*part
        local stop=split and math.min(start+part,bytes)-1
        local span=split and start.."-"..stop
        local target=temp(t,i)
        a:fetch(x,"davDownload",{method="GET",path=f.path,tag=f.tag,download=target,
            optional=true,range=span and "bytes="..span or nil},function(y,r)
            if r.error then
                return done(a,y,b,r.status==412 and "File changed. Refresh first." or
                    r.large and "Check range support and storage." or "Download failed. Check Wi-Fi and storage.")
            end
            if split and (r.status~=206 or r.headers["content-range"]~="bytes "..span.."/"..bytes)
                or not split and r.status~=200 then
                return done(a,y,b,"This server did not return the right range.")
            end
            bytes=bytes or r.bytes
            if not bytes or y.files:size(target)~=(split and stop-start+1 or bytes)
                or i==1 and not valid(f.ext,y.files:read(target,0,512)) then
                return done(a,y,b,"Check the file type and size in Nextcloud.")
            end
            if i<t.n then return fetch(y,i+1) end
            if y.gc then y.gc:collect() end
            b.downloading=false
            progress(y,"Copying to "..f.dest.."…")
            a:later(y,1,copy)
        end)
    end
    fetch(c,1)
end
local function launch(a,c,b,target,opts)
    if not c.system:can_open(target,opts) then
        a.notice="Open "..b.current.dest.." from the reader."
        return a:render(c)
    end
    if a.remember then c.state.reopenFiles=true c:save_state() end
    local _,err=c.system:open(target,opts)
    if err then
        c.state.reopenFiles=nil
        a.notice="Could not open the system page."
        a:render(c)
    end
end
function M.open(a,c,b)
    local f=b.current
    if f.dest=="Pushed Books" then
        if c.reader and c.reader.library then
            -- The shelf index may still be refreshing. Never open a
            -- different edition of a book with the same display title.
            for page=0,7 do
                local result=c.reader:library({sort="added",limit=50,offset=page*50})
                if not result then break end
                for _,book in ipairs(result.books) do
                    if book.file==f.copy and (not f.bytes or book.size==f.bytes) then
                        return launch(a,c,b,"book",{id=book.id})
                    end
                end
                if (page+1)*50>=result.total then break end
            end
        end
        return launch(a,c,b,"shelf")
    end
    if f.dest=="Pushed Fonts" then return launch(a,c,b,"settings.font") end
    return launch(a,c,b,"files")
end
return M
