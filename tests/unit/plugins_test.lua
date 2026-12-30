local T = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]+$") or ".") .. "/helper.lua")
local Plugins = require("shelfspace/plugins")

print("plugins")

local function dir(parent, name, size) return { name = name, path = parent .. "/" .. name, is_dir = true, size = size } end
local function file(parent, name, size) return { name = name, path = parent .. "/" .. name, size = size } end

-- KOReader run from /ko: "plugins" is /ko/plugins, and "./plugins" the same folder.
local real = { ["plugins"] = "/ko/plugins", ["./plugins"] = "/ko/plugins", ["/data/plugins"] = "/data/plugins", ["/data/plugins/"] = "/data/plugins" }
local function realpath(p) return real[p] end

T.test("a data folder that is KOReader's own gives one plugins folder", function()
    T.eq(table.concat(Plugins.folders(nil, ".", realpath), "|"), "/ko/plugins")
end)

T.test("a data folder elsewhere gives both", function()
    T.eq(table.concat(Plugins.folders(nil, "/data", realpath), "|"), "/ko/plugins|/data/plugins")
end)

T.test("the extra paths setting may be a list or one path, and a missing folder is left out", function()
    T.eq(table.concat(Plugins.folders({ "/data/plugins/", "/gone" }, "/x", realpath), "|"), "/ko/plugins|/data/plugins")
    T.eq(table.concat(Plugins.folders("/data/plugins/", "/x", realpath), "|"), "/ko/plugins|/data/plugins")
end)

local P, D = "/ko/plugins", "/data/plugins"
local own = {
    [P] = { size = 40, entries = { dir(P, "opds.koplugin", 30), dir(P, "zeta.koplugin", 10) } },
    [P .. "/opds.koplugin"] = { size = 30, entries = { file(P .. "/opds.koplugin", "main.lua", 30) } },
    [P .. "/zeta.koplugin"] = { size = 10, entries = { file(P .. "/zeta.koplugin", "main.lua", 10) } },
}
local data = {
    [D] = { size = 507, entries = { dir(D, "big.koplugin", 500), dir(D, "notes", 5), file(D, "stray.koplugin", 2) } },
    [D .. "/big.koplugin"] = { size = 500, entries = { file(D .. "/big.koplugin", "main.lua", 100), dir(D .. "/big.koplugin", "fonts", 400) } },
    [D .. "/big.koplugin/fonts"] = { size = 400, entries = { file(D .. "/big.koplugin/fonts", "a.ttf", 400) } },
}

T.test("plugins from every folder are listed biggest first, with their total", function()
    local items, total = Plugins.list({ data, own }, { P, D }, {}, {})
    T.eq(T.names(items), "big|opds|zeta")
    T.eq(total, 540)
end)

T.test("a plugin's files are counted through its folders", function()
    T.eq(Plugins.list({ data, own }, { P, D }, {}, {})[1].files, 2)
end)

