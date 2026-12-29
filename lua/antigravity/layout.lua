local config = require("antigravity.config")

local M = {}

M.prev_win = nil
M.last_columns = vim.o.columns
M.layout_lock_until = 0
M.restoring_agy = false
M.margin_state = {
  plan_win = nil,
  left_win = nil,
  right_win = nil,
  buf = nil,
  syncing = false,
}

function M.lock_layout(ms)
  M.layout_lock_until = math.max(M.layout_lock_until, vim.uv.hrtime() + (ms or 120) * 1e6)
end

function M.is_layout_locked()
  return vim.uv.hrtime() < M.layout_lock_until
end

function M.load_width()
  local cfg = config.values
  local ok, lines = pcall(vim.fn.readfile, cfg.state_file)
  if ok and lines[1] then
    local w = tonumber(lines[1])
    if w and w > 0 then
      local max_w = math.max(cfg.min_width, vim.o.columns - cfg.min_width)
      return math.min(math.max(w, cfg.min_width), max_w)
    end
  end
  return math.floor(vim.o.columns * cfg.default_width_ratio)
end

function M.save_width(width)
  local cfg = config.values
  if width and width >= cfg.min_width then
    vim.fn.mkdir(vim.fn.fnamemodify(cfg.state_file, ":h"), "p")
    pcall(vim.fn.writefile, { tostring(width) }, cfg.state_file)
  end
end

function M.has_other_normal_win(exclude_win)
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if win ~= exclude_win and vim.api.nvim_win_is_valid(win) then
      local win_cfg = vim.api.nvim_win_get_config(win)
      local buf = vim.api.nvim_win_get_buf(win)
      if
        win_cfg.relative == ""
        and not vim.w[win].agy_pad_side
        and not vim.w[win].is_antigravity_status
        and not vim.b[buf].is_antigravity_status
      then
        return true
      end
    end
  end
  return false
end

function M.find_main_win()
  if M.margin_state.plan_win and vim.api.nvim_win_is_valid(M.margin_state.plan_win) then
    return M.margin_state.plan_win
  end
  local skip_ft = {
    snacks_picker_list = true,
    snacks_layout_box = true,
    ["neo-tree"] = true,
    NvimTree = true,
    antigravity_margin = true,
    antigravity_status = true,
  }
  local dashboard_ft = {
    snacks_dashboard = true,
    dashboard = true,
    alpha = true,
    ministarter = true,
  }
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local win_cfg = vim.api.nvim_win_get_config(win)
    local buf = vim.api.nvim_win_get_buf(win)
    local bt = vim.bo[buf].buftype
    local ft = vim.bo[buf].filetype
    if
      win_cfg.relative == ""
      and (bt == "" or vim.b[buf].is_antigravity_plan or dashboard_ft[ft])
      and not skip_ft[ft]
      and not vim.w[win].agy_pad_side
      and not vim.wo[win].winfixbuf
    then
      return win
    end
  end
  return nil
end

local function get_margin_buf()
  if M.margin_state.buf and vim.api.nvim_buf_is_valid(M.margin_state.buf) then
    return M.margin_state.buf
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "antigravity_margin"
  M.margin_state.buf = buf
  return buf
end

local function configure_margin_win(win, side)
  vim.w[win].agy_pad_side = side
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].statuscolumn = ""
  vim.wo[win].winbar = ""
  vim.wo[win].cursorline = false
  vim.wo[win].list = false
  vim.wo[win].wrap = false
  vim.wo[win].winfixwidth = true
  pcall(function()
    vim.wo[win].winfixbuf = true
  end)
  if side == "left" then
    vim.wo[win].fillchars = "eob: ,vert: "
  else
    vim.wo[win].fillchars = "eob: "
  end
end

