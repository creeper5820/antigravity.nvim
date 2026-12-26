local M = {}

local defaults = {
  cmd = "agy",
  position = "botright",
  default_width_ratio = 0.4,
  min_width = 20,
  state_file = vim.fn.stdpath("state") .. "/antigravity_win_width",
  keymap = "<leader>ao",
  plan_keymap = "<leader>tp",
  brain_dir = vim.fn.expand("~/.gemini/antigravity-cli/brain"),
  auto_open_plan = true,
  buflisted = false,
  plan_max_width = 96,
  padding_left = 2,
  comment_icon = "󰆉",
}

local config = vim.deepcopy(defaults)
local comment_ns = vim.api.nvim_create_namespace("AntigravityPlanComments")
local last_opened_mtime = {}
local prev_win = nil
local last_columns = vim.o.columns
local layout_lock_until = 0
local restoring_agy = false
local margin_state = {
  plan_win = nil,
  left_win = nil,
  right_win = nil,
  buf = nil,
  syncing = false,
}

local function lock_layout(ms)
  layout_lock_until = math.max(layout_lock_until, vim.uv.hrtime() + (ms or 120) * 1e6)
end

local function strip_ansi(str)
  return (str:gsub("\27%[[0-9;?]*[ -/]*[@-~]", ""))
end

local function load_width()
  local ok, lines = pcall(vim.fn.readfile, config.state_file)
  if ok and lines[1] then
    local w = tonumber(lines[1])
    if w and w > 0 then
      local max_w = math.max(config.min_width, vim.o.columns - config.min_width)
      return math.min(math.max(w, config.min_width), max_w)
    end
  end
  return math.floor(vim.o.columns * config.default_width_ratio)
end

local function save_width(width)
  if width and width >= config.min_width then
    vim.fn.mkdir(vim.fn.fnamemodify(config.state_file, ":h"), "p")
    pcall(vim.fn.writefile, { tostring(width) }, config.state_file)
  end
end

local function find_buf()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and vim.b[buf].is_antigravity_terminal then
      return buf
    end
  end
  return nil
end

local function has_other_normal_win(exclude_win)
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if win ~= exclude_win and vim.api.nvim_win_is_valid(win) then
      local win_cfg = vim.api.nvim_win_get_config(win)
      if win_cfg.relative == "" and not vim.w[win].agy_pad_side then
        return true
      end
    end
  end
  return false
end

local function configure_agy_win(win, buf)
  vim.wo[win].winfixwidth = true
  pcall(function()
    vim.wo[win].winfixbuf = true
  end)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  local pad = tonumber(config.padding_left) or 0
  if pad > 0 then
    vim.wo[win].statuscolumn = "%#Normal#" .. string.rep(" ", pad)
  else
    vim.wo[win].statuscolumn = ""
  end
  vim.bo[buf].buflisted = config.buflisted
end

local function find_main_win()
  if margin_state.plan_win and vim.api.nvim_win_is_valid(margin_state.plan_win) then
    return margin_state.plan_win
  end
  local skip_ft = {
    snacks_picker_list = true,
    snacks_layout_box = true,
    ["neo-tree"] = true,
    NvimTree = true,
    antigravity_margin = true,
  }
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local win_cfg = vim.api.nvim_win_get_config(win)
    local buf = vim.api.nvim_win_get_buf(win)
    local bt = vim.bo[buf].buftype
    local ft = vim.bo[buf].filetype
    if win_cfg.relative == "" and bt == "" and not skip_ft[ft] and not vim.w[win].agy_pad_side then
      return win
    end
  end
  return nil
end

local function get_margin_buf()
  if margin_state.buf and vim.api.nvim_buf_is_valid(margin_state.buf) then
    return margin_state.buf
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "antigravity_margin"
  margin_state.buf = buf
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

local function clear_plan_margins()
  if margin_state.syncing then
    return
  end
  lock_layout(100)
  margin_state.syncing = true
  pcall(function()
    local pwin = margin_state.plan_win
    if margin_state.left_win and vim.api.nvim_win_is_valid(margin_state.left_win) then
      pcall(vim.api.nvim_win_close, margin_state.left_win, true)
    end
    if margin_state.right_win and vim.api.nvim_win_is_valid(margin_state.right_win) then
      pcall(vim.api.nvim_win_close, margin_state.right_win, true)
    end
    if pwin and vim.api.nvim_win_is_valid(pwin) and vim.w[pwin].agy_orig_fillchars ~= nil then
      vim.wo[pwin].fillchars = vim.w[pwin].agy_orig_fillchars
      vim.w[pwin].agy_orig_fillchars = nil
    end
    margin_state.left_win = nil
    margin_state.right_win = nil
    margin_state.plan_win = nil
  end)
  margin_state.syncing = false
