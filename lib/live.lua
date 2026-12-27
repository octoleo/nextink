-- Read-only sync for Live Home and independent, networked sleep sessions.
local Agenda = require("lib.agenda")
local Faces = require("lib.faces")
local D = require("lib.dates")
local L = {}

function L.sync(ctx,account,send,old,book,done,show,skipAlerts,defer)
    local day=D.today(ctx.clock:now())
    if not day or not account then return done(ctx,nil) end

    local function failed(c,r)
        local wait=r and (r.retry or (r.status==429 and 60))
        local discard=r and (r.status==401 or r.status==403 or r.noAccess)
        if discard then
            Faces.erase(c)
            c.storage:remove("calendar-month.bin")
        end
        done(c,nil,book,wait,nil,discard)
    end
    Agenda.directory(ctx,account,ctx.state.hidden,book,true,send,function(c,directory,err,r)
        if not directory then return failed(c,r) end
        local function received(x,sheet,reply)
            if not sheet then return failed(x,reply) end
            -- The optional notifications API may be slow or absent. Paint
            -- fresh events first and keep them even if that endpoint fails.
            if show then show(x,sheet) end
            local function finish(cc,alerts)
                if alerts and not alerts.error then
                    local items=Faces.alerts(cc,alerts.data)
                    if items and not Faces.sameAlerts(sheet.alerts,items) then
                        -- A first paint may already have published this sheet.
                        -- Keep the old value immutable for change detection.
                        local updated={}
                        for k,v in pairs(sheet) do updated[k]=v end
                        updated.alerts=items
                        sheet=updated
                    end
                end
                local function save(y)
                    if not Faces.store(y,sheet,old) then sheet.saved=0 end
                    done(y,sheet,directory,nil,alerts)
                end
                if cc.lock and #sheet.events>24 then cc:after(1,save)
                else save(cc) end
            end
            if skipAlerts then return finish(x) end
            send(x,"reminders",{optional=true},finish)
        end
        local sheet=Faces.reuse(c,old,directory.revision,directory.discovered)
        if sheet then return received(c,sheet) end
        Agenda.load(c,account.base,directory,day,send,function(x,data,problem,reply)
            received(x,Faces.project(x,data,old),reply)
        end,{defer=defer,retained=Faces.unchanged(c,old,directory)})
    end)
end
return L
