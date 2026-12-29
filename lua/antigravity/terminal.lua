local config = require("antigravity.config")
local layout = require("antigravity.layout")
local status = require("antigravity.status")

local M = {}

local last_opened_mtime = {}

local function strip_ansi(str)
  return (str:gsub("\27%[[0-9;?]*[ -/]*[@-~]", ""))
end

function M.find_buf()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and vim.b[buf].is_antigravity_terminal then
      return buf
    end
  end
  return nil
end

function M.find_win()
  local buf = M.find_buf()
  if not buf then
    return nil
  end
  local win = vim.fn.bufwinid(buf)
  if win ~= -1 and vim.api.nvim_win_is_valid(win) then
    return win
  end
  return nil
end

function M.current_conv_id()
  local buf = M.find_buf()
  if buf then
    return vim.b[buf].agy_conv_id
  end
  return nil
end

local function set_wo_if_diff(win, opt, val)
  if vim.wo[win][opt] ~= val then
    vim.wo[win][opt] = val
  end
end

function M.configure_win(win, buf)
  local cfg = config.values
  set_wo_if_diff(win, "winfixwidth", true)
  pcall(set_wo_if_diff, win, "winfixbuf", true)
  set_wo_if_diff(win, "number", false)
  set_wo_if_diff(win, "relativenumber", false)
  set_wo_if_diff(win, "signcolumn", "no")
  set_wo_if_diff(win, "statuscolumn", "")
  set_wo_if_diff(win, "sidescrolloff", 0)
  set_wo_if_diff(win, "scrolloff", 0)
  local pad = math.min(math.max(math.floor(tonumber(cfg.padding_left) or 0), 0), 9)
  set_wo_if_diff(win, "foldcolumn", tostring(pad))
  if pad > 0 then
    set_wo_if_diff(win, "winhighlight", "FoldColumn:Normal")
  end
  if vim.bo[buf].buflisted ~= cfg.buflisted then
    vim.bo[buf].buflisted = cfg.buflisted
  end
end

function M.is_at_bottom(win, buf, threshold)
  if not (win and vim.api.nvim_win_is_valid(win) and buf and vim.api.nvim_buf_is_valid(buf)) then
    return false
  end
  local last = vim.api.nvim_buf_line_count(buf)
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  return (last - lnum) <= (threshold or 6)
end

function M.scroll_to_bottom(win, buf)
  if not (win and vim.api.nvim_win_is_valid(win) and buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end
  local last = vim.api.nvim_buf_line_count(buf)
  if last < 1 then
    return
  end
  pcall(vim.api.nvim_win_call, win, function()
    vim.api.nvim_win_set_cursor(win, { last, 0 })
    vim.cmd("normal! zb")
  end)
end

function M.restore_width()
  if layout.restoring_agy then
    return
  end
  local buf = M.find_buf()
  local agy_win = buf and vim.fn.bufwinid(buf) or -1
  layout.restoring_agy = true
  layout.lock_layout(120)
  pcall(function()
    if agy_win ~= -1 and vim.api.nvim_win_is_valid(agy_win) and layout.has_other_normal_win(agy_win) then
      local at_bottom = vim.fn.mode() == "t" or M.is_at_bottom(agy_win, buf)
      local target = layout.load_width()
      if vim.api.nvim_win_get_width(agy_win) ~= target then
        vim.api.nvim_win_set_width(agy_win, target)
      end
      if at_bottom then
        M.scroll_to_bottom(agy_win, buf)
      end
      status.restore_height()
    end
    if layout.margin_state.plan_win and vim.api.nvim_win_is_valid(layout.margin_state.plan_win) then
      layout.sync_plan_margins(layout.margin_state.plan_win)
    end
  end)
  layout.restoring_agy = false
end

function M.send(text)
  local buf = M.find_buf()
  if buf then
    local chan = vim.bo[buf].channel
    if chan and chan > 0 then
      vim.fn.chansend(chan, text .. "\r")
      return true
    end
  end
  vim.fn.setreg("+", text)
  vim.notify("No running agy terminal; copied message to clipboard", vim.log.levels.WARN)
  return false
end

function M.toggle(on_plan_detected)
  local cfg = config.values
  local buf = M.find_buf()
  if buf then
    local win = vim.fn.bufwinid(buf)
    if win ~= -1 then
      if layout.has_other_normal_win(win) then
        layout.save_width(vim.api.nvim_win_get_width(win))
      end
      status.close()
      pcall(vim.api.nvim_win_close, win, false)
      return
    end
    vim.cmd(cfg.position .. " vsplit")
    local new_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(new_win, buf)
    M.configure_win(new_win, buf)
    layout.lock_layout(100)
    vim.api.nvim_win_set_width(new_win, layout.load_width())
    if cfg.status and cfg.status.enabled and not status.is_user_hidden() then
      status.open(new_win)
    end
    vim.cmd("startinsert")
    return
  end

  vim.cmd(cfg.position .. " vsplit")
  local new_win = vim.api.nvim_get_current_win()
  local new_buf = vim.api.nvim_create_buf(cfg.buflisted, false)
  vim.api.nvim_win_set_buf(new_win, new_buf)
  layout.lock_layout(100)
  vim.api.nvim_win_set_width(new_win, layout.load_width())
  M.configure_win(new_win, new_buf)

  local term_start_time = os.time()
  local tail = ""
  local launch_cmd, status_gen = status.prepare_launch(cfg.cmd)

  vim.fn.jobstart(launch_cmd, {
    term = true,
    on_stdout = function(_, data)
      if not data then
        return
      end
      local chunk = tail .. strip_ansi(table.concat(data, "\n"))
      tail = chunk:sub(-256)
      for conv_id, filename in chunk:gmatch("brain/([0-9a-f%-]+)/([%w_%-%.]+%.md)") do
        local full_path = config.values.brain_dir .. "/" .. conv_id .. "/" .. filename
        vim.schedule(function()
          if vim.api.nvim_buf_is_valid(new_buf) then
            vim.b[new_buf].agy_conv_id = conv_id
          end
          if not config.values.auto_open_plan then
            return
          end
          local stat = vim.uv.fs_stat(full_path)
          if not stat then
            return
          end
          local mtime = stat.mtime.sec
          if mtime >= term_start_time and (last_opened_mtime[full_path] or 0) < mtime then
            last_opened_mtime[full_path] = mtime
            if on_plan_detected then
              on_plan_detected(full_path)
            end
          end
        end)
      end
    end,
    on_exit = function()
      vim.schedule(function()
        status.on_agy_exit(status_gen)
      end)
    end,
  })

  vim.b[new_buf].is_antigravity_terminal = true
  M.configure_win(new_win, new_buf)
  local target_w = layout.load_width()
  if vim.api.nvim_win_get_width(new_win) ~= target_w then
    layout.lock_layout(100)
    vim.api.nvim_win_set_width(new_win, target_w)
  end
  if cfg.status and cfg.status.enabled then
    status.start_watcher(function(conv_id)
      if vim.api.nvim_buf_is_valid(new_buf) then
        vim.b[new_buf].agy_conv_id = conv_id
      end
    end)
    status.open(new_win)
  end
  vim.cmd("startinsert")
end

return M
