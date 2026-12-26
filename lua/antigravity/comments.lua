local config = require("antigravity.config")

local M = {}

M.ns = vim.api.nvim_create_namespace("AntigravityPlanComments")

function M.format_range_label(start_line, end_line)
  if start_line == end_line then
    return string.format("L%d", start_line)
  end
  return string.format("L%d-L%d", start_line, end_line)
end

function M.format_summary(item)
  local label = M.format_range_label(item.start_line, item.end_line)
  local first_line = vim.split(item.text, "\n", { plain = true })[1] or ""
  if #first_line > 50 then
    first_line = first_line:sub(1, 50) .. "…"
  end
  return string.format("[%s] %s", label, first_line)
end

function M.get(buf)
  local list = vim.b[buf].agy_plan_comments
  if type(list) ~= "table" then
    list = {}
    vim.b[buf].agy_plan_comments = list
  end
  return list
end

function M.render(buf, comments)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  local line_count = vim.api.nvim_buf_line_count(buf)
  for _, item in ipairs(comments) do
    local line = math.min(math.max(item.end_line, 1), line_count) - 1
    local range_label = M.format_range_label(item.start_line, item.end_line)
    local prefix = string.format("  %s [%s] ", config.values.comment_icon, range_label)
    local indent = string.rep(" ", vim.fn.strdisplaywidth(prefix))
    local text_lines = vim.split(item.text, "\n", { plain = true })
    local virt_lines = {}
    for i, tline in ipairs(text_lines) do
      local display = (i == 1 and prefix or indent) .. tline
      table.insert(virt_lines, { { display, "DiagnosticInfo" } })
    end
    vim.api.nvim_buf_set_extmark(buf, M.ns, line, 0, {
      virt_lines = virt_lines,
    })
  end
end

function M.set(buf, list)
  vim.b[buf].agy_plan_comments = list
  M.render(buf, list)
end

function M.on_line(buf, line)
  local matches = {}
  for idx, item in ipairs(M.get(buf)) do
    if item.start_line <= line and line <= item.end_line then
      table.insert(matches, { idx = idx, item = item })
    end
  end
  return matches
end

