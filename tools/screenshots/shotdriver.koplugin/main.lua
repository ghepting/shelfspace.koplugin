local UIManager = require("ui/uimanager")
local Device = require("device")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
-- Drives ShelfSpace through every screen in a running KOReader, saves each as a PNG, and checks what it does along the way (it deletes
-- files, so it only runs against the sample library tools/screenshots/make-library.sh builds). Paths come from the environment:
-- SHOT_OUT is the folder the PNGs go in, SHOT_LIBRARY the library.
local OUT = assert(os.getenv("SHOT_OUT"), "SHOT_OUT is not set") .. "/"

local Driver = WidgetContainer:extend{ name = "shotdriver", is_doc_only = false }

-- Waits until KOReader has settled, then calls `fn`: nothing waiting to be drawn or refreshed, and no task due soon (the scanner works in
-- small scheduled steps, a dialog paints on the next tick). `cap` seconds is the most it waits, for anything that never settles. This
-- replaces fixed waits, which spent most of a run doing nothing: a screen is built and drawn in a few milliseconds.
-- A fresh data folder makes KOReader show a passing message ("Book info cache database updated.") that closes itself a few seconds
-- later. The run does not wait for it: it is closed before the first step, so it is never on top of what is being checked or shot.
local function closeMessages()
    local InfoMessage = require("ui/widget/infomessage")
    for k = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[k].widget
        if getmetatable(w) == InfoMessage then UIManager:close(w) end
    end
end

local function settle(cap, fn)
    local time = require("ui/time")
    local deadline, quiet = time.now() + time.s(cap), 0
    local function poll()
        local busy = next(UIManager._dirty) ~= nil or #UIManager._refresh_stack > 0
        if not busy then
            local soon = time.now() + time.s(0.25)
            for _, task in ipairs(UIManager._task_queue) do
                if task.action ~= poll and task.time < soon then busy = true break end
            end
        end
        quiet = busy and 0 or quiet + 1
        if quiet >= 2 or time.now() >= deadline then return fn() end
        UIManager:scheduleIn(0.05, poll)
    end
    UIManager:scheduleIn(0.05, poll)
end

local pass, fail = 0, 0
local function check(name, ok, detail)
    if ok then
        pass = pass + 1
        logger.info("TEST PASS " .. name)
    else
        fail = fail + 1
        logger.err("TEST FAIL " .. name .. ": " .. tostring(detail))
    end
end