T.test("only folders named .koplugin are plugins", function()
    T.eq(#Plugins.list({ data }, { D }, {}, {}), 1)
end)

T.test("KOReader's own name for a plugin is used, whether it is on or off", function()
    local known = Plugins.known({
        enabled_plugins = { { path = "p1", fullname = "OPDS catalog", description = "Browse" } },
        disabled_plugins = { { path = "p2", fullname = "Zeta" } },
    }, function(p) return ({ p1 = P .. "/opds.koplugin", p2 = P .. "/zeta.koplugin" })[p] end)
    local items = Plugins.list({ own }, { P }, known, {})
    T.eq(T.names(items), "OPDS catalog|Zeta")
    T.eq(items[1].description, "Browse")
end)

T.test("a plugin's version, author and website are used when it gives them, tidied to one line", function()
    local function about(meta)
        meta.path = "p1"
        return (Plugins.list({ own }, { P }, Plugins.known({ enabled_plugins = { meta } }, function() return P .. "/opds.koplugin" end), {}))[1]
    end
    local item = about({ fullname = "A", version = " 2026.09-1\n", author = "Some\n One", website_url = "https://example.org/a/", repository_url = "https://example.org/b.git" })
    T.eq(item.version, "2026.09-1") T.eq(item.author, "Some One") T.eq(item.website, "example.org/a")
    item = about({ fullname = "A", version = 3, author = "", repository_url = "https://example.org/b.git" })
    T.eq(item.version, "3") T.eq(item.author, nil) T.eq(item.website, "example.org/b")
    item = about({ fullname = "A", version = { 1 }, author = false, website_url = "not an address" })
    T.eq(item.version, nil) T.eq(item.author, nil) T.eq(item.website, nil)
end)

T.test("what is turned off comes from KOReader's settings", function()
    local items = Plugins.list({ own }, { P }, {}, { opds = true })
    local function off() return tostring(items[1].off) .. " " .. tostring(items[2].off) end
    Plugins.markOff(items, { zeta = true }, false) T.eq(off(), "false true")
    Plugins.markOff(items, nil, nil) T.eq(off(), "false false")
    Plugins.markOff(items, nil, true) T.eq(off(), "false true") -- all but the ones that come with KOReader
end)

T.test("a folder nobody scanned adds nothing", function()
    local items, total = Plugins.list({ own }, { "/elsewhere" }, {}, {})
    T.eq(#items, 0)
    T.eq(total, 0)
end)

local function item(name, size, modified, builtin, off)
    return { name = name, folder = name:lower() .. ".koplugin", path = "/p/" .. name, size = size, modified = modified, builtin = builtin, off = off }
end
local ITEMS = { item("OPDS", 30, 1, true, false), item("Fonts", 500, 3, false, false), item("Weather", 20, 2, false, true), item("Calibre", 40, 4, true, true) }
local function shown(view)
    view.sort = view.sort or "size"
    if view.descending == nil then view.descending = true end
    return T.names(Plugins.select(ITEMS, view))
end

T.test("the list is sorted by size, name or date, either way", function()
    T.eq(shown({}), "Fonts|Calibre|OPDS|Weather")
    T.eq(shown({ descending = false }), "Weather|OPDS|Calibre|Fonts")
    T.eq(shown({ sort = "name", descending = false }), "Calibre|Fonts|OPDS|Weather")
    T.eq(shown({ sort = "new" }), "Calibre|Fonts|Weather|OPDS")
end)

T.test("plugins are not sorted by when a book was last opened", function()
    for _, option in ipairs(Plugins.SORTS) do T.eq(option.id == "opened", false) end
    T.eq(#Plugins.SORTS, 3)
end)

T.test("the filters work alone and together, with false for off", function()
    T.eq(shown({ origin = "added", off = false, query = false }), "Fonts|Weather")
    T.eq(shown({ origin = "builtin" }), "Calibre|OPDS")
    T.eq(shown({ off = true }), "Calibre|Weather")
    T.eq(shown({ origin = "added", off = true }), "Weather")
end)

T.test("a search looks at the name and the folder, in any case, for every word", function()
    T.eq(shown({ query = "FONT" }), "Fonts")
    T.eq(shown({ query = "weather koplugin" }), "Weather")
    T.eq(shown({ query = "nothing" }), "")
end)

T.test("the shortcuts add up what you added and what is turned off", function()
    local cut = Plugins.shortcuts(ITEMS)
    T.eq(cut.added.count, 2) T.eq(cut.added.size, 520)
    T.eq(cut.off.count, 2) T.eq(cut.off.size, 60)
end)

T.test("KOReader's own list of built-in plugins is used when it can be found", function()
    local BUILTIN_PLUGINS = { opds = true }
    local loader = { _discover = function() return BUILTIN_PLUGINS end }
    local names = Plugins.builtin(loader)
    T.eq(names, BUILTIN_PLUGINS)
    T.eq(Plugins.builtin({}).statistics, true)
    local by_folder = {}
    for _, p in ipairs((Plugins.list({ own }, { P }, {}, names))) do by_folder[p.folder] = p.builtin end
    T.eq(by_folder["opds.koplugin"], true)
    T.eq(by_folder["zeta.koplugin"], false)
end)

T.test("a plugin that is a link is listed with where it leads and no size", function()
    local names = { ".", "..", "dev.koplugin", "real.koplugin", "gone.koplugin", "other" }
    local fs = {
        dir = function(path)
            if path ~= P then error("no such folder") end
            local i = 0
            return function() i = i + 1 return names[i] end
        end,
        symlinkattributes = function(path) return path:find("real") and "directory" or "link" end,
        attributes = function(path) return not path:find("gone") and "directory" or nil end,
    }
    local links = Plugins.links({ P, "/missing" }, fs, function() return "/src/dev" end)
    T.eq(#links, 1)
    local items, total = Plugins.list({ own }, { P }, { ["/src/dev"] = { fullname = "Dev" } }, {}, links)
    T.eq(T.names(items), "opds|zeta|Dev")
    T.eq(items[3].link, "/src/dev")
    T.eq(items[3].size, 0)
    T.eq(total, 40)
end)

T.test("the plugins inside a folder are added up apart from the ones elsewhere", function()
    local inside = Plugins.inside((Plugins.list({ data, own }, { P, D }, {}, {})), "/data")
    T.eq(inside.size, 500)
    T.eq(inside.files, 2)
    T.eq(Plugins.inside(ITEMS, "/other").size, 0)
end)

T.test("a plugin's date is that of its newest file", function()
    local t = {
        [P] = { size = 2, entries = { dir(P, "a.koplugin", 2) } },
        [P .. "/a.koplugin"] = { size = 2, entries = { { name = "x", path = "x", size = 1, modified = 5 }, { name = "y", path = "y", size = 1, modified = 9 } } },
    }
    T.eq(Plugins.list({ t }, { P }, {}, {})[1].modified, 9)
end)

T.done()
