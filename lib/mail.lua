-- Use configured Nextcloud Mail accounts only. No IMAP passwords, remote
-- image loads, attachments, flag changes or automatic retries of replies.
local U=require("lib.section_ui")
local D=require("lib.dates")
local T=require("lib.talk")
local M={}
local function address(raw)
    local first=type(raw)=="table" and raw[1]
    if type(first)~="table" then return "Unknown sender","" end
    local name,email=T.line(first.label),T.line(first.email,300)
    return name~="" and name or email~="" and email or "Unknown sender", email
end
local entities={amp="&",gt=">",lt="<",apos="'",quot='"',nbsp=" ",ndash="–",mdash="—",hellip="…",
    lsquo="‘",rsquo="’",ldquo="“",rdquo="”",copy="©"}
local function entity(name)
    local n=tonumber(name:match("^#(%d+)$") or "") or tonumber(name:match("^#[xX](%x+)$") or "",16)
    if n and n>=32 and n<=0x10ffff and (n<0xd800 or n>0xdfff) then return utf8.char(n) end
    return entities[name]
end
local hide={head=true,script=true,style=true,svg=true,iframe=true,template=true}
local block={p=true,div=true,li=true,br=true,hr=true,tr=true,h1=true,h2=true,h3=true,h4=true,blockquote=true}
function M.plain(body,html)
    if type(body)~="string" then return "" end
    local text=body:gsub("\r\n","\n"):gsub("\r","\n")
    if html then
        local pos,out,skip=1,{},nil
        local function add(s)
            if not skip then out[#out+1]=s:gsub("%s+"," "):gsub("&([#%w]+);",entity) end
        end
        -- Walk once. Do not put any part of a tag or attribute into a URL.
        while pos<=#text and #out<9000 do
            local at=text:find("<",pos,true)
            if not at then add(text:sub(pos)) break end
            add(text:sub(pos,at-1))
            if text:sub(at,at+3)=="<!--" then
                pos=(text:find("-->",at+4,true) or #text)+3
            else
                local stop=text:find(">",at+1,true)
                if not stop then break end
                local closing,name=text:sub(at+1,math.min(at+72,stop-1)):lower():match("^%s*(/?)%s*([%w]+)")
                if skip then
                    if closing=="/" and name==skip then skip=nil end
                elseif hide[name] and closing~="/" then skip=name
                elseif block[name] then out[#out+1]="\n"
                elseif name=="td" or name=="th" then out[#out+1]=" " end
                pos=stop+1
            end
        end
        text=table.concat(out):gsub(" +"," "):gsub(" ?\n ?","\n"):gsub("\n\n\n+","\n\n")
    end
    text=text:gsub("[%z\1-\8\11\12\14-\31]"," "):gsub("^%s+","")
    return text:sub(1,#text-(text:reverse():find("%S") or 1)+1)
end
local function fail(a,c,b,r)
    local msg="Mail unavailable. Try Refresh."
    if r.status==404 then msg="This server needs a newer Nextcloud Mail app."
    elseif r.status==403 or r.status==401 then msg="This login cannot access Mail."
    elseif r.large then msg="Email too large. Open it in Nextcloud."
    elseif r.status==429 then msg="Server busy. Try again later."
    elseif r.status and r.status>=500 then msg="Check this inbox in Nextcloud Mail." end
    b.loading=false
    a.notice=msg
    a:render(c)
end
local function inbox(a,c,b,more)
    local cursor=more and b.cursor or nil
    b.loading,a.notice=true,nil
    a:render(c)
    a:fetch(c,"ncInbox",{optional=true,id=b.box,cursor=cursor},function(x,r)
        if r.error then return fail(a,x,b,r) end
        if not cursor then b.entries,b.seen,b.index={}, {},1 end
        b.cursor,b.loading=nil,false
        local before=#b.entries
        for i=1,math.min(15,#r.data) do
            local raw=r.data[i]
            local id=type(raw)=="table" and T.id(raw.databaseId or raw.id)
            if id and not b.seen[id] then
                local name,email=address(raw.from)
                local flags=type(raw.flags)=="table" and raw.flags or {}
                local title=T.line(raw.subject,384)
                local date=math.tointeger(tonumber(raw.dateInt) or 0) or 0
                local m={id=id,date=date,sender=name,email=email,unread=flags.seen==false,
                    subject=title~="" and title or "(No subject)",preview=T.line(raw.previewText,320)}
                b.entries[#b.entries+1]=m
                b.seen[id]=true
                if i==15 and date>0 and #b.entries<120 then b.cursor=date end
            end
        end
        if cursor and #b.entries>before then b.index=before//5+1 end
        a.focus=#b.entries>0 and "row1" or "refresh"
        a:render(x)
    end)
end
local function selectAccount(a,c,b,acct)
    b.account,b.box,b.entries,b.index,b.loading,b.cursor=acct,nil,{},1,true,nil
    U.page(a,c,"list","refresh")
    a:fetch(c,"ncBoxes",{optional=true,id=acct.id},function(x,r)
        if r.error then return fail(a,x,b,r) end
        for _,box in pairs(r.data) do
            if type(box)=="table" and (box.specialRole=="inbox" or T.line(box.name):upper()=="INBOX") then
                local id=T.id(box.databaseId or box.id)
                if id then b.box=id break end
            end
        end
        if not b.box then
            b.loading=false
            a.notice="Open this inbox in Nextcloud Mail first."
            return a:render(x)
        end
        inbox(a,x,b)
    end)
end
function M.start(a,c,b)
    b.entries,b.accounts,b.loading={}, {},true
    a.notice=nil
    a:render(c)
    a:fetch(c,"ncAccounts",{optional=true},function(x,r)
        if r.error then return fail(a,x,b,r) end
        for _,account in ipairs(r.data) do
            if type(account)=="table" and T.id(account.id) and #b.accounts<32 then
                b.accounts[#b.accounts+1]={id=T.id(account.id),email=T.line(account.email,255)}
            end
        end
        if #b.accounts==0 then
            b.loading=false
            a.notice="Add an account in Nextcloud Mail first."
            return a:render(x)
        end
        selectAccount(a,x,b,b.accounts[1])
    end)
end
local function message(a,c,b,entry)
    b.loading,a.notice=true,"Opening email…"
    a:render(c)
    a:fetch(c,"ncMessage",{optional=true,id=entry.id},function(x,r)
        b.loading=false
        if r.error and (entry.preview=="" or r.status==403 or r.status==401 or r.status==404) then return fail(a,x,b,r) end
        local raw=r.data or {}
        if raw.id and T.id(raw.id)~=entry.id then return fail(a,x,b,{}) end
        local content=M.plain(raw.body,raw.hasHtmlBody==true)
        b.reply,b.draft,b.sent=nil,nil,nil
        if not r.error and r.status==200 then
            b.reply=require("lib.mail_reply").prepare(raw,b.account)
        end
        b.pos,b.offsets,b.current=1,nil,entry
        b.text=content~="" and content or entry.preview~="" and entry.preview or "No readable text."
        local label=content=="" and "Preview only. Open Mail for the full message." or not b.reply and "Reply in Nextcloud Mail." or nil
        U.page(a,x,"read","back",label)
    end)
end
function M.back(a,c,b)
    if b.page=="list" then return false end
    if b.page~="read" and b.page~="accounts" then return require("lib.mail_reply").back(a,c,b) end
    b.text,b.current,b.offsets,b.reply,b.draft=nil,nil,nil,nil,nil
    U.page(a,c,"list",b.origin or "row1")
    return true
end
function M.act(a,c,b,id)
    if id=="replyMail" or b.page~="list" and b.page~="accounts" and b.page~="read" then
        return require("lib.mail_reply").act(a,c,b,id)
    end
    if id=="prevPage" or id=="nextPage" then
        if b.page=="read" then return U.read(a,c,id) end
        if b.page=="accounts" then return U.turn(a,c,b.picker,id,"account1") end
        return U.turn(a,c,b,id,"row1",b.cursor and function()
            if not a.job then inbox(a,c,b,true) end
        end)
    end
    if a.job then return end
    if id=="refresh" then
        if b.box then inbox(a,c,b)
        elseif b.account then selectAccount(a,c,b,b.account)
        else M.start(a,c,b) end
    elseif id=="accounts" then
        b.picker={index=1}
        U.page(a,c,"accounts","account1")
    elseif id:match("^account%d") then
        selectAccount(a,c,b,b.accounts[(b.picker.index-1)*7+tonumber(id:sub(8))])
    elseif id:match("^row%d") then
        b.origin=id
        message(a,c,b,a.frame.entries[tonumber(id:sub(4))])
    end
end
local function date(t,clock)
    if t<=0 then return "" end
    local minute=t//60+clock.offset_minutes
    return minute//1440==D.today(clock) and D.time(minute,clock) or D.label(minute//1440)
end
function M.draw(s,a,b)
    local x,w,p=s.x,s.inner,s.p
    if b.page=="accounts" then
        s:header("Mail accounts",nil,true)
        local offset=U.pages(s,b.picker,#b.accounts,7,p(606))
        for i=1,7 do
            local acct=b.accounts[offset+i]
            if not acct then break end
            s:button("account"..i,acct.email,x,p(105+(i-1)*69),w,p(58),acct==b.account,"meta")
        end
        U.footer(s,{{"back","Back to Inbox"}})
    elseif b.page=="read" then
        local m=b.current
        s:header("Mail",nil,true)
        s:text(m.subject,x,p(90),w,p(74),"chat",true,nil,nil,true)
        s:text(m.sender,x,p(171),w-p(153),p(36),"meta",true)
        s:text(date(m.date,s.now),x+w-p(151),p(171),p(151),p(36),"small",false,"right")
        s:text(m.email,x,p(208),w,p(34),"small")
        s:rule(p(249),2)
        U.content(s,b,b.text,p(260),p(331))
        local buttons={{"back","Inbox"},{"taskFrom","+ Task"}}
        if b.reply and not b.sent then buttons[3]={"replyMail","Reply"} end
        U.footer(s,buttons,"replyMail",a.notice)
    elseif b.page~="list" then return require("lib.mail_reply").draw(s,a,b)
    else
        s:header("Inbox","apps",true)
        if b.account then
            if #b.accounts>1 then s:button("accounts",b.account.email,x,p(94),w,p(55),false,"meta")
            else s:text(b.account.email,x,p(94),w,p(55),"meta",true) end
        end
        local offset=U.pages(s,b,#b.entries,5,p(602),b.cursor)
        s.entries={}
        for i=1,5 do
            local m=b.entries[offset+i]
            if not m then break end
            s.entries[i]=m
            local y=p(159+(i-1)*87)
            if s:hit("row"..i,x,y,w,p(87)) then s:rect(x-p(4),y+p(2),w+p(8),p(83),p(7),false,15,p(3)) end
            if m.unread then s:rect(x+p(6),y+p(18),p(13),p(13),p(6),true) end
            s:text(m.sender,x+p(29),y+p(6),w-p(177),p(36),"meta",m.unread)
            s:text(date(m.date,s.now),x+w-p(148),y+p(6),p(144),p(36),"small",false,"right")
            s:text(m.subject,x+p(29),y+p(41),w-p(35),p(40),"body",m.unread)
            s:rule(y+p(87))
        end
        if #b.entries==0 then
            s:center(b.loading and "Checking mail…" or a.notice and "Nextcloud Mail" or "Inbox empty",p(300),p(104),"chat",true)
        end
        local buttons={{"refresh","Refresh"}}
        U.footer(s,buttons,"refresh",a.notice or b.loading and "Checking mail…" or "Text only  ·  No remote images")
    end
end
return M
