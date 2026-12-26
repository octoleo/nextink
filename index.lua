local Client = require("lib.client")
local app

function on_load(ctx)
    app = Client.new(ctx)
end

function on_draw(ctx, g)
    -- First-use glyph rasterization is significant on Gancao readers.
    ctx.budget:extend()
    app.frame:draw(ctx, g)
end

function on_input(ctx, event)
    return app:input(ctx, event)
end

function on_resume(ctx)
    if app.account and app.view~="home" then app:wakeWifi(ctx) end
    if app.view=="calendar" then app:render(ctx) end
end

function on_leave(ctx)
    if app.radioTimer then app.radioTimer:cancel() end
    app:stop()
    app:closeOverlay()
    app:releaseQR(ctx)
    app = nil
end
