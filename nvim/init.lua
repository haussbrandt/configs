-- Setup: Neovim >= 0.12, tree-sitter CLI >= 0.26.1, and shared tools on PATH; plugins/parsers install automatically.
--[[
Arch:
sudo pacman -S --needed neovim git ripgrep gcc make curl tar tree-sitter-cli wl-clipboard xclip

Fedora (check the minimum versions above on older releases):
sudo dnf install neovim git ripgrep gcc make curl tar tree-sitter-cli wl-clipboard xclip

Ubuntu 26.10 or newer:
sudo apt install neovim git ripgrep build-essential curl tar tree-sitter-cli wl-clipboard xclip

Ubuntu 24.04 / 26.04 (ARM64):
sudo apt install git ripgrep build-essential curl tar wl-clipboard xclip
curl -fL https://github.com/neovim/neovim/releases/download/v0.12.6/nvim-linux-arm64.tar.gz | sudo tar -xz -C /opt
sudo ln -sfn /opt/nvim-linux-arm64/bin/nvim /usr/local/bin/nvim
curl -fLo /tmp/nvim-tree-sitter.gz https://github.com/tree-sitter/tree-sitter/releases/download/v0.26.13/tree-sitter-linux-arm64.gz
gzip -dc /tmp/nvim-tree-sitter.gz > /tmp/nvim-tree-sitter && sudo install -m 755 /tmp/nvim-tree-sitter /usr/local/bin/tree-sitter

Ubuntu 22.04 (ARM64; builds Tree-sitter CLI because release binaries need newer system libraries):
sudo apt install git ripgrep build-essential pkg-config libssl-dev curl tar wl-clipboard xclip
curl -fL https://github.com/neovim/neovim/releases/download/v0.12.6/nvim-linux-arm64.tar.gz | sudo tar -xz -C /opt
sudo ln -sfn /opt/nvim-linux-arm64/bin/nvim /usr/local/bin/nvim
curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain stable
. "$HOME/.cargo/env"
cargo +stable install --locked tree-sitter-cli --version 0.26.13

For x86_64: replace nvim-linux-arm64 with nvim-linux-x86_64 everywhere above,
and tree-sitter-linux-arm64 with tree-sitter-linux-x64.
Check installed versions:
nvim --version
tree-sitter --version

Language-tool installation hints appear in missing-tool popups and :LspTools.
]]

if not require("config.dependencies").setup() then return end

vim.g.mapleader = " "
vim.g.maplocalleader = " "

vim.opt.mouse = "a"

vim.opt.number = true
vim.opt.cursorline = true
vim.opt.breakindent = true
vim.opt.signcolumn = "yes"
vim.opt.undofile = true
vim.opt.confirm = true
vim.opt.clipboard = "unnamedplus"
vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.inccommand = "split"
vim.opt.splitright = true
vim.opt.splitbelow = true
vim.opt.tabstop = 4
vim.opt.shiftwidth = 4
vim.opt.updatetime = 250

vim.diagnostic.config({
    virtual_text = { spacing = 2 },
    severity_sort = true,
    underline = { severity = vim.diagnostic.severity.ERROR },
})

vim.keymap.set("n", "<Esc>", "<cmd>nohlsearch<CR>", { desc = "Clear search highlighting" })

vim.api.nvim_create_autocmd("TextYankPost", {
    group = vim.api.nvim_create_augroup("highlight-yank", { clear = true }),
    desc = "Briefly highlight yanked text",
    callback = function()
        vim.hl.on_yank()
    end,
})

