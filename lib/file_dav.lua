-- File access stays under the authenticated account's DAV root. Treat every
-- server-provided href (also in cross-folder reports) as untrusted input.
local D=require("lib.caldav")
local XML=require("lib.dav_xml")
local Session=require("lib.session")
local M={batch=50}
local basePath="/remote.php/dav/files/"
local function decode(s)
    return (s:gsub("%%(%x%x)",function(h) return string.char(tonumber(h,16)) end))
end
local function encode(s)
    return (s:gsub("[^%w._~%-]",function(ch) return string.format("%%%02X",ch:byte()) end))
end
function M.segment(s)
    if type(s)~="string" or s=="" or #s>512 or not utf8.len(s) or s=="." or s==".." or
        s:find("[/\\%c]") or s:lower():find("%%2[ef]") or s:lower():find("%%5c") or s:find("%%25") then return end
    return encode(s)
end
function M.root(uid)
    local id=M.segment(uid)
    if id then return basePath..id.."/" end
end
local function canonical(path)
    if type(path)~="string" or #path>1024 or path:sub(1,#basePath)~=basePath
        or path:find("//",1,true) or path:find("[%c%s\\?#]") or path:gsub("%%%x%x",""):find("%%") then return end
    local parts={}
    for part in path:sub(#basePath+1):gmatch("[^/]+") do
        local value=M.segment(decode(part))
        if not value then return end
        parts[#parts+1]=value
    end
    if #parts>0 then return basePath..table.concat(parts,"/")..(path:sub(-1)=="/" and "/" or "") end
end
function M.valid(base,root,path)
    return type(root)=="string" and root:match("^/remote%.php/dav/files/[^/]+/$")
        and type(path)=="string" and #base+#path<=1024 and path:sub(1,#root)==root and canonical(path)==path
end
function M.parent(path)
    return (path:match("^(.*/)[^/]+/?$"))
end
function M.name(path)
    return decode(path:match("([^/]+)/?$") or "")
end
function M.relative(root,path)
    return decode(path:sub(#root))
end
local function href(base,root,raw,folder)
    if type(raw)~="string" or #raw>1024 then return end
    local origin,prefix=base:match("^(https://[^/]+)(.*)$")
    if raw:sub(1,8):lower()=="https://" then
        local authority,p=raw:sub(9):match("^([^/]+)(/.*)$")
        if not authority or Session.base(authority)~=origin then return end
        raw=p
    end
    if raw:sub(1,#prefix)~=prefix then return end
    local path=canonical(raw:sub(#prefix+1))
    if not path or not folder and path:sub(-1)=="/" then return end
    if folder and path:sub(-1)~="/" then path=path.."/" end
    if path:sub(1,#root)==root and #base+#path<=1024 then return path end
end
local function fileId(id)
    if type(id)=="number" and math.type(id)=="integer" then id=tostring(id) end
    if type(id)=="string" and #id<=20 and id:match("^[1-9]%d*$") then return id end
end
-- A private Files URL, never a public share, direct download or bearer link.
function M.web(base,root,f)
    if not M.valid(base,root,f.path) then return end
    local id=fileId(f.id)
    if id then return base.."/index.php/f/"..id end
    local folder=f.folder and f.path or M.parent(f.path)
    local dir=M.relative(root,folder):gsub("/$","")
    local url=base.."/index.php/apps/files/?dir="..encode(dir=="" and "/" or dir)
    if not f.folder then url=url.."&scrollto="..encode(M.name(f.path)) end
    if #url<=1024 then return url end
end

local ns=' xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns" xmlns:nc="http://nextcloud.org/ns"'
local props='<d:resourcetype/><d:getcontentlength/><d:getetag/><d:getcontenttype/>'..
    '<oc:fileid/><oc:favorite/><oc:permissions/>'
local function listing(req,o)
    local h=req.headers
    local offset=o.offset or 0
    if math.type(offset)~="integer" or offset<0 or offset>2000000000 then return end
    h["Content-Type"]="application/xml; charset=utf-8"
    h["Accept-Encoding"]="gzip"
    h.Accept="application/xml, text/xml"
    h.Prefer="return=minimal"
    if o.favourites then
        if o.path~=o.root then return end
        req.method,h.Depth="REPORT","1"
        req.body='<oc:filter-files'..ns..'><d:prop>'..props..'</d:prop>'..
            '<oc:filter-rules><oc:favorite>1</oc:favorite></oc:filter-rules>'..
            '<d:limit><d:nresults>'..(M.batch+1)..'</d:nresults><nc:firstresult>'..offset..
            '</nc:firstresult></d:limit></oc:filter-files>'
    else
        req.method,h.Depth="PROPFIND",o.stat and "0" or "1"
        if not o.stat then
            if o.path:sub(-1)~="/" then return end
            -- Nextcloud includes the directory itself as the first result.
            -- Keep the token only in this panel and only for this URL.
            if not o.compact then
                h["X-NC-Paginate"]="true"
                h["X-NC-Paginate-Count"]=tostring(M.batch+(offset==0 and 1 or 0))
                h["X-NC-Paginate-Offset"]=tostring(offset+(offset>0 and 1 or 0))
                if o.token and #o.token<=128 and o.token:match("^[%w_%-]+$") then h["X-NC-Paginate-Token"]=o.token end
            end
        end
        req.body='<d:propfind'..ns..'><d:prop>'..(o.compact and '<d:resourcetype/>' or props)..'</d:prop></d:propfind>'
    end
    return req
end
function M.request(account,op,o,agent)
    local path,root=o.path,o.root
    if not M.valid(account.base,root,path) then return end
    local h={Authorization=account.authorization,["User-Agent"]=agent,["Cache-Control"]="no-store",["Accept-Encoding"]="identity"}
    local req={method="GET",url=account.base..path,headers=h,timeout_ms=16000}
    if op=="davFiles" then return listing(req,o) end
    if path==root then return end
    if op=="davFolder" then
        if path:sub(-1)~="/" then return end
        req.method,h["If-None-Match"]="MKCOL","*"
    elseif op=="davFileStar" then
        if type(o.star)~="boolean" then return end
        h["Content-Type"]="application/xml; charset=utf-8"
        req.method="PROPPATCH"
        req.body='<d:propertyupdate'..ns..'><d:set><d:prop><oc:favorite>'..(o.star and "1" or "0")..
            '</oc:favorite></d:prop></d:set></d:propertyupdate>'
    elseif path:sub(-1)=="/" then return
    elseif op=="davFileRead" or op=="davFileSave" then
        if not (path:lower():match("%.md$") or path:lower():match("%.txt$")) then return end
        h.Accept="text/plain, text/markdown, */*"
        if op=="davFileSave" then
            if type(o.body)~="string" or #o.body>65536 then return end
            req.method,req.body="PUT",o.body
            h["Content-Type"]=path:lower():match("%.md$") and "text/markdown; charset=utf-8" or "text/plain; charset=utf-8"
            if o.create then h["If-None-Match"]="*"
            elseif D.tag(o.tag) then h["If-Match"]=o.tag
            else return end
        end
    elseif op=="davFilePreview" then
        h.Accept="image/jpeg, image/png, image/bmp"
        if o.original then
            if require("lib.transfer").destination(path)~="Pushed Images" or
                not o.bytes or o.bytes<1 or o.bytes>131072 then return end
            if D.tag(o.tag) then h["If-Match"]=o.tag end
        else
            if math.type(o.w)~="integer" or math.type(o.h)~="integer" or
                o.w<1 or o.h<1 or o.w>1024 or o.h>1024 then return end
            local id=fileId(o.id)
            local route=id and "/index.php/core/preview?fileId="..id or
                "/index.php/core/preview.png?file="..encode(M.relative(root,path))
            req.url=account.base..route.."&x="..o.w.."&y="..o.h.."&a=1&mode=fill&forceIcon=0&mimeFallback=0"
            if #req.url>1024 then return end
            h["OCS-APIRequest"]="true"
        end
    elseif op=="davDownload" then
        if not require("lib.transfer").destination(path) or type(o.download)~="string" or
            not o.download:match("^nextink%-%x+%-%d+%.part$") then return end
        h.Accept="application/octet-stream, */*"
        if o.range then h.Range=o.range end
        if D.tag(o.tag) then h["If-Match"]=o.tag end
        req.timeout_ms,req.save=60000,{to="files",name=o.download}
    else return end
    return req
end

local function perm(f,p)
    if f.folder then
        f.create=not p or p:find("C",1,true)~=nil
        f.mkdir=not p or p:find("K",1,true)~=nil
    else
        f.read=not p or p:find("G",1,true)~=nil
        f.edit=not p or p:find("W",1,true)~=nil
    end
end
local function info(path,folder,props)
    local f={path=path,name=M.name(path),folder=folder,id=fileId(XML.text(props,"fileid"))}
    local size=XML.text(props,"getcontentlength")
    if size and #size<=18 and size:match("^%d+$") then f.bytes=tonumber(size) end
    f.tag=D.tag(XML.text(props,"getetag"))
    local mime=XML.text(props,"getcontenttype")
    if mime and #mime<=180 then f.mime=mime:lower() end
    local star=XML.text(props,"favorite")
    if star=="0" or star=="1" then f.star=star=="1" end
    local rights=XML.text(props,"permissions")
    if rights or XML.has(props,"permissions") then perm(f,rights or "") end
    return f
end
local function byName(a,b)
    if a.folder~=b.folder then return a.folder end
    local left,right=a.name:lower(),b.name:lower()
    if left~=right then return left<right end
    return a.path<b.path
end
-- Parse one response at a time without copying a whole uncompressed XML
-- document. Older servers can ignore pagination. Only one batch is retained.
function M.parse(base,opts,r)
    local body,h=r.data,r.headers or {}
    if type(body)~="string" or body:find("<!",1,true) then return end
    local ns=body:match("<([%w_.%-]*:?)multistatus[%s/>]")
    if not ns then return end
    ns=ns:gsub("([%.%-])","%%%1")
    if not body:find("</"..ns.."multistatus>%s*$") then
        if body:find("<"..ns.."multistatus[^>]*/>%s*$") then return {items={},total=0} end
        return
    end
    local offset=opts.offset or 0
    local paged=not opts.compact and (opts.favourites or h["x-nc-paginate"]=="true")
    local result={items={},offset=offset,compact=opts.compact}
    local seen,count,raw,skipped={},0,0,0
    for entry in body:gmatch("<"..ns.."response[%s>](.-)</"..ns.."response%s*>") do
        raw=raw+1
        local row=entry:gsub("(<%/?)[%w_%.%-]+:", "%1")
        local props=XML.good(row)
        local folder=XML.has(XML.inside(props,"resourcetype") or "","collection")
        local path=href(base,opts.root,XML.text(row,"href"),folder)
        if not path or props=="" then
            skipped=skipped+1
        elseif path==opts.path and not opts.favourites then
            result.self=info(path,folder,props)
        elseif path~=opts.root and not seen[path] and (opts.favourites or M.parent(path)==opts.path) then
            count=count+1
            if (paged or count>offset) and #result.items<M.batch then
                local f=info(path,folder,props)
                if opts.favourites then f.star=true end
                seen[path]=true
                result.items[#result.items+1]=f
            end
        end
    end
    if raw==0 and body:find("response",1,true) then return end
    if opts.stat then return result.self end
    if not paged then result.total=count
    elseif not opts.favourites then
        local n=tonumber(h["x-nc-paginate-total"])
        if n and n>=1 and n<=2000000001 then result.total=n-1
        else result.total=opts.total end
        result.token=h["x-nc-paginate-token"] or opts.token
    end
    if result.total then result.more=result.total>offset+M.batch
    elseif opts.favourites then result.more=count>M.batch
    else result.more=count>=M.batch end
    if skipped>0 then result.partial=true end
    table.sort(result.items,byName)
    return result
end

-- The Files app returns up to 100 recent files, in recency order. Convert
-- each raw path component exactly once. Ignore URLs and out-of-root paths.
function M.recent(base,root,data)
    if type(data)~="table" or type(data.files)~="table" then return end
    local result={items={}}
    local seen={}
    for i,v in ipairs(data.files) do
        if i>100 then break end
        if type(v)=="table" and type(v.path)=="string" and v.path:sub(1,1)=="/"
            and #v.path<=1024 and not v.path:find("//",1,true) and M.segment(v.name) then
            local path=root
            for part in v.path:gmatch("[^/]+") do
                local value=M.segment(part)
                if not value then path=nil break end
                path=path..value.."/"
            end
            local folder=v.type=="dir" or v.type=="folder"
            path=path and path..M.segment(v.name)..(folder and "/" or "")
            if path and M.valid(base,root,path) and not seen[path] then
                local f={path=path,name=v.name,folder=folder,id=fileId(v.id)}
                if type(v.etag)=="string" then f.tag=D.tag(v.etag) or D.tag('"'..v.etag..'"') end
                if type(v.size)=="number" and v.size>=0 then f.bytes=v.size end
                if type(v.mimetype)=="string" and #v.mimetype<=180 then f.mime=v.mimetype:lower() end
                if math.type(v.permissions)=="integer" then
                    f.read,f.edit=v.permissions&1~=0,v.permissions&2~=0
                    f.create,f.mkdir=v.permissions&4~=0,v.permissions&4~=0
                end
                result.items[#result.items+1]=f
                seen[path]=true
            else result.partial=true end
        else result.partial=true end
    end
    result.total=#result.items
    return result
end
function M.starred(base,root,f,r)
    local xml=r.status==207 and XML.document(r.data)
    if not xml then return false end
    for row in xml:gmatch("<response[%s>](.-)</response>") do
        local path=href(base,root,XML.text(row,"href"),f.folder)
        if path==f.path and XML.has(XML.good(row),"favorite") then return true end
    end
    return false
end
return M
