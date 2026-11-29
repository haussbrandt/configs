local M = {}

-- Display commands only; tools remain installed outside Neovim.
local function system_family()
    local ok, lines = pcall(vim.fn.readfile, "/etc/os-release")
    local ids = " "
    for _, line in ipairs(ok and lines or {}) do
        local key, value = line:match("^(ID[_A-Z]*)=(.*)$")
        if key == "ID" or key == "ID_LIKE" then ids = ids .. value:gsub('["\']', "") .. " " end
    end
    if ids:find(" arch ", 1, true) then return "arch" end
    if ids:find(" ubuntu ", 1, true) or ids:find(" debian ", 1, true) then return "ubuntu" end
    if ids:find(" fedora ", 1, true) then return "fedora" end
end

local family = system_family()
local prefixes = { arch = "sudo pacman -S --needed ", ubuntu = "sudo apt install ", fedora = "sudo dnf install " }
local packages = {
    git = { "git", "git", "git" }, rg = { "ripgrep", "ripgrep", "ripgrep" },
    cc = { "gcc", "build-essential", "gcc" }, make = { "make", "make", "make" },
    curl = { "curl", "curl", "curl" }, tar = { "tar", "tar", "tar" },
    nvim = { "neovim", "neovim", "neovim" },
    ["tree-sitter"] = { "tree-sitter-cli", "tree-sitter-cli", "tree-sitter-cli" },
    ["wl-copy"] = { "wl-clipboard", "wl-clipboard", "wl-clipboard" },
    xclip = { "xclip", "xclip", "xclip" },
    ["lua-language-server"] = { "lua-language-server" },
    clangd = { "clang", "clangd", "clang-tools-extra" },
    ["clang-format"] = { "clang", "clang-format", "clang-tools-extra" },
    gofmt = { "go", "golang-go", "golang" },
}
local commands = {
    ["basedpyright-langserver"] = "uv tool install basedpyright",
    ruff = "uv tool install ruff",
    tsc = "npm install -g typescript@7",
    ["vscode-css-language-server"] = "npm install -g vscode-langservers-extracted",
    prettier = "npm install -g prettier",
    stylua = "npm install -g @johnnymorganz/stylua-bin",
    gopls = "go install golang.org/x/tools/gopls@latest",
    goimports = "go install golang.org/x/tools/cmd/goimports@latest",
}

function M.for_tool(tool)
    local name = vim.fs.basename(tool):match("^[%w_.%-]+")
    local index = ({ arch = 1, ubuntu = 2, fedora = 3 })[family]
    local package = index and packages[name] and packages[name][index]
    local command = commands[name] or (package and prefixes[family] .. package)
    local lines = command and { command } or { "Install " .. tool .. " with your system/project package manager; keep it on PATH." }
    if name == "lua-language-server" and not command then
        local arch = ({ x86_64 = "x64", aarch64 = "arm64", arm64 = "arm64" })[vim.uv.os_uname().machine]
        if vim.fn.has("linux") == 1 and arch then
            local dir = '"$HOME/.local/opt/lua-language-server-3.19.2"'
            lines = {
                'mkdir -p ' .. dir .. ' "$HOME/.local/bin" && curl -fL '
                    .. 'https://github.com/LuaLS/lua-language-server/releases/download/3.19.2/lua-language-server-3.19.2-linux-'
                    .. arch .. '.tar.gz | tar -xz -C ' .. dir
                    .. ' && ln -sfn "$HOME/.local/opt/lua-language-server-3.19.2/bin/lua-language-server" "$HOME/.local/bin/lua-language-server"'
                    .. ' && export PATH="$HOME/.local/bin:$PATH"',
                "Requires curl and tar. Restart Neovim from this terminal; keep ~/.local/bin on PATH.",
            }
        else
            lines = { "Upstream binaries: https://github.com/LuaLS/lua-language-server/releases" }
        end
    elseif name == "nvim" then
        lines[#lines + 1] = "Needs >= 0.12; if distro is older: https://github.com/neovim/neovim/releases"
    elseif name == "tree-sitter" then
        lines[#lines + 1] = "Needs >= 0.26.1; if distro is older: https://github.com/tree-sitter/tree-sitter/releases"
    elseif name == "gopls" or name == "goimports" then
        lines[#lines + 1] = "Requires Go; keep GOBIN (normally ~/go/bin) on PATH."
    end
    return lines
end

function M.append(lines, tools)
    local seen = {}
    for _, tool in ipairs(tools) do
        for _, hint in ipairs(M.for_tool(tool)) do
            if not seen[hint] then lines[#lines + 1] = "  " .. hint; seen[hint] = true end
        end
    end
end

return M
