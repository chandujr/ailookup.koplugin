-- AI Lookup menu entries and the settings dialogs they open.
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local UIManager   = require("ui/uimanager")
local _           = require("gettext")

local providers = require("ailookup_providers")
local store     = require("ailookup_store")

local Menu = {}

local function showMessage(text, timeout)
    UIManager:show(InfoMessage:new { text = text, timeout = timeout or 3 })
end

-- Single-line input dialog shared by the settings.
-- opts: title, value, hint, secret (mask input), done (success message),
--       on_save(text) -> returns an error string to keep the dialog open, or nil.
-- menu: the TouchMenu instance to refresh after a successful save, so items
--       whose text comes from text_func show the new value immediately.
local function showTextInputDialog(opts, menu)
    local input_dialog
    input_dialog = InputDialog:new {
        title      = opts.title,
        input      = opts.value or "",
        input_hint = opts.hint or "",
        text_type  = opts.secret and "password" or nil,
        buttons = {
            {
                {
                    text     = _("Cancel"),
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text     = _("Save"),
                    callback = function()
                        local text = (input_dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                        local err = opts.on_save(text)
                        if err then
                            showMessage(err)
                            return
                        end
                        UIManager:close(input_dialog)
                        if menu then menu:updateItems() end
                        showMessage(opts.done)
                    end,
                },
            },
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

local function showEndpointDialog(plugin, menu)
    local provider = plugin:getProvider()
    showTextInputDialog({
        title   = _("Endpoint URL for ") .. provider.name,
        value   = plugin:getEndpoint(provider),
        hint    = provider.url_hint or provider.url,
        on_save = function(text)
            if text ~= "" and not text:match("^https?://") then
                return _("URL must start with http:// or https://")
            end
            plugin.endpoints[provider.id] = text ~= "" and text or nil
            plugin:saveSettings()
        end,
        done    = _("Endpoint updated successfully!"),
    }, menu)
end

local function showModelDialog(plugin, menu)
    local provider = plugin:getProvider()
    showTextInputDialog({
        title   = _("Model for ") .. provider.name,
        value   = plugin.models[provider.id] or provider.default_model or "",
        hint    = provider.model_hint,
        on_save = function(text)
            if text == "" then
                return _("Please enter a valid model name")
            end
            plugin.models[provider.id] = text
            plugin:saveSettings()
        end,
        done    = _("Model updated successfully!"),
    }, menu)
end

local function showTemperatureDialog(plugin, menu)
    showTextInputDialog({
        title   = _("Temperature"),
        value   = plugin.temperature,
        hint    = _("0 to 2; leave empty to omit"),
        on_save = function(text)
            if text == "" then
                plugin.temperature = ""
            else
                local n = tonumber(text)
                if not n or n < 0 or n > 2 then
                    return _("Temperature must be a number from 0 to 2")
                end
                -- Re-serialise the number so only a validated value reaches the request payload
                plugin.temperature = tostring(n)
            end
            plugin:saveSettings()
        end,
        done    = _("Temperature updated successfully!"),
    }, menu)
end

local function showApiKeyDialog(plugin, menu)
    local provider = plugin:getProvider()
    showTextInputDialog({
        title   = _("API key for ") .. provider.name,
        value   = plugin:getApiKey(provider),
        hint    = provider.needs_key and _("Required") or _("Optional"),
        secret  = true,
        on_save = function(text)
            plugin.api_keys[provider.id] = text ~= "" and text or nil
            plugin:saveSettings()
        end,
        done    = _("API key saved"),
    }, menu)
end

function Menu.addToMainMenu(plugin, menu_items)
    local provider_items = {}
    for _i, p in ipairs(providers.PROVIDERS) do
        table.insert(provider_items, {
            text         = p.name,
            radio        = true,
            checked_func = function() return plugin.provider == p.id end,
            callback     = function()
                plugin.provider = p.id
                plugin:saveSettings()
            end,
        })
    end

    menu_items.ailookup = {
        text         = _("AI Lookup"),
        sorting_hint = "search",
        sub_item_table = {
            {
                text_func = function()
                    return _("Provider: ") .. plugin:getProvider().name
                end,
                sub_item_table = provider_items,
            },
            {
                text             = _("Endpoint URL"),
                keep_menu_open   = true,
                callback         = function(touchmenu_instance)
                    showEndpointDialog(plugin, touchmenu_instance)
                end,
            },
            {
                text_func = function()
                    return _("Model: ") .. plugin:getModel(plugin:getProvider())
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    showModelDialog(plugin, touchmenu_instance)
                end,
            },
            {
                text_func = function()
                    local shown = plugin.temperature == "" and _("omitted") or plugin.temperature
                    return _("Temperature: ") .. shown
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    showTemperatureDialog(plugin, touchmenu_instance)
                end,
            },
            {
                text           = _("API Key"),
                keep_menu_open = true,
                callback       = function(touchmenu_instance)
                    showApiKeyDialog(plugin, touchmenu_instance)
                end,
            },
            {
                text     = _("Reload API keys from text files"),
                callback = function()
                    local count = plugin:reloadKeyFiles()
                    if count == 0 then
                        showMessage(_("No key files found in the plugin folder:\n")
                            .. table.concat(store.keyFileNames(), ", "), 8)
                    else
                        showMessage(string.format(_("Loaded %d API key(s) from text files."), count))
                    end
                end,
            },
        },
    }
end

return Menu
