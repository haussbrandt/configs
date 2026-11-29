local M = {}
local repositories, buffer_roots = {}, {}

local function redraw()
    vim.cmd.redrawstatus()
end

local function parse_git(output)
    local branch, counts = nil, { added = 0, modified = 0, deleted = 0, untracked = 0, conflicts = 0 }
    for line in output:gmatch("[^\n]+") do
        if line:sub(1, 3) == "## " then
            branch = line:sub(4):gsub("^No commits yet on ", ""):gsub("^Initial commit on ", "")
            branch = branch:match("^(.-)%.%.%.") or branch
            if branch:match("^HEAD ") then branch = "detached" end
        else
            local status = line:sub(1, 2)
            if status == "??" then counts.untracked = counts.untracked + 1
            elseif status:find("U", 1, true) or status == "AA" or status == "DD" then
                counts.conflicts = counts.conflicts + 1
            elseif status:find("D", 1, true) then counts.deleted = counts.deleted + 1
            elseif status:find("A", 1, true) then counts.added = counts.added + 1
            else counts.modified = counts.modified + 1 end
        end
    end
    if not branch then return "" end
    local parts = { "git:" .. branch }
    for _, item in ipairs({ { "+", "added" }, { "~", "modified" }, { "-", "deleted" },
        { "?", "untracked" }, { "!", "conflicts" } }) do
        if counts[item[2]] > 0 then
            if #parts == 1 then parts[#parts + 1] = "repo" end
            parts[#parts + 1] = item[1] .. counts[item[2]]
        end
    end
    return table.concat(parts, " ")
end

local function refresh_git(root, force)
    local entry = repositories[root] or { text = "", checked = 0 }
    repositories[root] = entry
    if entry.running then
        if force then entry.again = true end
        return
    end
    if not force and vim.uv.now() - entry.checked < 5000 then return end
    entry.running, entry.checked = true, vim.uv.now()
    local ok = pcall(vim.system, { "git", "--no-optional-locks", "-C", root, "status",
        "--porcelain=v1", "--branch", "--untracked-files=normal" }, { text = true, timeout = 4000 }, function(result)
        vim.schedule(function()
            entry.running, entry.checked = false, vim.uv.now()
            if result.code == 0 then entry.text = parse_git(result.stdout or "") end
            redraw()
            if entry.again then
                entry.again = false
                refresh_git(root, true)
            end
        end)
    end)
    if not ok then entry.running = false end
end

function M.refresh(bufnr, force)
    bufnr = bufnr or vim.api.nvim_get_current_buf()
    if not vim.api.nvim_buf_is_valid(bufnr) then return end
    local name = vim.api.nvim_buf_get_name(bufnr)
    local root = vim.bo[bufnr].buftype == "" and name ~= "" and vim.fs.root(name, ".git") or nil
    buffer_roots[bufnr] = root
    if root then refresh_git(root, force) end
end

local function highlights()
    local base = vim.api.nvim_get_hl(0, { name = "StatusLine", link = false })
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    for name, source in pairs({ Normal = "DiagnosticHint", Insert = "DiagnosticOk",
        Visual = "DiagnosticWarn", Replace = "DiagnosticError", Command = "Statement" }) do
        local color = vim.api.nvim_get_hl(0, { name = source, link = false })
        vim.api.nvim_set_hl(0, "ConfigMode" .. name, {
            fg = base.bg or normal.bg, bg = color.fg or base.fg or normal.fg, bold = true,
        })
    end
end

local function mode_label()
    local mode = vim.api.nvim_get_mode().mode
    if mode:sub(1, 2) == "no" then return "OP-PENDING", "Normal" end
    local labels = {
        n = { "NORMAL", "Normal" }, i = { "INSERT", "Insert" },
        v = { "VISUAL", "Visual" }, V = { "V-LINE", "Visual" },
        ["\22"] = { "V-BLOCK", "Visual" }, s = { "SELECT", "Visual" },
        S = { "S-LINE", "Visual" }, ["\19"] = { "S-BLOCK", "Visual" },
        R = { "REPLACE", "Replace" }, c = { "COMMAND", "Command" },
        t = { "TERMINAL", "Insert" },
    }
    return unpack(labels[mode] or labels[mode:sub(1, 1)] or { mode:upper(), "Normal" })
end

function M.render()
    local win = tonumber(vim.g.statusline_winid) or vim.api.nvim_get_current_win()
    if not vim.api.nvim_win_is_valid(win) then return "" end
    local buf = vim.api.nvim_win_get_buf(win)
    if win ~= vim.api.nvim_get_current_win() then return " %<%f %m%r%h%= %l:%c " end
    local label, color = mode_label()
    local parts = { "%#ConfigMode" .. color .. "# " .. label .. " %#StatusLine# %<%f %m%r%h " }
    local root = buffer_roots[buf]
    if root and vim.api.nvim_win_get_width(win) >= 80 then
        -- Git branch names are data, never status-line format expressions.
        parts[#parts + 1] = (repositories[root].text or ""):gsub("%%", "%%%%") .. " "
    end
    -- Gitsigns already tracks the buffer against the index, including unsaved edits.
    local file = vim.b[buf].gitsigns_status_dict
    if file then
        local changes = {}
        for _, item in ipairs({ { "+", "added" }, { "~", "changed" }, { "-", "removed" } }) do
            if (file[item[2]] or 0) > 0 then changes[#changes + 1] = item[1] .. file[item[2]] end
        end
        if #changes > 0 then parts[#parts + 1] = "file " .. table.concat(changes, " ") .. " " end
    end
    parts[#parts + 1] = "%="
    local counts = vim.diagnostic.count(buf)
    for _, item in ipairs({ { "E", "Error", vim.diagnostic.severity.ERROR },
        { "W", "Warn", vim.diagnostic.severity.WARN }, { "I", "Info", vim.diagnostic.severity.INFO },
        { "H", "Hint", vim.diagnostic.severity.HINT } }) do
        if (counts[item[3]] or 0) > 0 then
            parts[#parts + 1] = "%#Diagnostic" .. item[2] .. "# " .. item[1] .. counts[item[3]] .. "%#StatusLine#"
        end
    end
    parts[#parts + 1] = "  %l:%c "
    return table.concat(parts)
end

function M.setup()
    highlights()
    vim.opt.laststatus = 2
    vim.opt.showmode = false
    vim.opt.statusline = "%!v:lua.require'config.statusline'.render()"
    local group = vim.api.nvim_create_augroup("native-statusline", { clear = true })
    vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = highlights })
    vim.api.nvim_create_autocmd({ "ModeChanged", "DiagnosticChanged" }, { group = group, callback = redraw })
    vim.api.nvim_create_autocmd("User", { group = group, pattern = "GitSignsUpdate", callback = redraw })
    vim.api.nvim_create_autocmd({ "BufEnter", "BufFilePost" }, {
        group = group, callback = function(event) M.refresh(event.buf) end,
    })
    vim.api.nvim_create_autocmd("BufWritePost", {
        group = group, callback = function(event) M.refresh(event.buf, true) end,
    })
    vim.api.nvim_create_autocmd({ "FocusGained", "ShellCmdPost", "TermClose" }, {
        group = group, callback = function() M.refresh(nil, true) end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group, callback = function(event) buffer_roots[event.buf] = nil end,
    })
    M.refresh()
end

return M
