local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local util = require("util")
local _ = require("gettext")
local N_ = _.ngettext
local T = require("ffi/util").template

local Controls = require("shelfspace/controls")
local Plugins = require("shelfspace/plugins")
local UI = require("shelfspace/ui")
local sp = UI.sp

local ROW_H = sp(46) -- as the Library's

-- Every KOReader plugin and its size, laid out and worked as the Library is: search, filter and sort it to find the ones you could do
-- without. They are not selected and deleted here as files are, so the rows have no checkbox: a tap opens the plugin's card.
return function(screen, th, width)
    local plugin = screen.plugin
    local found = plugin.plugins
    if not found then return { message = _("Scanning your library…") } end

    local view = screen.plugin_view
    local items = Plugins.select(found.items, view)
    local gap, vgap, tile = sp(10), sp(5), sp(34)
    local off_w, size_w = sp(76), sp(92)
    -- A row is a gap, the tile, a gap, the name, "Disabled" (or "Link") when it is, the size and a gap.
    local name_w = width - tile - off_w - size_w - 3 * gap

    local function build(i, row_h)
        local h = (row_h or ROW_H) - vgap
        local item = items[i]
        -- The tile says where it came from, in words and not only in colour.
        local fill = item.builtin and th.koreader_tile or th.plugins
        local label = item.builtin and "KO" or "USER"
        -- A search also looks at the folder's name, so the row shows what it may have found.
        local under = view.query and UI.text(item.folder, 12, { color = th.muted, max_width = name_w }) or nil
        local name = UI.text(item.name, 18, { bold = true, color = item.off and th.muted or th.ink, max_width = name_w })
        -- The version goes after the name when there is room for all of both; the card always has it.
        if item.version then
            local version = UI.text(item.version, 13, { color = th.muted })
            if name:getSize().w + gap + version:getSize().w <= name_w then
                name = HorizontalGroup:new{ align = "center", name, HorizontalSpan:new{ width = gap }, version }
            end
        end
        local row = FrameContainer:new{
            bordersize = 0, padding = 0, margin = 0, radius = sp(8), background = item.builtin and th.tint_koreader or th.tint_plugins,
            HorizontalGroup:new{
                align = "center",
                HorizontalSpan:new{ width = gap },
                CenterContainer:new{ dimen = Geom:new{ w = tile, h = h }, FrameContainer:new{
                    bordersize = 0, padding = 0, margin = 0, radius = sp(7), background = fill,
                    CenterContainer:new{ dimen = Geom:new{ w = tile, h = tile }, UI.text(label, #label >= 4 and 10 or 11, { bold = true, color = th.white }) },
                } },
                HorizontalSpan:new{ width = gap },
                LeftContainer:new{ dimen = Geom:new{ w = name_w, h = h },
                    UI.stack(name, under) },
                RightContainer:new{ dimen = Geom:new{ w = off_w, h = h }, UI.text(item.off and _("Disabled") or item.link and _("Link") or "", 15, { bold = true, color = th.muted }) },
                RightContainer:new{ dimen = Geom:new{ w = size_w, h = h }, UI.text(util.getFriendlySize(item.size), 15, { bold = true, color = th.ink }) },
                HorizontalSpan:new{ width = gap },
            },
        }
        local cell = VerticalGroup:new{ align = "left", row }
        if th.tinted then
            table.insert(cell, VerticalSpan:new{ width = vgap })
        else
            -- On a gray screen there is no tint to separate the rows, so a thin rule does.
            table.insert(cell, LineWidget:new{ dimen = Geom:new{ w = width, h = vgap - Size.line.thin }, background = th.bg })
            table.insert(cell, LineWidget:new{ dimen = Geom:new{ w = width, h = Size.line.thin }, background = th.line })
        end
        local function card() plugin:showPlugin(item) end
        return UI.tappable(cell, card, card)
    end

    local function set(changes) return function() screen:setPluginView(changes) end end
    local header = VerticalGroup:new{
        align = "left",
        VerticalSpan:new{ width = sp(4) },
        Controls.row(th, width, {
            query = view.query, filters = (view.origin and 1 or 0) + (view.off and 1 or 0), sort = view.sort, descending = view.descending,
            clear_query = set({ query = false }),
            ask_query = function() screen:askQuery(_("Search plugins by name"), view.query, function(text) screen:setPluginView({ query = text or false }) end) end,
            ask_filter = function() screen:askPluginFilter() end,
            ask_sort = function()
                screen:askSort(Plugins.SORTS, view.sort, function(option) screen:setPluginView({ sort = option.id, descending = option.descending }) end)
            end,
            flip_sort = set({ descending = not view.descending }),
        }),
        VerticalSpan:new{ width = sp(8) },
    }

    -- What is narrowing the list, each with a ✕ that undoes just that; with nothing narrowing it, shortcuts to the ones you could remove.
    local chips = HorizontalGroup:new{}
    local function add_chip(text, opts)
        if #chips > 0 then table.insert(chips, HorizontalSpan:new{ width = sp(6) }) end
        table.insert(chips, UI.chip(th, text, opts))
    end
    if view.origin then
        add_chip((view.origin == "added" and _("User plugins") or _("Built-in plugins")) .. " ✕", { active = true, on_tap = set({ origin = false }) })
    end
    if view.off then add_chip(_("Disabled") .. " ✕", { active = true, on_tap = set({ off = false }) }) end
    if #chips == 0 and not view.query then
        local cut = Plugins.shortcuts(found.items)
        if cut.added.count > 0 then
            add_chip(T(_("User plugins · %1"), util.getFriendlySize(cut.added.size)), { fill = th.plugins, size = 14, on_tap = set({ origin = "added" }) })
        end
        if cut.off.count > 0 then
            add_chip(T(_("Disabled · %1"), util.getFriendlySize(cut.off.size)), { fill = th.danger, size = 14, on_tap = set({ off = true }) })
        end
    end
    local count = T(N_("%1 plugin", "%1 plugins", #items), #items)
    if #items > 0 then
        local size = 0
        for _i, item in ipairs(items) do size = size + item.size end
        count = T(_("%1 · %2"), count, util.getFriendlySize(size))
    end
    Controls.addLine(header, width, #chips > 0 and chips or HorizontalSpan:new{ width = 0 },
        UI.text(count, 15, { color = th.muted, max_width = width - 2 * gap }))
    if found.restart then
        local ask = UI.chip(th, _("Restart…"), { fill = th.danger, size = 14, on_tap = function() plugin:askForRestart() end })
        Controls.addLine(header, width, UI.text(_("KOReader needs a restart"), 15, { bold = true, color = th.ink, max_width = width - ask:getSize().w - gap }), ask)
    end

    return {
        header = header, count = #items, row_h = ROW_H, build = build,
        empty = function(h)
            if #found.items == 0 then return Controls.empty(th, width, h, _("No plugins"), _("KOReader has no plugins here.")) end
            return Controls.empty(th, width, h, _("Nothing matches"),
                view.query and T(_("No plugin here matches “%1”."), Controls.shorten(view.query, 20)) or _("No plugin matches these filters."),
                _("Show all plugins"), set({ query = false, origin = false, off = false }))
        end,
    }
end
