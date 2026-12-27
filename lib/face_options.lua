local D=require("lib.dates")
local Faces=require("lib.faces")
local Art=require("lib.calendar_art")
local O={}
local views={month=true,week=true,day=true,updates=true,tasks=true}
local minutes={net0=0,net5=300,net15=900,net60=3600}
local function publish(a,ctx)
    local c=a.cal
    if not a.remember then a.notice="Enable Stay signed in first." return end
    local day=D.today(ctx.clock:now())
    if not day then a.notice="Sync the clock first." return end
    local function install(x,data)
        c.loading=false
        local sheet=Faces.project(x,data,c.snapshot)
        if sheet then
            c.snapshot=sheet
            sheet.alerts=c.alerts or sheet.alerts
            local saved=Faces.save(x,sheet)
            local widgets=Faces.publish(x,sheet)
            c.faceProblem=not widgets and "Some widgets could not update." or nil
            a.notice=(saved and widgets) and "Calendar display updated." or "Check storage and try again."
        else a.notice="Cannot update. Refresh Calendar." end
        a:render(x)
    end
    local first,last=D.window(day)
    if c.data and c.data.first<=first and c.data.last>=last and not c.data.limited then return install(ctx,c.data) end
    if not c.book or a.job or a.calParse then a.notice="Refresh Calendar first." return end
    c.loading=true
    require("lib.agenda").load(ctx,a.account.base,c.book,day,a:calendarSender(ctx),install,{defer=a:calendarBatch()})
end
local function go(a,ctx,page,focus,notice)
    a.cal.page,a.focus,a.notice=page,focus,notice
    a:render(ctx)
end
local function tasks(a,ctx)
    if not a.remember then a.notice="Turn on Stay signed in first." return end
    local c=a.cal
    a:stop()
    ctx.state.tasksOn=true
    local face=require("lib.task_faces")
    a.notice="Updating tasks…"
    face.live(ctx,a.account,c.book,face.read(ctx,a.account),a:calendarSender(ctx),a:calendarBatch(),function(x,sheet)
        if a.cal~=c then return end
        a.notice=sheet and "Task preview updated." or "Open Tasks to refresh the preview."
        a:render(x)
    end)
end
function O.act(a,ctx,id)
    local c=a.cal
    if id=="titles" or id=="widgets" or id=="publish" then
        if a.tileTimer then a.tileTimer:cancel() a.tileTimer=nil end
        if a.saveTimer then a.saveTimer:cancel() a.saveTimer=nil end
        a.published=nil
    end
    if id=="sleep" then return go(a,ctx,"sleep",ctx.state.sleepView or "updates") end
    if id=="preview" then return go(a,ctx,"preview","back") end
    if id=="homeToggle" then
        if ctx.system:is_home() then
            ctx.system:clear_home()
        elseif a.remember then
            local _,err=ctx.system:set_home(function(cc,ok)
                if ok then
                    cc:save_state()
                    return require("lib.home").start(a,cc)
                end
                go(a,cc,"settings","homeToggle","Home unchanged.")
            end)
            if not err then return end
            a.notice="Home is unavailable."
        else a.notice="Enable Stay signed in first." end
    elseif id=="sleepToggle" then
        if ctx.lockscreen:is_default() then
            ctx.lockscreen:clear_default()
            a.notice="Previous sleep screen restored."
        elseif not a.remember then a.notice="Enable Stay signed in first."
        else
            if ctx.state.sleepNet==nil then ctx.state.sleepNet=900 end
            ctx:save_state()
            ctx.lockscreen:set_default()
            return
        end
    elseif views[id] then
        ctx.state.sleepView=id
        a.notice=nil
        if id=="tasks" then tasks(a,ctx) end
    elseif minutes[id]~=nil then
        ctx.state.sleepNet=minutes[id]
        a.notice=minutes[id]==0 and "Using saved data only." or "More checks use more battery."
    elseif id=="taskTitles" and a.remember then
        ctx.state.taskTitles=not ctx.state.taskTitles
        local cleared=require("lib.task_faces").clear(ctx)
        tasks(a,ctx)
        if not cleared then a.notice="Check storage and remove old previews." end
    elseif id=="titles" and a.remember then
        ctx.state.faceTitles=not ctx.state.faceTitles
        if not Faces.erase(ctx) then a.notice="Could not clear old previews." end
        c.snapshot=nil
        publish(a,ctx)
    elseif id=="widgets" and a.remember then
        ctx.state.noWidgets=not ctx.state.noWidgets
        if ctx.state.noWidgets then
            local cleared=require("lib.task_faces").clearTile(ctx)
            a.notice=Faces.clearWidgets(ctx) and cleared and "Widgets cleared." or "Could not clear all widgets."
        else
            publish(a,ctx)
            if ctx.state.tasksOn then tasks(a,ctx) end
        end
    elseif id=="publish" then
        publish(a,ctx)
        if ctx.state.tasksOn and not a.job and not a.calParse then tasks(a,ctx) end
    elseif id=="account" then
        a.calendarAccount=true
        a.cal=nil
        return a:accountPage(ctx)
    end
    ctx:save_state()
    go(a,ctx,c.page,id,a.notice)