end

local function sync_plan_margins(plan_win)
  if margin_state.syncing then
    return
  end
  local max_w = config.plan_max_width
  if not max_w or max_w <= 0 then
    clear_plan_margins()
    return
  end
  if not plan_win or not vim.api.nvim_win_is_valid(plan_win) then
    clear_plan_margins()
    return
  end
  local pbuf = vim.api.nvim_win_get_buf(plan_win)
  if not vim.b[pbuf].is_antigravity_plan then
    clear_plan_margins()
    return
  end

  -- If another window previously owned margins, clear them first
  if margin_state.plan_win and margin_state.plan_win ~= plan_win then
    clear_plan_margins()
  end

  local left_valid = margin_state.left_win and vim.api.nvim_win_is_valid(margin_state.left_win)
  local right_valid = margin_state.right_win and vim.api.nvim_win_is_valid(margin_state.right_win)
  local total_w = vim.api.nvim_win_get_width(plan_win)
  if left_valid then
    total_w = total_w + vim.api.nvim_win_get_width(margin_state.left_win) + 1
  end
  if right_valid then
    total_w = total_w + vim.api.nvim_win_get_width(margin_state.right_win) + 1
  end

  if total_w <= max_w + 6 then
    clear_plan_margins()
    return
  end

  local extra = total_w - max_w - 2
  local left_w = math.floor(extra / 2)
  local right_w = extra - left_w

  lock_layout(100)
  margin_state.syncing = true
  pcall(function()
    local orig_win = vim.api.nvim_get_current_win()
    local pad_buf = get_margin_buf()

    if vim.w[plan_win].agy_orig_fillchars == nil then
      vim.w[plan_win].agy_orig_fillchars = vim.wo[plan_win].fillchars
    end
    vim.wo[plan_win].fillchars = "eob: ,vert: "

    if not left_valid then
      vim.api.nvim_set_current_win(plan_win)
      vim.cmd("leftabove vsplit")
      local lw = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(lw, pad_buf)
      configure_margin_win(lw, "left")
      margin_state.left_win = lw
    end

    if not right_valid then
      vim.api.nvim_set_current_win(plan_win)
      vim.cmd("rightbelow vsplit")
      local rw = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(rw, pad_buf)
      configure_margin_win(rw, "right")
      margin_state.right_win = rw
    end

    margin_state.plan_win = plan_win
    vim.api.nvim_win_set_width(margin_state.left_win, left_w)
    vim.api.nvim_win_set_width(margin_state.right_win, right_w)
    vim.api.nvim_win_set_width(plan_win, max_w)

    if vim.api.nvim_win_is_valid(orig_win) and not vim.w[orig_win].agy_pad_side then
      vim.api.nvim_set_current_win(orig_win)
    else
      vim.api.nvim_set_current_win(plan_win)
    end
  end)
  margin_state.syncing = false
end

local function delete_buf_keep_layout(buf)
  clear_plan_margins()
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  local info = vim.fn.getbufinfo({ buflisted = 1 })
  info = vim.tbl_filter(function(b)
    return b.bufnr ~= buf and not vim.b[b.bufnr].is_antigravity_terminal
  end, info)
  table.sort(info, function(a, b)
    return a.lastused > b.lastused
  end)

  local fallback_buf = info[1] and info[1].bufnr or vim.api.nvim_create_buf(true, false)

  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local next_buf = fallback_buf
    vim.api.nvim_win_call(win, function()
      local alt = vim.fn.bufnr("#")
      if alt > 0 and alt ~= buf and vim.api.nvim_buf_is_valid(alt) and vim.bo[alt].buflisted and not vim.b[alt].is_antigravity_terminal then
        next_buf = alt
      end
    end)
    vim.api.nvim_win_set_buf(win, next_buf)
  end

  if vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

