-- The way from ShelfSpace to KOReader's own plugin manager, which turns plugins off and deletes them (ShelfSpace does neither). It is a page
-- of KOReader's menu, not a screen of its own, so this opens the menu and walks to it.
local PluginManager = {}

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
