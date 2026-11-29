local M = {}
local resolved, pending = {}, {}

function M.root(bufnr)
    return vim.fs.root(bufnr, {
        { "tsconfig.json", "jsconfig.json", "package.json", "package-lock.json", "yarn.lock",
            "pnpm-lock.yaml", "bun.lock", "bun.lockb" },
        { ".git", "pyproject.toml" },
    }) or vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr)) or vim.fn.getcwd()
end

local function candidates(root)
    local paths, stamps, seen = {}, {}, {}
    local function add(path)
        if not path or path == "" or seen[path] or vim.fn.executable(path) == 0 then return end
        seen[path] = true
        local stat = vim.uv.fs_stat(path)
        if not stat then return end
        paths[#paths + 1] = path
        stamps[#stamps + 1] = ("%s:%d:%d:%d"):format(path, stat.size, stat.mtime.sec, stat.mtime.nsec)
    end
    for dir in vim.fs.parents(vim.fs.joinpath(root, "_")) do
        add(vim.fs.joinpath(dir, "node_modules/.bin/tsc"))
        if vim.uv.fs_stat(vim.fs.joinpath(dir, ".git")) then break end
    end
    add(vim.fn.exepath("tsc"))
    return paths, table.concat(stamps, "\n")
end

-- Version probes are asynchronous and reused until the candidate tools change.
function M.resolve(root, callback)
    local paths, fingerprint = candidates(root)
    if resolved[root] and resolved[root].fingerprint == fingerprint then
        callback(resolved[root].path, resolved[root].version)
        return
    end
    if pending[root] then pending[root][#pending[root] + 1] = callback; return end
    pending[root] = { callback }
    local function finish(path, version)
        resolved[root] = { fingerprint = fingerprint, path = path, version = version }
        local callbacks = pending[root]
        pending[root] = nil
        for _, done in ipairs(callbacks) do done(path, version) end
    end
    local probe
    probe = function(index)
        local path = paths[index]
        if not path then finish(); return end
        local function result(output)
            vim.schedule(function()
                local version = vim.version.parse(output.stdout or "")
                if output.code == 0 and version and version.major >= 7 then
                    finish(path, tostring(version))
                else
                    probe(index + 1)
                end
            end)
        end
        local ok = pcall(vim.system, { path, "--version" }, { text = true, timeout = 2000 }, result)
        if not ok then result({ code = 1 }) end
    end
    probe(1)
end

function M.describe(root)
    local paths, fingerprint = candidates(root)
    local info = resolved[root]
    if info and info.fingerprint == fingerprint then
        return info.path and (info.path .. " (TypeScript " .. info.version .. ")")
            or "Missing compatible tsc: requires TypeScript >= 7"
    end
    return paths[1] and ("Not version-checked: " .. paths[1] .. " (open a JS/TS file)")
        or "Missing: tsc >= 7 (node_modules/.bin or PATH)"
end

function M.setup(missing, available)
    vim.lsp.config("tsc", {
        root_dir = function(bufnr, on_dir)
            local root = M.root(bufnr)
            -- Leave Deno projects to their own language server.
            local deno = vim.fs.root(bufnr, { "deno.json", "deno.jsonc" })
            local deno_lock = vim.fs.root(bufnr, { "deno.lock" })
            if (deno and #deno >= #root) or (deno_lock and #deno_lock > #root) then return end
            local filetype = vim.bo[bufnr].filetype
            M.resolve(root, function(path)
                if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= filetype
                    or M.root(bufnr) ~= root then return end
                if not path then missing(root); return end
                available(root)
                on_dir(root)
            end)
        end,
        cmd = function(dispatchers, config)
            local info = resolved[config.root_dir]
            return vim.lsp.rpc.start({ assert(info and info.path), "--lsp", "--stdio" }, dispatchers, {
                cwd = config.cmd_cwd or config.root_dir, env = config.cmd_env, detached = config.detached,
            })
        end,
    })
end

return M
