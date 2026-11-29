local M = {}
local name = "telescope-fzf-native.nvim"

local function revision(path)
    local ok, lines = pcall(vim.fn.readfile, path .. "/.git/HEAD")
    return ok and lines[1] or "unknown"
end

local function build(path)
    if vim.fn.executable("make") == 0 or vim.fn.executable("cc") == 0 then return false end
    local result = vim.system({ "make" }, { cwd = path, text = true }):wait(10000)
    if result.code ~= 0 then
        local log = vim.fn.stdpath("state") .. "/fzf-build.log"
        pcall(vim.fn.writefile, vim.split((result.stdout or "") .. (result.stderr or ""), "\n"), log)
        vim.api.nvim_echo({ { "FZF build failed; using Lua sorting. Retry with :FzfBuild.", "WarningMsg" } },
            true, { _truncate = true })
        return false
    end
    vim.fn.writefile({ revision(path) }, path .. "/build/config-revision")
    return true
end

function M.load(force)
    local plugin = vim.pack.get({ name }, { info = false })[1]
    if not plugin then return end
    local stamp = plugin.path .. "/build/config-revision"
    local current = vim.fn.filereadable(stamp) == 1 and vim.fn.readfile(stamp)[1] == revision(plugin.path)
        and vim.fn.filereadable(plugin.path .. "/build/libfzf.so") == 1
    if (force or not current) and not build(plugin.path) then return end
    require("telescope").load_extension("fzf")
end

function M.setup()
    -- Register before vim.pack.add so fresh installs are compiled too.
    vim.api.nvim_create_autocmd("PackChanged", {
        group = vim.api.nvim_create_augroup("build-native-fzf", { clear = true }),
        callback = function(event)
            if event.data.spec.name == name and event.data.kind ~= "delete" then build(event.data.path) end
        end,
    })
    vim.api.nvim_create_user_command("FzfBuild", function() M.load(true) end,
        { desc = "Build and load Telescope's native matcher" })
end

return M
