local WidgetContainer = require("ui/widget/container/widgetcontainer")
local InfoMessage     = require("ui/widget/infomessage")
local TextViewer      = require("ui/widget/textviewer")
local UIManager       = require("ui/uimanager")
local NetworkMgr      = require("ui/network/manager")
local Device          = require("device")
local logger          = require("logger")
local _               = require("gettext")

local providers = require("ailookup_providers")
local store     = require("ailookup_store")
local llm       = require("ailookup_llm")
local context   = require("ailookup_context")
local menu      = require("ailookup_menu")

-- Folder containing this plugin; "<provider id>.txt" key files are read from here.
local PLUGIN_DIR = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."

local AILookup = WidgetContainer:extend {
    name = "ailookup",
}

function AILookup:init()
    self:loadSettings()
end

function AILookup:onReaderReady()
    self.ui.highlight:addToHighlightDialog("99_ailookup", function(this)
        return {
            text = _("AI Lookup"),
            callback = function()
                local selected = this.selected_text
                this:onClose()
                self:doLookup(selected)
            end,
        }
    end)

    -- Add settings menu option
    self.ui.menu:registerToMainMenu(self)
end

function AILookup:addToMainMenu(menu_items)
    menu.addToMainMenu(self, menu_items)
end

function AILookup:onDictButtonsReady(dict_widget, buttons)
    local plugin_self = self

    for _i, row in ipairs(buttons) do
        for _j, btn in ipairs(row) do
            if btn.id == "ai_lookup" then return end
        end
    end

    table.insert(buttons, {
        {
            id       = "ai_lookup",
            text     = _("AI Lookup"),
            callback = function()
                local selected = plugin_self.ui.highlight
                    and plugin_self.ui.highlight.selected_text
                -- Fall back to bare text if selection is gone somehow
                if not selected or not selected.text then
                    selected = { text = dict_widget.word or "" }
                end
                plugin_self:doLookup(selected)
            end,
        }
    })
end

function AILookup:doLookup(selected_text)
    if not selected_text or not selected_text.text or selected_text.text:match("^%s*$") then
        UIManager:show(InfoMessage:new { text = _("No text selected."), timeout = 3 })
        return
    end

    if NetworkMgr:willRerunWhenOnline(function() self:doLookup(selected_text) end) then
        -- Not online yet; NetworkMgr will show the WiFi dialog and re-run doLookup once connected.
        return
    end

    local word         = selected_text.text:match("^%s*(.-)%s*$")
    local surrounding  = context.getSurrounding(self, selected_text)

    local display_text = string.format("Asking AI: %s\nPlease wait…",
        #word > 20 and word:sub(1, 20) .. "…" or word)
    local loading      = InfoMessage:new { text = display_text }

    UIManager:show(loading)
    UIManager:forceRePaint()

    local title, author, chapter = context.getBookInfo(self)

    local prompt = context.buildPrompt(word, title, author, chapter, surrounding)
    -- logger.info("Prompt: ", prompt)

    local provider = self:getProvider()
    local ok, result = pcall(llm.ask, {
        provider    = provider,
        url         = self:getEndpoint(provider),
        model       = self:getModel(provider),
        api_key     = self:getApiKey(provider),
        temperature = self.temperature,
        prompt      = prompt,
    })

    UIManager:close(loading)

    if not ok or not result then
        local logger = require("logger")
        logger.warn("AILookup error:", tostring(result))
        UIManager:show(InfoMessage:new {
            text    = "AI Lookup failed:\n" .. tostring(result),
            timeout = 10,
        })
        return
    end

    local screen = Device.screen
    local model_used = self:getModel(provider)
    local result_with_model = result .. "\n\n" .. _("Model: ") .. model_used
        .. " (" .. provider.name .. ")"
    UIManager:show(TextViewer:new {
        title  = "AI: " .. word,
        text   = result_with_model,
        width  = math.floor(screen:getWidth() * 0.8),
        height = math.floor(screen:getHeight() * 0.6),
    })
end

-- ============================================================
-- Settings accessors
-- ============================================================

function AILookup:getProvider()
    return providers.find(self.provider)
end

function AILookup:getEndpoint(provider)
    local v = self.endpoints[provider.id]
    if v and v ~= "" then return v end
    return provider.url
end

function AILookup:getModel(provider)
    local v = self.models[provider.id]
    if v and v ~= "" then return v end
    return provider.default_model or ""
end

function AILookup:getApiKey(provider)
    return self.api_keys[provider.id] or ""
end

-- ============================================================
-- Persistence and key files
-- ============================================================

function AILookup:loadSettings()
    -- On the first run there is no settings file yet: import key files and create it
    local first_run = not store.exists()
    local data = store.read()

    self.provider    = data.provider or providers.PROVIDERS[1].id
    self.models      = type(data.models) == "table" and data.models or {}
    self.endpoints   = type(data.endpoints) == "table" and data.endpoints or {}
    self.api_keys    = type(data.api_keys) == "table" and data.api_keys or {}
    self.temperature = type(data.temperature) == "string" and data.temperature
        or store.DEFAULT_TEMPERATURE

    if first_run then
        self:commitKeyFiles(self:importKeyFiles())
    end
end

-- Copies every non-empty "<provider id>.txt" file into api_keys, replacing existing keys.
-- Returns the list of imported entries: { id, key, path }.
function AILookup:importKeyFiles()
    local imported = {}
    for id, entry in pairs(store.readKeyFiles(PLUGIN_DIR)) do
        self.api_keys[id] = entry.key
        table.insert(imported, { id = id, key = entry.key, path = entry.path })
    end
    return imported
end

-- Saves the settings, then deletes each key file only if the saved settings file
-- contains that same key. A failed save leaves the text files in place.
function AILookup:commitKeyFiles(imported)
    self:saveSettings()
    local saved = store.read()
    local saved_keys = type(saved.api_keys) == "table" and saved.api_keys or {}

    for _i, item in ipairs(imported) do
        if saved_keys[item.id] == item.key then
            local ok, err = store.deleteFile(item.path)
            if ok then
                logger.info("AILookup: imported key for", item.id, "and deleted", item.path)
            else
                logger.warn("AILookup: could not delete", item.path, err)
            end
        else
            logger.warn("AILookup: key for", item.id, "was not saved; keeping", item.path)
        end
    end
    return #imported
end

-- Called by the "Reload API keys" menu item. Returns the number of keys imported.
function AILookup:reloadKeyFiles()
    return self:commitKeyFiles(self:importKeyFiles())
end

function AILookup:saveSettings()
    return store.write({
        provider    = self.provider,
        temperature = self.temperature,
        models      = self.models,
        endpoints   = self.endpoints,
        api_keys    = self.api_keys,
    })
end

return AILookup
