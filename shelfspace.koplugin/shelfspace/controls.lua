-- What the Library and the Plugins tab have in common around their lists: the row of controls (search, filter, sort and which way), the
-- line under it, and what is shown when nothing matches.
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local RightContainer = require("ui/widget/container/rightcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("gettext")
local T = require("ffi/util").template

local Icons = require("shelfspace/icons")
local Search = require("shelfspace/search")
local UI = require("shelfspace/ui")
local sp = UI.sp

local Controls = {}

-- At most `max` characters, cut on a character boundary.
function Controls.shorten(text, max)
    local count, cut = 0, #text
    for pos in text:gmatch("()[%z\1-\127\194-\244][\128-\191]*") do
        count = count + 1
        if count > max then cut = pos - 1 break end
    end
    return count > max and (text:sub(1, cut) .. "…") or text
end

-- One row of controls: search, the filters, how it is sorted and which way.
-- The labels are never squeezed: each button gets room for its own text.
-- An arrow down is biggest, newest or most recent first (Z to A for names), an arrow up the other way round.
-- o: query, filters (how many are on), sort, descending; and what each does: clear_query, ask_query, ask_filter, ask_sort, flip_sort.
function Controls.row(th, width, o)
    local gap = sp(10)
    local direction_button = UI.button(th, {
        icon = Icons.sortWidget(o.sort, o.descending, sp(24), th.ink, th.white), text = o.descending and "↓" or "↑",
        callback = o.flip_sort,
    })
    -- Search is a magnifier until you search, then a chip with what you searched for; tapping that clears it.
    local search_button
    if o.query then
        search_button = UI.button(th, {
            text = T(_("“%1” ✕"), Controls.shorten(o.query, 10)), size = 15, background = th.accent, color = th.white,
            callback = o.clear_query,
        })
    else
        search_button = UI.button(th, { icon = Icons.searchWidget(sp(24), th.ink, th.white), text = "🔍", callback = o.ask_query })
    end
    local active = o.filters
    local rest_w = width - search_button:getSize().w - direction_button:getSize().w - 3 * gap
    local filter_w = math.floor(rest_w / 2)
    return HorizontalGroup:new{
        align = "center",
        search_button,
        HorizontalSpan:new{ width = gap },
        UI.button(th, {
            text = active > 0 and T(_("Filter · %1 ▾"), active) or _("Filter ▾"), size = 15, width = filter_w,
            background = active > 0 and th.accent or nil, color = active > 0 and th.white or nil,
            callback = o.ask_filter,
        }),
        HorizontalSpan:new{ width = gap },
        UI.button(th, { text = T(_("Sort: %1 ▾"), Search.sortBy(o.sort).short), size = 15, width = rest_w - filter_w, callback = o.ask_sort }),
        HorizontalSpan:new{ width = gap },
        direction_button,
    }
end

-- Adds the line under the controls to `header`: `left` (where you are, or chips for what is narrowing the list) and `count_text` at the
-- right, ending a gap short of the edge.
function Controls.addLine(header, width, left, count_text)
    local gap = sp(10)
    local left_size = left:getSize()
    if left_size.w + count_text:getSize().w + 2 * gap <= width then
        table.insert(header, HorizontalGroup:new{
            align = "center",
            left,
            RightContainer:new{ dimen = Geom:new{ w = width - left_size.w - gap, h = math.max(left_size.h, count_text:getSize().h) }, count_text },
            HorizontalSpan:new{ width = gap },
        })
    else
        -- No room for both on a line: the left on its own, then the count at the right.
        table.insert(header, left)
        table.insert(header, VerticalSpan:new{ width = sp(6) })
        table.insert(header, RightContainer:new{ dimen = Geom:new{ w = width - gap, h = count_text:getSize().h }, count_text })
    end
    table.insert(header, VerticalSpan:new{ width = sp(8) })
end

-- Nothing to list: a headline, why, and a button that undoes it (`label` and `on_tap`, or neither), over the `h` pixels the rows would
-- have taken.
function Controls.empty(th, width, h, headline, line, label, on_tap)
    local room = width - 4 * sp(10)
    local group = VerticalGroup:new{
        align = "center",
        UI.text(headline, 22, { bold = true, color = th.ink, max_width = room }),
        VerticalSpan:new{ width = sp(8) },
        UI.text(line, 15, { color = th.muted, max_width = room }),
    }
    if on_tap then
        table.insert(group, VerticalSpan:new{ width = sp(18) })
        table.insert(group, UI.button(th, { text = label, size = 15, callback = on_tap }))
    end
    return FrameContainer:new{
        bordersize = 0, padding = 0, margin = 0, background = th.white,
        CenterContainer:new{ dimen = Geom:new{ w = width, h = h }, group },
    }
end

return Controls
