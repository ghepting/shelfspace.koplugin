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

local function settings(data)
    return { data = data, readSetting = function(self, k) return self.data[k] end, saveSetting = function(self, k, v) self.data[k] = v end }
end
local function loader(instances)
    local l = { stopped = {}, wiped = {} }
    l.showPluginDialog = function() end
    l.genPluginManagerSubItem = function(self) self.all_plugins = { { name = "a", path = "x/a.koplugin", enable = true }, { name = "b", path = "x/b.koplugin", enable = true } } end
    l.getPluginInstance = function(_, name) return (instances or {})[name] end
    l.stopPluginInstance = function(self, i) table.insert(self.stopped, i) end
    l.deletePluginSettings = function(self, i) table.insert(self.wiped, i) end
    return l
end
local function real(path) return "/real/" .. path end

T.test("KOReader's own record of a plugin is found, a linked one by where it leads", function()
    T.eq(PluginManager.record(loader(), { path = "/real/x/b.koplugin" }, real).name, "b")
    T.eq(PluginManager.record(loader(), { path = "/plugins/b.koplugin", link = "/real/x/b.koplugin" }, real).name, "b")
    T.eq(PluginManager.record(loader(), { path = "/real/x/c.koplugin" }, real), nil)
    T.eq(PluginManager.record({ genPluginManagerSubItem = function() end }, { path = "/real/x/b.koplugin" }, real), nil) -- an older KOReader
end)

T.test("turning a plugin off and on is what KOReader reads when it starts, also when nothing was ever turned off", function()
    local running, s = {}, settings({})
    local l = loader({ b = running })
    local record = PluginManager.record(l, { path = "/real/x/b.koplugin" }, real)
    PluginManager.setOn(l, record, false, s)
    T.eq(s.data.plugins_disabled.b, true) T.eq(record.enable, false) T.eq(l.stopped[1], running) T.eq(#l.wiped, 0)
    PluginManager.setOn(l, record, true, s)
    T.eq(s.data.plugins_disabled.b, nil) T.eq(record.enable, true) T.eq(#l.stopped, 1)
end)

-- A file system: path -> "file", "directory" or "link". Deleting works as on a real one: a folder has to be empty.
local function disk(files, stuck)
    local fs = {}
    function fs.symlinkattributes(path) return files[path] end
    function fs.dir(path)
        assert(files[path] == "directory", "listed something that is not a folder: " .. path)
        local names = { ".", ".." }
        for p in pairs(files) do
            local name = p:sub(1, #path + 1) == path .. "/" and p:sub(#path + 2)
            if name and not name:find("/") then names[#names + 1] = name end
        end
        local i = 0
        return function() i = i + 1 return names[i] end
    end
    local function remove(path)
        if path == stuck or not files[path] then return nil end
        for p in pairs(files) do if p:sub(1, #path + 1) == path .. "/" then return nil end end
        files[path] = nil
        return true
    end
    return fs, remove
end
local function sample()
    return {
        ["/p"] = "directory", ["/p/b.koplugin"] = "directory", ["/p/b.koplugin/main.lua"] = "file", ["/p/b.koplugin/lib"] = "directory",
        ["/p/b.koplugin/lib/x.lua"] = "file", ["/p/b.koplugin/source"] = "link", ["/p/c.koplugin"] = "directory", ["/p/c.koplugin/main.lua"] = "file",
    }
end
local function count(files) local n = 0 for _ in pairs(files) do n = n + 1 end return n end

T.test("deleting a plugin takes its folder and nothing else, and does not go through a link in it", function()
    local files = sample()
    T.eq(PluginManager.delete({ path = "/p/b.koplugin" }, disk(files)), true)
    T.eq(count(files), 3)
    assert(files["/p/c.koplugin/main.lua"], "the plugin beside it is still there")
    T.eq(PluginManager.delete({ path = "/p/b.koplugin" }, disk(files)), true) -- already gone
end)

T.test("a built-in plugin, a link and a folder that is not a plugin are never deleted", function()
    for _, item in ipairs({
        { path = "/p/b.koplugin", builtin = true }, { path = "/p/b.koplugin", link = "/src/b" }, { path = "/p" }, { path = "/p/b.koplugin/lib" }, { path = "/.koplugin" },
    }) do
        local files = sample()
        T.eq(PluginManager.canDelete(item), false)
        T.eq(PluginManager.delete(item, disk(files)), false)
        T.eq(count(files), count(sample()))
    end
    -- A folder that became a link since the list was made
    local files = sample()
    files["/p/d.koplugin"] = "link"
    T.eq(PluginManager.delete({ path = "/p/d.koplugin" }, disk(files)), false)
    T.eq(files["/p/d.koplugin"], "link")
end)

T.test("when something will not go, it says what", function()
    local ok, stuck = PluginManager.delete({ path = "/p/b.koplugin" }, disk(sample(), "/p/b.koplugin/lib/x.lua"))
    T.eq(ok, false) T.eq(stuck, "/p/b.koplugin/lib/x.lua")
end)

T.test("a restart is needed when the plugins are not as KOReader started them, and not once that is undone", function()
    local l = { enabled_plugins = { { name = "a", path = "/a" }, { name = "stats", path = "/s" } }, disabled_plugins = { { name = "z", path = "/z" } } }
    local gone = {}
    local function needs(disabled, no_external) return PluginManager.needsRestart(l, disabled, no_external, { stats = true }, function(p) return not gone[p] end) end
    T.eq(needs({ z = true }), false)
    T.eq(needs({ z = true, a = true }), true) -- turned off
    T.eq(needs({}), true) T.eq(needs(nil), true) -- z turned on
    T.eq(needs({ z = true }, true), true) -- every added one turned off
    gone["/z"] = true
    T.eq(needs({}), false) -- it was not running, so its going changes nothing
    gone["/a"] = true
    T.eq(needs({}), true)
end)

T.test("a deleted plugin is forgotten by KOReader, its settings only when asked", function()
    local running = { settings_key = "b" }
    local l, s = loader({ b = running }), settings({ plugins_disabled = { b = true, z = true } })
    local record = PluginManager.record(l, { path = "/real/x/b.koplugin" }, real)
    T.eq(PluginManager.hasSettings(l, record), true)
    T.eq(PluginManager.hasSettings(l, { name = "a" }), false)
    PluginManager.forget(l, record, s, false)
    T.eq(#l.wiped, 0) T.eq(l.stopped[1], running) T.eq(s.data.plugins_disabled.b, nil) T.eq(s.data.plugins_disabled.z, true)
    PluginManager.forget(l, record, s, true)
    T.eq(l.wiped[1], running)
end)

T.done()
