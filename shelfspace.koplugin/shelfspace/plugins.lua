-- KOReader's plugins and how much space each takes. Turning one off and deleting it are in pluginmanager.lua.
local Search = require("shelfspace/search")
local Stats = require("shelfspace/stats")

local Plugins = {}

local SUFFIX = ".koplugin"

-- The ways the list can be sorted: the Library's, without when a book was last opened.
Plugins.SORTS = {}
for _, option in ipairs(Search.SORTS) do
    if option.id ~= "opened" then table.insert(Plugins.SORTS, option) end
end

-- The plugins KOReader comes with, now or in an earlier version. Used when this KOReader does not have a list of its own to go by.
local BUILTIN = {}
for name in ([[archiveviewer autodim autofrontlight autostandby autosuspend autoturn autowarmth backgroundrunner batterystat bookshortcuts
    calibre cloudstorage coverbrowser coverimage docsettingtweak evernote exporter externalkeyboard gestures goodreads hello hotkeys
    httpinspector japanese keepalive kobolight kosync movetoarchive newsdownloader opds perceptionexpander profiles qrclipboard readtimer
    send2ebook SSH statistics storagestat systemstat terminal texteditor timesync vocabbuilder wallabag zsync]]):gmatch("%S+") do
    BUILTIN[name] = true
end

-- The names of the plugins that come with KOReader (name -> true). KOReader's plugin loader has the list, for its own plugin manager to
-- tell yours from its own, but keeps it to itself, so it is looked up in the functions that use it; without it, the list above does.
function Plugins.builtin(loader)
    for _, name in ipairs({ "_discover", "genPluginManagerSubItem" }) do
        local fn = loader[name]
        if type(fn) == "function" then
            for i = 1, 60 do
                local key, value = debug.getupvalue(fn, i)
                if not key then break end
                if key == "BUILTIN_PLUGINS" and type(value) == "table" and next(value) then return value end
            end
        end
    end
    return BUILTIN
end

-- The folders KOReader looks for plugins in, as its plugin loader does: its own `plugins`, and the ones in its extra_plugin_paths
-- setting (a path or a list of them), or the data folder's when that is not set. On many devices these are one and the same folder, so each
-- is resolved with `realpath` and listed once; one that does not exist is left out.
function Plugins.folders(extra, data_dir, realpath)
    if type(extra) == "string" then extra = { extra } end
    if type(extra) ~= "table" then extra = { data_dir .. "/plugins" } end
    local out, seen = {}, {}
    local function add(path)
        local real = realpath(path)
        if real and not seen[real] then
            seen[real] = true
            table.insert(out, real)
        end
    end
    add("plugins")
    for _, path in ipairs(extra) do add(path) end
    return out
end

-- A detail a plugin gives about itself, as one line of text; nil when it is missing, empty or not text.
local function line(value)
    if type(value) == "number" then value = tostring(value) end
    if type(value) ~= "string" then return nil end
    value = value:gsub("%s+", " "):match("^ ?(.-) ?$")
    return value ~= "" and value or nil
end

-- A web address without what nobody needs to read ("https://", a ".git" or a slash at the end); nil when it is not one.
local function address(value)
    local rest = (line(value) or ""):match("^https?://(%S+)$")
    return rest and (rest:gsub("/$", ""):gsub("%.git$", "")) or nil
end

-- What KOReader knows of the plugins it found when it started: real path -> { fullname, description, version, author, website }, the last three
-- only for the plugins that give them in their _meta.lua. `loader` is its PluginLoader.
function Plugins.known(loader, realpath)
    local out = {}
    local function add(list)
        for _, p in ipairs(list or {}) do
            local real = p.path and realpath(p.path)
            if real then 
                out[real] = {
                    fullname = p.fullname, description = p.description, version = line(p.version), author = line(p.author),
                    website = address(p.website_url) or address(p.repository_url),
                }
             end
        end
    end
    add(loader.enabled_plugins)
    add(loader.disabled_plugins)
    return out
end

