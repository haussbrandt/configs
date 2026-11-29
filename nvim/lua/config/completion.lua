local M = {}

local hints_queued = false
local watched_buffers = {}
local function queue_hints()
    if hints_queued then return end
    hints_queued = true
    vim.schedule(function()
        hints_queued = false
        local windows = vim.api.nvim_list_wins()
        local documentation_open = false
        for _, win in ipairs(windows) do
            if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "blink-cmp-documentation" then
                documentation_open = true
                break
            end
        end
        for _, win in ipairs(windows) do
            local buf = vim.api.nvim_win_get_buf(win)
            local ft = vim.bo[buf].filetype
            local hint, highlight
            if ft == "blink-cmp-menu" then
                hint, highlight = " Alt-/: docs ", "BlinkCmpMenuBorder"
            elseif ft == "blink-cmp-documentation" or ft == "blink-cmp-signature" then
                local signature = ft == "blink-cmp-signature"
                if signature then vim.wo[win].linebreak = true end
                local overflowing = vim.api.nvim_win_text_height(win, {}).all > vim.api.nvim_win_get_height(win)
                hint = overflowing and not (signature and documentation_open) and " Alt-k: up · Alt-j: down " or ""
                highlight = signature and "BlinkCmpSignatureHelpBorder" or "BlinkCmpDocBorder"
                -- LSP replies can replace text without opening or resizing the popup.
                if not watched_buffers[buf] then
                    watched_buffers[buf] = true
                    vim.api.nvim_buf_attach(buf, false, {
                        on_lines = queue_hints,
                        on_detach = function() watched_buffers[buf] = nil end,
                    })
                end
            end
            if hint then
                local config = vim.api.nvim_win_get_config(win)
                local footer = {}
                for _, chunk in ipairs(config.footer or {}) do footer[#footer + 1] = chunk[1] end
                if table.concat(footer) ~= hint then
                    vim.api.nvim_win_set_config(win, {
                        footer = hint == "" and "" or { { hint, highlight } }, footer_pos = "center",
                    })
                end
            end
        end
    end)
end

function M.setup()
    require("blink.cmp").setup({
        keymap = {
            preset = "none",
            ["<Tab>"] = { "select_and_accept", "snippet_forward", "fallback" },
            ["<S-Tab>"] = { "snippet_backward", "fallback" },
            ["<Down>"] = { "select_next", "fallback" },
            ["<Up>"] = { "select_prev", "fallback" },
            ["<C-e>"] = { "cancel", "fallback" },
            ["<M-/>"] = { "show", "show_documentation", "hide_documentation" },
            ["<M-k>"] = { "scroll_documentation_up", "scroll_signature_up", "fallback" },
            ["<M-j>"] = { "scroll_documentation_down", "scroll_signature_down", "fallback" },
        },
        sources = {
            default = { "lazydev", "lsp", "path", "snippets" },
            providers = {
                lsp = { fallbacks = {} },
                lazydev = { name = "LazyDev", module = "lazydev.integrations.blink", score_offset = 100 },
                path = { fallbacks = {}, opts = { show_hidden_files_by_default = true } },
            },
        },
        snippets = { preset = "default" }, -- Uses Neovim's native vim.snippet.
        fuzzy = { implementation = "lua" },
        completion = {
            trigger = { show_on_blocked_trigger_characters = { " ", "\n", "\t", "(", "," } },
            list = { selection = { preselect = false, auto_insert = false } },
            accept = { auto_brackets = { enabled = false } },
            menu = {
                min_width = 22,
                max_height = 10,
                border = "rounded",
                draw = {
                    columns = { { "kind_icon" }, { "label" }, { "label_description" } },
                    components = {
                        label = { width = { fill = true, max = 36 } },
                        label_description = { width = { max = 18 } },
                    },
                },
            },
            documentation = {
                auto_show = true,
                auto_show_delay_ms = 200,
                window = { border = "rounded", min_width = 30 },
                draw = function(opts)
                    opts.default_implementation()
                    queue_hints()
                end,
            },
        },
        signature = {
            enabled = true,
            window = { min_width = 30, max_width = 100, max_height = 16, border = "rounded", show_documentation = true },
        },
        cmdline = { enabled = false },
        term = { enabled = false },
    })
    -- Blink otherwise renders every overload before the documentation. Filter
    -- only its display input; retain the full reply for LSP retrigger requests.
    local signature_window = require("blink.cmp.signature.window")
    local open_signature = signature_window.open_with_signature_help
    signature_window.open_with_signature_help = function(context, help)
        local active = help and help.signatures[(help.activeSignature or 0) + 1]
        if active then
            help = vim.tbl_extend("force", help, { signatures = { active }, activeSignature = 0 })
        end
        return open_signature(context, help)
    end
    -- Native border footers add reminders without changing completion contents.
    -- Also retain word-boundary wrapping on newly opened signature windows.
    local group = vim.api.nvim_create_augroup("completion-popup-hints", { clear = true })
    vim.api.nvim_create_autocmd({ "WinNew", "WinClosed", "WinScrolled", "WinResized" }, {
        group = group, callback = queue_hints,
    })
    vim.api.nvim_create_autocmd("User", {
        group = group, pattern = { "BlinkCmpMenuOpen", "BlinkCmpMenuPositionUpdate" }, callback = queue_hints,
    })
    vim.lsp.config("*", { capabilities = require("blink.cmp").get_lsp_capabilities() })
end

return M