-- Neovim manages these plugins and records their revisions in nvim-pack-lock.json.
require("config.fzf").setup()
vim.pack.add({
    "https://github.com/nvim-lua/plenary.nvim",
    "https://github.com/nvim-telescope/telescope.nvim",
    "https://github.com/nvim-telescope/telescope-fzf-native.nvim",
    "https://github.com/nvim-telescope/telescope-ui-select.nvim",
    "https://github.com/nvim-telescope/telescope-file-browser.nvim",
    "https://github.com/folke/which-key.nvim",
    "https://github.com/neovim/nvim-lspconfig",
    "https://github.com/folke/lazydev.nvim",
    "https://github.com/folke/tokyonight.nvim",
    "https://github.com/folke/todo-comments.nvim",
    "https://github.com/rafamadriz/friendly-snippets",
    { src = "https://github.com/saghen/blink.cmp", version = vim.version.range("1") },
    "https://github.com/stevearc/conform.nvim",
    "https://github.com/windwp/nvim-autopairs",
    "https://github.com/windwp/nvim-ts-autotag",
    "https://github.com/lewis6991/gitsigns.nvim",
    "https://github.com/NMAC427/guess-indent.nvim",
    "https://github.com/nvim-mini/mini.surround",
    { src = "https://github.com/nvim-treesitter/nvim-treesitter", version = "main" },
    { src = "https://github.com/nvim-treesitter/nvim-treesitter-textobjects", version = "main" },
})

vim.cmd.colorscheme("tokyonight-night")
require("todo-comments").setup({ signs = false })
require("config.updates").setup()
require("config.statusline").setup()

local lua_config_root = vim.uv.fs_realpath(vim.fn.stdpath("config")) or vim.fn.stdpath("config")
require("lazydev").setup({
    enabled = function(root)
        return (vim.uv.fs_realpath(root) or vim.fs.normalize(root)) == lua_config_root
    end,
    -- The config already has a dedicated Lua workspace; keep its root resolver.
    integrations = { lspconfig = false, cmp = false },
})
require("config.completion").setup()
require("config.lsp").setup()
require("config.references").setup()
require("config.formatting").setup()
require("config.treesitter").setup()
require("config.textobjects").setup()
require("gitsigns").setup({
    signs = {
        add = { text = "+" }, change = { text = "~" }, delete = { text = "_" },
        topdelete = { text = "‾" }, changedelete = { text = "~" },
    },
})
require("nvim-ts-autotag").setup({ aliases = { htmldjango = "html" } })
require("guess-indent").setup({ auto_cmd = false })
vim.api.nvim_create_autocmd("BufReadPost", {
    group = vim.api.nvim_create_augroup("detect-indentation", { clear = true }),
    desc = "Detect file indentation after filetype and EditorConfig settings",
    callback = function(event)
        vim.schedule(function()
            require("guess-indent").set_from_buffer(event.buf, true, true)
        end)
    end,
})
require("nvim-autopairs").setup({})
require("mini.surround").setup({
    n_lines = 100,
    mappings = {
        add = "", delete = "sd", replace = "sr", find = "sf", find_left = "sF",
        highlight = "sh", suffix_last = "", suffix_next = "",
    },
})
-- Wrap the Visual selection without adding padding inside the delimiters.
for key, delimiter in pairs({ ['"'] = '"', ["'"] = "'", ["("] = ")", ["["] = "]", ["{"] = "}" }) do
    vim.keymap.set("x", key, ":<C-u>lua MiniSurround.add('visual')<CR>" .. delimiter,
        { silent = true, desc = "Surround selection with " .. key .. delimiter })
end

require("which-key").setup({
    delay = 0,
    spec = {
        { "<leader>s", group = "Search" },
        { "<leader>f", group = "Files" },
        { "<leader>t", group = "Toggle" },
    },
})

require("telescope").setup({
    defaults = {
        file_ignore_patterns = { "^%.git$", "/%.git$", "^%.git/", "/%.git/" },
        vimgrep_arguments = {
            "rg", "--color=never", "--no-heading", "--with-filename",
            "--line-number", "--column", "--smart-case", "--hidden", "--glob=!.git",
        },
    },
    pickers = {
        find_files = { find_command = { "rg", "--files", "--hidden", "--glob=!.git" } },
        current_buffer_fuzzy_find = require("telescope.themes").get_dropdown({ previewer = false }),
    },
    extensions = {
        ["ui-select"] = require("telescope.themes").get_dropdown({}),
        file_browser = {
            hidden = true,
            respect_gitignore = true,
            prompt_title = "File browser | Alt-i: include ignored",
            attach_mappings = function(prompt_bufnr, map)
                local function toggle()
                    local picker = require("telescope.actions.state").get_current_picker(prompt_bufnr)
                    local finder = picker.finder
                    finder.no_ignore = not finder.no_ignore
                    finder.respect_gitignore = not finder.no_ignore
                    picker.prompt_title = "File browser | Alt-i: "
                        .. (finder.no_ignore and "exclude ignored" or "include ignored")
                    if picker.prompt_border then picker.prompt_border:change_title(picker.prompt_title) end
                    picker:refresh(finder, { reset_prompt = false, multi = picker._multi })
                end
                map("i", "<M-i>", toggle, { desc = "Toggle ignored files" })
                map("n", "<M-i>", toggle, { desc = "Toggle ignored files" })
                return true
            end,
        },
    },
})
require("telescope").load_extension("ui-select")
require("telescope").load_extension("file_browser")
require("config.fzf").load()

