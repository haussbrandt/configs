local M = {}
local notices = {}

-- Notifications appear without taking focus and include copyable installation hints.
local function missing_notice(name, executable, root)
    local key = root .. ":" .. name
    if notices[key] then return end
    notices[key] = true
    require("config.tool_notices").show("Language servers (:LspTools):", executable)
end

local function project_root(bufnr, config)
    return vim.fs.root(bufnr, config.root_markers or { "go.work", "go.mod", ".git" })
        or vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr)) or vim.fn.getcwd()
end

-- Find the nearest project environment, including a parent uv workspace.
function M.venv(root)
    for dir in vim.fs.parents(vim.fs.joinpath(root, "_")) do
        local env = vim.fs.joinpath(dir, ".venv")
        if vim.fn.isdirectory(env) == 1 then
            return env
        end
        if vim.uv.fs_stat(vim.fs.joinpath(dir, ".git")) then
            break
        end
    end
end

function M.executable(name, root)
    local env = M.venv(root)
    if env then
        local path = vim.fs.joinpath(env, "bin", name)
        if vim.fn.executable(path) == 1 then
            return path
        end
    end
    local path = vim.fn.exepath(name)
    return path ~= "" and path or nil
end

-- Node tools may belong to a parent npm workspace rather than the file's package.
function M.node_executable(name, root)
    for dir in vim.fs.parents(vim.fs.joinpath(root, "_")) do
        local path = vim.fs.joinpath(dir, "node_modules", ".bin", name)
        if vim.fn.executable(path) == 1 then return path end
        if vim.uv.fs_stat(vim.fs.joinpath(dir, ".git")) then break end
    end
    local path = vim.fn.exepath(name)
    return path ~= "" and path or nil
end