local function render_comments(buf, comments)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, comment_ns, 0, -1)
  local line_count = vim.api.nvim_buf_line_count(buf)
  for _, item in ipairs(comments) do
    local line = math.min(math.max(item.end_line, 1), line_count) - 1
    local range_label = item.start_line == item.end_line and string.format("L%d", item.start_line)
      or string.format("L%d-L%d", item.start_line, item.end_line)
    vim.api.nvim_buf_set_extmark(buf, comment_ns, line, 0, {
      virt_lines = {
        { { string.format("  %s [%s] %s", config.comment_icon, range_label, item.text), "DiagnosticInfo" } },
      },
    })
  end
end

function M.send_to_agy(text)
  local buf = find_buf()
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

function M.open_plan(filepath)
  if not filepath or filepath == "" or vim.fn.filereadable(filepath) ~= 1 then
    vim.notify("Plan file not readable: " .. tostring(filepath), vim.log.levels.WARN)
    return false
  end

  local abs_path = vim.fn.fnamemodify(filepath, ":p")
  local target_win = find_main_win()
  if target_win then
    vim.api.nvim_set_current_win(target_win)
  else
    vim.cmd("topleft vsplit")
    target_win = vim.api.nvim_get_current_win()
  end

  local existing = vim.fn.bufnr(abs_path)
  if existing ~= -1 and vim.api.nvim_buf_is_valid(existing) then
    vim.api.nvim_win_set_buf(target_win, existing)
    vim.cmd("silent! checktime")
  else
    vim.cmd("silent view " .. vim.fn.fnameescape(abs_path))
  end

  local buf = vim.api.nvim_get_current_buf()
  vim.b[buf].is_antigravity_plan = true
  vim.bo[buf].buflisted = true
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].readonly = true
  vim.bo[buf].modifiable = false

  vim.wo[target_win].wrap = true
  vim.wo[target_win].linebreak = true
  vim.wo[target_win].breakindent = true
  vim.wo[target_win].conceallevel = 2
  vim.wo[target_win].concealcursor = "nvic"
  pcall(vim.diagnostic.enable, false, { bufnr = buf })

  local ok_rm, rm = pcall(require, "render-markdown")
  if ok_rm then
    local ok_state, rm_state = pcall(require, "render-markdown.state")
    if ok_state and rm_state.cache then
      rm_state.cache[buf] = nil
    end
    if type(rm.render) == "function" then
      pcall(rm.render, {
        buf = buf,
        win = target_win,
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

  local comments = vim.b[buf].agy_plan_comments or {}
  vim.b[buf].agy_plan_comments = comments
  render_comments(buf, comments)

  local function add_comment(start_line, end_line)
    if start_line > end_line then
      start_line, end_line = end_line, start_line
    end
    local label = start_line == end_line and string.format("L%d", start_line)
      or string.format("L%d-L%d", start_line, end_line)
    vim.ui.input({ prompt = string.format("Comment (%s): ", label) }, function(input)
      if not input or vim.trim(input) == "" then
        return
      end
      table.insert(comments, {
        start_line = start_line,
        end_line = end_line,
        text = vim.trim(input),
      })
      vim.b[buf].agy_plan_comments = comments
      render_comments(buf, comments)
    end)
  end

  vim.keymap.set("n", "c", function()
    local line = vim.api.nvim_win_get_cursor(0)[1]
    add_comment(line, line)
  end, { buffer = buf, desc = "Add review comment on current line" })

  vim.keymap.set("x", "c", function()
    local start_line = vim.fn.line("v")
    local end_line = vim.fn.line(".")
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    add_comment(start_line, end_line)
  end, { buffer = buf, desc = "Add review comment on selected lines" })

  vim.keymap.set("n", "s", function()
    local choice = vim.fn.confirm("Submit review to agy?", "&Yes\n&No", 2)
    if choice ~= 1 then
      return
    end
    local payload
    if #comments == 0 then
      payload = "Plan approved, proceed."
    else
      local lines = { "Review comments on " .. abs_path .. ":" }
      for _, item in ipairs(comments) do
        local label = item.start_line == item.end_line and string.format("L%d", item.start_line)
          or string.format("L%d-L%d", item.start_line, item.end_line)
        table.insert(lines, string.format("- %s: %s", label, item.text))
      end
      payload = table.concat(lines, "\n")
    end
    M.send_to_agy(payload)
    comments = {}
    vim.b[buf].agy_plan_comments = comments
    render_comments(buf, comments)
    vim.notify("Submitted review to agy")
  end, { buffer = buf, desc = "Submit plan review to agy" })

  vim.keymap.set("n", "q", function()
    local choice = vim.fn.confirm("Quit plan review without submitting?", "&Yes\n&No", 2)
    if choice ~= 1 then
      return
    end
    vim.b[buf].agy_plan_comments = nil
    delete_buf_keep_layout(buf)
  end, { buffer = buf, desc = "Quit plan review" })

  sync_plan_margins(target_win)
  return true
end

function M.pick_plan()
  local files = vim.fn.glob(config.brain_dir .. "/*/*.md", false, true)
  if #files == 0 then
    vim.notify("No plans found in " .. config.brain_dir, vim.log.levels.INFO)
    return
  end

  local current_conv_id
  local agy_buf = find_buf()
  if agy_buf then
    current_conv_id = vim.b[agy_buf].agy_conv_id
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
      M.open_plan(choice.path)
    end
  end)
end

function M.toggle()
  local buf = find_buf()
  if buf then
    local win = vim.fn.bufwinid(buf)
    if win ~= -1 then
      if has_other_normal_win(win) then
        save_width(vim.api.nvim_win_get_width(win))
      end
      vim.api.nvim_win_close(win, false)
      return
    end
    vim.cmd(config.position .. " vsplit")
    local new_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(new_win, buf)
    configure_agy_win(new_win, buf)
    lock_layout(100)
    vim.api.nvim_win_set_width(new_win, load_width())
    vim.cmd("startinsert")
    return
  end

  vim.cmd(config.position .. " vsplit")
  local new_win = vim.api.nvim_get_current_win()
  local new_buf = vim.api.nvim_create_buf(config.buflisted, false)
  vim.api.nvim_win_set_buf(new_win, new_buf)

  local term_start_time = os.time()
  local tail = ""

  vim.fn.jobstart(config.cmd, {
    term = true,
    on_stdout = function(_, data)
      if not data then
        return
      end
      local chunk = tail .. strip_ansi(table.concat(data, "\n"))
      tail = chunk:sub(-256)
      for conv_id, filename in chunk:gmatch("brain/([0-9a-f%-]+)/([%w_%-%.]+%.md)") do
        local full_path = config.brain_dir .. "/" .. conv_id .. "/" .. filename
        vim.schedule(function()
          if vim.api.nvim_buf_is_valid(new_buf) then
            vim.b[new_buf].agy_conv_id = conv_id
          end
          if not config.auto_open_plan then
            return
          end
          local stat = vim.uv.fs_stat(full_path)
          if not stat then
            return
          end
          local mtime = stat.mtime.sec
          if mtime >= term_start_time and (last_opened_mtime[full_path] or 0) < mtime then
            last_opened_mtime[full_path] = mtime
            M.open_plan(full_path)
          end
        end)
      end
    end,
  })

  vim.b[new_buf].is_antigravity_terminal = true
  configure_agy_win(new_win, new_buf)
  lock_layout(100)
  vim.api.nvim_win_set_width(new_win, load_width())
  vim.cmd("startinsert")
end

local function restore_agy_width()
  if restoring_agy then
    return
  end
  local buf = find_buf()
  local agy_win = buf and vim.fn.bufwinid(buf) or -1
  restoring_agy = true
  lock_layout(120)
  pcall(function()
    if agy_win ~= -1 and vim.api.nvim_win_is_valid(agy_win) and has_other_normal_win(agy_win) then
      vim.api.nvim_win_set_width(agy_win, load_width())
    end
    if margin_state.plan_win and vim.api.nvim_win_is_valid(margin_state.plan_win) then
      sync_plan_margins(margin_state.plan_win)
    end
  end)
  restoring_agy = false
end

function M.setup(opts)
  config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})

  local group = vim.api.nvim_create_augroup("AntigravityWindow", { clear = true })

  vim.api.nvim_create_autocmd("WinLeave", {
    group = group,
    callback = function()
      local w = vim.api.nvim_get_current_win()
      if not vim.w[w].agy_pad_side then
        prev_win = w
      end
    end,
  })

  vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      if margin_state.syncing then
        return
      end
      local win = vim.api.nvim_get_current_win()
      local side = vim.w[win].agy_pad_side
      if not side then
        return
      end
      local pwin = margin_state.plan_win
      if side == "left" then
        if prev_win == pwin then
          vim.cmd("wincmd h")
          if vim.api.nvim_get_current_win() == win and pwin and vim.api.nvim_win_is_valid(pwin) then
            vim.api.nvim_set_current_win(pwin)
          end
        elseif pwin and vim.api.nvim_win_is_valid(pwin) then
          vim.api.nvim_set_current_win(pwin)
        end
      elseif side == "right" then
        if prev_win == pwin then
          vim.cmd("wincmd l")
          if vim.api.nvim_get_current_win() == win and pwin and vim.api.nvim_win_is_valid(pwin) then
            vim.api.nvim_set_current_win(pwin)
          end
        elseif pwin and vim.api.nvim_win_is_valid(pwin) then
          vim.api.nvim_set_current_win(pwin)
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "BufWinEnter", "BufEnter" }, {
    group = group,
    callback = function(ev)
      if margin_state.syncing then
        return
      end
      local win = vim.api.nvim_get_current_win()
      if vim.w[win].agy_pad_side then
        return
      end
      if vim.b[ev.buf].is_antigravity_terminal then
        vim.schedule(function()
          if vim.api.nvim_win_is_valid(win) and vim.api.nvim_buf_is_valid(ev.buf) then
            configure_agy_win(win, ev.buf)
          end
        end)
      elseif vim.b[ev.buf].is_antigravity_plan then
        vim.wo[win].conceallevel = 2
        vim.wo[win].concealcursor = "nvic"
        vim.schedule(function()
          sync_plan_margins(win)
        end)
      elseif win == margin_state.plan_win then
        clear_plan_margins()
      end
    end,
  })

  vim.api.nvim_create_autocmd("WinNew", {
    group = group,
    callback = function()
      if margin_state.syncing or restoring_agy then
        return
      end
      lock_layout(120)
      vim.schedule(restore_agy_width)
    end,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      local closed = tonumber(ev.match)
      if closed and closed == margin_state.plan_win then
        vim.schedule(clear_plan_margins)
      end
      if not margin_state.syncing and not restoring_agy then
        lock_layout(120)
        vim.schedule(restore_agy_width)
      end
    end,
  })

  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      last_columns = vim.o.columns
      lock_layout(150)
      vim.schedule(restore_agy_width)
    end,
  })

  vim.api.nvim_create_autocmd("WinResized", {
    group = group,
    callback = function()
      if margin_state.syncing or restoring_agy then
        return
      end
      if vim.o.columns ~= last_columns then
        last_columns = vim.o.columns
        lock_layout(150)
        vim.schedule(restore_agy_width)
        return
      end
      if vim.uv.hrtime() < layout_lock_until then
        return
      end
      local wins = vim.v.event and vim.v.event.windows or { vim.api.nvim_get_current_win() }
      for _, win in ipairs(wins) do
        if vim.api.nvim_win_is_valid(win) then
          local buf = vim.api.nvim_win_get_buf(win)
          if vim.b[buf].is_antigravity_terminal and has_other_normal_win(win) then
            save_width(vim.api.nvim_win_get_width(win))
          end
        end
      end
      if margin_state.plan_win and vim.api.nvim_win_is_valid(margin_state.plan_win) then
        vim.schedule(function()
          sync_plan_margins(margin_state.plan_win)
        end)
      end
    end,
  })

  vim.api.nvim_create_user_command("AntigravityToggle", M.toggle, {
    desc = "Toggle Antigravity (agy) terminal split",
  })

  vim.api.nvim_create_user_command("Agy", function(cmd_opts)
    local args = cmd_opts.fargs
    local sub = args[1] or "toggle"
    if sub == "toggle" then
      M.toggle()
    elseif sub == "open-plan" then
      if args[2] and args[2] ~= "" then
        M.open_plan(args[2])
      else
        M.pick_plan()
      end
    else
      vim.notify("Unknown Agy subcommand: " .. sub, vim.log.levels.WARN)
    end
  end, {
    nargs = "*",
    complete = function(_, line)
      local parts = vim.split(line, "%s+", { trimempty = true })
      if #parts <= 2 then
        return { "toggle", "open-plan" }
      end
      return {}
    end,
    desc = "Antigravity (agy) commands: toggle | open-plan [path]",
  })

  vim.cmd([[cnoreabbrev <expr> agy (getcmdtype() == ':' && getcmdline() == 'agy') ? 'Agy' : 'agy']])

  if config.keymap then
    vim.keymap.set("n", config.keymap, M.toggle, {
      desc = "Toggle Antigravity (agy) terminal split",
    })
  end

  if config.plan_keymap then
    vim.keymap.set("n", config.plan_keymap, M.pick_plan, {
      desc = "Open Antigravity plan picker",
    })
  end
end

return M
