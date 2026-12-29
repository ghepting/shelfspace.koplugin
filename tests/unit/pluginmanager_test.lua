local T = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]+$") or ".") .. "/helper.lua")
local PluginManager = require("shelfspace/pluginmanager")

print("plugin manager")

local builtin = { text = "Built-in plugins", sub_item_table = { { text = "OPDS" }, { text = "Terminal (outdated)" } } }
local user = { text = "User plugins", sub_item_table = { { text = "Fonts" }, { text = "Weather" } } }
local manager = { id = "plugin_management", text = "Gestion", sub_item_table = { builtin, user } }
local more = { id = "more_tools", sub_item_table = { { id = "terminal" }, manager } }
local tabs = { { { id = "history" } }, { { id = "calibre", sub_item_table = { { text = "x" } } }, more } }

T.test("the plugin manager is found in the menu by its id, whatever it is called", function()
    local tab, path = PluginManager.find(tabs)
    T.eq(tab, 2)
    T.eq(#path, 2)
    T.eq(path[1], more)
    T.eq(path[2], manager)
end)

T.test("a menu without one gives nothing, and it is not opened", function()
    T.eq(PluginManager.find({ { { id = "history" } } }), nil)
    T.eq(PluginManager.open({ tab_item_table = {}, onShowMenu = function() error("opened") end }, "x"), false)
    T.eq(PluginManager.open(nil, "x"), false)
end)

T.test("a plugin is found in the list it is in, also when KOReader calls it outdated", function()
    local list, at = PluginManager.locate(manager.sub_item_table, "Weather")
    T.eq(list, user) T.eq(at, 2)
    list, at = PluginManager.locate(manager.sub_item_table, "Terminal")
    T.eq(list, builtin) T.eq(at, 2)
    list, at = PluginManager.locate(manager.sub_item_table, "Nowhere")
    T.eq(list, nil) T.eq(at, nil)
end)

T.test("an older KOReader has one list for all", function()
    local list, at = PluginManager.locate({ { text = "Fonts" }, { text = "OPDS" } }, "OPDS")
    T.eq(list, nil) T.eq(at, 2)
end)

T.test("opening walks the menu to the plugin's page, and says when it is closed", function()
    local went, page, closed, menu = {}, nil, "", nil
    menu = {
        tab_item_table = tabs,
        onShowMenu = function(_, tab)
            T.eq(tab, 2)
            menu.menu_container = { {
                perpage = 1, close_callback = function() closed = closed .. "menu " end,
                onMenuSelect = function(_, item) went[#went + 1] = item end, updateItems = function(_, n) page = n end,
            } }
        end,
    }
    T.eq(PluginManager.open(menu, "Weather", function() closed = closed .. "told" end), true)
    T.eq(#went, 3) T.eq(went[3], user) T.eq(page, 2)
    menu.menu_container[1].close_callback()
    T.eq(closed, "menu told")
end)

T.done()
