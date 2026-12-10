-- Sends OpenAI-compatible chat completion requests and extracts the reply text.
local https  = require("ssl.https")
local http   = require("socket.http")
local ltn12  = require("ltn12")
local logger = require("logger")
local JSON   = require("json")
local meta   = require("_meta")

local M = {}

local MAX_TOKENS = 2048

local function escJson(s)
    return (s:gsub('\\', '\\\\')
        :gsub('"', '\\"')
        :gsub('\n', '\\n')
        :gsub('\r', '\\r')
        :gsub('\t', '\\t'))
end

-- Accepts a base URL with or without a trailing slash or the /chat/completions path.
local function normalizeUrl(url)
    url = (url:gsub("/+$", ""))
    if not url:match("/chat/completions$") then
        url = url .. "/chat/completions"
    end
    return url
end

-- temperature is a validated number string, or "" to leave the field out.
local function buildPayload(model, prompt, temperature)
    local payload = '{"model":"' .. escJson(model) .. '"'
        .. ',"messages":[{"role":"user","content":"' .. escJson(prompt) .. '"}]'
        .. ',"max_tokens":' .. MAX_TOKENS
    if temperature ~= "" then
        payload = payload .. ',"temperature":' .. temperature
    end
    return payload .. '}'
end

local function buildHeaders(provider, api_key, body_length)
    local headers = {
        ["Content-Type"]   = "application/json",
        ["Content-Length"] = tostring(body_length),
        -- Identify the client; OpenCode Go asks clients not to use generic HTTP-library user agents
        ["User-Agent"]     = "KOReader-AILookup/" .. meta.version,
    }
    if api_key ~= "" then
        headers["Authorization"] = "Bearer " .. api_key
    end
    if provider.id == "openrouter" then
        headers["HTTP-Referer"] = "https://koreader.rocks"
        headers["X-Title"]      = "KOReader AI Lookup"
    end
    if provider.id == "opencode_go" then
        -- OpenCode Go requires a stable session ID per conversation for routing and caching
        headers["x-opencode-session"] = "ses_koreader_ailookup"
    end
    return headers
end

-- Returns the reply text and the finish reason from an OpenAI-style JSON response.
local function parseReply(body, provider)
    local ok, data = pcall(JSON.decode, body, JSON.decode.simple)
    if not ok or type(data) ~= "table" then
        error("Could not parse response from " .. provider.name .. ".\nBody: " .. body:sub(1, 300))
    end

    local choice = type(data.choices) == "table" and data.choices[1]
    if type(choice) ~= "table" or type(choice.message) ~= "table" then
        error("No reply in response from " .. provider.name .. ".\nBody: " .. body:sub(1, 300))
    end

    local content = choice.message.content
    if type(content) ~= "string" then content = "" end
    return content, choice.finish_reason
end

-- Cleans up markdown and reasoning blocks that TextViewer can't show.
local function cleanText(content)
    -- Strip <think>...</think> blocks (some models emit these)
    content = content:gsub("<think>.-</think>%s*", "")

    -- Strip ```...``` blocks (some models emit these)
    content = content:gsub("```.-```%s*", "")

    -- Strip markdown formatting that TextViewer can't render
    content = content:gsub("%*%*%*(.-)%*%*%*", "%1") -- ***bold italic***
    content = content:gsub("%*%*(.-)%*%*", "%1")     -- **bold**
    content = content:gsub("%*(.-)%*", "%1")         -- *italic*
    content = content:gsub("`(.-)`", "%1")           -- `code`

    return (content:match("^%s*(.-)%s*$"))
end

-- cfg: provider, url, model, api_key, temperature, prompt.
-- Returns the reply text, or raises an error with a message for the user.
function M.ask(cfg)
    local provider = cfg.provider

    if cfg.url == "" then
        error(provider.name .. ": no endpoint URL set. Set it in AI Lookup > Endpoint URL.")
    end
    if not cfg.url:match("^https?://") then
        error(provider.name .. ": endpoint URL must start with http:// or https://")
    end
    if cfg.model == "" then
        error(provider.name .. ": no model set. Set it in AI Lookup > Model.")
    end
    if provider.needs_key and cfg.api_key == "" then
        error(provider.name .. ": no API key set. Set it in AI Lookup > API Key.")
    end

    local url     = normalizeUrl(cfg.url)
    local payload = buildPayload(cfg.model, cfg.prompt, cfg.temperature)

    -- Local servers are usually plain http://, so pick the transport from the scheme
    local transport   = url:match("^https://") and https or http
    local resp_chunks = {}
    local ok, code = transport.request({
        url     = url,
        method  = "POST",
        headers = buildHeaders(provider, cfg.api_key, #payload),
        source  = ltn12.source.string(payload),
        sink    = ltn12.sink.table(resp_chunks),
    })

    logger.dbg("AILookup: response code=", code)

    -- On connection failure LuaSocket returns nil plus an error string instead of a status code
    if type(code) ~= "number" then
        error(provider.name .. ": connection failed (" .. tostring(code) .. ")")
    end

    local body = table.concat(resp_chunks)

    if code ~= 200 then
        local api_err = body:match('"message"%s*:%s*"(.-)"') or body:sub(1, 200)
        error(provider.name .. " HTTP " .. tostring(code) .. ": " .. api_err)
    end

    if body == "" then error("Empty response from " .. provider.name) end

    logger.dbg("AILookup: response body[:300]:", body:sub(1, 300))

    local raw, finish_reason = parseReply(body, provider)
    local content = cleanText(raw)

    if content == "" then
        error("Empty content in response.\nBody: " .. body:sub(1, 300))
    end

    if finish_reason == "length" then
        content = content .. "\n\n[Answer cut off: the model reached its token limit.]"
    end

    return content
end

return M
