local M = {}

-- Inspect shared prerequisites; language tools remain project/filetype-specific.
function M.check(callback)
    local missing, names = {}, {}
    local function add(name, description)
        missing[#missing + 1], names[#names + 1] = description, name
    end
    if vim.fn.has("nvim-0.12") == 0 then add("nvim", "Neovim >= 0.12") end
    local tools = {
        { "git", "git (plugin downloads)" }, { "rg", "ripgrep (file/text search)" },
        { "cc", "C compiler: gcc / build-essential (parser builds)" },
        { "make", "make (native Telescope matcher build)" },
        { "curl", "curl (parser downloads)" }, { "tar", "tar (parser archives)" },
        { "tree-sitter", "tree-sitter-cli >= 0.26.1 (parser builds)" },
    }
    for _, tool in ipairs(tools) do
        if vim.fn.executable(tool[1]) == 0 then add(tool[1], tool[2]) end
    end
    -- No desktop clipboard package is needed for terminal-native/SSH providers.
    if not vim.g.clipboard then
        if vim.env.WAYLAND_DISPLAY and vim.env.WAYLAND_DISPLAY ~= "" then
            if vim.fn.executable("wl-copy") == 0 or vim.fn.executable("wl-paste") == 0 then
                add("wl-copy", "wl-clipboard (Wayland shared clipboard)")
            end
        elseif vim.env.DISPLAY and vim.env.DISPLAY ~= "" then
            if vim.fn.executable("xclip") == 0 and vim.fn.executable("xsel") == 0 then
                add("xclip", "xclip or xsel (X11 shared clipboard)")
            end
        end
    end
    if vim.fn.executable("tree-sitter") == 0 then callback(missing, names); return end
    -- Check asynchronously: a slow/broken executable must not delay file opening.
    vim.system({ "tree-sitter", "--version" }, { text = true, timeout = 2000 }, function(result)
        vim.schedule(function()
            local version = vim.version.parse(result.stdout or "")
            if result.code ~= 0 or not version or vim.version.lt(version, { 0, 26, 1 }) then
                add("tree-sitter", "Upgrade tree-sitter-cli to >= 0.26.1 (use upstream if distro is older)")
            end
            callback(missing, names)
        end)
    end)
end

local function show(missing, names)
    local lines = { #missing == 0 and "Shared Neovim prerequisites are available." or "Missing Neovim prerequisites:" }
    for _, tool in ipairs(missing) do lines[#lines + 1] = "  " .. tool end
    if #missing > 0 then
        lines[#lines + 1] = ""
        require("config.install_hints").append(lines, names)
    end
    vim.list_extend(lines, { "", "Run :ConfigCheck to show this again." })
    require("config.notice").show(lines, { width = 78, timeout = 12000 })
end

function M.setup()
    vim.api.nvim_create_user_command("ConfigCheck", function() M.check(show) end,
        { desc = "Show missing shared Neovim prerequisites" })
    vim.api.nvim_create_autocmd("VimEnter", {
        group = vim.api.nvim_create_augroup("config-prerequisites", { clear = true }),
        once = true,
        callback = function()
            M.check(function(missing, names) if #missing > 0 then show(missing, names) end end)
        end,
    })
    -- Avoid cascading plugin-manager errors on a fresh, incomplete machine.
    return vim.fn.has("nvim-0.12") == 1 and vim.fn.executable("git") == 1
end

return M