-- The plugins in `folders` that are links to a folder kept somewhere else (a source checkout, say). KOReader loads them like any other, but the
-- scan never follows a link, so they are looked for here: { { name (the link's), path, target }, ... }. `fs` is lfs.
function Plugins.links(folders, fs, realpath)
    local out = {}
    for _, folder in ipairs(folders) do
        local ok, iter, dir = pcall(fs.dir, folder)
        if ok then
            for name in iter, dir do
                local path = folder .. "/" .. name
                if name:sub(-#SUFFIX) == SUFFIX and fs.symlinkattributes(path, "mode") == "link" and fs.attributes(path, "mode") == "directory" then
                    table.insert(out, { name = name, path = path, target = realpath(path) or path })
                end
            end
        end
    end
    return out
end

-- Marks which of `items` are turned off, from KOReader's settings: `disabled` (plugin name -> true) and `no_external` (every plugin that does
-- not come with KOReader). The settings and not what KOReader loaded, as a change there only takes effect once it restarts.
function Plugins.markOff(items, disabled, no_external)
    for _, item in ipairs(items) do
        item.off = (disabled and disabled[item.folder:sub(1, -#SUFFIX - 1)] or (no_external and not item.builtin)) and true or false
    end
end

-- When anything in a folder of the scan last changed: a plugin's own folder keeps its date when a file in it is replaced.
local function lastChanged(tree, path)
    local latest
    local function walk(dir)
        for _, e in ipairs(tree[dir] and tree[dir].entries or {}) do
            if e.is_dir then walk(e.path)
            elseif e.modified and (not latest or e.modified > latest) then latest = e.modified end
        end
    end
    walk(path)
    return latest
end

-- Every plugin in `folders`, the biggest first, and their total size. Each is { name, folder, path, size, files, modified, description,
-- builtin, link }, and `off` once markOff has been over them; `builtin` (the argument) is the names of the plugins that come with KOReader. `links` are the ones from Plugins.links:
-- they are listed with where they lead as `link`, and no size, since what is there takes its space somewhere else.
-- `trees` are the scans to find the folders in. One KOReader did not load (it is not for this device, say) goes by its folder's name.
function Plugins.list(trees, folders, known, builtin, links)
    local items, total = {}, 0
    for _, folder in ipairs(folders) do
        for _, tree in ipairs(trees) do
            if tree[folder] then
                for _, e in ipairs(tree[folder].entries) do
                    if e.is_dir and e.name:sub(-#SUFFIX) == SUFFIX then
                        local about = known[e.path] or {}
                        table.insert(items, {
                            name = about.fullname or e.name:sub(1, -#SUFFIX - 1),
                            folder = e.name, path = e.path, size = e.size,
                            files = Stats.summarize(tree, e.path).files,
                            modified = lastChanged(tree, e.path) or e.modified,
                            description = about.description, version = about.version, author = about.author, website = about.website,
                            builtin = builtin[e.name:sub(1, -#SUFFIX - 1)] or false,
                        })
                        total = total + e.size
                    end
                end
                break
            end
        end
    end
    for _, l in ipairs(links or {}) do
        local about, name = known[l.target] or {}, l.name:sub(1, -#SUFFIX - 1)
        table.insert(items, {
            name = about.fullname or name, folder = l.name, path = l.path, size = 0, files = 0, link = l.target,
            description = about.description, version = about.version, author = about.author, website = about.website,
            builtin = builtin[name] or false,
        })
    end
    Search.sort(items, "size", true)
    return items, total
end

-- How big the plugins kept inside `dir` are, and how many files they have: the part of KOReader's data folder that is plugins.
function Plugins.inside(items, dir)
    local out = { size = 0, files = 0 }
    for _, item in ipairs(items) do
        if item.path:sub(1, #dir + 1) == dir .. "/" then out.size, out.files = out.size + item.size, out.files + item.files end
    end
    return out
end

-- The plugins to show, in order. `view` is query (words that must all be in its name or its folder's), origin ("added" or "builtin"), off
-- (only the ones turned off), each false or nil for any, then sort (an id from SORTS) and descending. `items` is left as it is.
function Plugins.select(items, view)
    local words, out = {}, {}
    for word in (view.query or ""):lower():gmatch("%S+") do table.insert(words, word) end
    for _, item in ipairs(items) do
        local hit = (not view.origin or (view.origin == "builtin") == item.builtin) and (not view.off or item.off)
        local text = (item.name .. " " .. item.folder):lower()
        for _, word in ipairs(words) do hit = hit and text:find(word, 1, true) ~= nil end
        if hit then table.insert(out, item) end
    end
    Search.sort(out, view.sort, view.descending)
    return out
end

-- The ones worth a look first: those you added and those turned off, how many and how big.
function Plugins.shortcuts(items)
    local added, off = { count = 0, size = 0 }, { count = 0, size = 0 }
    for _, item in ipairs(items) do
        if not item.builtin then added.count, added.size = added.count + 1, added.size + item.size end
        if item.off then off.count, off.size = off.count + 1, off.size + item.size end
    end
    return { added = added, off = off }
end

return Plugins
