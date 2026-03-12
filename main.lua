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

-- ============================================================
-- CONFIGURATION
-- ============================================================
local OPENROUTER_API_KEY = config.OPENROUTER_API_KEY -- create config.lua file and put the key there
local MODEL              = "mistralai/mistral-small-3.2-24b-instruct"
local TEMPERATURE        = 0.3
local CONTEXT_WINDOW     = 30 -- words of context on each side of the selection
-- ============================================================

local AILookup           = WidgetContainer:extend {
    name = "ailookup",
}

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
    UIManager:show(TextViewer:new {
        title  = "AI: " .. word,
        text   = result,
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

    local payload = '{"model":"' .. escJson(MODEL) .. '"'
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

return AILookup
