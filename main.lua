local config             = require("config")
local WidgetContainer    = require("ui/widget/container/widgetcontainer")
local InfoMessage        = require("ui/widget/infomessage")
local TextViewer         = require("ui/widget/textviewer")
local UIManager          = require("ui/uimanager")
local NetworkMgr         = require("ui/network/manager")
local logger             = require("logger")
local _                  = require("gettext")
local https              = require("ssl.https")
local ltn12              = require("ltn12")
local Device             = require("device")
local DataStorage        = require("datastorage")
local InputDialog        = require("ui/widget/inputdialog")

-- ============================================================
-- CONFIGURATION
-- ============================================================
local OPENROUTER_API_KEY = config.OPENROUTER_API_KEY -- create config.lua file and put the key there
local MODEL              = "mistralai/mistral-small-3.2-24b-instruct"
local TEMPERATURE        = 0.3
local CONTEXT_WINDOW     = 30 -- words of context on each side of the selection
-- ============================================================

local SETTINGS_FILE      = "ailookup_settings.lua"

local AILookup           = WidgetContainer:extend {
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
    menu_items.ailookup = {
        text = _("AI Lookup Settings"),
        sorting_hint = "setting",
        sub_item_table = {
            {
                text = _("Change Model"),
                callback = function()
                    self:showModelInputDialog()
                end,
            },
        },
    }
end

function AILookup:onDictButtonsReady(dict_widget, buttons)
    local plugin_self = self

    for _, row in ipairs(buttons) do
        for _, btn in ipairs(row) do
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

function AILookup:getBookInfo()
    local title     = "Unknown Title"
    local author    = "Unknown Author"
    local chapter   = "Unknown Chapter"

    local ok, props = pcall(function() return self.ui.document:getProps() end)
    if ok and props then
        if props.title and props.title ~= "" then title = props.title end
        if props.authors and props.authors ~= "" then author = props.authors end
        if props.author and props.author ~= "" then author = props.author end
    end

    local ok, toc_title = pcall(function()
        if self.ui.toc and self.view and self.view.state then
            return self.ui.toc:getTocTitleByPage(self.view.state.page)
        end
    end)
    if ok and toc_title and toc_title ~= "" then
        chapter = toc_title
    end

    return title, author, chapter
end

-- Returns a string of surrounding text centred on the selection, or "".
function AILookup:getContext(selected_text)
    if not selected_text.pos0 or not selected_text.pos1 then
        return ""
    end

    local ok, prev, next = pcall(
        self.ui.document.getSelectedWordContext,
        self.ui.document,
        selected_text.text,
        CONTEXT_WINDOW,
        selected_text.pos0,
        selected_text.pos1
    )

    if not ok then
        logger.warn("AILookup: getSelectedWordContext failed:", prev)
        return ""
    end

    prev = (prev and prev ~= "") and prev:match("^%s*(.-)%s*$") or ""
    next = (next and next ~= "") and next:match("^%s*(.-)%s*$") or ""

    if prev == "" and next == "" then return "" end

    local context = prev .. " [" .. selected_text.text .. "] " .. next
    logger.dbg("AILookup: context=", context:sub(1, 200))
    return context
end

-- Builds the prompt string from all available information.
function AILookup:buildPrompt(word, title, author, chapter, context)
    local header = string.format(
        'I am reading the book "%s" by %s, currently in chapter "%s".',
        title, author, chapter
    )

    local ctx_block = ""
    if context ~= "" then
        ctx_block = '\n\nSurrounding passage for context:\n"' .. context .. '"'
    end

    local question = '\n\nPlease explain the meaning or significance of the following selected text: "' .. word .. '".'

    local instructions = '\n\nBe concise — answer in 3 to 6 sentences.'
        .. ' Clearly distinguish between what is stated in the text and what is general background knowledge.'
        .. ' If you are uncertain about something, say so explicitly rather than guessing.'
        ..
        ' Important: do not reveal or hint at any plot points, character fates, or events that occur after the provided passage — the reader has not reached that part of the story yet.'

    return header .. ctx_block .. question .. instructions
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
    local context      = self:getContext(selected_text)

    local display_text = string.format("Asking AI: %s\nPlease wait…",
        #word > 20 and word:sub(1, 20) .. "…" or word)
    local loading      = InfoMessage:new { text = display_text }

    UIManager:show(loading)
    UIManager:forceRePaint()

    local title, author, chapter = self:getBookInfo()

    local prompt = self:buildPrompt(word, title, author, chapter, context)
    -- logger.info("Prompt: ", prompt)

    local ok, result = pcall(self.callOpenRouter, self, prompt)

    UIManager:close(loading)

    if not ok or not result then
        logger.warn("AILookup error:", tostring(result))
        UIManager:show(InfoMessage:new {
            text    = "AI Lookup failed:\n" .. tostring(result),
            timeout = 10,
        })
        return
    end

    local screen = Device.screen
    local model_used = self.model or MODEL
    local result_with_model = result .. "\n\n" .. _("Model used: ") .. model_used
    UIManager:show(TextViewer:new {
        title  = "AI: " .. word,
        text   = result_with_model,
        width  = math.floor(screen:getWidth() * 0.8),
        height = math.floor(screen:getHeight() * 0.6),
    })
end

function AILookup:callOpenRouter(prompt)
    local function escJson(s)
        return s:gsub('\\', '\\\\')
            :gsub('"', '\\"')
            :gsub('\n', '\\n')
            :gsub('\r', '\\r')
            :gsub('\t', '\\t')
    end

    local payload = '{"model":"' .. escJson(self.model or MODEL) .. '"'
        .. ',"messages":[{"role":"user","content":"' .. escJson(prompt) .. '"}]'
        .. ',"max_tokens":1024'
        .. ',"temperature":' .. tostring(TEMPERATURE)
        .. '}'

    local resp_chunks = {}
    local _, code, _ = https.request({
        url     = "https://openrouter.ai/api/v1/chat/completions",
        method  = "POST",
        headers = {
            ["Content-Type"]   = "application/json",
            ["Content-Length"] = tostring(#payload),
            ["Authorization"]  = "Bearer " .. OPENROUTER_API_KEY,
            ["HTTP-Referer"]   = "https://koreader.rocks",
            ["X-Title"]        = "KOReader AI Lookup",
        },
        source  = ltn12.source.string(payload),
        sink    = ltn12.sink.table(resp_chunks),
    })

    logger.dbg("AILookup: https response code=", code)

    if not code then
        error("HTTPS request failed — no response code returned")
    end

    local body = table.concat(resp_chunks)

    if code ~= 200 then
        local api_err = body:match('"message"%s*:%s*"(.-)"') or body:sub(1, 200)
        error("OpenRouter HTTP " .. tostring(code) .. ": " .. api_err)
    end

    if body == "" then error("Empty response from OpenRouter") end

    logger.dbg("AILookup: response body[:300]:", body:sub(1, 300))

    -- Extract content from OpenAI-style JSON response
    local content = body:match('"content"%s*:%s*"(.-[^\\])"')
        or body:match('"content"%s*:%s*"()"')
        or ""

    -- Unescape JSON sequences
    content = content:gsub("\\n", "\n")
        :gsub("\\t", "\t")
        :gsub('\\"', '"')
        :gsub("\\\\", "\\")
        :gsub("\\r", "")

    -- Strip <think>...</think> blocks (some models emit these)
    content = content:gsub("<think>.-</think>%s*", "")

    -- Strip ```...``` blocks (some models emit these)
    content = content:gsub("```.-```%s*", "")

    -- Strip markdown formatting that TextViewer can't render
    content = content:gsub("%*%*%*(.-)%*%*%*", "%1") -- ***bold italic***
    content = content:gsub("%*%*(.-)%*%*", "%1")     -- **bold**
    content = content:gsub("%*(.-)%*", "%1")         -- *italic*
    content = content:gsub("`(.-)`", "%1")           -- `code`

    content = content:match("^%s*(.-)%s*$")

    if content == "" then
        error("Empty content in response.\nBody: " .. body:sub(1, 300))
    end

    return content
end

function AILookup:showModelInputDialog()
    local input_dialog
    input_dialog = InputDialog:new {
        title = _("AI Model Name"),
        input = self.model or MODEL,
        input_hint = _("e.g., mistralai/mistral-small-3.2-24b-instruct"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text = _("Save"),
                    callback = function()
                        local new_model = input_dialog:getInputText()
                        if new_model and new_model ~= "" then
                            self.model = new_model
                            self:saveSettings()
                            UIManager:close(input_dialog)
                            UIManager:show(InfoMessage:new {
                                text = _("Model updated successfully!"),
                                timeout = 3
                            })
                        else
                            UIManager:show(InfoMessage:new {
                                text = _("Please enter a valid model name"),
                                timeout = 3
                            })
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

function AILookup:loadSettings()
    local settings_path = DataStorage:getFullDataDir() .. "/" .. SETTINGS_FILE
    local settings = {}

    -- Try to load existing settings
    local ok, result = pcall(dofile, settings_path)
    if ok and type(result) == "table" then
        settings = result
    end

    self.model = settings.model
end

function AILookup:saveSettings()
    local settings_path = DataStorage:getFullDataDir() .. "/" .. SETTINGS_FILE
    local settings = {
        model = self.model
    }

    -- Save settings to file
    local file = io.open(settings_path, "w")
    if file then
        file:write("return {\n")
        file:write("    model = " .. string.format("%q", self.model or "") .. ",\n")
        file:write("}\n")
        file:close()
    end
end

return AILookup
