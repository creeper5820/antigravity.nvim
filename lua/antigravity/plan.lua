local comments = require("antigravity.comments")
local config = require("antigravity.config")
local layout = require("antigravity.layout")

local M = {}

local function find_plan_buf(abs_path)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.b[b].is_antigravity_plan and vim.b[b].agy_plan_path == abs_path then
      return b
    end
  end
  return nil
end

local function enable_render_markdown(buf, win)
  local ok_rm, rm = pcall(require, "render-markdown")
  if not ok_rm then
    return
  end
  local ok_state, rm_state = pcall(require, "render-markdown.state")
  if ok_state and rm_state.cache then
    rm_state.cache[buf] = nil
  end
  if type(rm.render) == "function" then
    pcall(rm.render, {
      buf = buf,
      win = win,
      config = {
        anti_conceal = { enabled = false },
        render_modes = true,
        win_options = {
          concealcursor = { rendered = "nvic" },
        },
      },
    })
  elseif type(rm.buf_enable) == "function" then
    pcall(rm.buf_enable)
  elseif type(rm.enable) == "function" then
    pcall(rm.enable)
  end
end

local function bind_plan_keymaps(buf, abs_path, send_fn)
  vim.keymap.set("n", "c", function()
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local matches = comments.on_line(buf, line)
    if #matches == 0 then
      comments.add(buf, line, line)
      return
    end
    local actions = {}
    for _, m in ipairs(matches) do
      table.insert(actions, {
        kind = "edit",
        idx = m.idx,
        label = "编辑 " .. comments.format_summary(m.item),
      })
    end
    table.insert(actions, {
      kind = "new",
      label = string.format("+ 在 L%d 新增一条评论", line),
    })
    for _, m in ipairs(matches) do
      table.insert(actions, {
        kind = "delete",
        idx = m.idx,
        label = "删除 " .. comments.format_summary(m.item),
      })
    end
    vim.ui.select(actions, {
      prompt = string.format("L%d 评论操作", line),
      format_item = function(a)
        return a.label
      end,
    }, function(choice)
      if not choice then
        return
      end
      if choice.kind == "edit" then
        comments.edit(buf, choice.idx)
      elseif choice.kind == "new" then
        comments.add(buf, line, line)
      elseif choice.kind == "delete" then
        comments.delete(buf, choice.idx)
      end
    end)
  end, { buffer = buf, desc = "Add or edit review comment on current line" })

  vim.keymap.set("x", "c", function()
    local start_line = vim.fn.line("v")
    local end_line = vim.fn.line(".")
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    comments.add(buf, start_line, end_line)
  end, { buffer = buf, desc = "Add review comment on selected lines" })

  vim.keymap.set("n", "<CR>", function()
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local matches = comments.on_line(buf, line)
    if #matches == 0 then
      vim.notify("当前行暂无评论（按 c 添加）", vim.log.levels.INFO)
    elseif #matches == 1 then
      comments.edit(buf, matches[1].idx)
    else
      vim.ui.select(matches, {
        prompt = "选择要编辑的评论",
        format_item = function(m)
          return comments.format_summary(m.item)
        end,
      }, function(choice)
        if choice then
          comments.edit(buf, choice.idx)
        end
      end)
    end
  end, { buffer = buf, desc = "Edit review comment on current line" })

  vim.keymap.set("n", "d", function()
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local matches = comments.on_line(buf, line)
    if #matches == 0 then
      vim.notify("当前行暂无评论", vim.log.levels.INFO)
    elseif #matches == 1 then
      comments.delete(buf, matches[1].idx)
    else
      vim.ui.select(matches, {
        prompt = "选择要删除的评论",
        format_item = function(m)
          return comments.format_summary(m.item)
        end,
      }, function(choice)
        if choice then
          comments.delete(buf, choice.idx)
        end
      end)
    end
  end, { buffer = buf, desc = "Delete review comment on current line" })

  vim.keymap.set("n", "C", function()
    local list = comments.get(buf)
    if #list == 0 then
      vim.notify("当前计划暂无评论", vim.log.levels.INFO)
      return
    end
    local items = {}
    for idx, item in ipairs(list) do
      table.insert(items, { idx = idx, item = item })
    end
    vim.ui.select(items, {
      prompt = "所有计划评论（选择以编辑）",
      format_item = function(entry)
        return comments.format_summary(entry.item)
      end,
    }, function(choice)
      if choice then
        pcall(vim.api.nvim_win_set_cursor, 0, { choice.item.start_line, 0 })
        comments.edit(buf, choice.idx)
      end
    end)
  end, { buffer = buf, desc = "List and edit all plan comments" })

  vim.keymap.set("n", "]c", function()
    comments.jump(buf, true)
  end, { buffer = buf, desc = "Jump to next comment" })

  vim.keymap.set("n", "[c", function()
    comments.jump(buf, false)
  end, { buffer = buf, desc = "Jump to previous comment" })

  vim.keymap.set("n", "s", function()
    local choice = vim.fn.confirm("Submit review to agy?", "&Yes\n&No", 2)
    if choice ~= 1 then
      return
    end
    local payload = comments.format_payload(abs_path, comments.get(buf))
    send_fn(payload)
    comments.set(buf, {})
    vim.notify("Submitted review to agy")
  end, { buffer = buf, desc = "Submit plan review to agy" })

  vim.keymap.set("n", "q", function()
    local choice = vim.fn.confirm("Quit plan review without submitting?", "&Yes\n&No", 2)
    if choice ~= 1 then
      return
    end
    vim.b[buf].agy_plan_comments = nil
    layout.delete_buf_keep_layout(buf)
  end, { buffer = buf, desc = "Quit plan review" })
