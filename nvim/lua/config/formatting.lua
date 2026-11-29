local M = {}

function M.setup()
    local formatters = {}
    local commands = {
        ruff_organize_imports = "ruff",
        ruff_format = "ruff",
        goimports = "goimports",
        gofmt = "gofmt",
        stylua = "stylua",
        ["clang-format"] = "clang-format",
    }
    for name, executable in pairs(commands) do
        formatters[name] = {
            command = function(_, ctx)
                -- Share the language servers' project .venv -> PATH lookup.
                return require("config.lsp").executable(executable, ctx.dirname) or executable
            end,
        }
    end

    local conform = require("conform")
    local notices = {}
    local function check_missing(bufnr)
        if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" or not vim.bo[bufnr].modifiable then return end
        local configured = conform.formatters_by_ft[vim.bo[bufnr].filetype]
        if not configured then return end
        -- A usable alternative (e.g. gofmt without goimports) needs no warning.
        if configured.stop_after_first and #conform.list_formatters_to_run(bufnr) > 0 then return end
        local root = vim.fs.root(bufnr, { ".git", "pyproject.toml", "go.work", "go.mod", "package.json", ".luarc.json" })
            or vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr)) or vim.fn.getcwd()
        for _, name in ipairs(configured) do
            local info = conform.get_formatter_info(name, bufnr)
            local command = info.command
            if not info.available and command and vim.fn.executable(command) == 0 then
                -- Ruff's sorting and formatting stages share one executable.
                local key = root .. ":" .. command
                if not notices[key] then
                    notices[key] = true
                    require("config.tool_notices").show("Formatters (:ConformInfo):", vim.fs.basename(command))
                end
            end
        end
    end
    conform.setup({
        formatters = formatters,
        formatters_by_ft = {
            python = { "ruff_organize_imports", "ruff_format" },
            go = { "goimports", "gofmt", stop_after_first = true },
            lua = { "stylua" },
            c = { "clang-format" },
            cpp = { "clang-format" },
            -- Conform's Prettier definition prefers project node_modules, then PATH.
            javascript = { "prettier" },
            html = { "prettier" },
            htmldjango = { "prettier" },
            css = { "prettier" },
        },
        default_format_opts = { lsp_format = "never" },
        notify_no_formatters = false,
        format_on_save = function(bufnr)
            check_missing(bufnr)
            if vim.bo[bufnr].buftype ~= "" or not vim.bo[bufnr].modifiable then return end
            if #conform.list_formatters_to_run(bufnr) == 0 then return end
            -- Format before writing so the file on disk matches the buffer.
            return { timeout_ms = 1000, lsp_format = "never" }
        end,
    })

    vim.api.nvim_create_autocmd({ "FileType", "BufEnter" }, {
        group = vim.api.nvim_create_augroup("missing-formatters", { clear = true }),
        callback = function(args) vim.schedule(function() check_missing(args.buf) end) end,
    })
    vim.schedule(function() check_missing(vim.api.nvim_get_current_buf()) end)

    vim.keymap.set({ "n", "x" }, "<leader>ff", function()
        check_missing(vim.api.nvim_get_current_buf())
        if #conform.list_formatters_to_run(0) == 0 then
            vim.cmd.ConformInfo()
            return
        end
        -- Conform takes the current Visual selection as a range automatically.
        conform.format({ async = true, lsp_format = "never" })
    end, { desc = "Format buffer or selection" })
end

return M
