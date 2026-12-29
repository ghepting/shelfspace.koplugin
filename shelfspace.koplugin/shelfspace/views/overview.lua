local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local Donut = require("shelfspace/donut")
local Icons = require("shelfspace/icons")
local UI = require("shelfspace/ui")
local sp = UI.sp

-- Where the device's storage went: the donut, and a row for each of books, plugins, KOReader's data, other files and free space. The rows
-- are the chart's legend. The ones with a tab of their own open it, as their slices do; Other's (i) explains what it is.
return function(screen, th, width, layout)
    local plugin = screen.plugin
    local u = plugin.usage
    local b = plugin.tree and plugin:breakdown(u) or nil
    local function open(tab) return function() screen:switchTab(tab) end end

    local rows
    if b then
        rows = {
            { label = _("Books"), bytes = b.books, color = th.books, tint = th.tint_books, on_tap = open("library") },
            { label = _("Plugins"), bytes = b.plugins, color = th.plugins_slice, tint = th.tint_plugins, on_tap = open("plugins") },
            { label = _("KOReader"), bytes = b.koreader, color = th.koreader, tint = th.tint_koreader, on_tap = open("koreader") },
            { label = _("Other"), bytes = b.other, color = th.other, tint = th.tint_other, on_info = function() plugin:explainOther(b) end },
            { label = _("Free"), bytes = u.available, color = th.free_space, tint = th.tint_free },
        }
    else -- still scanning
        rows = {
            { label = _("Used"), bytes = u.used, color = th.other, tint = th.tint_other },
            { label = _("Free"), bytes = u.available, color = th.free_space, tint = th.tint_free },
        }
    end
    local slices = {}
    for i, r in ipairs(rows) do slices[i] = { fraction = r.bytes / u.total, color = r.color, on_tap = r.on_tap } end

    -- Upright the chart sits over its legend, and sideways beside it. It gives way to the legend when the page is short.
    local gap, row_gap, row_h = sp(20), sp(8), sp(50)
    local legend_h = 5 * row_h + 4 * row_gap
    local diameter, legend_w
    if layout.sideways then
        diameter = math.min(math.floor(width * 0.42), layout.h)
        legend_w = width - diameter - 2 * gap
        row_h = math.min(row_h, math.floor((layout.h - 4 * row_gap) / 5))
        legend_h = 5 * row_h + 4 * row_gap
    else
        diameter = math.min(math.floor(width * 0.5), layout.h - legend_h - 2 * gap)
        legend_w = width
    end

    local dot, chevron = sp(18), sp(24)
    local function legend_row(r)
        local pad = sp(14)
        local size = UI.text(util.getFriendlySize(r.bytes), 18, { bold = true, color = th.ink })
        local inner_w = legend_w - 2 * pad - 2 * Size.border.thin
        -- The (i) sits right after the word, so the sizes line up; the chevron says a row opens something, and its room is kept on every row.
        local info = r.on_info and UI.tappable(IconWidget:new{ icon = "notice-info", alpha = true, width = sp(24), height = sp(24) }, r.on_info)
        local left = HorizontalGroup:new{
            align = "center",
            FrameContainer:new{
                bordersize = Size.border.thin, padding = 0, margin = 0, radius = sp(4), color = th.ink, background = r.color,
                HorizontalGroup:new{ HorizontalSpan:new{ width = dot }, VerticalSpan:new{ width = dot } },
            },
            HorizontalSpan:new{ width = sp(12) },
            UI.text(r.label, 19, { bold = true, color = th.ink }),
            HorizontalSpan:new{ width = info and sp(8) or 0 },
            info or HorizontalSpan:new{ width = 0 },
        }
        local mark = r.on_tap and (Icons.chevronWidget(chevron, th.ink) or UI.text("›", 20, { bold = true, color = th.ink }))
            or HorizontalSpan:new{ width = chevron }
        local row = FrameContainer:new{
            bordersize = Size.border.thin, radius = sp(8), margin = 0, padding = 0, color = th.tinted and r.tint or th.line, background = r.tint,
            HorizontalGroup:new{
                align = "center",
                HorizontalSpan:new{ width = pad },
                left,
                RightContainer:new{
                    dimen = Geom:new{ w = inner_w - left:getSize().w, h = row_h },
                    HorizontalGroup:new{
                        align = "center", size, HorizontalSpan:new{ width = sp(8) },
                        CenterContainer:new{ dimen = Geom:new{ w = chevron, h = row_h }, mark },
                    },
                },
                HorizontalSpan:new{ width = pad },
            },
        }
        return r.on_tap and UI.tappable(row, r.on_tap) or row
    end

    local legend = VerticalGroup:new{ align = "left" }
    for i, r in ipairs(rows) do
        if i > 1 then table.insert(legend, VerticalSpan:new{ width = row_gap }) end
        table.insert(legend, legend_row(r))
    end

    local used_share = u.total > 0 and u.used / u.total or 0
    local whole = Geom:new{ w = diameter, h = diameter }
    local chart = OverlapGroup:new{
        dimen = whole,
        Donut:new{
            diameter = diameter, bg = th.bg, ink = th.ink, slices = slices,
            on_tap = function(slice) if slice.on_tap then slice.on_tap() end end,
        },
        CenterContainer:new{
            dimen = whole:copy(),
            VerticalGroup:new{
                align = "center",
                UI.text(string.format("%d%%", 100 - math.floor(used_share * 100 + 0.5)), 38, { face = "tfont", color = th.ink }),
                UI.text(_("free"), 18, { color = th.ink }),
                UI.text(T(_("of %1"), util.getFriendlySize(u.total)), 15, { color = th.muted }),
            },
        },
    }
    local body
    if layout.sideways then
        body = HorizontalGroup:new{ align = "center", chart, HorizontalSpan:new{ width = 2 * gap }, legend }
    else
        body = VerticalGroup:new{
            align = "left",
            VerticalSpan:new{ width = math.floor(gap / 2) },
            CenterContainer:new{ dimen = Geom:new{ w = width, h = diameter }, chart },
            VerticalSpan:new{ width = gap },
            legend,
        }
    end
    return { body = body }
end