end

function M.open(filepath, send_fn, opts)
  opts = opts or {}
  local focus = opts.focus ~= false

  if not filepath or filepath == "" or vim.fn.filereadable(filepath) ~= 1 then
    vim.notify("Plan file not readable: " .. tostring(filepath), vim.log.levels.WARN)
    return false
  end

  local abs_path = vim.fn.fnamemodify(filepath, ":p")
  local ok_read, file_lines = pcall(vim.fn.readfile, abs_path)
  if not ok_read then
    vim.notify("Failed to read plan: " .. tostring(abs_path), vim.log.levels.WARN)
    return false
  end

  local orig_win = vim.api.nvim_get_current_win()
  local was_term = vim.fn.mode() == "t"

  local target_win = layout.find_main_win()
  if target_win then
    vim.api.nvim_set_current_win(target_win)
  else
    -- Open between left sidebars (Explorer) and right agy sidebar
    local agy_win
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.b[vim.api.nvim_win_get_buf(w)].is_antigravity_terminal then
        agy_win = w
        break
      end
    end
    if agy_win then
      vim.api.nvim_set_current_win(agy_win)
      vim.cmd("leftabove vsplit")
    else
      vim.cmd("botright vsplit")
    end
    target_win = vim.api.nvim_get_current_win()
  end

  local buf = find_plan_buf(abs_path)
  if not buf then
    buf = vim.api.nvim_create_buf(true, false)
    local conv_short = vim.fn.fnamemodify(abs_path, ":h:t"):sub(1, 8)
    local fname = vim.fn.fnamemodify(abs_path, ":t")
    pcall(vim.api.nvim_buf_set_name, buf, string.format("antigravity-plan://%s/%s", conv_short, fname))
  end

  vim.api.nvim_win_set_buf(target_win, buf)
  vim.b[buf].is_antigravity_plan = true
  vim.b[buf].agy_plan_path = abs_path
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = true
  vim.bo[buf].readonly = false
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, file_lines)
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].readonly = true
  vim.bo[buf].modifiable = false

  vim.wo[target_win].wrap = true
  vim.wo[target_win].linebreak = true
  vim.wo[target_win].breakindent = true
  vim.wo[target_win].conceallevel = 2
  vim.wo[target_win].concealcursor = "nvic"
  pcall(vim.diagnostic.enable, false, { bufnr = buf })

  enable_render_markdown(buf, target_win)
  comments.set(buf, comments.get(buf))
  bind_plan_keymaps(buf, abs_path, send_fn)
  layout.sync_plan_margins(target_win)

  if not focus and vim.api.nvim_win_is_valid(orig_win) then
    vim.api.nvim_set_current_win(orig_win)
    if was_term then
      vim.cmd("startinsert")
    end
  end

  return true
end

function M.pick(current_conv_id, on_open)
  local brain_dir = config.values.brain_dir
  local files = vim.fn.glob(brain_dir .. "/*/*.md", false, true)
  if #files == 0 then
    vim.notify("No plans found in " .. brain_dir, vim.log.levels.INFO)
    return
  end

  local items = {}
  for _, path in ipairs(files) do
    local stat = vim.uv.fs_stat(path)
    local mtime = stat and stat.mtime.sec or 0
    local conv_id = vim.fn.fnamemodify(path, ":h:t")
    local name = vim.fn.fnamemodify(path, ":t")
    table.insert(items, {
      path = path,
      name = name,
      conv_id = conv_id,
      mtime = mtime,
      is_current = current_conv_id ~= nil and conv_id == current_conv_id,
    })
  end

  table.sort(items, function(a, b)
    if a.is_current ~= b.is_current then
      return a.is_current
    end
    return a.mtime > b.mtime
  end)

  vim.ui.select(items, {
    prompt = "Antigravity Plans",
    format_item = function(item)
      local ts = os.date("%Y-%m-%d %H:%M", item.mtime)
      local tag = item.is_current and "[current] " or ""
      return string.format("%s%s  %s  (%s)", tag, ts, item.name, item.conv_id:sub(1, 8))
    end,
  }, function(choice)
    if choice then
      on_open(choice.path)
    end
  end)
end

return M
