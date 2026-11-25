-- `formatexpr` for markdown that wraps list items with a hanging indent.
--
-- The built-in formatter does not do this reliably:
-- - The runtime ftplugin makes bullets `comments` leaders, but numbered items
--   use `formatlistpat`. When the list types mix, the hanging indent drops.
-- - After one `>` quote, the number indent stays off for the rest of the range.
-- - The number indent counts inline virtual text, for example markview list
--   markers.
-- This module wraps list items. All other text goes to the built-in formatter.
-- `gw` ignores 'formatexpr', so `M.gw` replaces it.
local M = {}

local function is_fence(line) return line:match "^%s*```" ~= nil or line:match "^%s*~~~" ~= nil end

--- The list marker and the whitespace after it, if the line starts a list item.
---@param line string
---@return string?
local function list_prefix(line)
  local stop = vim.fn.matchend(line, vim.bo.formatlistpat)
  if stop > 0 and line:sub(stop + 1):match "%S" then return line:sub(1, stop) end
end

local function ends_list_paragraph(line)
  return line:match "^%s*$" or line:match "^%s*[#>|]" or is_fence(line) or list_prefix(line)
end

-- Same rule as the built-in formatter: 'textwidth', then 'wrapmargin', then 79.
local function textwidth()
  local width = vim.bo.textwidth
  if width == 0 and vim.bo.wrapmargin > 0 then
    local info = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]
    width = info.width - info.textoff - vim.bo.wrapmargin
  end
  return width > 0 and width or 79
end

---@param prefix string
---@param text string
---@param width integer
---@return string[]
local function wrap(prefix, text, width)
  local indent = (" "):rep(vim.fn.strdisplaywidth(prefix))
  local lines, line = {}, nil
  for word in text:gmatch "%S+" do
    if not line then
      line = prefix .. word
    elseif vim.fn.strdisplaywidth(line .. " " .. word) > width then
      table.insert(lines, line)
      line = indent .. word
    else
      line = line .. " " .. word
    end
  end
  table.insert(lines, line)
  return lines
end

local function format_builtin(first, last)
  local formatexpr = vim.bo.formatexpr
  vim.bo.formatexpr = ""
  vim.api.nvim_win_set_cursor(0, { first, 0 })
  pcall(vim.cmd, ("silent keepjumps normal! %dgqq"):format(last - first + 1))
  vim.bo.formatexpr = formatexpr
end

--- Format lines `first` to `last` and return the new last line of the range.
---@param first integer
---@param last integer
---@return integer
local function format_lines(first, last)
  local lines = vim.api.nvim_buf_get_lines(0, 0, last, true)

  local in_code = false
  for lnum = 1, first - 1 do
    if is_fence(lines[lnum]) then in_code = not in_code end
  end

  local blocks = {}
  local lnum = first
  while lnum <= last do
    local line = lines[lnum]
    local prefix = not in_code and list_prefix(line)
    local stop = lnum
    if in_code or is_fence(line) then
      if is_fence(line) then in_code = not in_code end
    elseif prefix then
      while stop < last and not ends_list_paragraph(lines[stop + 1]) do
        stop = stop + 1
      end
      table.insert(blocks, { first = lnum, last = stop, prefix = prefix })
    else
      while stop < last and not is_fence(lines[stop + 1]) and not list_prefix(lines[stop + 1]) do
        stop = stop + 1
      end
      table.insert(blocks, { first = lnum, last = stop })
    end
    lnum = stop + 1
  end

  local width = textwidth()
  local line_count = vim.api.nvim_buf_line_count(0)
  -- Bottom to top, so that the line numbers of the blocks above stay valid.
  for i = #blocks, 1, -1 do
    local block = blocks[i]
    if block.prefix then
      local old = vim.list_slice(lines, block.first, block.last)
      old[1] = old[1]:sub(#block.prefix + 1)
      local new = wrap(block.prefix, table.concat(old, " "), width)
      if not vim.deep_equal(new, vim.list_slice(lines, block.first, block.last)) then
        vim.api.nvim_buf_set_lines(0, block.first - 1, block.last, true, new)
      end
    else
      format_builtin(block.first, block.last)
    end
  end
  return last + vim.api.nvim_buf_line_count(0) - line_count
end

function M.formatexpr()
  -- Auto-wrap while typing: the built-in formatter handles one line correctly.
  if vim.fn.mode():match "^[iR]" then return 1 end

  local last = format_lines(vim.v.lnum, vim.v.lnum + vim.v.count - 1)
  -- Like `gq`: put the cursor on the last formatted line.
  vim.api.nvim_win_set_cursor(0, { last, 0 })
  vim.cmd "normal! ^"
  return 0
end

local gw_cursor

--- Expression mapping for `gw`: format with `M.formatexpr` rules and keep the cursor.
---@return string
function M.gw()
  gw_cursor = vim.api.nvim_win_get_cursor(0)
  vim.o.operatorfunc = "v:lua.require'markdown_format'.gw_operator"
  return "g@"
end

function M.gw_operator()
  -- On `.` repeat, `M.gw` does not run, so the cursor is at the range start.
  local row, col = unpack(gw_cursor or vim.api.nvim_win_get_cursor(0))
  gw_cursor = nil
  local first = vim.api.nvim_buf_get_mark(0, "[")[1]
  local last = vim.api.nvim_buf_get_mark(0, "]")[1]
  local line_count = vim.api.nvim_buf_line_count(0)

  -- Formatting only changes whitespace, so the count of non-blank bytes
  -- before the cursor identifies the same character after formatting.
  local nonblank
  if row >= first and row <= last then
    local before = vim.api.nvim_buf_get_lines(0, first - 1, row, true)
    before[#before] = before[#before]:sub(1, col)
    nonblank = select(2, table.concat(before):gsub("%S", ""))
  end

  local new_last = format_lines(first, last)

  if nonblank then
    for lnum, line in ipairs(vim.api.nvim_buf_get_lines(0, first - 1, new_last, true)) do
      for pos in line:gmatch "()%S" do
        if nonblank == 0 then
          vim.api.nvim_win_set_cursor(0, { first + lnum - 1, pos - 1 })
          return
        end
        nonblank = nonblank - 1
      end
    end
    vim.api.nvim_win_set_cursor(0, { new_last, 0 })
    vim.cmd "normal! $"
  elseif row > last then
    vim.api.nvim_win_set_cursor(0, { row + vim.api.nvim_buf_line_count(0) - line_count, col })
  else
    vim.api.nvim_win_set_cursor(0, { row, col })
  end
end

return M