function M.open_float(opts)
  local parent_win = vim.api.nvim_get_current_win()
  local parent_w = vim.api.nvim_win_get_width(parent_win)
  local width = math.max(36, math.min(72, parent_w - 4))
  local height = 6

  local space_below = vim.o.lines - vim.o.cmdheight - vim.fn.screenrow()
  local anchor, row
  if space_below >= height + 3 then
    anchor, row = "NW", 1
  else
    anchor, row = "SW", 0
  end

  local cur_col = vim.fn.wincol() - 1
  local overflow = cur_col + width + 2 - parent_w
  local col = overflow > 0 and -math.min(cur_col, overflow) or 0

  local cbuf = vim.api.nvim_create_buf(false, true)
  vim.bo[cbuf].buftype = "acwrite"
  vim.bo[cbuf].bufhidden = "wipe"
  vim.bo[cbuf].swapfile = false
  vim.bo[cbuf].filetype = "markdown"
  pcall(vim.api.nvim_buf_set_name, cbuf, string.format("antigravity-comment://%s-%d", opts.label, cbuf))

  local initial = opts.initial_text or ""
  if initial ~= "" then
    vim.api.nvim_buf_set_lines(cbuf, 0, -1, false, vim.split(initial, "\n", { plain = true }))
  end
  vim.bo[cbuf].modified = false

  local cwin = vim.api.nvim_open_win(cbuf, true, {
    relative = "cursor",
    anchor = anchor,
    row = row,
    col = col,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = string.format(" %s Comment (%s) ", config.values.comment_icon, opts.label),
    title_pos = "left",
    footer = " <C-s>/:w 保存 · q/Esc 取消 ",
    footer_pos = "right",
    zindex = 60,
  })

  vim.wo[cwin].wrap = true
  vim.wo[cwin].linebreak = true
  vim.wo[cwin].breakindent = true
  vim.wo[cwin].cursorline = false

  local closed = false
  local function close_float()
    if closed then
      return
    end
    closed = true
    vim.cmd("stopinsert")
    if vim.api.nvim_win_is_valid(cwin) then
      pcall(vim.api.nvim_win_close, cwin, true)
    end
    if vim.api.nvim_win_is_valid(parent_win) then
      pcall(vim.api.nvim_set_current_win, parent_win)
    end
  end

  local function save_and_close()
    if closed or not vim.api.nvim_buf_is_valid(cbuf) then
      return
    end
    local lines = vim.api.nvim_buf_get_lines(cbuf, 0, -1, false)
    vim.bo[cbuf].modified = false
    local text = vim.trim(table.concat(lines, "\n"))
    close_float()
    if opts.on_save then
      opts.on_save(text)
    end
  end

  vim.keymap.set({ "n", "i" }, "<C-s>", save_and_close, { buffer = cbuf, desc = "Save comment" })
  vim.keymap.set("n", "q", close_float, { buffer = cbuf, desc = "Cancel comment" })
  vim.keymap.set("n", "<Esc>", close_float, { buffer = cbuf, desc = "Cancel comment" })

  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = cbuf,
    callback = save_and_close,
  })

  if initial == "" then
    vim.cmd("startinsert")
  else
    local last_line = vim.api.nvim_buf_line_count(cbuf)
    local last_text = vim.api.nvim_buf_get_lines(cbuf, last_line - 1, last_line, false)[1] or ""
    pcall(vim.api.nvim_win_set_cursor, cwin, { last_line, #last_text })
  end

  return cwin, cbuf
end

function M.add(buf, start_line, end_line)
  if start_line > end_line then
    start_line, end_line = end_line, start_line
  end
  M.open_float({
    label = M.format_range_label(start_line, end_line),
    initial_text = "",
    on_save = function(text)
      if text == "" then
        return
      end
      local list = M.get(buf)
      table.insert(list, {
        start_line = start_line,
        end_line = end_line,
        text = text,
      })
      M.set(buf, list)
    end,
  })
end

function M.edit(buf, idx)
  local list = M.get(buf)
  local item = list[idx]
  if not item then
    return
  end
  M.open_float({
    label = M.format_range_label(item.start_line, item.end_line),
    initial_text = item.text,
    on_save = function(text)
      local cur = M.get(buf)
      if not cur[idx] then
        return
      end
      if text == "" then
        table.remove(cur, idx)
      else
        cur[idx].text = text
      end
      M.set(buf, cur)
    end,
  })
end

function M.delete(buf, idx)
  local list = M.get(buf)
  if list[idx] then
    table.remove(list, idx)
    M.set(buf, list)
  end
end

function M.jump(buf, forward)
  local list = M.get(buf)
  if #list == 0 then
    vim.notify("当前计划暂无评论", vim.log.levels.INFO)
    return
  end
  local seen, lines = {}, {}
  for _, item in ipairs(list) do
    if not seen[item.start_line] then
      seen[item.start_line] = true
      table.insert(lines, item.start_line)
    end
  end
  table.sort(lines)
  local cur = vim.api.nvim_win_get_cursor(0)[1]
  local target
  if forward then
    for _, l in ipairs(lines) do
      if l > cur then
        target = l
        break
      end
    end
    target = target or lines[1]
  else
    for i = #lines, 1, -1 do
      if lines[i] < cur then
        target = lines[i]
        break
      end
    end
    target = target or lines[#lines]
  end
  pcall(vim.api.nvim_win_set_cursor, 0, { target, 0 })
end

function M.format_payload(abs_path, list)
  if #list == 0 then
    return "Plan approved, proceed."
  end
  local lines = { "Review comments on " .. abs_path .. ":" }
  for _, item in ipairs(list) do
    local label = M.format_range_label(item.start_line, item.end_line)
    local tlines = vim.split(item.text, "\n", { plain = true })
    table.insert(lines, string.format("- %s: %s", label, tlines[1]))
    for i = 2, #tlines do
      table.insert(lines, "  " .. tlines[i])
    end
  end
  return table.concat(lines, "\n")
end

return M
