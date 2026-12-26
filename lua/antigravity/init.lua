local M = {}

local defaults = {
  cmd = "agy",
  position = "botright",
  default_width_ratio = 0.4,
  min_width = 20,
  state_file = vim.fn.stdpath("state") .. "/antigravity_win_width",
  keymap = "<leader>ta",
  plan_keymap = "<leader>tp",
  brain_dir = vim.fn.expand("~/.gemini/antigravity-cli/brain"),
  auto_open_plan = true,
}

local config = vim.deepcopy(defaults)
local comment_ns = vim.api.nvim_create_namespace("AntigravityPlanComments")
local last_opened_mtime = {}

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

local function find_main_win()
  local skip_ft = {
    snacks_picker_list = true,
    snacks_layout_box = true,
    ["neo-tree"] = true,
    NvimTree = true,
  }
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local win_cfg = vim.api.nvim_win_get_config(win)
    local buf = vim.api.nvim_win_get_buf(win)
    local bt = vim.bo[buf].buftype
    local ft = vim.bo[buf].filetype
    if win_cfg.relative == "" and bt == "" and not skip_ft[ft] then
      return win
    end
  end
  return nil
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
        { { string.format("  💬 [%s] %s", range_label, item.text), "DiagnosticInfo" } },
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
  vim.bo[buf].buflisted = true
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].readonly = true
  vim.bo[buf].modifiable = false

  local ok_rm, rm = pcall(require, "render-markdown")
  if ok_rm then
    if type(rm.buf_enable) == "function" then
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
    vim.b[buf].agy_plan_comments = nil
    vim.cmd("bdelete!")
  end, { buffer = buf, desc = "Submit plan review to agy" })

  vim.keymap.set("n", "q", function()
    local choice = vim.fn.confirm("Quit plan review without submitting?", "&Yes\n&No", 2)
    if choice ~= 1 then
      return
    end
    vim.b[buf].agy_plan_comments = nil
    vim.cmd("bdelete!")
  end, { buffer = buf, desc = "Quit plan review" })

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
      save_width(vim.api.nvim_win_get_width(win))
      vim.api.nvim_win_close(win, false)
      return
    end
    vim.cmd(config.position .. " vsplit")
    local new_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(new_win, buf)
    vim.api.nvim_win_set_width(new_win, load_width())
    vim.cmd("startinsert")
    return
  end

  vim.cmd(config.position .. " vsplit")
  local new_win = vim.api.nvim_get_current_win()
  local new_buf = vim.api.nvim_create_buf(true, false)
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
  vim.bo[new_buf].buflisted = true
  vim.api.nvim_win_set_width(new_win, load_width())
  vim.cmd("startinsert")
end

function M.setup(opts)
  config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})

  local group = vim.api.nvim_create_augroup("AntigravityWindowWidth", { clear = true })
  vim.api.nvim_create_autocmd("WinResized", {
    group = group,
    callback = function()
      local wins = vim.v.event and vim.v.event.windows or { vim.api.nvim_get_current_win() }
      for _, win in ipairs(wins) do
        if vim.api.nvim_win_is_valid(win) then
          local buf = vim.api.nvim_win_get_buf(win)
          if vim.b[buf].is_antigravity_terminal then
            save_width(vim.api.nvim_win_get_width(win))
          end
        end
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