function M.clear_plan_margins()
  if M.margin_state.syncing then
    return
  end
  M.lock_layout(100)
  M.margin_state.syncing = true
  pcall(function()
    local pwin = M.margin_state.plan_win
    if M.margin_state.left_win and vim.api.nvim_win_is_valid(M.margin_state.left_win) then
      pcall(vim.api.nvim_win_close, M.margin_state.left_win, true)
    end
    if M.margin_state.right_win and vim.api.nvim_win_is_valid(M.margin_state.right_win) then
      pcall(vim.api.nvim_win_close, M.margin_state.right_win, true)
    end
    if pwin and vim.api.nvim_win_is_valid(pwin) and vim.w[pwin].agy_orig_fillchars ~= nil then
      vim.wo[pwin].fillchars = vim.w[pwin].agy_orig_fillchars
      vim.w[pwin].agy_orig_fillchars = nil
    end
    M.margin_state.left_win = nil
    M.margin_state.right_win = nil
    M.margin_state.plan_win = nil
  end)
  M.margin_state.syncing = false
end

function M.sync_plan_margins(plan_win)
  if M.margin_state.syncing then
    return
  end
  local max_w = config.values.plan_max_width
  if not max_w or max_w <= 0 then
    M.clear_plan_margins()
    return
  end
  if not plan_win or not vim.api.nvim_win_is_valid(plan_win) then
    M.clear_plan_margins()
    return
  end
  local pbuf = vim.api.nvim_win_get_buf(plan_win)
  if not vim.b[pbuf].is_antigravity_plan then
    M.clear_plan_margins()
    return
  end

  if M.margin_state.plan_win and M.margin_state.plan_win ~= plan_win then
    M.clear_plan_margins()
  end

  local left_valid = M.margin_state.left_win and vim.api.nvim_win_is_valid(M.margin_state.left_win)
  local right_valid = M.margin_state.right_win and vim.api.nvim_win_is_valid(M.margin_state.right_win)
  local total_w = vim.api.nvim_win_get_width(plan_win)
  if left_valid then
    total_w = total_w + vim.api.nvim_win_get_width(M.margin_state.left_win) + 1
  end
  if right_valid then
    total_w = total_w + vim.api.nvim_win_get_width(M.margin_state.right_win) + 1
  end

  if total_w <= max_w + 6 then
    M.clear_plan_margins()
    return
  end

  local extra = total_w - max_w - 2
  local left_w = math.floor(extra / 2)
  local right_w = extra - left_w

  if
    left_valid
    and right_valid
    and M.margin_state.plan_win == plan_win
    and vim.api.nvim_win_get_width(M.margin_state.left_win) == left_w
    and vim.api.nvim_win_get_width(M.margin_state.right_win) == right_w
    and vim.api.nvim_win_get_width(plan_win) == max_w
  then
    return
  end

  M.lock_layout(100)
  M.margin_state.syncing = true
  pcall(function()
    local orig_win = vim.api.nvim_get_current_win()
    local pad_buf = get_margin_buf()

    if vim.w[plan_win].agy_orig_fillchars == nil then
      vim.w[plan_win].agy_orig_fillchars = vim.wo[plan_win].fillchars
    end
    if vim.wo[plan_win].fillchars ~= "eob: ,vert: " then
      vim.wo[plan_win].fillchars = "eob: ,vert: "
    end

    if not left_valid then
      vim.api.nvim_set_current_win(plan_win)
      vim.cmd(string.format("leftabove %dvsplit", left_w))
      local lw = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(lw, pad_buf)
      configure_margin_win(lw, "left")
      M.margin_state.left_win = lw
    end

    if not right_valid then
      vim.api.nvim_set_current_win(plan_win)
      vim.cmd(string.format("rightbelow %dvsplit", right_w))
      local rw = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(rw, pad_buf)
      configure_margin_win(rw, "right")
      M.margin_state.right_win = rw
    end

    M.margin_state.plan_win = plan_win
    if vim.api.nvim_win_get_width(M.margin_state.left_win) ~= left_w then
      vim.api.nvim_win_set_width(M.margin_state.left_win, left_w)
    end
    if vim.api.nvim_win_get_width(M.margin_state.right_win) ~= right_w then
      vim.api.nvim_win_set_width(M.margin_state.right_win, right_w)
    end
    if vim.api.nvim_win_get_width(plan_win) ~= max_w then
      vim.api.nvim_win_set_width(plan_win, max_w)
    end

    if vim.api.nvim_get_current_win() ~= orig_win then
      if vim.api.nvim_win_is_valid(orig_win) and not vim.w[orig_win].agy_pad_side then
        vim.api.nvim_set_current_win(orig_win)
      else
        vim.api.nvim_set_current_win(plan_win)
      end
    end
  end)
  M.margin_state.syncing = false
