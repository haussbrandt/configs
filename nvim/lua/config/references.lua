local M = {}

function M.setup()
    local method = "textDocument/documentHighlight"
    local pending = {}
    local function clear(bufnr)
        local state = pending[bufnr]
        if not state then return end
        state.sequence = state.sequence + 1
        if state.cancel then state.cancel(); state.cancel = nil end
        if vim.api.nvim_buf_is_valid(bufnr) then vim.lsp.util.buf_clear_references(bufnr) end
    end

    local group = vim.api.nvim_create_augroup("lsp-reference-highlight", { clear = true })
    vim.api.nvim_create_autocmd("CursorHold", {
        group = group,
        desc = "Highlight uses of the symbol under the cursor after pausing",
        callback = function(event)
            local buf, win = event.buf, vim.api.nvim_get_current_win()
            if vim.api.nvim_get_mode().mode ~= "n" then return end
            if #vim.lsp.get_clients({ bufnr = buf, method = method }) == 0 then return end
            clear(buf)
            local state = pending[buf] or { sequence = 0 }
            pending[buf] = state
            local sequence = state.sequence
            local cursor = vim.api.nvim_win_get_cursor(win)
            local tick = vim.api.nvim_buf_get_changedtick(buf)
            local _, cancel = vim.lsp.buf_request(buf, method, function(client)
                return vim.lsp.util.make_position_params(win, client.offset_encoding)
            end, function(err, result, ctx)
                -- Ignore late replies after moving, editing, changing buffers, or detaching.
                if err or state.sequence ~= sequence or not vim.api.nvim_buf_is_valid(buf) then return end
                if vim.api.nvim_get_current_win() ~= win or vim.api.nvim_get_current_buf() ~= buf then return end
                if vim.api.nvim_get_mode().mode ~= "n" or vim.api.nvim_buf_get_changedtick(buf) ~= tick then return end
                if not vim.deep_equal(vim.api.nvim_win_get_cursor(win), cursor) then return end
                vim.lsp.handlers[method](nil, result, ctx)
            end)
            state.cancel = cancel
        end,
    })
    vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "InsertEnter", "BufLeave",
        "TextChanged", "TextChangedI", "LspDetach" }, {
        group = group,
        desc = "Clear symbol highlights and cancel outdated requests",
        callback = function(event) clear(event.buf) end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group,
        callback = function(event) clear(event.buf); pending[event.buf] = nil end,
    })
end

return M
