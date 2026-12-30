-- Turns a plugin on or off and deletes it, as KOReader's own plugin manager does (it has the same effect there, and KOReader has to restart
-- for it), or, in a KOReader too old for that, opens the page of KOReader's menu that lists the plugins.
local PluginManager = {}

local SUFFIX = ".koplugin"

-- KOReader's own record of the plugin `item` (from Plugins.list), which its plugin manager works on too; nil when there is none, and in a
-- KOReader whose plugin manager is an older one, which keeps what is turned off in other ways.
function PluginManager.record(loader, item, realpath)
    if type(loader.showPluginDialog) ~= "function" or type(loader.genPluginManagerSubItem) ~= "function" then return nil end
    if not loader.all_plugins then loader:genPluginManagerSubItem() end -- it makes the records for its menu
    for _, record in ipairs(loader.all_plugins or {}) do
        if record.path and realpath(record.path) == (item.link or item.path) then return record end
    end
end

-- Enables or disables the plugin from the next start of KOReader; what it runs in the background stops now. `settings` is G_reader_settings.
function PluginManager.setOn(loader, record, on, settings)
    local disabled = settings:readSetting("plugins_disabled") or {}
    disabled[record.name] = not on and true or nil
    settings:saveSetting("plugins_disabled", disabled)
    record.enable = on
    local instance = not on and loader:getPluginInstance(record.name)
    if instance then loader:stopPluginInstance(instance) end
end

-- Whether KOReader has to restart for the plugins to be as they are now: one it started with is turned off or gone, or one that was off when
-- it started is turned on. Worked out from what is there, so it also sees what was done in KOReader's own menu, and what was undone.
-- `disabled`, `no_external` and `builtin` are as in Plugins.markOff; `exists(path)` says whether a folder is there.
function PluginManager.needsRestart(loader, disabled, no_external, builtin, exists)
    local function isOn(plugin)
        return not (disabled and disabled[plugin.name]) and not (no_external and not builtin[plugin.name]) and exists(plugin.path)
    end
    for _, plugin in ipairs(loader.enabled_plugins or {}) do
        if plugin.path and not isOn(plugin) then return true end
    end
    for _, plugin in ipairs(loader.disabled_plugins or {}) do
        if plugin.path and isOn(plugin) then return true end
    end
    return false
end

-- Whether KOReader knows where the plugin keeps its settings, and so can delete them. Only for one that is running.
function PluginManager.hasSettings(loader, record)
    local instance = loader:getPluginInstance(record.name)
    return instance and (instance.deletePluginSettings or instance.settings_file or instance.settings_key) and true or false
end

-- Whether ShelfSpace deletes this plugin: only a folder of its own that was added to KOReader. Not one that comes with KOReader, and not a
-- link, whose files are kept somewhere else (someone's source, say).
function PluginManager.canDelete(item)
    return not item.builtin and not item.link and item.path:match("/[^/]+" .. SUFFIX:gsub("%.", "%%.") .. "$") ~= nil
end

-- Deletes a folder and all in it. A link in it is removed, never what it leads to. Returns true, or false and the path that would not go.
local function removeFolder(path, fs, remove)
    local names = {}
    for name in fs.dir(path) do
        if name ~= "." and name ~= ".." then names[#names + 1] = name end
    end
    for _, name in ipairs(names) do
        local inside = path .. "/" .. name
        if fs.symlinkattributes(inside, "mode") == "directory" then
            local ok, stuck = removeFolder(inside, fs, remove)
            if not ok then return false, stuck end
        elseif not remove(inside) then
            return false, inside
        end
    end
    if not remove(path) then return false, path end
    return true
end

-- Deletes the plugin's folder. `fs` is lfs and `remove` os.remove. Already gone counts as done. Returns true, or false and what would not go.
function PluginManager.delete(item, fs, remove)
    if not PluginManager.canDelete(item) then return false, item.path end
    local mode = fs.symlinkattributes(item.path, "mode")
    if not mode then return true end
    if mode ~= "directory" then return false, item.path end
    return removeFolder(item.path, fs, remove)
end

-- After its folder is deleted: has KOReader forget the plugin, with its settings when `with_settings`.
function PluginManager.forget(loader, record, settings, with_settings)
    local instance = loader:getPluginInstance(record.name)
    if instance and with_settings then loader:deletePluginSettings(instance) end
    if instance then loader:stopPluginInstance(instance) end
    record.enable = false
    local disabled = settings:readSetting("plugins_disabled")
    if disabled then
        disabled[record.name] = nil
        settings:saveSetting("plugins_disabled", disabled)
    end
end

-- Where the plugin manager is in a menu (its tabs): the tab's number and the items to go through, the last being the manager's own; nil
-- when it is not there. Items are looked up by KOReader's id for them, so the language does not matter.
function PluginManager.find(tabs)
    local function walk(items, path)
        for _, item in ipairs(items or {}) do
            path[#path + 1] = item
            if item.id == "plugin_management" and item.sub_item_table then return path end
            if walk(item.sub_item_table, path) then return path end
            path[#path] = nil
        end
    end
    for i, tab in ipairs(tabs or {}) do
        local path = walk(tab, {})
        if path then return i, path end
    end
end

-- Where the plugin called `name` is in the manager's `items`: the list to go into (nil when it is in `items` itself, as in older KOReaders,
-- which have one list, not one for built-in plugins and one for yours) and its place there. nil, nil when it is not listed.
function PluginManager.locate(items, name)
    local function place(list)
        for i, item in ipairs(list or {}) do
            -- KOReader adds "(outdated)" to the name of some.
            if item.text == name or (item.text and item.text:sub(1, #name + 2) == name .. " (") then return i end
        end
    end
    local at = place(items)
    if at then return nil, at end
    for _, item in ipairs(items) do
        at = place(item.sub_item_table)
        if at then return item, at end
    end
end

-- Opens it over whatever is showing, at the page that lists the plugin called `name`. `menu` is KOReader's menu (the file manager's or the
-- reader's); `on_close` is called once it is closed again. Returns whether it could be opened.
function PluginManager.open(menu, name, on_close)
    if not (menu and menu.onShowMenu) then return false end
    if menu.tab_item_table == nil and menu.setUpdateItemTable then menu:setUpdateItemTable() end
    local tab, path = PluginManager.find(menu.tab_item_table)
    if not tab then return false end
    menu:onShowMenu(tab)
    local shown = menu.menu_container and menu.menu_container[1]
    if not shown then return false end
    for _, item in ipairs(path) do shown:onMenuSelect(item) end
    local list, at = PluginManager.locate(path[#path].sub_item_table, name)
    if list then shown:onMenuSelect(list) end
    if at then shown:updateItems(math.ceil(at / shown.perpage)) end
    local close = shown.close_callback
    shown.close_callback = function(...)
        if close then close(...) end
        on_close()
    end
    return true
end

return PluginManager
