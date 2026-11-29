local M = {}
local cache_path = vim.fn.stdpath("state") .. "/plugin-updates.json"
local running, generation = false, 0

local function read_cache()
    if vim.fn.filereadable(cache_path) == 0 then return {} end
    local ok, cache = pcall(function()
        return vim.json.decode(table.concat(vim.fn.readfile(cache_path), "\n"))
    end)
    return ok and type(cache) == "table" and cache or {}
end

local function write_cache(cache)
    pcall(function()
        vim.fn.mkdir(vim.fs.dirname(cache_path), "p")
        local temp = cache_path .. "." .. vim.fn.getpid()
        vim.fn.writefile({ vim.json.encode(cache) }, temp)
        vim.uv.fs_rename(temp, cache_path)
    end)
end

-- Resolve remote references using the same branch/tag/range policy as vim.pack.
local function remote_target(output, version)
    local refs = {}
    for line in output:gmatch("[^\r\n]+") do
        local hash, ref = line:match("^(%x+)%s+(%S+)$")
        if hash then refs[ref] = hash end
    end
    if version == nil then return refs.HEAD end
    if type(version) == "string" then
        return refs["refs/heads/" .. version] or refs["refs/tags/" .. version .. "^{}"]
            or refs["refs/tags/" .. version]
        -- A commit pin intentionally has no moving target.
    end
    local latest, target
    for ref, hash in pairs(refs) do
        local tag = ref:match("^refs/tags/(.-)$")
        local parsed = tag and vim.version.parse(tag, { strict = true })
        if parsed and version:has(parsed) and (not latest or parsed > latest) then
            latest, target = parsed, refs[ref .. "^{}"] or hash
        end
    end
    return target
end

local function notice(updates)
    local names = vim.tbl_keys(updates)
    if #names == 0 then return end
    table.sort(names)
    local lines = { ("Updates available for %d plugin%s:"):format(#names, #names == 1 and "" or "s"),
        "Run :PluginUpdate to review. :write applies; :quit cancels." }
    for _, name in ipairs(names) do lines[#lines + 1] = "  " .. name end
    require("config.notice").show(lines, { timeout = 10000 })
end

function M.check()
    if running or vim.fn.executable("git") == 0 then return end
    local plugins, signatures = {}, {}
    for _, plugin in ipairs(vim.pack.get(nil, { info = false })) do
        if plugin.active then
            plugins[#plugins + 1] = plugin
            signatures[#signatures + 1] = table.concat({ plugin.spec.name, plugin.spec.src,
                tostring(plugin.spec.version), plugin.rev or "" }, "\0")
        end
    end
    if #plugins == 0 then return end
    table.sort(signatures)
    local fingerprint = vim.fn.sha256(table.concat(signatures, "\n"))
    local cache = read_cache()
    if cache.fingerprint ~= fingerprint then cache = { fingerprint = fingerprint, updates = {} } end
    if type(cache.updates) ~= "table" then cache.updates = {} end
    local now = os.time()
    if type(cache.checked) == "number" and now >= cache.checked and now - cache.checked < 86400 then
        notice(cache.updates)
        return
    end
    -- Record the attempt first so subsequent launches don't retry an offline check.
    cache.checked = now
    write_cache(cache)
    running = true
    local token, next_plugin, pending, finished, successful = generation, 1, 0, 0, 0
    local launch
    launch = function()
        if token ~= generation then running = false; return end
        if finished == #plugins then
            running = false
            write_cache(cache)
            if successful > 0 then notice(cache.updates) end
            return
        end
        while pending < 3 and next_plugin <= #plugins do
            local plugin = plugins[next_plugin]
            next_plugin, pending = next_plugin + 1, pending + 1
            local function complete(result)
                vim.schedule(function()
                    if token ~= generation then running = false; return end
                    if result.code == 0 then
                        successful = successful + 1
                        local target = remote_target(result.stdout or "", plugin.spec.version)
                        cache.updates[plugin.spec.name] = target and target ~= plugin.rev and target or nil
                    end
                    pending, finished = pending - 1, finished + 1
                    launch()
                end)
            end
            local ok = pcall(vim.system, { "git", "ls-remote", "--symref", "--", plugin.spec.src,
                "HEAD", "refs/heads/*", "refs/tags/*" }, {
                text = true, timeout = 10000, env = { GIT_TERMINAL_PROMPT = "0" },
            }, complete)
            if not ok then complete({ code = 1 }) end
        end
    end
    launch()
end

function M.setup()
    vim.api.nvim_create_user_command("PluginUpdate", function()
        vim.pack.update() -- Native review buffer; never force approval.
    end, { desc = "Review and approve plugin updates" })
    local group = vim.api.nvim_create_augroup("plugin-updates", { clear = true })
    vim.api.nvim_create_autocmd("VimEnter", {
        group = group, once = true,
        callback = function()
            if #vim.api.nvim_list_uis() > 0 then vim.defer_fn(M.check, 1500) end
        end,
    })
    vim.api.nvim_create_autocmd("PackChanged", {
        group = group,
        callback = function(event)
            generation = generation + 1
            vim.uv.fs_unlink(cache_path)
            if event.data.kind == "update" and event.data.spec.name == "nvim-treesitter" then
                vim.schedule(function() require("config.treesitter").update() end)
            end
        end,
    })
end

return M