function Driver:init()
    if self.ui.document then return end
    -- Pretend to be an 8 GB device: the Mac's own disk would make every slice vanish.
    local util = require("util")
    util.diskUsage = function() return { total = 8000000000, used = 5100000000, available = 2900000000 } end
    local P = self.ui.shelfspace
    local function S() return P.screen end
    local root = assert(os.getenv("SHOT_LIBRARY"), "SHOT_LIBRARY is not set")
    local Search = require("shelfspace/search")
    local Deleter = require("shelfspace/deleter")
    local state = {}
    local stash = root .. "/../stash"
    -- The format fixtures stay out of the library while the screens for the README are taken, and are put back for their own checks.
    local function stash_formats(away)
        lfs.mkdir(stash)
        for _, name in ipairs({ "Formats", "Shouting", "Mixed" }) do
            if away then os.rename(root .. "/" .. name, stash .. "/" .. name) else os.rename(stash .. "/" .. name, root .. "/" .. name) end
        end
    end
    local Formats = require("shelfspace/formats")
    local Theme = require("shelfspace/theme")
    local DocumentRegistry = require("document/documentregistry")
    local ctx_for = function() return P:deleteContext() end
    -- What each fixture file in Formats/ and Shouting/ should be, by the extension it was made with.
    local EXPECT = {
        epub = "book", ["kepub.epub"] = "book", mobi = "book", prc = "book", fb2 = "book", ["fb2.zip"] = "book", pdb = "book",
        doc = "document", docx = "document", rtf = "document", txt = "document", text = "document", md = "document", markdown = "document",
        html = "document", htm = "document", chm = "document",
        pdf = "fixed", djvu = "fixed", djv = "fixed", xps = "fixed", oxps = "fixed",
        cbz = "comic", cbt = "comic", zip = "comic",
        jpg = "image", jpeg = "image", png = "image", bmp = "image", webp = "image", gif = "image",
        ["txt.zip"] = "document", ["html.zip"] = "document", ["md.zip"] = "document", epub3 = "book", fb3 = "book", odt = "document", docm = "document",
        tif = "image", svg = "image",
    }
    -- This KOReader build opens none of these, though the formats list names them (it registers no provider for the extension).
    local NOT_OPENED = { text = true, markdown = true, oxps = true, bmp = true }
    local function formats_report(folder, pattern)
        local missing, locked, wrong, n = {}, {}, {}, 0
        for _, e in ipairs(P.tree[folder].entries) do
            local ext = pattern(e.name)
            if ext == "azw3" or ext == "kfx" then ext = nil end -- not read by KOReader: checked on their own
            if ext then
                ext = ext:lower()
                n = n + 1
                local kind = Theme.kindName(e)
                local provider = DocumentRegistry:hasProvider(e.path) and true or false
                local reason = require("shelfspace/deleter").blockedReason(e, ctx_for())
                logger.info(string.format("FORMAT %-34s counted=%-5s kind=%-8s tile=%-4s provider=%-5s book=%-5s supported=%-5s blocked=%s",
                    e.name, require("shelfspace/stats").extension(e.name), kind, Formats.label(e.name), tostring(provider),
                    tostring(require("shelfspace/deleter").isBook(e)), tostring(require("shelfspace/deleter").isSupported(e)), tostring(reason)))
                if EXPECT[ext] ~= kind then wrong[#wrong + 1] = e.name .. "=" .. kind .. " (wanted " .. tostring(EXPECT[ext]) .. ")" end
                if not provider and not NOT_OPENED[ext] then missing[#missing + 1] = e.name end
                if reason and not NOT_OPENED[ext] then locked[#locked + 1] = e.name end
                if NOT_OPENED[ext] then state.not_opened = (state.not_opened or 0) + 1 end
            end
        end
        return n, missing, locked, wrong
    end

    -- Presses the button called `text` in the dialog on top.
    local function press(text)
        local top = UIManager._window_stack[#UIManager._window_stack].widget
        for _, row in ipairs(top.buttons or {}) do
            for _, button in ipairs(row) do
                if button.text == text then return button.callback() end
            end
        end
        check("the dialog has a button called " .. text, false)
    end
    local function closeDialogs()
        if P.popup then UIManager:close(P.popup) P.popup = nil end
        for i = #UIManager._window_stack, 1, -1 do
            local w = UIManager._window_stack[i].widget
            if w ~= S() and w.name ~= "shotdriver" and w.is_always_active ~= true and w ~= self.ui and w.covers_fullscreen ~= true then
                UIManager:close(w)
            end
        end
    end
    local function setColour(on)
        G_reader_settings:saveSetting("color_rendering", on)
        require("document/canvascontext"):setColorRenderingEnabled(on)
        if S() then S():onClose() end
        P:showOverview()
    end
    local function entry(dir, name)
        for _, e in ipairs(P.tree[dir].entries) do if e.name == name then return e end end
    end
    local function exists(path) return lfs.attributes(path, "mode") ~= nil end
    -- Presses OK on the open confirmation: closes it the way a tap would, then runs what OK does.
    local function ok_dialog()
        local popup = P.popup
        if popup and popup.ok_callback then
            UIManager:close(popup)
            P.popup = nil
            popup.ok_callback()
        end
    end

    -- { shot name or nil, action, the most seconds to wait before the shot (and the next step); it moves on as soon as KOReader settles }
    local steps = {
        ---------------------------------------------------------------- colour screen
        { nil, function() stash_formats(true) end, 0 },
        { "overview", function() setColour(true) end, 4 },
        { nil, function()
            check("starts on the Overview tab", S().tab == "overview", S().tab)
            local b = P:breakdown(P.usage)
            check("the parts of the chart add up to what is used", b.books + b.plugins + b.koreader + b.other == P.usage.used, b.other)
            check("the Overview and the Plugins tab agree", b.plugins == P.plugins.size and b.plugins > 0, b.plugins)
            check("KOReader's data leaves its plugins out", b.koreader + P.plugins.inside.size == P.tree[P.koreader_dir].size, b.koreader)
        end, 0 },
        { "library", function() S():switchTab("library") end, 2 },
        { nil, function()
            state.sets = #(P.duplicates or {})
            check("three sets of duplicates are found", state.sets == 3, state.sets)
            check("four books in Sci-Fi", #Search.find(P.tree, root .. "/Sci-Fi", nil, nil, Deleter.isBook) == 4)
            check("four EPUBs in Sci-Fi by type", #Search.find(P.tree, root .. "/Sci-Fi", nil, "epub") == 4)
            check("a search finds both copies of Dune", #Search.find(P.tree, root, "dune") == 2, #Search.find(P.tree, root, "dune"))
            -- The full refresh a gesture asks for goes through the Dispatcher to the topmost widget, which is ShelfSpace.
            local set_dirty, full = UIManager.setDirty, false
            UIManager.setDirty = function(ui, widget, mode, ...)
                if mode == "full" then full = true end
                return set_dirty(ui, widget, mode, ...)
            end
            require("dispatcher"):execute({ full_refresh = true })
            UIManager.setDirty = set_dirty
            check("a full refresh gesture refreshes the screen", full)
        end, 0 },
        { "library-books", function() S():setShow(nil, true) end, 2 },
        { nil, function()
            check("Show › All books narrows the list", S().only_books == true and S().dir == root, S().dir)
            S():setShow("complete", false)
            check("a reading status replaces All books", S().status == "complete" and S().only_books == false)
            S():setShow(nil, true)
            check("and All books replaces the status", S().only_books == true and S().status == nil)
        end, 0 },
        { "library-large", function() S():setShow(nil, false) S():setSort("name") S():showLarge() end, 2 },
        { nil, function()
            check("the badge counts the two comics over 100 MB", S().shortcuts and S().shortcuts.large.count == 2,
                S().shortcuts and S().shortcuts.large.count)
            check("Large files lists them from the whole library, biggest first", S().large == true and S().dir == root
                and S().sort == "size" and S().descending == true)
            S():showFinished()
            check("Finished replaces Large files", S().status == "complete" and S().large == false and S().dir == root)
            S():setShow(nil, true)
        end, 0 },
        { "library-books-sorted", function() S():setSort("name") end, 2 },
        { "library-folder", function() S():toggleBooks() S():setSort("size") S():setDir(root .. "/Manuals") end, 2 },
        { nil, function() check("Books turned off again", S().only_books == false) check("folder opens", S().dir == root .. "/Manuals", S().dir) end, 0 },
        { "library-search", function() S():setDir(root) S():setQuery("dune") end, 2 },
        { "library-type", function() S():setQuery(nil) S():toggleFilter("epub") end, 2 },
        { "library-status", function() S():toggleFilter("epub") S():setStatus("complete") end, 2 },
        { "library-empty", function() S():setQuery("zzzz") end, 2 },
        { "library-filter-dialog", function() S():clearFilters() S():askFilter() end, 2 },
        { nil, function()
            closeDialogs()
            check("clearFilters resets everything", not S().query and not S().filter and not S().status and not S().only_books)
        end, 1 },
        { "library-select", function()
            S():setDir(root .. "/Comics")
            local e = P.tree[root .. "/Comics"].entries
            S():select({ e[1], e[2] }, true)
        end, 2 },
        { nil, function()
            check("two rows ticked", #S():chosen() == 2, #S():chosen())
            S():switchTab("koreader")
            check("a selection belongs to its tab", next(S().selected) == nil)
            S():switchTab("library")
        end, 1 },
        { nil, function()
            -- What is selected is what Delete acts on, so it is always on screen: paging keeps it, a different view drops it.
            local function pick()
                local e = P.tree[root .. "/Comics"].entries
                S():select({ e[1], e[2] }, true)
            end
            S():setDir(root .. "/Comics") pick() S():setPage(1)
            check("paging keeps the selection", #S():chosen() == 2, #S():chosen())
            S():setSort(S().sort)
            check("sorting keeps the selection", #S():chosen() == 2, #S():chosen())
            S():setQuery("Saga")
            check("a search drops the selection", next(S().selected) == nil)
            S():setQuery(nil) pick() S():toggleFilter("cbz")
            check("a file type filter drops the selection", next(S().selected) == nil)
            S():toggleFilter("cbz") pick() S():setStatus("new")
            check("a status filter drops the selection", next(S().selected) == nil)
            S():setStatus(nil) pick() S():toggleBooks()
            check("the Books list drops the selection", next(S().selected) == nil)
            S():toggleBooks() S():setDir(root .. "/Comics") pick() S():setDir(root)
            check("another folder drops the selection", next(S().selected) == nil)
        end, 1 },
        { "koreader", function() S():switchTab("koreader") end, 2 },
        { "duplicates", function() S():switchTab("duplicates") end, 2 },
        { "duplicates-compare", function() S():openSet(P.duplicates[#P.duplicates].id) end, 2 },
        { "duplicates-compare-other", function() local set = S():currentSet() S():setKeeper(set, 2) end, 2 },
        { nil, function() local set = S():currentSet() check("the copy you tap is the one kept", S():keeper(set) == 2, S():keeper(set)) end, 0 },
        { "duplicates-confirm", function() local set = S():currentSet() P:confirmClearCopies(set, S():keeper(set)) end, 2 },
        { nil, function() closeDialogs() end, 1 },
        { "duplicates-kept", function()
            local set = S():currentSet() P:keepAll(set) S():showIgnoredDuplicates()
            check("Keep all moves the set to kept on purpose", #(P.ignored_duplicates or {}) == 1 and #P.duplicates == state.sets - 1)
        end, 2 },
        { "duplicates-list-after", function()
            P:stopIgnoring(P.ignored_duplicates[1]) S():showActiveDuplicates()
            check("Stop ignoring puts it back", #(P.ignored_duplicates or {}) == 0 and #P.duplicates == state.sets)
        end, 2 },
        { "menu", function() S():switchTab("library") S():showMenu() end, 2 },
        { nil, function() closeDialogs() end, 1 },
        { "about", function() local r = P.root P.root = "/mnt/onboard" P:showAbout() P.root = r end, 2 },
        { nil, function() closeDialogs() end, 1 },
        { "changelog", function() P:showChangelog() end, 6 },
        { nil, function() closeDialogs() end, 1 },
        { "details", function() local e = entry(root .. "/Sci-Fi", "Dune.epub") S():switchTab("library") S():setDir(root .. "/Sci-Fi") P:showDetails(e, root .. "/Sci-Fi") end, 2 },
        { nil, function() closeDialogs() end, 1 },
        { "delete", function() local e = entry(root .. "/Sci-Fi", "Neuromancer.epub") P:confirmDelete(e, root .. "/Sci-Fi") end, 2 },
        { nil, function() closeDialogs() S():setDir(root) end, 1 },
        { "locked-library", function()
            local e = entry(root, "Backups")
            check("Backups holds a file KOReader cannot open, so it is locked", Deleter.blockedReason(e, P:deleteContext()) ~= nil)
            S():switchTab("library") S():setDir(root) S():setPage(2)
        end, 2 },
        { "locked-card", function() P:showFolder(entry(root, "Backups"), root) end, 2 },
        { nil, function() closeDialogs() S():setPage(1) end, 1 },
        { "plugins", function() S():switchTab("plugins") end, 2 },
        { nil, function()
            local items, by_folder, sum, sorted = P.plugins.items, {}, 0, true
            for i, p in ipairs(items) do
                by_folder[p.folder] = p
                sum = sum + p.size
                if i > 1 and p.size > items[i - 1].size then sorted = false end
            end
            check("KOReader's bundled plugins are listed, by its own name for them", by_folder["statistics.koplugin"] ~= nil
                and by_folder["statistics.koplugin"].name ~= "statistics" and by_folder["statistics.koplugin"].size > 0)
            check("and the ones in its data folder", by_folder["shotdriver.koplugin"] ~= nil)
            check("the plugins are biggest first and add up", sorted and sum == P.plugins.size, sum)
            check("the Plugins tab has nothing to delete or clear", S().action_bar == nil)
            -- The sizes against the system's own count of the bytes in each plugin's files, which owes nothing to ShelfSpace's scan.
            local wrong, counted = {}, 0
            for _, p in ipairs(items) do
                local pipe = io.popen("find '" .. p.path .. "' -type f -exec cat {} + | wc -c")
                local bytes = tonumber(pipe:read("*a"))
                pipe:close()
                counted = counted + (bytes or 0)
                if bytes ~= p.size then wrong[#wrong + 1] = p.folder .. ": " .. p.size .. ", really " .. tostring(bytes) end
            end
            logger.info(string.format("PLUGINS %d listed, %d bytes; the system counts %d", #items, P.plugins.size, counted))
            check("every plugin's size is what the system counts", #wrong == 0, table.concat(wrong, "; "))
            -- And that none is missing: KOReader's plugin loader has its own list of what it found.
            local loader, missing = require("pluginloader"), {}
            for _, list in ipairs({ loader.enabled_plugins, loader.disabled_plugins }) do
                for _, p in ipairs(list) do if not by_folder[p.name .. ".koplugin"] then missing[#missing + 1] = p.name end end
            end
            check("every plugin KOReader loaded is listed", #missing == 0, table.concat(missing, ", "))
            local own, link = by_folder["shelfspace.koplugin"], by_folder["samplelink.koplugin"]
            check("ShelfSpace is listed with its size", own and not own.link and own.size > 0, own and own.size)
            check("a linked plugin is listed as one, and takes nothing", link and link.link and link.size == 0, link and link.link)
            check("no restart is needed to begin with", P.plugins.restart == false)
            check("built-in plugins are told from added ones", by_folder["statistics.koplugin"].builtin and not by_folder["samplefonts.koplugin"].builtin)
            check("a plugin that is turned off says so", by_folder["sampleweather.koplugin"].off and not by_folder["samplefonts.koplugin"].off)
            check("the biggest is the sample with the fonts", items[1].folder == "samplefonts.koplugin", items[1].folder)
            S():askPluginFilter()
        end, 1 },
        { "plugins-filter", function() end, 1 },
        { "plugins-added", function() closeDialogs() S():setPluginView({ origin = "added" }) end, 1 },
        { "plugins-off", function() S():setPluginView({ origin = false, off = true }) end, 1 },
        { "plugins-search", function() S():setPluginView({ off = false, query = " Reading " }) end, 1 },
        { nil, function() check("a search is trimmed", S().plugin_view.query == "Reading", S().plugin_view.query) end, 0 },
        { "plugins-none", function() S():setPluginView({ query = "zzzz" }) end, 1 },
        { "plugins-name", function() S():setPluginView({ query = false, sort = "name", descending = false }) end, 1 },
        { nil, function()
            S():setPluginView({ sort = "size", descending = true })
            -- The card as it reads on a Kobo, not with this run's temporary folder and the time it was made (which would also change every run).
            local item = setmetatable({
                path = "/mnt/onboard/.adds/koreader/plugins/samplefonts.koplugin", modified = os.time({ year = 2026, month = 11, day = 3, hour = 9, min = 41 }),
            }, { __index = P.plugins.items[1] })
            local ffiUtil = require("ffi/util")
            local real, realpath, koreader_dir = P.plugins.items[1].path, ffiUtil.realpath, P.koreader_dir
            P.koreader_dir = "/mnt/onboard/.adds/koreader"
            ffiUtil.realpath = function(path) local r = realpath(path) return r == real and item.path or r end
            P:showPlugin(item)
            ffiUtil.realpath, P.koreader_dir = realpath, koreader_dir
        end, 1 },
        { "plugins-card", function() end, 1 },
        { nil, function()
            closeDialogs()
            -- The offer to restart is counted, not shown, until the end of the run.
            state.asked, state.askForRestart = 0, P.askForRestart
            P.askForRestart = function() state.asked = state.asked + 1 end
            local words = P.plugins.items[2]
            for _, p in ipairs(P.plugins.items) do
                if p.folder == "samplelink.koplugin" then check("a linked plugin cannot be deleted", not require("shelfspace/pluginmanager").canDelete(p)) end
            end
            check("the version comes from the plugin", words.version == "0.4.2", words.version)
            -- As if nothing had ever been turned off, and with a link in the plugin to a folder that has to survive.
            state.disabled = G_reader_settings:readSetting("plugins_disabled")
            G_reader_settings:delSetting("plugins_disabled")
            state.words, state.outside = words.path, root .. "/../outside"
            lfs.mkdir(state.outside)
            io.open(state.outside .. "/keep.txt", "w"):close()
            lfs.link(state.outside, words.path .. "/outside", true)
            check("the link is in place", lfs.attributes(words.path .. "/outside/keep.txt", "mode") == "file")
            P:showPlugin(words)
        end, 1 },
        { nil, function() G_reader_settings:saveSetting("samplewords_settings", { 1 }) press("Disable plugin") end, 4 },
        { nil, function()
            local words
            for _, p in ipairs(P.plugins.items) do if p.path == state.words then words = p end end
            check("a plugin disabled here is disabled for KOReader too", words.off and G_reader_settings:readSetting("plugins_disabled").samplewords == true)
            check("its settings are kept", G_reader_settings:has("samplewords_settings"))
            check("a restart is offered", state.asked == 1, state.asked)
            check("and the tab says one is needed", P.plugins.restart == true)
            P:showPlugin(words)
        end, 1 },
        { nil, function() closeDialogs() end, 1 },
        { "plugins-restart", function() check("the page with the restart line fits", S().dimen.h >= S()[1]:getSize().h, S()[1]:getSize().h) end, 1 },
        { nil, function() P:showPlugin(P.plugins.items[2]) end, 1 },
        { nil, function() press("Enable plugin") end, 4 },
        { nil, function()
            local words
            for _, p in ipairs(P.plugins.items) do if p.path == state.words then words = p end end
            check("and on again", not words.off and G_reader_settings:readSetting("plugins_disabled").samplewords == nil)
            P:showPlugin(words)
        end, 1 },
        { nil, function() press("Delete plugin") end, 1 },
        { nil, function()
            local top = UIManager._window_stack[#UIManager._window_stack].widget
            check("deleting offers its settings, not selected", top._added_widgets and top._added_widgets[1].checked == false)
            UIManager:close(top)
            check("cancelling deletes nothing", lfs.attributes(state.words, "mode") == "directory" and G_reader_settings:has("samplewords_settings"))
            state.askForRestart(P) -- the question itself, as on this computer
        end, 2 },
        { "restart-quit", function()
            local top = UIManager._window_stack[#UIManager._window_stack].widget
            check("where KOReader can't restart itself it offers to quit", top.ok_text == (Device:canRestart() and "Restart now" or "Quit now"), top.ok_text)
        end, 1 },
        { nil, function()
            UIManager:close(UIManager._window_stack[#UIManager._window_stack].widget)
            for _, p in ipairs(P.plugins.items) do if p.path == state.words then P:showPlugin(p) end end
        end, 1 },
        { nil, function() press("Delete plugin") end, 1 },
        -- Selected by a tap on it, as a reader does.
        { nil, function() UIManager._window_stack[#UIManager._window_stack].widget._added_widgets[1]:onTapCheckButton() end, 1 },
        { "plugins-delete", function() check("it asks before it deletes", lfs.attributes(state.words, "mode") == "directory") end, 1 },
        { nil, function()
            local top = UIManager._window_stack[#UIManager._window_stack].widget
            top.ok_callback()
            UIManager:close(top)
        end, 4 },
        { "plugins-deleted", function()
            local listed = false
            for _, p in ipairs(P.plugins.items) do listed = listed or p.path == state.words end
            check("and its settings", not G_reader_settings:has("samplewords_settings"))
            check("the plugin is gone from the device", lfs.attributes(state.words, "mode") == nil)
            check("and from the list, with ShelfSpace still open", not listed and S() and not S().closed and S().tab == "plugins")
            check("what a link in it led to is still there", lfs.attributes(state.outside .. "/keep.txt", "mode") == "file")
            check("the other plugins are still there", lfs.attributes(P.plugins.items[1].path, "mode") == "directory" and P.plugins.items[1].folder == "samplefonts.koplugin")
            check("a restart is needed, but it is not offered again for each one", P.plugins.restart == true and state.asked == 1, state.asked)
            G_reader_settings:saveSetting("plugins_disabled", state.disabled)
        end, 1 },
        { "plugins-manager", function()
            closeDialogs() P:openPluginManager(P.plugins.items[1])
            local menu = self.ui.menu.menu_container[1] -- without this driver in the picture
            for i = #menu.item_table, 1, -1 do
                if menu.item_table[i].text == "ShelfSpace screenshots" then table.remove(menu.item_table, i) end
            end
            menu:updateItems(menu.page)
        end, 1 },
        { nil, function()
            local menu = self.ui.menu.menu_container and self.ui.menu.menu_container[1]
            check("the plugin manager opens over ShelfSpace", menu ~= nil)
            local shown = {}
            for i = (menu.page - 1) * menu.perpage + 1, math.min(#menu.item_table, menu.page * menu.perpage) do shown[menu.item_table[i].text] = menu.item_table[i] end
            check("at the list the plugin is in", shown["Font collection"] ~= nil and shown["Weather"] ~= nil)
            -- Turn one on there, then close the menu.
            menu:onMenuSelect(shown["Weather"])
            menu:closeMenu()
        end, 4 },
        { nil, function()
            local by_folder = {}
            for _, p in ipairs(P.plugins.items) do by_folder[p.folder] = p end
            check("closing it goes back to ShelfSpace", S() and not S().closed and S().tab == "plugins")
            check("a plugin turned on there is on here", by_folder["sampleweather.koplugin"] and not by_folder["sampleweather.koplugin"].off)
            P:openPluginManager(by_folder["wallabag.koplugin"])
        end, 1 },
        { "plugins-manager-builtin", function()
            local menu, found = self.ui.menu.menu_container[1], false
            for i = (menu.page - 1) * menu.perpage + 1, math.min(#menu.item_table, menu.page * menu.perpage) do
                if menu.item_table[i].text == "Wallabag" then found = true end
            end
            check("a built-in plugin far down the list opens on its own page", found and menu.page > 1, menu.page)
        end, 1 },
        { nil, function()
            local plugins = P.plugins
            self.ui.menu.menu_container[1]:closeMenu()
            check("with nothing changed there is no new scan", P.plugins == plugins)
        end, 1 },
        { "koreader-data", function() S():switchTab("koreader") end, 2 },
        { "clear-several", function()
           
            S():toggleKey("Rendering cache") S():toggleKey("Update downloads")
            check("the Clear bar appears for a selection on the KOReader tab", S().bar_hits ~= nil and #S().bar_hits == 2)
        end, 2 },
        { "clear-several-confirm", function()
            local clearable = {}
            local Cleanup = require("shelfspace/cleanup")
            for _, t in ipairs(Cleanup.targets(P.tree, P.koreader_dir, false, P.root)) do if t.size > 0 and S().selected[t.title] then clearable[#clearable + 1] = t end end
            P:confirmClear(clearable)
        end, 2 },
        { nil, function() closeDialogs() S():clearSelection() S():switchTab("library") end, 1 },
        ---------------------------------------------------------------- put the format fixtures back
        { nil, function() stash_formats(false) S():onClose() P:showOverview({ tab = "library" }) end, 5 },
        { nil, function()
            state.sets = #P.duplicates
            check("with the format fixtures back there are four sets (Emma in three spellings)", state.sets == 4, state.sets)
        end, 0 },
        ---------------------------------------------------------------- every format, in lower case and in capitals
        { "formats-readme", function() S():setDir(root .. "/Mixed") S():setPage(1) end, 2 },
        { "formats-1", function() S():setDir(root .. "/Formats") S():setPage(1) end, 2 },
        { "formats-2", function() S():setPage(2) end, 2 },
        { "formats-3", function() S():setPage(3) end, 2 },
        { "formats-4", function() S():setPage(4) end, 2 },
        { "formats-5", function() S():setPage(5) end, 2 },
        { "formats-6", function() S():setPage(6) end, 2 },
        { "formats-7", function() S():setPage(7) end, 2 },
        { nil, function()
            local n, missing, locked, wrong = formats_report(root .. "/Formats", function(name) return name:match("^(%S+) sample") end)
            check("all 40 formats are in Formats/ (lower case)", n == 40, n)
            check("every format has the right kind", #wrong == 0, table.concat(wrong, "; "))
            check("KOReader opens every format (it has a provider)", #missing == 0, table.concat(missing, ", "))
            check("every format can be deleted (none is locked)", #locked == 0, table.concat(locked, ", "))
            check("only the four formats this KOReader does not register are left unopened (text, markdown, oxps, bmp)", state.not_opened == 4, state.not_opened)
            state.not_opened = 0
            for _, name in ipairs({ "azw3 sample.azw3", "kfx sample.kfx" }) do
                local e = entry(root .. "/Formats", name)
                check(name .. " is listed but is not a book", e ~= nil and not Deleter.isBook(e), name)
            end
        end, 0 },
        { "shouting-1", function() S():setDir(root .. "/Shouting") S():setPage(1) end, 2 },
        { "shouting-2", function() S():setPage(2) end, 2 },
        { "shouting-3", function() S():setPage(3) end, 2 },
        { nil, function()
            local n, missing, locked, wrong = formats_report(root .. "/Shouting", function(name)
                local rest = name:match("^SHOUT (.+)$")
                return rest and rest:sub(1, (#rest - 1) / 2) -- "FB2.ZIP.FB2.ZIP" is the format twice, once as the name and once as the extension
            end)
            check("all 40 formats are in Shouting/ (capitals)", n == 40, n)
            check("capitals: every format has the right kind", #wrong == 0, table.concat(wrong, "; "))
            check("capitals: the same four are the ones KOReader does not open", state.not_opened == 4, state.not_opened)
            check("capitals: KOReader opens every format", #missing == 0, table.concat(missing, ", "))
            check("capitals: every format can be deleted", #locked == 0, table.concat(locked, ", "))
            local epubs = {}
            for _, e in ipairs((Search.find(P.tree, root, nil, "epub"))) do epubs[e.name] = true end
            check("the epub filter finds EPUB, KEPUB.EPUB and kepub.epub alike", epubs["SHOUT EPUB.EPUB"] and epubs["SHOUT KEPUB.EPUB.KEPUB.EPUB"] and epubs["kepub.epub sample.kepub.epub"] and epubs["epub sample.epub"], next(epubs))
            check("a search for 'shout' finds the 40 files and the folder named Shouting", #Search.find(P.tree, root, "shout") == 41, #Search.find(P.tree, root, "shout"))
            local emma
            for _, set in ipairs(P.duplicates) do if set.title:lower():find("emma", 1, true) then emma = set end end
            check("Emma in three spellings is one set of three", emma ~= nil and #emma.copies == 3, emma and #emma.copies)
            check("the suggested copy is an EPUB, not the MOBI", emma ~= nil and Formats.extension(emma.copies[1].name) == "epub", emma and emma.copies[1].name)
            check("its title has no half extension", emma ~= nil and not emma.title:find(".", 1, true), emma and emma.title)
        end, 0 },
        ---------------------------------------------------------------- deleting for real (the library is rebuilt before each run)
        { nil, function()
            local e = entry(root .. "/Classics", "Frankenstein.fb2")
            check("the file to delete is in the tree", e ~= nil)
            P:deleteMany({ e })
        end, 3 },
        { nil, function()
            check("deleting one file removes it from disk", not exists(root .. "/Classics/Frankenstein.fb2"))
            check("and from the tree", entry(root .. "/Classics", "Frankenstein.fb2") == nil)
            check("the others are untouched", exists(root .. "/Classics/Dracula.epub"))
        end, 0 },
        { nil, function()
            S():setDir(root .. "/Comics")
            local by_name = {}
            for _, x in ipairs(P.tree[root .. "/Comics"].entries) do by_name[x.name] = x end
            S():select({ by_name["Saga v1.cbz"], by_name["Saga v2.cbz"] }, true)
            check("the Delete bar appears for a selection", S().bar_hits ~= nil and #S().bar_hits == 2)
            S().bar_hits[2].callback()
        end, 2 },
        { "delete-several-confirm", function() ok_dialog() end, 3 },
        { nil, function()
            check("deleting several removes them from disk", not exists(root .. "/Comics/Saga v1.cbz") and not exists(root .. "/Comics/Saga v2.cbz"))
            check("a row that was not ticked stays", exists(root .. "/Comics/Maus.cbz"))
            check("the selection is empty afterwards", next(S().selected) == nil)
        end, 0 },
        { nil, function()
            local set
            for _, s in ipairs(P.duplicates) do if s.title:find("Mistborn") then set = s end end
            check("a Mistborn set exists", set ~= nil)
            if not set then return end
            local keep = S():keeper(set)
            state.kept = set.copies[keep].path
            state.cleared = set.copies[keep == 1 and 2 or 1].path
            P:confirmClearCopies(set, keep)
        end, 2 },
        { nil, function() ok_dialog() end, 4 },
        { nil, function()
            check("clearing copies keeps the one chosen", state.kept and exists(state.kept), state.kept)
            check("and removes the other", state.cleared and not exists(state.cleared), state.cleared)
            check("the set is gone from the list", #P.duplicates == state.sets - 1, #P.duplicates)
        end, 0 },
        { "library-after", function() S():switchTab("library") S():setDir(root) end, 2 },
        { nil, function()
            local large = 0
            for _, e in ipairs((Search.find(P.tree, root, nil, nil, function(e) return e.size >= Search.LARGE end))) do large = large + 1 end
            check("the badges are counted again after a delete", S().shortcuts and S().shortcuts.large.count == large,
                S().shortcuts and S().shortcuts.large.count .. " vs " .. large)
        end, 0 },
        -- Last, ShelfSpace deletes itself. Only a copy inside this run's own folder: never a link, and never an install.
        { nil, function()
            S():switchTab("plugins")
            for _, p in ipairs(P.plugins.items) do if p.folder == "shelfspace.koplugin" then state.own = p end end
            local work = require("ffi/util").realpath(root .. "/..")
            assert(state.own and not state.own.link and state.own.path:sub(1, #work + 1) == work .. "/", "not this run's own copy of ShelfSpace")
            P:showPlugin(state.own)
        end, 2 },
        { nil, function() press("Delete plugin") end, 1 },
        { "own-delete", function() end, 1 },
        { nil, function()
            P.askForRestart = state.askForRestart
            Device.canRestart = function() return true end -- as on an e-reader
            local top = UIManager._window_stack[#UIManager._window_stack].widget
            state.screen = S()
            top.ok_callback()
            UIManager:close(top)
        end, 2 },
        { "own-deleted", function()
            check("ShelfSpace can delete itself", lfs.attributes(state.own.path, "mode") == nil)
            check("and closes", state.screen.closed and not P:isShowing())
            check("the plugins beside it are still there", lfs.attributes(self.path, "mode") == "directory")
            state.prompt = UIManager._window_stack[#UIManager._window_stack].widget
            check("it asks to restart", state.prompt.ok_text == "Restart now" and state.prompt.text:find("ShelfSpace was deleted", 1, true), state.prompt.text)
        end, 1 },
        { nil, function()
            UIManager:close(state.prompt) -- "Restart later"
            P:showOverview()
        end, 1 },
        { nil, function()
            local top = UIManager._window_stack[#UIManager._window_stack].widget
            check("opening it before the restart asks again and opens nothing", not P:isShowing() and top.text and top.text:find("ShelfSpace was deleted", 1, true))
            state.prompt = top
        end, 1 },
    }
    local i = 0
    local function nextStep()
        i = i + 1
        local s = steps[i]
        if not s then
            logger.info(string.format("TESTS %d passed, %d failed", pass, fail))
            logger.info("shotdriver: done")
            if state.prompt then state.prompt.ok_callback() else UIManager:quit(0) end -- "Restart now"
            return
        end
        local ok, err = pcall(s[2])
        if not ok then
            fail = fail + 1
            logger.err("TEST FAIL step " .. tostring(s[1] or i) .. " raised: " .. tostring(err))
        end
        settle(math.max(s[3], 1), function()
            if s[1] then
                Device.screen:shot(OUT .. s[1] .. ".png")
                logger.info("shotdriver: shot " .. s[1])
            end
            nextStep()
        end)
    end
    settle(10, function() closeMessages() settle(1, nextStep) end)
end

return Driver
