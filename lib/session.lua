-- The reader talks only to the HTTPS installation chosen on its own screen.
-- Login URLs and poll tokens are transient. Never log an auth response.
local M = {}
local FILE = "account-v1.bin"
local ROUTE = "calendar-route.bin"
local ROUTE_AAD = "nextink.calendar.route.v1"
-- Keep the original context for saved sessions after the Nextink rename.
local AAD = "NextChat reader login v1"

local function isurl(s)
    return type(s) == "string" and #s <= 1024 and not s:find("[%s%c\\#]")
end

-- Normalize only the scheme, host and default port. Installation paths are
-- case sensitive. Disallow dot segments and ambiguous URL delimiters.
function M.base(raw)
    if type(raw) ~= "string" then return nil end
    raw = raw:match("^%s*(.-)%s*$")
    if #raw > 512 or not isurl(raw) or raw:find("?", 1, true) then return nil end
    if raw:sub(1, 8):lower() == "https://" then
        raw = raw:sub(9)
    elseif raw:find("://", 1, true) then
        return nil
    end
    local host, path = raw:match("^([^/]+)(.*)$")
    if not host then return nil end
    host = host:lower()
    local port = host:match(":(%d+)$")
    if port then
        if #port > 5 or tonumber(port) < 1 or tonumber(port) > 65535 then return nil end
        host = host:sub(1, -#port - 2)
        port = tonumber(port)
    end
    local ip6 = host:match("^%[([a-f0-9:%.]+)%]$")
    if ip6 then
        if not ip6:find(":", 1, true) then return nil end
    else
        if #host > 253 or host == "" or host:find("[^a-z0-9.%-]")
           or host:find("..", 1, true) or host:match("^[.%-]") or host:match("[.%-]$") then return nil end
        for part in host:gmatch("[^.]+") do
            if #part > 63 or part:match("^%-") or part:match("%-$") then return nil end
        end
    end
    if port and port ~= 443 then host = host .. ":" .. port end
    path = path:gsub("/+$", ""):gsub("/index%.php$", "")
    if path:find("//", 1, true) or path:find("[^a-zA-Z0-9_~%-%./%%]") then return nil end
    for part in path:gmatch("[^/]+") do
        local checked = part:gsub("%%(%x%x)", function(x)
            local c = string.char(tonumber(x, 16))
            return c:find("[/\\%%?#%c]") and "%" or c
        end)
        if checked == "." or checked == ".." or checked:find("%", 1, true) then return nil end
    end
    return "https://" .. host .. path
end

-- Only accept Nextcloud Login Flow v2 routes on this installation.
local function loginPath(base, url)
    if not isurl(url) or url:sub(1, 8):lower() ~= "https://" then return nil end
    local origin, path = url:sub(9):match("^([^/]+)(/.*)$")
    if not origin then return nil end
    local host = M.base(origin)
    if not host then return nil end
    local full = host .. path
    if full:sub(1, #base + 1) ~= base .. "/" then return nil end
    return full:sub(#base + 1):gsub("^/index%.php/", "/")
end

function M.pair(base, response)
    if type(response) ~= "table" or type(response.poll) ~= "table" then return nil end
    local poll = response.poll
    local url = loginPath(base, response.login)
    if not url or not url:match("^/login/v2/flow/[%w_%-%.~]+$") then return nil end
    if loginPath(base, poll.endpoint) ~= "/login/v2/poll" then return nil end
    if type(poll.token) ~= "string" or #poll.token < 1 or #poll.token > 2048 or poll.token:find("%c") then return nil end
    return { endpoint = poll.endpoint, token = poll.token, login = response.login }
end

function M.credential(ctx, base, raw)
    if type(raw) ~= "table" or type(base) ~= "string" or M.base(base) ~= base then return nil end
    if type(raw.server) ~= "string" or raw.server:sub(1, 8):lower() ~= "https://"
       or M.base(raw.server) ~= base then return nil end
    local name, secret = raw.loginName, raw.appPassword
    if type(name) ~= "string" or #name == 0 or #name > 512 or name:find("[:%c]") then return nil end
    if type(secret) ~= "string" or #secret == 0 or #secret > 4096 or secret:find("%c") then return nil end
    local encoded = ctx.base64:encode(name .. ":" .. secret)
    if not encoded then return nil end
    return { base = base, name = name, authorization = "Basic " .. encoded }
end

-- Opt-in card storage. An app-scoped device identifier binds this envelope
-- to one reader. It is NOT a hardware secret or a screen lock.
local function key(ctx)
    local id = ctx.device.id_for_app
    if type(id) ~= "string" or #id ~= 32 or id:find("[^0-9a-f]") or not ctx.crypto then return nil end
    return ctx.hash:sha256(AAD .. "\0" .. id)
end

function M.save(ctx, account)
    local k = key(ctx)
    if not k then return false end
    local iv = ctx.random:bytes(12)
    local json = ctx.json:encode(account)
    if not iv or not json then return false end
    local cipher = ctx.crypto:aes_gcm_encrypt(k, iv, json, AAD)
    if not cipher then return false end
    return ctx.storage:write(FILE, iv .. cipher) == true
end

function M.restore(ctx)
    local raw, err = ctx.storage:read(FILE)
    if not raw then return nil, err ~= "not_found" end
    local k = key(ctx)
    if not k or #raw < 29 or #raw > 16384 then return nil, true end
    local plain = ctx.crypto:aes_gcm_decrypt(k, raw:sub(1, 12), raw:sub(13), AAD)
    if not plain then return nil, true end
    local account = ctx.json:decode(plain)
    if type(account) == "table" and type(account.base) == "string" and M.base(account.base) == account.base
       and type(account.name) == "string" and #account.name <= 512
       and type(account.authorization) == "string" and account.authorization:match("^Basic [%w+/]+=*$") then
        return account, false
    end
    return nil, true
end

-- A saved login can reuse its DAV discovery result on a later launch or
-- timer wake. Keep it separate so a full card cannot damage the login.
local function routeKey(ctx, account)
    local k=key(ctx)
    if not k or not account.authorization then return end
    return ctx.hash:sha256(ROUTE_AAD.."\0"..k.."\0"..account.base.."\0"..account.authorization)
end

function M.saveRoute(ctx, account, route)
    local k=routeKey(ctx,account)
    if not k then return end
    local json=ctx.json:encode(route)
    if not json or #json>24576 then return end
    local iv=ctx.random:bytes(12)
    local cipher=iv and ctx.crypto:aes_gcm_encrypt(k,iv,json,ROUTE_AAD)
    if cipher then return ctx.storage:write(ROUTE,iv..cipher) end
end

function M.route(ctx, account)
    local raw=ctx.storage:read(ROUTE)
    if not raw or #raw<29 or #raw>24604 then return end
    local k=routeKey(ctx,account)
    if not k then return end
    local plain=ctx.crypto:aes_gcm_decrypt(k,raw:sub(1,12),raw:sub(13),ROUTE_AAD)
    if plain then return ctx.json:decode(plain) end
end

-- Small private settings and preview files share login binding. The
-- purpose is authenticated separately, so two files are not interchangeable.
function M.storeFor(ctx,account,file,value,limit)
    local k=routeKey(ctx,account)
    if not k then return false end
    local json=ctx.json:encode(value)
    if not json or #json>(limit or 24576) then return false end
    local iv=ctx.random:bytes(12)
    local cipher=iv and ctx.crypto:aes_gcm_encrypt(k,iv,json,"Nextink/"..file)
    return cipher and ctx.storage:write(file,iv..cipher)==true
end
function M.readFor(ctx,account,file,limit)
    local raw=ctx.storage:read(file)
    if not raw or #raw<29 or #raw>(limit or 24576)+28 then return end
    local k=routeKey(ctx,account)
    if not k then return end
    local plain=ctx.crypto:aes_gcm_decrypt(k,raw:sub(1,12),raw:sub(13),"Nextink/"..file)
    if plain then return ctx.json:decode(plain) end
end
function M.clearCache(ctx)
    local erased=require("lib.cache").erase(ctx)
    return ctx.storage:remove(ROUTE)==true and erased
end
function M.forget(ctx)
    local cleared=ctx.storage:remove(FILE)==true
    return M.clearCache(ctx) and cleared
end

return M