vim.keymap.set("n", "<leader>fb", function()
    require("telescope").extensions.file_browser.file_browser()
end, { desc = "Browse files" })

local builtin = require("telescope.builtin")
vim.keymap.set("n", "grr", builtin.lsp_references, { desc = "Find references" })
vim.keymap.set("n", "grd", builtin.lsp_definitions, { desc = "Go to definition" })
vim.keymap.set("n", "grD", vim.lsp.buf.declaration, { desc = "Go to declaration" })
local actions = require("telescope.actions")
local action_state = require("telescope.actions.state")

-- Each search starts with ignore rules enabled. Alt-i preserves the query
-- and directory while reopening it with the opposite filtering mode.
local function project_search(kind, title, options)
    local include_ignored = false
    local base = vim.tbl_extend("force", { cwd = vim.fn.getcwd() }, options or {})
    if kind == "grep_string" then
        base.search = vim.fn.expand("<cword>")
    end
    local function open(query)
        local opts = vim.deepcopy(base)
        opts.default_text = query
        opts.no_ignore = include_ignored
        opts.additional_args = include_ignored and { "--no-ignore" } or {}
        opts.prompt_title = title .. (include_ignored
            and " | Alt-i: exclude ignored"
            or " | Alt-i: include ignored")
        opts.attach_mappings = function(prompt_bufnr, map)
            local function toggle()
                local query_text = action_state.get_current_line()
                actions.close(prompt_bufnr)
                include_ignored = not include_ignored
                vim.schedule(function() open(query_text) end)
            end
            map("i", "<M-i>", toggle, { desc = "Toggle ignored files" })
            map("n", "<M-i>", toggle, { desc = "Toggle ignored files" })
            return true
        end
        builtin[kind](opts)
    end
    open()
end

vim.keymap.set("n", "<leader><leader>", builtin.buffers, { desc = "Find open buffers" })
vim.keymap.set("n", "<leader>sf", function()
    project_search("find_files", "Files")
end, { desc = "Search files" })
vim.keymap.set("n", "<leader>sn", function()
    project_search("find_files", "Neovim config", { cwd = vim.fn.stdpath("config") })
end, { desc = "Search Neovim config files" })
vim.keymap.set("n", "<leader>sg", function()
    project_search("live_grep", "Project text")
end, { desc = "Search project text" })
vim.keymap.set("n", "<leader>sh", builtin.help_tags, { desc = "Search help" })
vim.keymap.set("n", "<leader>sk", builtin.keymaps, { desc = "Search keymaps" })
vim.keymap.set("n", "<leader>ss", builtin.builtin, { desc = "Browse search tools" })
vim.keymap.set("n", "<leader>sw", function()
    project_search("grep_string", "Word under cursor")
end, { desc = "Search word under cursor" })
vim.keymap.set("n", "<leader>sd", builtin.diagnostics, { desc = "Search diagnostics" })
vim.keymap.set("n", "<leader>sr", builtin.resume, { desc = "Resume last search" })
vim.keymap.set("n", "<leader>s.", builtin.oldfiles, { desc = "Search recent files" })
vim.keymap.set("n", "<leader>s/", function()
    builtin.live_grep({ grep_open_files = true, prompt_title = "Search open files" })
end, { desc = "Search text in open files" })
vim.keymap.set("n", "<leader>/", builtin.current_buffer_fuzzy_find, { desc = "Search lines in current buffer" })
