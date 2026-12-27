-- CalDAV discovery and bounded XML handling for Nextcloud's DAV endpoint.
-- Only send credentials to descendants of the original installation.
local Session = require("lib.session")
local D = require("lib.dates")
local M = {root = "/remote.php/dav/"}
local ns = ' xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:o="http://owncloud.org/ns"'
local CR = M.root .. "calendars/"
local PR = M.root .. "principals/users/"
local function starts(s, p) return s:sub(1, #p) == p end

local function validSegment(s)
    if s == "" or #s > 600 or s:find("[^%w%.~_!$&'()*+,;=:@%%%-]") then return false end
    if s:gsub("%%%x%x",""):find("%%") then return false end
    local decoded = s:gsub("%%(%x%x)", function(n) return string.char(tonumber(n,16)) end)
    return decoded ~= "." and decoded ~= ".." and not decoded:find("[/\\?#%c]") and not decoded:find("%%%x%x")
end
M.validSegment=validSegment
function M.safe(path)
    if type(path) ~= "string" or #path > 1024 or not starts(path,M.root) or path:find("//",1,true) then return false end
    for s in path:gmatch("[^/]+") do if not validSegment(s) then return false end end
    return true
end
function M.href(base, raw, parent, folder)
    if type(raw) ~= "string" or #raw > 1024 or raw:find("[%c%s\\?#]") then return end
    local origin, prefix = base:match("^(https://[^/]+)(.*)$")
    if raw:sub(1,8):lower() == "https://" then
        local authority, p = raw:sub(9):match("^([^/]+)(/.*)$")
        if not authority or Session.base(authority) ~= origin then return end
        raw = p
    end
    if not starts(raw, prefix .. M.root) then return end
    local path = raw:sub(#prefix+1)
    if not M.safe(path) or #base+#path>1024 then return end
    if folder then path=path:gsub("/$","") end
    local ancestor,segment=path:match("^(.*/)([^/]+)$")
    if not ancestor or not validSegment(segment) then return end
    -- Nextcloud installations can return a literal @ for a user whose
    -- ID we sent with %40. Compare only validated, direct ancestors.
    if ancestor~=parent then
        local function decoded(s)
            return (s:gsub("%%(%x%x)",function(v) return string.char(tonumber(v,16)) end))
        end
        if not M.safe(parent) or decoded(ancestor)~=decoded(parent) then return end
    end
    return parent .. segment .. (folder and "/" or "")
end

function M.validHome(base, home)
    if type(home)~="string" or not starts(home,CR) then return false end
    local prefix=base:match("^https://[^/]+(.*)$")
    return M.href(base,prefix..home,CR,true)==home
end

local function props(path, names, depth)
    return {method="PROPFIND", path=path, depth=depth or "0",
        body="<d:propfind" .. ns .. "><d:prop>" .. names .. "</d:prop></d:propfind>"}
end
function M.principal()
    return props(M.root, "<d:current-user-principal/>")
end
function M.home(principal)
    return props(principal, "<c:calendar-home-set/><c:calendar-user-address-set/>")
end
function M.list(home)
    return props(home, "<d:displayname/><d:resourcetype/><c:supported-calendar-component-set/>" ..
        '<d:current-user-privilege-set/><o:calendar-enabled/><cs:getctag xmlns:cs="http://calendarserver.org/ns/"/>', "1")
end
function M.query(path, first, last, offset)
    -- Pad UTC bounds for dates and floating times. Filter precisely in local time.
    local range = ' start="' .. D.utc(first*1440 - 1440,offset) .. '" end="' .. D.utc(last*1440+1440,offset) .. '"'
    return {method="REPORT",path=path,depth="1",body="<c:calendar-query" .. ns .. ">" ..
        "<d:prop><d:getetag/><c:calendar-data><c:expand" .. range .. "/></c:calendar-data></d:prop>" ..
        '<c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT"><c:time-range' ..
        range .. "/></c:comp-filter></c:comp-filter></c:filter></c:calendar-query>"}
end
function M.tag(value)
    return type(value)=="string" and #value<=256 and value:match('^"[^"%c]+"$') or nil
end
function M.request(account, args, agent)
    local method,path = args.method, args.path
    if not M.safe(path) or #account.base+#path>1024 then return nil end
    local xml = method == "REPORT" or method == "PROPFIND" or method == "MKCOL"
    local headers = {["User-Agent"]=agent, Authorization=account.authorization,
        ["Cache-Control"]="no-store", ["Accept-Encoding"]=xml and "gzip" or "identity",
        Accept=xml and "application/xml, text/xml" or "text/calendar, */*"}
    if starts(path,M.root.."files/") then return end
    if xml then
        if method=="MKCOL" then
            if not starts(path,CR) or not path:match("/nextink%-%x+/$") then return nil end
            headers["If-None-Match"]="*"
        else headers.Depth = args.depth end
        headers["Content-Type"] = "application/xml; charset=utf-8"
    elseif method == "PUT" or method == "DELETE" then
        if not starts(path,CR) or not path:match("/[^/]+$") then return end
        if method == "PUT" then
            if not args.body or #args.body > 65536 then return end
            headers["Content-Type"]="text/calendar; charset=utf-8"
        end
        if method=="PUT" and args.create then headers["If-None-Match"]="*"
        elseif M.tag(args.tag) then headers["If-Match"]=args.tag
        else return nil end
    elseif method ~= "GET" then return nil end
    -- The deadline also covers association and DHCP. Give a cold radio
    -- longer than an already-connected collection check. Writes stay at 20s.
    local deadline=xml and (method=="REPORT" and 10000 or 6500) or 20000
    return {url=account.base .. path, method=method, headers=headers, body=args.body, timeout_ms=deadline}
end

local XML=require("lib.dav_xml")
local inside,has,text,document,good,unescape=XML.inside,XML.has,XML.text,XML.document,XML.good,XML.unescape
function M.getPrincipal(base, body)
    local p = inside(good(document(body) or ""),"current%-user%-principal") or ""
    return M.href(base,text(p,"href"),PR,true)
end
function M.getHome(base, body)
    local p = good(document(body) or "")
    local home = M.href(base,text(inside(p,"calendar%-home%-set") or "","href"),CR,true)
    local addresses, count = {}, 0
    local addressSet = inside(p,"calendar%-user%-address%-set") or ""
    for a in addressSet:gmatch("<href>(.-)</href>") do
        local a = unescape(a):lower()
        if #a<=512 and count<32 then addresses[a], count = true, count+1 end
    end
    return home, addresses
end
function M.getList(base, home, body)
    local xml = document(body)
    if not xml then return nil end
    local result, seen, limited = {}, {}
    local lists,listsLimited={},false
    for row in xml:gmatch("<response[%s>](.-)</response>") do
        local path = M.href(base,text(row,"href"),home,true)
        if path and not seen[path] then
            local props = good(row)
            local component = inside(props,"supported%-calendar%-component%-set")
            local kind = inside(props,"resourcetype") or ""
            local events=not component or component:match('name%s*=%s*["\']VEVENT["\']')
            local tasks=not component or component:match('name%s*=%s*["\']VTODO["\']')
            if (has(kind,"calendar") or has(kind,"subscribed")) and (events or tasks) then
                seen[path]=true
                local priv = inside(props,"current%-user%-privilege%-set") or ""
                local writable = has(priv,"all") or has(priv,"write")
                local name = (text(props,"displayname") or ""):gsub("[%c]"," ")
                if name=="" then name=path:match("([^/]+)/$") end
                if #name>180 then name=name:sub(1,utf8.offset(name,0,181)-1) end
                local sub = has(kind,"subscribed")
                local cal = {path=path,name=name,revision=text(props,"getctag"), enabled=text(props,"calendar%-enabled")~="0",
                    edit=not sub and (writable or has(priv,"write%-content")),
                    create=not sub and (writable or has(priv,"bind")),
                    delete=not sub and (writable or has(priv,"unbind"))}
                if events then
                    if #result>=32 then limited=true else result[#result+1]=cal end
                end
                -- Nextcloud can hide a task list in Calendar. Its event
                -- visibility setting does not control the Tasks app.
                if tasks and not sub then
                    if #lists>=32 then listsLimited=true
                    else lists[#lists+1]={path=path,name=name,edit=cal.edit,create=cal.create,revision=cal.revision} end
                end
            end
        end
    end
    local function order(a,b)
        if a.name:lower()==b.name:lower() then return a.path<b.path end
        return a.name:lower()<b.name:lower()
    end
    table.sort(result,order)
    table.sort(lists,order)
    return result,limited,lists,listsLimited
end
function M.each(base,path,body,visit,pathsOnly)
    local xml = document(body)
    if not xml then return false end
    local complete = true
    for response in xml:gmatch("<response[%s>](.-)</response>") do
        local url = M.href(base,text(response,"href"),path,false)
        local ok = good(response)
        local data = text(ok,"calendar%-data")
        if url and (data or pathsOnly) then
            if visit(url,M.tag(text(ok,"getetag")),data)==false then return false end
        else complete=false end
    end
    return complete
end
return M
