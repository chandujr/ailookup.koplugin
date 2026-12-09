-- Provider definitions.
--
-- `url` is the default base URL; "/chat/completions" is appended at request time.
-- Local servers have no default because the model runs on another machine on the LAN.
-- A key can also be supplied as a plain text file named "<id>.txt" in the plugin folder.
local PROVIDERS = {
    {
        id            = "openrouter",
        name          = "OpenRouter",
        url           = "https://openrouter.ai/api/v1",
        needs_key     = true,
        default_model = "mistralai/mistral-small-3.2-24b-instruct",
        model_hint    = "e.g., mistralai/mistral-small-3.2-24b-instruct",
    },
    {
        id         = "opencode",
        name       = "OpenCode",
        url        = "https://opencode.ai/inference/openai/v1",
        needs_key  = true,
        model_hint = "e.g., deepseek-v4.1-flash (paid model; free models only work inside OpenCode)",
    },
    {
        id         = "opencode_go",
        name       = "OpenCode Go",
        url        = "https://opencode.ai/inference/go/openai/v1",
        needs_key  = true,
        model_hint = "e.g., kimi-k3 (any model on the OpenCode Go list)",
    },
    {
        id         = "llamacpp",
        name       = "llama.cpp",
        url        = "",
        url_hint   = "e.g., http://192.168.1.10:8080/v1",
        needs_key  = false, -- only needed if llama-server was started with --api-key
        model_hint = "any name; llama-server serves the model it was started with",
    },
    {
        id         = "ollama",
        name       = "Ollama",
        url        = "",
        url_hint   = "e.g., http://192.168.1.10:11434/v1",
        needs_key  = false,
        model_hint = "e.g., qwen3:8b (must already be pulled on the server)",
    },
}

local function find(id)
    for _i, p in ipairs(PROVIDERS) do
        if p.id == id then return p end
    end
    return PROVIDERS[1]
end

return {
    PROVIDERS = PROVIDERS,
    find      = find,
}
