-- No external entities, DTDs or general-purpose document tree. Extract one
-- DAV response at a time. Only 2xx propstats can grant write privileges.
local entities = {amp="&",lt="<",gt=">",quot='"',apos="'"}
local function unescape(s)
    if not s then return nil end
    return (s:gsub("&([#%w]+);",function(entity)
        local n = tonumber(entity:match("^#(%d+)$") or "") or tonumber(entity:match("^#[xX](%x+)$") or "",16)
        if n and n>0 and n<=0x10ffff and (n<0xd800 or n>0xdfff) then return utf8.char(n) end
        return entities[entity] or "?"
    end))
end
local function inside(xml,name)
    return xml:match("<"..name.."%s*[^>]*>(.-)</"..name.."%s*>")
end
local function has(xml,name)
    return xml:find("<"..name.."[%s/>]") ~= nil
end
local function text(xml,name)
    return unescape(inside(xml,name))
end
local function document(body)
    if type(body)~="string" or #body>131072 then return nil end
    if body:find("<!",1,true) then
        body = body:gsub("<!%[CDATA%[(.-)%]%]>",function(s)
            return (s:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"))
        end):gsub("<!%-%-.-%-%->","")
        if body:find("<!",1,true) then return nil end
    end
    local xml = body:gsub("(<%/?)[%w_%.%-]+:", "%1")
    if not has(xml,"multistatus") or not (xml:find("</multistatus>%s*$") or xml:find("<multistatus[^>]*/>%s*$")) then return nil end
    return xml
end
local function good(response)
    local found = {}
    for group in response:gmatch("<propstat[%s>](.-)</propstat>") do
        if (text(group,"status") or ""):find(" 2%d%d") then found[#found+1] = group end
    end
    return table.concat(found)
end
return {inside=inside,has=has,text=text,document=document,good=good,unescape=unescape}
