local M = {}
local pending = {}
local queued = false

-- Group filetype-specific warnings without taking focus or creating a hit-enter prompt.
function M.show(section, tool)
    pending[section] = pending[section] or {}
    pending[section][tool] = true
    if queued then return end
    queued = true
    vim.defer_fn(function()
        queued = false
        local lines = { "Missing tools:" }
        for _, name in ipairs(vim.fn.sort(vim.tbl_keys(pending))) do
            lines[#lines + 1] = name
            for _, item in ipairs(vim.fn.sort(vim.tbl_keys(pending[name]))) do
                lines[#lines + 1] = "  " .. item
                require("config.install_hints").append(lines, { item })
            end
        end
        pending = {}
        require("config.notice").show(lines)
    end, 100)
end

return M
