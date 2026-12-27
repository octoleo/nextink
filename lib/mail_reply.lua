-- Reply to one address, only after showing the whole message and target.
-- A timeout or server error may mean Nextcloud queued the message.
local U=require("lib.section_ui")
local T=require("lib.talk")
local R={}
local function mailbox(value)
    if type(value)~="string" or #value>254 or value:find("%.%.") then return end
    local localpart,host=value:match("^([%w.!#$%%&'*+/=?^_{}|~%-]+)@([%w.%-]+)$")
    if not localpart or #localpart>64 or localpart:match("^%.") or localpart:match("%.$")
        or host:match("^[.%-]") or host:match("[.%-]$") then return end
    return value
end
function R.prepare(raw,account)
    if raw.isPgpMimeEncrypted or raw.encrypted or type(raw.smime)=="table" and raw.smime.isEncrypted
        or type(raw.phishingDetails)=="table" and raw.phishingDetails.warning then return end
    local from=mailbox(account.email)
    local targets=raw.replyTo
    if targets==nil or type(targets)=="table" and not next(targets) then targets=raw.from end
    if not from or type(targets)~="table" or #targets~=1 or type(targets[1])~="table" then return end
    local to=mailbox(targets[1].email)
    if not to then return end
    local subject=T.line(raw.subject,384)
    if not subject:lower():match("^re:") then subject="Re: "..subject end
    local ref=raw.messageId
    if type(ref)~="string" or #ref>500 or not ref:match("^<[^<>%s%c]+@[^<>%s%c]+>$") then ref=nil end
    local sender=type(raw.from)=="table" and type(raw.from[1])=="table" and mailbox(raw.from[1].email)
    return {from=from,to=to,subject=subject,reference=ref,different=not sender or sender:lower()~=to:lower()}
end

local function write(a,c,b)
    U.page(a,c,"reply","editMail")
    U.compose(a,c,b,"Write a reply",b.draft or "",function(_,v)
        b.draft,b.pos,b.offsets=v,1,nil
        a.focus,a.notice="editMail",nil
    end)
end
local function read(a,c,b,msg)
    b.pos,b.offsets,b.draft=b.lastPos,b.lastOffsets,nil
    b.lastPos,b.lastOffsets=nil,nil
    U.page(a,c,"read","back",msg)
end
function R.back(a,c,b)
    if b.page=="dropReply" then U.page(a,c,"reply","editMail")
    elseif b.page=="uncertain" then read(a,c,b,"Check Sent and Outbox in Nextcloud.")
    elseif b.draft and b.draft:find("%S") then U.page(a,c,"dropReply","back")
    else read(a,c,b) end
    return true
end
function R.act(a,c,b,id)
    if id=="replyMail" and b.page=="read" and b.reply and not b.sent then
        b.lastPos,b.lastOffsets=b.pos,b.offsets
        b.pos,b.offsets=1,nil
        write(a,c,b)
    elseif id=="editMail" and b.page=="reply" then write(a,c,b)
    elseif id=="prevPage" or id=="nextPage" then U.read(a,c,id)
    elseif id=="dropMail" and b.page=="dropReply" then read(a,c,b)
    elseif id=="sendMail" and b.page=="reply" and b.draft and b.draft:find("%S") and not b.sent
        and not b.offsets[b.pos+1] then
        b.writing,a.notice=true,"Sending…"
        a:render(c)
        a:fetch(c,"ncReply",{id=b.account.id,reply=b.reply,text=b.draft,optional=true},function(x,r)
            b.writing=false
            if not r.error and (r.status==200 or r.status==202) then
                b.sent=true
                return read(a,x,b,r.status==202 and "Accepted by Nextcloud. Check Sent." or "Reply sent.")
            end
            if r.notStarted or r.status and r.status>=300 and r.status<500 and r.status~=408 then
                a.notice=r.status==429 and "Wait before retrying." or "Not sent. Check Mail in Nextcloud."
                return a:render(x)
            end
            b.sent=true
            U.page(a,x,"uncertain","back")
        end)
    end
end
function R.draw(s,a,b)
    local p=s.p
    if b.typing then return U.editor(s,b) end
    if b.page=="dropReply" then
        s:header("Reply",nil,true)
        s:center("Discard your reply?",p(280),p(91),"chat",true)
        U.footer(s,{{"back","Keep editing"},{"dropMail","Discard"}},"back")
    elseif b.page=="uncertain" then
        s:header("Reply",nil,true)
        s:center("Delivery unconfirmed",p(199),p(95),"chat",true)
        s:center("Nextcloud may still send this reply. Check Sent and Outbox before writing another.",p(324),p(195),"body")
        U.footer(s,{{"back","Back to email"}},"back")
    else
        s:header("Review reply",nil,true)
        local reply=b.reply
        local body="From  "..reply.from.."\nTo  "..reply.to.."\n"..reply.subject.."\n\n"..(b.draft or "")
        U.content(s,b,body,p(108),p(474))
        local items={{"back","Cancel"},{"editMail",b.draft and "Edit" or "Write"}}
        if b.draft and b.draft:find("%S") and not b.offsets[b.pos+1] then items[3]={"sendMail","Send"} end
        U.footer(s,items,"sendMail",a.notice or
            (reply.different and "Reply address differs from sender." or "Plain text  ·  One recipient"))
    end
end
return R
