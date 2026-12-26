-- Shared read-only calendar sync for Live Home and timed sleep sessions.
local Agenda = require("lib.agenda")
local Faces = require("lib.faces")
local D = require("lib.dates")
local L = {}
function L.sync(ctx,account,send,old,book,done)
    local clock=ctx.clock:now()
    local day,now=D.today(clock),D.now(clock)
    if not day or not account then return done(ctx,nil) end
    -- Read the status stream before the larger calendar query. Nothing is
    -- marked read and a missing Notifications app does not prevent CalDAV.
    send(ctx,"reminders",{optional=true},function(c,n)
        local alerts=not n.error and Faces.alerts(c,n.data) or nil
        if n.status==429 or n.status==401 then return done(c,nil,book,n.retry or 60) end
        local function load(cc,directory,err,r)
            if not directory then return done(cc,nil,nil,r and r.retry) end
            local function finish(x,sheet,reply)
                if sheet then
                    sheet.alerts=alerts or sheet.alerts
                    local saved=old and (old.saved or old.minute)
                    if not x.lock and saved and sheet.minute-saved<15 and Faces.same(old,sheet) then
                        sheet.saved=saved
                    elseif x.lock and #sheet.events>24 then
                        -- Save a larger encrypted projection in a separate
                        -- preparation callback so parsing has its own budget.
                        x:after(1,function(y)
                            Faces.save(y,sheet)
                            done(y,sheet,directory,reply and reply.retry)
                        end)
                        return
                    else Faces.save(x,sheet) end
                end
                done(x,sheet,directory,reply and reply.retry)
            end
            if directory.revision and old and old.day==day and old.offset==clock.offset_minutes
                and old.titles==(cc.state.faceTitles==true) and old.revision==directory.revision
                and old.checked and now>=old.minute and now-old.checked<360 then
                -- An identical set of enabled calendars and collection tags.
                -- Rebuild the stream at the current time, including new alarms.
                local sheet={}
                for k,v in pairs(old) do sheet[k]=v end
                sheet.minute,sheet.saved=now,nil
                return finish(cc,sheet)
            end
            Agenda.load(cc,account.base,directory,day,send,function(x,data,problem,reply)
                finish(x,Faces.project(x,data,old),reply)
            end)
        end
        if book and book.tagged then
            Agenda.collections(c,account.base,c.state.hidden,book.home,book.addresses,send,load)
        elseif book then load(c,book)
        else Agenda.discover(c,account.base,c.state.hidden,send,load) end
    end)
end
return L
