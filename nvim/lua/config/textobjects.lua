local M = {}

function M.setup()
    require("nvim-treesitter-textobjects").setup({
        select = { lookahead = true },
    })

    local function map_buffer(bufnr)
        local objects = {
            af = "@function.outer", ["if"] = "@function.inner",
            ac = "@class.outer", ic = "@class.inner",
        }
        for keys, capture in pairs(objects) do
            -- Buffer mappings take precedence over filetype-provided text objects.
            vim.keymap.set({ "x", "o" }, keys, function()
                require("nvim-treesitter-textobjects.select").select_textobject(capture, "textobjects")
            end, { buffer = bufnr, desc = "Select " .. capture })
        end
    end

    vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("syntax-textobjects", { clear = true }),
        callback = function(event) map_buffer(event.buf) end,
    })
    map_buffer(vim.api.nvim_get_current_buf())
end

return M