end
function O.draw(s,a,c,byId,ctx)
    local x,w,p=s.x,s.inner,s.p
    local mode=ctx.state.sleepView or "updates"
    if c.page=="preview" then
        local sheet
        if mode=="tasks" then
            if a.remember then sheet=require("lib.task_faces").read(ctx,a.account) end
        else sheet=Faces.present(c.snapshot or (a.remember and Faces.read(ctx)) or Faces.project(ctx,c.data),s.now) end
        local canvas=Art.sleep(ctx,sheet,mode,false)
        s.ops=canvas.ops
        s:rect(x,s.h-p(73),w,p(72),0,true,0)
        s:button("back","Back to sleep screens",x,s.h-p(63),w,p(52),false,"meta")
    elseif c.page=="sleep" then
        s:header("Sleep screens",nil,true)
        s:text("Show while locked",x,p(95),w,p(45),"body",true)
        byId(s,{{"updates","Updates"},{"day","Day"},{"tasks","Tasks"}},x,w,p(154),p(57),mode,"small")
        byId(s,{{"week","Week"},{"month","Month"}},x,w,p(224),p(57),mode)
        s:text("Check Nextcloud over Wi-Fi",x,p(305),w,p(45),"meta",true)
        local interval=ctx.state.sleepNet or 900
        byId(s,{{"net0","Off"},{"net5","5 min"},{"net15","15 min"},{"net60","1 hour"}},x,w,p(361),p(57),"net"..(interval//60),"small")
        s:center(a.notice or "Checks run on timer wakes if battery and Wi-Fi allow. More checks use more power.",p(430),p(104),"small")
        s:button("preview","Preview",x,p(556),w,p(61),false,"meta")
        if ctx.lockscreen then
            s:button("sleepToggle",ctx.lockscreen:is_default() and "Restore previous sleep screen" or "Set as sleep screen",x,s.h-p(127),w,p(68),true,"meta")
        end
    else
        s:header("Widgets and sleep",nil,true)
        s:button("sleep","Sleep screens",x,p(98),w,p(60),false,"meta")
        if a.remember then
            if c.desk then s:check("widgets","Show desk widgets",p(161),not ctx.state.noWidgets) end
            s:check("titles","Show event titles outside the app",p(219),ctx.state.faceTitles==true)
            s:check("taskTitles","Show task titles outside the app",p(277),ctx.state.taskTitles==true)
            s:text("Visible without your PIN. Private items always hide their titles.",x,p(336),w,p(64),"small",false,nil,nil,true)
            s:button("publish","Update previews",x,p(402),w,p(52),false,"meta")
        else
            s:center("Turn on Stay signed in to update calendar displays after you leave.",p(177),p(114),"meta")
            s:button("account","Account",x,p(317),w,p(58),false,"meta")
        end
        s:rule(p(466),2)
        s:text("Live Home",x,p(477),w,p(43),"body",true)
        s:text("Checks every minute on Home. Desk widgets follow saved times until the next sync.",x,p(524),w,p(84),"small",false,nil,nil,true)
        if ctx.system and ctx.system.is_home then
            s:button("homeToggle",ctx.system:is_home() and "Clear system home screen" or "Set as system home screen",x,p(619),w,p(62),true,"meta")
        end
        s:center(a.notice or c.faceProblem or "Use Back to return to Calendar.",p(690),p(86),"small")
    end
end
return O
