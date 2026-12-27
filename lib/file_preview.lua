-- Runtime images live only on the preview/QR screen. Documents are never
-- fetched as originals. A failed preview is still a usable browser link.
local tr=require("lib.locale").t
local DAV=require("lib.file_dav")
local U=require("lib.section_ui")
local M={}
local images={png=true,jpg=true,jpeg=true,bmp=true,webp=true,gif=true,tif=true,tiff=true,
    heic=true,heif=true,avif=true,svg=true,xtg=true,xth=true}
local docs={pdf=true,doc=true,docx=true,docm=true,xls=true,xlsx=true,xlsm=true,ppt=true,pptx=true,
    pptm=true,odt=true,ods=true,odp=true,odg=true,rtf=true,ott=true,otp=true,ots=true}
function M.kind(f)
    if f.folder or f.text or not f.path then return end
    local mime=f.mime or ""
    if images[f.ext] or mime:match("^image/") then return "image" end
    if docs[f.ext] or mime=="application/pdf" or mime=="application/msword"
        or mime:find("^application/vnd%.oasis%.opendocument%.")
        or mime:find("^application/vnd%.openxmlformats%-officedocument%.")
        or mime:find("^application/vnd%.ms%-") then return "document" end
end
function M.close(b)
    if b.picture then b.picture:release() b.picture=nil end
end
function M.qr(a,c,b)
    local url=DAV.web(a.account.base,b.root,b.current)
    local size=math.min(c.screen.width*408//480,c.screen.height*408//800)
    c.budget:extend()
    M.close(b)
    local code=url and c.qr:encode(url,{size=size,ecc="medium"})
    if not code then
        return U.page(a,c,"detail","fileQR",tr("chat.no_qr"))
    end
    b.picture=code
    U.page(a,c,"fileQR","backFooter")
end
local function fail(a,c,b,message)
    b.loading=false
    b.previewError=message
    U.page(a,c,"detail","fileQR")
end
local function decode(c,data,w,h)
    return c.image:decode(data,{max_w=w,max_h=h,gray=c.screen.gray_still==4})
end
function M.open(a,c,b)
    local f=b.current
    local kind=M.kind(f)
    if not kind or f.read==false then return end
    if not (c.capabilities and c.capabilities.image_decode and c.image) then
        return fail(a,c,b,tr("help.file.no_image"))
    end
    M.close(b)
    b.loading,b.previewError=true,nil
    U.page(a,c,"preview","backFooter")
    local scale=math.min(c.screen.width*100//480,c.screen.height*100//800)
    local width,height=432*scale//100,552*scale//100
    local small=kind=="image" and f.dest=="Pushed Images" and f.bytes and f.bytes>0 and f.bytes<=131072
    local function fetch(x,half,original)
        local args={path=f.path,root=b.root,id=f.id,bytes=f.bytes,tag=f.tag,optional=true,
            w=half and width//2 or width,h=half and height//2 or height,original=original}
        a:fetch(x,"davFilePreview",args,function(y,r)
            local badSize=r.large
            if not r.error and r.status==200 and #r.data>0 then
                y.budget:extend()
                local ok,image,why=pcall(decode,y,r.data,width,height)
                if ok and image then
                    b.picture,b.loading=image,false
                    return a:render(y)
                end
                badSize=not ok or why=="limit_exceeded" or why=="out_of_memory"
            end
            -- Reduce once on a size failure. Only an explicitly previewed,
            -- small, natively decodable photo may fall back to source bytes.
            if not original and badSize and not half then return fetch(y,true,false) end
            if small and not original and (badSize or r.status==404 or r.status==400 or r.status==200) then
                return fetch(y,false,true)
            end
            local message=(r.status==401 or r.status==403) and tr("help.file.denied") or
                r.temporary and tr("help.file.retry") or tr("help.file.no_preview")
            fail(a,y,b,message)
        end)
    end
    fetch(c,false,small and (f.ext=="xtg" or f.ext=="xth") or false)
end
function M.draw(s,a,b,c)
    local p,img=s.p,b.picture
    local qr=b.page=="fileQR"
    s:header(qr and "Nextcloud" or tr("file.preview"),nil,true)
    s:text(b.current.name,s.x,p(88),s.inner,p(48),"meta",true,"center")
    if qr then
        if img then s:add("qr",img,s.mid-img.width//2,p(144)+(p(410)-img.height)//2) end
        s:center(a.account.base:sub(9),p(560),p(58),"meta",true)
        s:center(tr("help.file.scan"),p(621),p(87),"small")
    elseif img then
        s:add("image",img,s.mid-img.width//2,p(144)+(p(552)-img.height)//2,{gray=c.screen.gray_still==4})
    else
        s:center(tr("file.opening"),p(316),p(110),"chat",true)
    end
    U.footer(s,{{"back",tr("ui.back")}},"back")
end
return M