function M.setup()
    local config_dir = vim.fs.normalize(vim.fn.stdpath("config"))
    local config_root = vim.uv.fs_realpath(config_dir) or config_dir
    local function neovim_config_file(bufnr)
        local path = vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr))
        local real_path = vim.uv.fs_realpath(path) or path
        return vim.startswith(path, config_dir .. "/") or vim.startswith(real_path, config_root .. "/")
    end
    local servers = { "clangd", "gopls", "basedpyright", "ruff", "lua_ls", "cssls" }
    for _, name in ipairs(servers) do
        -- Keep nvim-lspconfig's filetypes, project detection, and server settings.
        local defaults = vim.deepcopy(vim.lsp.config[name])
        -- cssls has an upstream command function; resolve it before starting,
        -- so missing tools get the same nonblocking notice as other servers.
        local command = name == "cssls" and { "vscode-css-language-server", "--stdio" } or defaults.cmd
        local function find_executable(binary, root)
            return (name == "cssls" and M.node_executable or M.executable)(binary, root)
        end
        vim.lsp.config(name, {
            root_dir = function(bufnr, on_dir)
                local is_neovim = name == "lua_ls" and neovim_config_file(bufnr)
                local root = is_neovim and config_root or project_root(bufnr, defaults)
                -- Check before upstream root detection, which may invoke Go tools.
                if not find_executable(command[1], root) then
                    missing_notice(name, command[1], root)
                    return
                end
                notices[root .. ":" .. name] = nil
                if is_neovim then
                    -- Keep config modules together, even inside a larger dotfiles repository.
                    on_dir(root)
                elseif name == "basedpyright" and not vim.fs.root(bufnr, defaults.root_markers) then
                    -- A loose script must not turn its whole directory (often
                    -- HOME) into a workspace. Keep tool/environment discovery
                    -- anchored to the file, independently of the workspace.
                    local single = vim.deepcopy(vim.lsp.config[name])
                    single.root_dir = nil
                    single.workspace_folders = nil
                    single.cmd_cwd = root
                    vim.lsp.start(single, {
                        bufnr = bufnr,
                        reuse_client = function(client, config)
                            return client.name == name and client.root_dir == nil
                                and client.config.cmd_cwd == config.cmd_cwd
                        end,
                    })
                elseif type(defaults.root_dir) == "function" then
                    defaults.root_dir(bufnr, on_dir)
                else
                    on_dir(root)
                end
            end,
            cmd = function(dispatchers, config)
                local root = config.root_dir or config.cmd_cwd or vim.fn.getcwd()
                local executable = find_executable(command[1], root)
                if not executable then
                    local locations = name == "cssls" and "node_modules/.bin or PATH" or ".venv/bin or PATH"
                    error(("LSP %s: install '%s' in %s; nothing was installed automatically.")
                        :format(name, command[1], locations))
                end
                local resolved = vim.deepcopy(command)
                resolved[1] = executable
                return vim.lsp.rpc.start(resolved, dispatchers, {
                    cwd = config.cmd_cwd or root,
                    env = config.cmd_env,
                    detached = config.detached,
                })
            end,
        })
    end

    local typescript = require("config.typescript")
    typescript.setup(function(root)
        missing_notice("tsc", "tsc >= 7", root)
    end, function(root) notices[root .. ":tsc"] = nil end)
    servers[#servers + 1] = "tsc"

    vim.lsp.config("lua_ls", {
        settings = { Lua = { completion = { callSnippet = "Replace" } } },
        before_init = function(_, config)
            if config.root_dir ~= config_root then return end
            local settings = config.settings.Lua or {}
            local library = vim.deepcopy((settings.workspace or {}).library or {})
            if not vim.list_contains(library, vim.env.VIMRUNTIME) then
                library[#library + 1] = vim.env.VIMRUNTIME
            end
            config.settings.Lua = vim.tbl_deep_extend("keep", settings, {
                runtime = { version = "LuaJIT", path = { "lua/?.lua", "lua/?/init.lua" } },
                workspace = { checkThirdParty = false },
            })
            config.settings.Lua.workspace.library = library
        end,
    })

    -- The analyzer may be installed globally while inspecting project packages.
    -- Leave type-checking rules and import paths to pyproject.toml/pyrightconfig.json.
    vim.lsp.config("basedpyright", {
        before_init = function(_, config)
            local python = M.executable("python", config.root_dir or config.cmd_cwd or vim.fn.getcwd())
            if python and not (config.settings.python or {}).pythonPath then
                config.settings.python = vim.tbl_extend("force", config.settings.python or {}, { pythonPath = python })
            end
        end,
    })
    vim.api.nvim_create_user_command("LspTools", function()
        local bufnr = vim.api.nvim_get_current_buf()
        local ft = vim.bo[bufnr].filetype
        local lines = { "Language tools", "", "Current filetype: " .. ft, "" }
        for _, name in ipairs(servers) do
            local config = vim.lsp.config[name]
            local root = name == "tsc" and typescript.root(bufnr) or project_root(bufnr, config)
            local binary = ({ basedpyright = "basedpyright-langserver", lua_ls = "lua-language-server",
                cssls = "vscode-css-language-server" })[name] or name
            local path = (name == "cssls" and M.node_executable or M.executable)(binary, root)
            local locations = name == "cssls" and "node_modules/.bin or PATH" or ".venv/bin or PATH"
            local relevant = vim.tbl_contains(config.filetypes, ft) and " [this filetype]" or ""
            local attached = #vim.lsp.get_clients({ bufnr = bufnr, name = name }) > 0 and " [attached]" or ""
            lines[#lines + 1] = name .. relevant .. attached
            local description = name == "tsc" and typescript.describe(root)
                or path or "Missing: " .. binary .. " (" .. locations .. ")"
            lines[#lines + 1] = "  " .. description
            if (name == "tsc" and description:match("^Missing")) or (name ~= "tsc" and not path) then
                require("config.install_hints").append(lines, { binary })
            end
            if name == "basedpyright" and vim.bo[bufnr].filetype == "python"
                and not vim.fs.root(bufnr, config.root_markers) then
                lines[#lines + 1] = "  Workspace: single-file mode (no project root)"
                lines[#lines + 1] = "  Tool lookup: " .. root
            else
                lines[#lines + 1] = "  Project: " .. root
            end
        end
        vim.list_extend(lines, { "", "Missing tools are optional; install them using your preferred package manager.",
            "Python/shared tools: .venv/bin or PATH. TypeScript/CSS: node_modules/.bin or PATH.",
            "Press q to close." })
        vim.cmd("botright new")
        local buf = vim.api.nvim_get_current_buf()
        vim.bo[buf].buftype = "nofile"
        vim.bo[buf].bufhidden = "wipe"
        vim.bo[buf].swapfile = false
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        vim.bo[buf].modifiable = false
        vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, desc = "Close language-tool status" })
    end, { desc = "Show language-tool availability for the current project" })
    -- Recent nvim-lspconfig skips its legacy commands when native :lsp exists.
    if vim.fn.exists(":LspInfo") == 0 then
        vim.api.nvim_create_user_command("LspInfo", "checkhealth vim.lsp", {
            desc = "Show language-server health and configuration",
        })
    end
    vim.keymap.set("n", "<leader>th", function()
        local buf = vim.api.nvim_get_current_buf()
        local enabled = vim.lsp.inlay_hint.is_enabled({ bufnr = buf })
        if not enabled and #vim.lsp.get_clients({ bufnr = buf, method = "textDocument/inlayHint" }) == 0 then
            vim.api.nvim_echo({ { "No inlay hints available for this file.", "WarningMsg" } },
                false, { _truncate = true })
            return
        end
        vim.lsp.inlay_hint.enable(not enabled, { bufnr = buf })
    end, { desc = "Toggle inlay hints for this file" })
    vim.lsp.enable(servers)
end

return M