end

local passing_focus = false

function M.passthrough_margin_focus()
  if M.margin_state.syncing or passing_focus then
    return
  end
  local win = vim.api.nvim_get_current_win()
  local side = vim.w[win].agy_pad_side
  if not side then
    return
  end
  local pwin = M.margin_state.plan_win
  passing_focus = true
  pcall(function()
    if side == "left" then
      if M.prev_win == pwin then
        vim.cmd("wincmd h")
        if vim.api.nvim_get_current_win() == win and pwin and vim.api.nvim_win_is_valid(pwin) then
          vim.api.nvim_set_current_win(pwin)
        end
      elseif pwin and vim.api.nvim_win_is_valid(pwin) then
        vim.api.nvim_set_current_win(pwin)
      end
    elseif side == "right" then
      if M.prev_win == pwin then
        vim.cmd("wincmd l")
        if vim.api.nvim_get_current_win() == win and pwin and vim.api.nvim_win_is_valid(pwin) then
          vim.api.nvim_set_current_win(pwin)
        end
      elseif pwin and vim.api.nvim_win_is_valid(pwin) then
        vim.api.nvim_set_current_win(pwin)
      end
    end
  end)
  passing_focus = false
end

function M.delete_buf_keep_layout(buf)
  M.clear_plan_margins()
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  local info = vim.fn.getbufinfo({ buflisted = 1 })
  info = vim.tbl_filter(function(b)
    return b.bufnr ~= buf
      and not vim.b[b.bufnr].is_antigravity_terminal
      and not vim.b[b.bufnr].is_antigravity_status
  end, info)
  table.sort(info, function(a, b)
    return a.lastused > b.lastused
  end)

  local fallback_buf = info[1] and info[1].bufnr or vim.api.nvim_create_buf(true, false)

  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local next_buf = fallback_buf
    vim.api.nvim_win_call(win, function()
      local alt = vim.fn.bufnr("#")
      if
        alt > 0
        and alt ~= buf
        and vim.api.nvim_buf_is_valid(alt)
        and vim.bo[alt].buflisted
        and not vim.b[alt].is_antigravity_terminal
        and not vim.b[alt].is_antigravity_status
      then
        next_buf = alt
      end
    end)
    vim.api.nvim_win_set_buf(win, next_buf)
  end

  if vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

function M.cleanup_ephemeral_bufs(include_brain_files)
  M.clear_plan_margins()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(win) then
      local wbuf = vim.api.nvim_win_get_buf(win)
      if vim.w[win].is_antigravity_status or vim.b[wbuf].is_antigravity_status then
        pcall(vim.api.nvim_win_close, win, true)
      end
    end
  end
  local brain_prefix = vim.fn.fnamemodify(config.values.brain_dir, ":p")
  if brain_prefix:sub(-1) ~= "/" then
    brain_prefix = brain_prefix .. "/"
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if vim.b[b].is_antigravity_status or name:match("^antigravity%-status://") then
        pcall(vim.api.nvim_buf_delete, b, { force = true })
      else
        local is_temp = vim.b[b].is_antigravity_plan
          or name:match("^antigravity%-comment://")
          or name:match("^antigravity%-plan://")
          or name:match("antigravity%-prompt")
          or (include_brain_files and name:sub(1, #brain_prefix) == brain_prefix and name:match("%.md$"))
        if is_temp then
          M.delete_buf_keep_layout(b)
        end
      end
    end
  end
end

return M
