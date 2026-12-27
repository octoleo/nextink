-- Shared controls for the text-oriented Nextcloud sections. All targets
-- participate in the existing single focus order on button-only readers.
local tr = require("lib.locale").t
local U={}
function U.editable(c,text)
    return #text<=256 or c.input.pointer and (utf8.len(text) or 513)<=512
end
function U.page(a,c,page,focus,message)
    a.panel.page,a.focus,a.notice=page,focus,message
    a:render(c)
end
function U.buttons(s,items,y,h,primary)
    local p,gap=s.p,s.p(10)
    local step=(s.inner+gap)//#items
    for i,v in ipairs(items) do
        s:button(v[1]=="back" and "backFooter" or v[1],v[2],s.x+(i-1)*step,y,step-gap,h or p(60),v[1]==primary,v[3] or "meta")
    end
end
function U.footer(s,buttons,on,message)
    local p=s.p
    if message then s:center(message,s.h-p(150),p(65),"small",true) end
    U.buttons(s,buttons,s.h-p(78),p(60),on)
end
function U.row(s,id,y,h,title,subtitle,selected)
    local p,x,w=s.p,s.x,s.inner
    local focus=s:hit(id,x,y,w,h)
    if focus then s:rect(x-p(4),y+p(2),w+p(8),h-p(4),p(8),false,15,p(3)) end
    s:text(title,x+p(6),y+p(3),w-p(14),h//2,"body",true)
    s:text(subtitle,x+p(6),y+h//2,w-p(14),h//2-p(3),"small",selected)
    s:rule(y+h)
end
function U.pages(s,b,n,size,y,more,prior,total)
    local p,x,w=s.p,s.x,s.inner
    local count=math.max(1,(n+size-1)//size)
    b.index=math.max(1,math.min(b.index or 1,count))
    prior=prior or 0
    if count>1 or more or prior>0 then
        s.pages=count
        if b.index>1 or prior>0 then s:button("prevPage",tr("ui.prev"),x,y,p(126),p(49),false,"small") end
        local label=(prior+b.index).." / "..(total or prior+count)..(more and not total and "+" or "")
        if total and total>10 then
            s:button("goPage",label,x+p(133),y,w-p(266),p(49),false,"small")
        else
            s:text(label,x+p(128),y,w-p(256),p(49),"small",false,"center")
        end
        if b.index<count or more then s:button("nextPage",tr("ui.more"),x+w-p(126),y,p(126),p(49),false,"small") end
    end
    return (b.index-1)*size
end
function U.turn(a,c,b,id,first,more)
    if id=="nextPage" and b.index==(a.frame.pages or 1) and more then return more() end
    b.index=math.max(1,math.min(a.frame.pages or 1,(b.index or 1)+(id=="prevPage" and -1 or 1)))
    a.focus=first or "row1"
    a:render(c)
end
function U.keyboard(a,c,title,value,limit,apply)
    local b=a.panel
    if b.keyboard then return end
    b.keyboard=true
    local _,err=c.input:text({title=title,text=value or "",max_bytes=limit},function(x,v)
        b.keyboard=nil
        if a.panel~=b then return end
        if v then apply(x,v:gsub("[%z\r]","")) end
        if a.panel==b then a:render(x) end
    end)
    if err then b.keyboard=nil a.notice=tr("ui.keyboard") a:render(c) end
end
-- Keep a local draft when the keyboard is dismissed. Only the editor's
-- explicit Cancel target drops text. Saving or sending is a separate action.
function U.compose(a,c,b,label,current,apply)
    if not c.input.pointer then return U.keyboard(a,c,label,current,256,apply) end
    b.typing,b.apply=label,apply
    a:render(c)
    local editor=c.input:edit({rect=a.frame.editor,text=current,max_chars=512,multiline=true,
        enter="newline",kind="text",placeholder=label.."…",on_end=function(x,v)
            if a.panel~=b then return end
            b.typing,b.editor,b.apply=nil,nil,nil
            if v then apply(x,v) end
            a:render(x)
        end})
    if not editor then
        b.typing,b.apply=nil,nil
        a.notice=tr("ui.keyboard")
        return a:render(c)
    end
    b.editor=editor
end
function U.finish(a,c,b,keep)
    local v=b.editor and b.editor:close()
    local apply=b.apply
    b.typing,b.editor,b.apply=nil,nil,nil
    if keep and v then apply(c,v) end
    a:render(c)
end
function U.editor(s,b)
    local p,x,w=s.p,s.x,s.inner
    s:header(b.typing,nil,true)
    local height=math.max(p(64),s.h-s.keyboard-p(201))
    s:rect(x,p(98),w,height,p(10))
    s.editor={x=x+p(12),y=p(109),w=w-p(24),h=height-p(22)}
    U.buttons(s,{{"cancelText",tr("ui.cancel")},{"keep",tr("ui.keep")}},p(116)+height,p(62),"keep")
end
function U.content(s,b,text,y,h)
    -- Measure just one bounded page of text. No repeated scan from the
    -- beginning when reading the last pages of a long note.
    local n=b.pos or 1
    b.offsets=b.offsets or {1}
    local start=b.offsets[n] or 1
    local limit=b.pageBytes or 4096
    local span=require("lib.ical").cut(text:sub(start,start+limit+3),limit)
    local _,_,used=s.f.body:layout(span,s.inner,h,{wrap="word",line_gap=s.p(5)})
    if not used or used==0 then used=(utf8.offset(span,2) or #span+1)-1 end
    local part=span:sub(1,used)
    b.offsets[n+1]=start+used<=#text and start+used or nil
    if b.turnFocus and not b.offsets[n+1] then s.focus="prevPage" end
    s:add("text_box",s.x,y,s.inner,h,part,{font=s.f.body,align="left",valign="top",wrap="word",
        overflow="clip",line_gap=s.p(5),color=15})
    if n>1 or b.offsets[n+1] then
        local p,x,w=s.p,s.x,s.inner
        local yy=y+h+p(8)
        if n>1 then s:button("prevPage",tr("ui.prev"),x,yy,p(128),p(50),false,"small") end
        s:text(tr("ui.page",{n=n}),x+p(128),yy,w-p(256),p(50),"small",true,"center")
        if b.offsets[n+1] then s:button("nextPage",tr("ui.more"),x+w-p(128),yy,p(128),p(50),false,"small") end
    end
end
function U.read(a,c,id)
    local b=a.panel
    local n=(b.pos or 1)+(id=="nextPage" and 1 or -1)
    if b.offsets and b.offsets[n] then
        b.pos=n
        a.focus=n==1 and "nextPage" or id
        b.turnFocus=id=="nextPage"
        a:render(c)
        if b.turnFocus and not b.offsets[n+1] then a.focus="prevPage" end
        b.turnFocus=nil
    end
end
return U
