-- Book metadata, the passage around the selection, and the prompt text.
local logger = require("logger")

local Context = {}

local CONTEXT_WINDOW = 30 -- words of context on each side of the selection

-- `plugin` is the AILookup instance; it provides `ui` and `view`.
function Context.getBookInfo(plugin)
    local title   = "Unknown Title"
    local author  = "Unknown Author"
    local chapter = "Unknown Chapter"

    local ok, props = pcall(function() return plugin.ui.document:getProps() end)
    if ok and props then
        if props.title and props.title ~= "" then title = props.title end
        if props.authors and props.authors ~= "" then author = props.authors end
        if props.author and props.author ~= "" then author = props.author end
    end

    local ok_toc, toc_title = pcall(function()
        if plugin.ui.toc and plugin.view and plugin.view.state then
            return plugin.ui.toc:getTocTitleByPage(plugin.view.state.page)
        end
    end)
    if ok_toc and toc_title and toc_title ~= "" then
        chapter = toc_title
    end

    return title, author, chapter
end

-- Returns a string of surrounding text centred on the selection, or "".
function Context.getSurrounding(plugin, selected_text)
    if not selected_text.pos0 or not selected_text.pos1 then
        return ""
    end

    local document = plugin.ui.document
    local ok, prev, after = pcall(
        document.getSelectedWordContext,
        document,
        selected_text.text,
        CONTEXT_WINDOW,
        selected_text.pos0,
        selected_text.pos1
    )

    if not ok then
        logger.warn("AILookup: getSelectedWordContext failed:", prev)
        return ""
    end

    prev  = (prev and prev ~= "") and prev:match("^%s*(.-)%s*$") or ""
    after = (after and after ~= "") and after:match("^%s*(.-)%s*$") or ""

    if prev == "" and after == "" then return "" end

    local surrounding = prev .. " [" .. selected_text.text .. "] " .. after
    logger.dbg("AILookup: context=", surrounding:sub(1, 200))
    return surrounding
end

-- Builds the prompt string from all available information.
function Context.buildPrompt(word, title, author, chapter, surrounding)
    local header = string.format(
        'I am reading the book "%s" by %s, currently in chapter "%s".',
        title, author, chapter
    )

    local ctx_block = ""
    if surrounding ~= "" then
        ctx_block = '\n\nSurrounding passage for context:\n"' .. surrounding .. '"'
    end

    local question = '\n\nPlease explain the meaning or significance of the following selected text: "' .. word .. '".'

    local instructions = '\n\nBe concise — answer in 3 to 6 sentences.'
        .. ' Clearly distinguish between what is stated in the text and what is general background knowledge.'
        .. ' If you are uncertain about something, say so explicitly rather than guessing.'
        ..
        ' Important: do not reveal or hint at any plot points, character fates, or events that occur after the provided passage — the reader has not reached that part of the story yet.'

    return header .. ctx_block .. question .. instructions
end

return Context
