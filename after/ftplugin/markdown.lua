local format = require "markdown_format"

vim.bo.formatexpr = "v:lua.require'markdown_format'.formatexpr()"

local function gw_line() return format.gw() .. "_" end
vim.keymap.set({ "n", "x" }, "gw", format.gw, { buffer = true, expr = true, desc = "Format and keep cursor" })
vim.keymap.set("n", "gww", gw_line, { buffer = true, expr = true, desc = "Format line and keep cursor" })
vim.keymap.set("n", "gwgw", gw_line, { buffer = true, expr = true, desc = "Format line and keep cursor" })
