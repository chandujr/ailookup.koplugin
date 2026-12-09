-- Reads and writes ailookup_settings.lua in KOReader's data folder, and reads
-- API keys from "<provider id>.txt" files in the plugin folder.
local DataStorage = require("datastorage")
local logger      = require("logger")
local providers   = require("ailookup_providers")

local Store = {}

Store.FILE_NAME           = "ailookup_settings.lua"
Store.DEFAULT_TEMPERATURE = "0.3" -- stored as a string; "" means the field is omitted

local UTF8_BOM = "\239\187\191"

-- KOReader keeps its own settings in the "settings" folder inside the koreader data folder.
function Store.path()
    return DataStorage:getSettingsDir() .. "/" .. Store.FILE_NAME
end

function Store.exists()
    local f = io.open(Store.path(), "r")
    if f then
        f:close()
        return true
    end
    return false
end

-- Returns the saved settings table, or an empty table if the file is missing or invalid.
function Store.read()
    if not Store.exists() then return {} end
    local ok, result = pcall(dofile, Store.path())
    if ok and type(result) == "table" then return result end
    logger.warn("AILookup: could not read settings file, using defaults")
    return {}
end

-- File names that are read for each provider, e.g. "openrouter.txt".
function Store.keyFileNames()
    local names = {}
    for _i, p in ipairs(providers.PROVIDERS) do
        table.insert(names, p.id .. ".txt")
    end
    return names
end

-- Returns a map of provider id -> { key = ..., path = ... } for every key file with a non-empty key.
function Store.readKeyFiles(plugin_dir)
    local found = {}
    for _i, p in ipairs(providers.PROVIDERS) do
        local path = plugin_dir .. "/" .. p.id .. ".txt"
        local f = io.open(path, "r")
        if f then
            local content = f:read("*a") or ""
            f:close()
            content = (content:gsub("^" .. UTF8_BOM, ""))
            local key = content:match("^%s*(.-)%s*$")
            if key ~= "" then
                found[p.id] = { key = key, path = path }
            end
        end
    end
    return found
end

function Store.deleteFile(path)
    return os.remove(path)
end

local function writeStringMap(file, name, map)
    file:write("    " .. name .. " = {\n")
    for _i, p in ipairs(providers.PROVIDERS) do
        local v = map and map[p.id]
        if v and v ~= "" then
            file:write(string.format("        [%q] = %q,\n", p.id, v))
        end
    end
    file:write("    },\n")
end

-- data: provider, temperature, models, endpoints, api_keys
function Store.write(data)
    local file = io.open(Store.path(), "w")
    if not file then
        logger.warn("AILookup: cannot write settings file", Store.path())
        return false
    end
    file:write("return {\n")
    file:write(string.format("    provider = %q,\n", data.provider))
    file:write(string.format("    temperature = %q,\n", data.temperature))
    writeStringMap(file, "models", data.models)
    writeStringMap(file, "endpoints", data.endpoints)
    writeStringMap(file, "api_keys", data.api_keys)
    file:write("}\n")
    file:close()
    return true
end

return Store
