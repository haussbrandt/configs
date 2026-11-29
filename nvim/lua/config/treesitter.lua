local M = {}

local function notice(lines)
    vim.schedule(function()
        require("config.notice").show(lines, { width = 68, timeout = 6000 })
    end)
end

function M.setup()
    local manager = require("nvim-treesitter")
    manager.setup()
    vim.treesitter.language.register("bash", { "sh", "bash" })
    local attempted, installing = {}, {}
    local warned_tools = false

    local function start(bufnr)
        if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
            pcall(vim.treesitter.start, bufnr)
            if vim.bo[bufnr].buftype == "" then
                local ok, parser = pcall(vim.treesitter.get_parser, bufnr)
                if ok and parser then
                    local found, query = pcall(vim.treesitter.query.get, parser:lang(), "indents")
                    -- Keep the native filetype indentation until a parser and
                    -- indentation rules are available, including first-time installs.
                    if found and query and #query.captures > 0 then
                        vim.bo[bufnr].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
                    end
                end
            end
        end
    end

    local function tools_available()
        local missing = {}
        for _, tool in ipairs({ "tree-sitter", "cc", "curl", "tar" }) do
            if vim.fn.executable(tool) == 0 then missing[#missing + 1] = tool end
        end
        if #missing == 0 then return true end
        if not warned_tools then
            warned_tools = true
            local lines = { "Automatic parser installation needs:", table.concat(missing, ", "), "" }
            require("config.install_hints").append(lines, missing)
            lines[#lines + 1] = "Then restart Neovim."
            notice(lines)
        end
        return false
    end

    function M.update()
        if not tools_available() then return end
        manager.update(nil, { summary = true }):await(function(err, success)
            vim.schedule(function()
                if err or not success then
                    notice({ "Parser update failed. Use :TSLog for details; :TSUpdate to retry." })
                else
                    vim.o.runtimepath = vim.o.runtimepath
                end
            end)
        end)
    end

    local function ensure(lang)
        if not lang or attempted[lang] then return end
        local parser = require("nvim-treesitter.parsers")[lang]
        if not parser or parser.tier == 4 then return end
        attempted[lang] = true
        local ok, loaded = pcall(vim.treesitter.language.add, lang)
        if ok and loaded then
            -- Existing parsers may still need companions such as markdown_inline.
            for _, dependency in ipairs(parser.requires or {}) do ensure(dependency) end
            return
        end
        if vim.list_contains(manager.get_installed(), lang) and not parser.install_info then return end
        if not tools_available() then return end
        -- The installer includes this language's dependencies in the same task.
        installing[lang] = manager.install({ lang })
        installing[lang]:await(function(err, success)
            vim.schedule(function()
                installing[lang] = nil
                if err or not success then
                    notice({ "Parser installation failed: " .. lang,
                        "Use :TSLog for details; :TSInstall " .. lang .. " to retry." })
                    return
                end
                -- Refresh cached runtime directories after a first installation.
                vim.o.runtimepath = vim.o.runtimepath
                -- Attach to every waiting buffer, including one opened meanwhile.
                for _, buf in ipairs(vim.api.nvim_list_bufs()) do start(buf) end
            end)
        end)
    end

    local function opened(bufnr)
        if vim.bo[bufnr].buftype ~= "" and vim.bo[bufnr].buftype ~= "help" then return end
        start(bufnr)
        ensure(vim.treesitter.language.get_lang(vim.bo[bufnr].filetype))
    end

    vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("treesitter-highlight", { clear = true }),
        desc = "Enable highlighting and install a supported parser on first use",
        callback = function(event) opened(event.buf) end,
    })
    opened(vim.api.nvim_get_current_buf())
end

return M
