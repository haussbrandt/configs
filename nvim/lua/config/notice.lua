local M = {}

-- Appear without taking focus, but allow mouse/keyboard selection and normal yanks.
function M.show(lines, opts)
    opts = opts or {}
    local width = math.max(1, math.min(opts.width or 74, vim.o.columns - 4))
    local height = 0
    for _, line in ipairs(lines) do
        height = height + math.max(1, math.ceil(vim.fn.strdisplaywidth(line) / width))
    end
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    local win = vim.api.nvim_open_win(buf, false, {
        relative = "editor", row = 1, col = math.max(0, vim.o.columns - width - 2),
        width = width, height = math.min(height, math.max(1, vim.o.lines - 4)),
        style = "minimal", border = "rounded", focusable = true,
        footer = " Click or Ctrl-W w · select/yank · q: close ", footer_pos = "center",
    })
    vim.wo[win].wrap = true
    local function close()
        if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
    end
    for _, key in ipairs({ "q", "<Esc>" }) do
        vim.keymap.set("n", key, close, { buffer = buf, silent = true, desc = "Close notification" })
    end
    local timeout = opts.timeout or 5000
    local deadline = vim.uv.now() + timeout
    vim.api.nvim_create_autocmd({ "WinEnter", "WinLeave" }, {
        buffer = buf,
        callback = function() deadline = vim.uv.now() + timeout end,
    })
    local function expire()
        if not vim.api.nvim_win_is_valid(win) then return end
        if vim.api.nvim_get_current_win() == win then deadline = vim.uv.now() + timeout end
        local remaining = deadline - vim.uv.now()
        if remaining <= 0 then close() else vim.defer_fn(expire, math.min(1000, remaining)) end
    end
    vim.defer_fn(expire, math.min(1000, timeout))
    return win, buf
end

return M
