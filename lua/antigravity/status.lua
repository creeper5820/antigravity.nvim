local config = require("antigravity.config")
local layout = require("antigravity.layout")

local M = {}

M.ns = vim.api.nvim_create_namespace("AntigravityStatusPanel")
M.syncing = false

M.state = {
  generation = 0,
  win = nil,
  buf = nil,
  agy_win = nil,
  user_hidden = false,
  ipc_dir = nil,
  state_file = nil,
  tmp_file = nil,
  watcher = nil,
  read_timer = nil,
  quota_timer = nil,
  usage_cmd = nil,
  quota_fetching = false,
  quota_pending = false,
  quota_error = nil,
  last_quota_fetch = nil,
  last_render_width = nil,
  last_line_count = 5,
  on_conv_id = nil,
  live = nil,
  quota = nil,
}

local function json_str(v)
  return type(v) == "string" and v ~= "" and v or nil
end

local function json_num(v)
  return type(v) == "number" and v or nil
end

local function json_tbl(v)
  return type(v) == "table" and v or nil
end

local function json_bool(v)
  return type(v) == "boolean" and v or nil
end

local function close_handle(h)
  if h and not h:is_closing() then
    pcall(function()
      h:stop()
    end)
    pcall(function()
      h:close()
    end)
  end
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function is_busy_state(s)
  return s == "working" or s == "thinking" or s == "tool_use" or s == "running"
end

local function blend_rgb(bg_int, fg_int, alpha)
  local br = math.floor(bg_int / 65536) % 256
  local bg = math.floor(bg_int / 256) % 256
  local bb = bg_int % 256
  local fr = math.floor(fg_int / 65536) % 256
  local fg = math.floor(fg_int / 256) % 256
  local fb = fg_int % 256
  local r = math.max(0, math.min(255, math.floor(br + (fr - br) * alpha + 0.5)))
  local g = math.max(0, math.min(255, math.floor(bg + (fg - bg) * alpha + 0.5)))
  local b = math.max(0, math.min(255, math.floor(bb + (fb - bb) * alpha + 0.5)))
  return string.format("#%02x%02x%02x", r, g, b)
end

local function get_hl_resolved(name)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  if ok and type(hl) == "table" then
    return hl
  end
  return {}
end

function M.compute_empty_track_fg(blend)
  local alpha = math.max(0.05, math.min(0.5, tonumber(blend) or 0.16))
  local normal = get_hl_resolved("Normal")
  local is_light = vim.o.background == "light"
  local bg = normal.bg
  local fg = normal.fg

  if type(bg) == "number" and type(fg) == "number" then
    return blend_rgb(bg, fg, alpha)
  end

  local base_bg = is_light and 0xeff1f5 or 0x181825
  if type(fg) == "number" then
    return blend_rgb(base_bg, fg, alpha)
  end
  for _, grp in ipairs({ "Comment", "WinSeparator", "FloatBorder", "NonText" }) do
    local h = get_hl_resolved(grp)
    if type(h.fg) == "number" then
      return blend_rgb(base_bg, h.fg, math.min(0.45, alpha * 2.2))
    end
  end
  return is_light and "#d6d8e0" or "#2d3042"
end

local function resolve_fg(names, fallback)
  for _, name in ipairs(names) do
    local hl = get_hl_resolved(name)
    if type(hl.fg) == "number" then
      return string.format("#%06x", hl.fg)
    end
  end
  return fallback
end

function M.setup_highlights()
  local is_light = vim.o.background == "light"
  local links = {
    AntigravityStatusHeader = "Title",
    AntigravityStatusLabel = "Special",
    AntigravityStatusOk = "DiagnosticOk",
    AntigravityStatusWarn = "DiagnosticWarn",
    AntigravityStatusError = "DiagnosticError",
    AntigravityStatusInfo = "DiagnosticInfo",
  }
  for name, target in pairs(links) do
    vim.api.nvim_set_hl(0, name, { link = target, default = true })
  end

  -- Extract fg only (bg = NONE) so FloatBorder's opaque float background never draws dark boxes around card edges
  local border_fg = resolve_fg({ "FloatBorder", "WinSeparator", "Comment" }, is_light and "#9ca0b0" or "#585b70")
  vim.api.nvim_set_hl(0, "AntigravityStatusBorder", {
    fg = border_fg,
    bg = "NONE",
  })

  -- Keep right-side metrics upright and background-free even when Comment is italic
  local muted_fg = resolve_fg({ "Comment", "NonText" }, is_light and "#7c7f93" or "#7f849c")
  vim.api.nvim_set_hl(0, "AntigravityStatusMuted", {
    fg = muted_fg,
    bg = "NONE",
    italic = false,
  })

  local scfg = config.values.status or {}
  local empty_fg = M.compute_empty_track_fg(scfg.bar_empty_blend)
  vim.api.nvim_set_hl(0, "AntigravityStatusBarEmpty", {
    fg = empty_fg,
    bg = "NONE",
    ctermfg = is_light and 252 or 237,
  })
end

function M.format_tokens(n)
  local num = tonumber(n) or 0
  if num < 0 then
    num = 0
  end
  if num >= 1000000 then
    return string.format("%.1fM", num / 1000000)
  elseif num >= 100000 then
    return string.format("%.0fk", num / 1000)
  elseif num >= 1000 then
    return string.format("%.1fk", num / 1000)
  end
  return tostring(math.floor(num + 0.5))
end

function M.parse_iso8601_utc(str)
  if type(str) ~= "string" then
    return nil
  end
  local y, mo, d, h, mi, s = str:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):(%d%d)")
  if not y then
    return nil
  end
  local local_ts = os.time({
    year = tonumber(y),
    month = tonumber(mo),
    day = tonumber(d),
    hour = tonumber(h),
    min = tonumber(mi),
    sec = tonumber(s),
    isdst = false,
  })
  if not local_ts then
    return nil
  end
  local utc_t = os.date("!*t", local_ts)
  local local_t = os.date("*t", local_ts)
  local offset = os.time(local_t) - os.time(utc_t)
  local sign, oh, om = str:match("([%+%-])(%d%d):?(%d%d)$")
  local tz_sec = 0
  if sign then
    tz_sec = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sign == "+" and 1 or -1)
  end
  return local_ts + offset - tz_sec
end

function M.format_countdown(reset_ts, now)
  if type(reset_ts) ~= "number" then
    return nil
  end
  local diff = math.floor(reset_ts - (now or os.time()))
  if diff <= 0 then
    return "now"
  end
  if diff < 3600 then
    return string.format("%dm", math.max(1, math.ceil(diff / 60)))
  end
  if diff < 86400 then
    local hrs = math.floor(diff / 3600)
    local mins = math.floor((diff % 3600) / 60)
    if mins == 0 then
      return string.format("%dh", hrs)
    end
    return string.format("%dh%02dm", hrs, mins)
  end
  local days = math.floor(diff / 86400)
  local hrs = math.floor((diff % 86400) / 3600)
  if hrs == 0 then
    return string.format("%dd", days)
  end
  return string.format("%dd%dh", days, hrs)
end

local function truncate_display(str, max_cols)
  if max_cols <= 0 then
    return ""
  end
  if vim.fn.strdisplaywidth(str) <= max_cols then
    return str
  end
  if max_cols == 1 then
    return "…"
  end
  local chars = vim.fn.strcharlen(str)
  local out = ""
  local w = 0
  for i = 0, chars - 1 do
    local ch = vim.fn.strcharpart(str, i, 1)
    local cw = vim.fn.strdisplaywidth(ch)
    if w + cw > max_cols - 1 then
      break
    end
    out = out .. ch
    w = w + cw
  end
  return out .. "…"
end

local function new_line()
  return { parts = {}, hls = {}, byte_len = 0, disp_len = 0 }
end

local function add_seg(line, text, hl)
  if not text or text == "" then
    return
  end
  local s = tostring(text)
  local start_col = line.byte_len
  local blen = #s
  table.insert(line.parts, s)
  if hl then
    table.insert(line.hls, { start_col, start_col + blen, hl })
  end
  line.byte_len = start_col + blen
  line.disp_len = line.disp_len + vim.fn.strdisplaywidth(s)
end

local function ctx_hl(pct)
  if pct >= 85 then
    return "AntigravityStatusError"
  elseif pct >= 60 then
    return "AntigravityStatusWarn"
  end
  return "AntigravityStatusOk"
end

local function quota_hl(rem_pct)
  if rem_pct <= 15 then
    return "AntigravityStatusError"
  elseif rem_pct <= 40 then
    return "AntigravityStatusWarn"
  end
  return "AntigravityStatusOk"
end

local function add_bar(line, pct, bar_cols, hl_filled, bar_filled, bar_empty)
  local glyph_w = math.max(1, vim.fn.strdisplaywidth(bar_filled))
  local count = math.max(1, math.floor(bar_cols / glyph_w))
  local clamped = math.max(0, math.min(100, tonumber(pct) or 0))
  local filled = math.floor(clamped / 100 * count + 0.5)
  if clamped > 0 and filled == 0 then
    filled = 1
  end
  local empty = math.max(0, count - filled)
  if filled > 0 then
    add_seg(line, string.rep(bar_filled, filled), hl_filled)
  end
  if empty > 0 then
    add_seg(line, string.rep(bar_empty, empty), "AntigravityStatusBarEmpty")
  end
end

local function group_short_label(name)
  local lower = (name or ""):lower()
  if lower:find("gemini", 1, true) then
    return "Gem"
  elseif lower:find("claude", 1, true) or lower:find("gpt", 1, true) or lower:find("3p", 1, true) then
    return "3P"
  end
  local first = (name or "Qta"):match("^(%S+)") or "Qta"
  return truncate_display(first, 3)
end

function M.select_quota_groups(groups, live, show_all)
  if type(groups) ~= "table" or #groups == 0 then
    return {}
  end
  if show_all then
    return groups
  end
  local model_tbl = json_tbl(live and live.model)
  local raw_model = json_str(model_tbl and model_tbl.display_name) or json_str(model_tbl and model_tbl.id) or ""
  local base_model = vim.trim(raw_model:gsub("%s*%b()", "")):lower()

  if base_model ~= "" then
    for _, g in ipairs(groups) do
      local desc = (json_str(g.description) or ""):lower()
      if desc ~= "" and desc:find(base_model, 1, true) then
        return { g }
      end
    end
    local want_3p = base_model:find("claude", 1, true)
      or base_model:find("gpt", 1, true)
      or base_model:find("opus", 1, true)
      or base_model:find("sonnet", 1, true)
    local want_gemini = base_model:find("gemini", 1, true) or base_model:find("orchestrator", 1, true)
    for _, g in ipairs(groups) do
      local gname = (json_str(g.name) or ""):lower()
      if want_3p and (gname:find("claude", 1, true) or gname:find("gpt", 1, true)) then
        return { g }
      elseif want_gemini and gname:find("gemini", 1, true) then
        return { g }
      end
    end
  end

  return { groups[1] }
end

function M.parse_usage_json(raw)
  if type(raw) ~= "string" or vim.trim(raw) == "" then
    return nil, "empty output"
  end
  local ok, decoded = pcall(vim.json.decode, raw)
  if not ok or type(decoded) ~= "table" then
    return nil, "invalid json"
  end
  local cmd_tbl = json_tbl(decoded.command)
  local data_tbl = json_tbl(cmd_tbl and cmd_tbl.data) or json_tbl(decoded.data)
  local raw_groups = json_tbl(data_tbl and data_tbl.groups)
  if not raw_groups then
    return nil, "missing quota groups"
  end
  local groups = {}
  for _, g in ipairs(raw_groups) do
    if type(g) == "table" then
      local entry = {
        name = json_str(g.name) or "Quota",
        description = json_str(g.description) or "",
        five_hour = nil,
        weekly = nil,
      }
      local buckets = json_tbl(g.buckets) or {}
      for _, b in ipairs(buckets) do
        if type(b) == "table" then
          local win_kind = json_str(b.window) or ""
          local bid = (json_str(b.id) or ""):lower()
          local frac = json_num(b.remaining_fraction)
          if frac ~= nil then
            local bucket = {
              id = bid,
              pct = math.floor(math.max(0, math.min(1, frac)) * 100 + 0.5),
              reset_time = json_str(b.reset_time),
              reset_ts = M.parse_iso8601_utc(json_str(b.reset_time)),
            }
            if win_kind == "5h" or bid:find("5h", 1, true) then
              entry.five_hour = bucket
            elseif win_kind == "weekly" or bid:find("weekly", 1, true) then
              entry.weekly = bucket
            end
          end
        end
      end
      if entry.five_hour or entry.weekly then
        table.insert(groups, entry)
      end
    end
  end
  return { groups = groups }, nil
end

local function pad_right_display(str, target_cols)
  local w = vim.fn.strdisplaywidth(str)
  if w >= target_cols then
    return str
  end
  return str .. string.rep(" ", target_cols - w)
end

local function pad_left_display(str, target_cols)
  local w = vim.fn.strdisplaywidth(str)
  if w >= target_cols then
    return str
  end
  return string.rep(" ", target_cols - w) .. str
end

function M.build_lines(st, width, cfg_status, now)
  cfg_status = cfg_status or config.values.status
  now = now or os.time()
  width = math.max(16, tonumber(width) or 64)

  local bar_filled = cfg_status.bar_filled or "■"
  local bar_empty = cfg_status.bar_empty or "■"
  local max_bar = math.max(4, tonumber(cfg_status.max_bar_width) or 48)
  local live = json_tbl(st.live)

  local side_pad = width >= 44 and 2 or 1
  local inner_w = math.max(12, width - 2 - side_pad * 2)
  local wide_labels = inner_w >= 46

  local built = {}

  -- Line 1: Rounded top border with embedded model title & live agent state
  do
    local model_tbl = json_tbl(live and live.model)
    local model_name = json_str(model_tbl and model_tbl.display_name)
      or json_str(model_tbl and model_tbl.id)
      or "Antigravity"

    local agent_state = json_str(live and live.agent_state)
    local state_icon, state_label, state_hl
    if agent_state == "idle" then
      state_icon, state_label, state_hl = "●", "idle", "AntigravityStatusOk"
    elseif is_busy_state(agent_state) then
      state_icon, state_label, state_hl = "◐", agent_state, "AntigravityStatusWarn"
    elseif agent_state == "authenticating" then
      state_icon, state_label, state_hl = "○", "auth", "AntigravityStatusMuted"
    elseif agent_state == "exited" then
      state_icon, state_label, state_hl = "○", "exited", "AntigravityStatusMuted"
    else
      state_icon, state_label, state_hl = "○", "init", "AntigravityStatusMuted"
    end

    local sb = json_tbl(live and live.sandbox)
    local show_sb = json_bool(sb and sb.enabled) and width >= 40

    local left_text = "󰚩 " .. model_name
    local state_text = state_icon .. " " .. state_label
    local max_content = math.max(4, width - 9) -- "╭─ " (3) + " ─ " (3 min) + " ─╮" (3)

    local function right_width()
      return vim.fn.strdisplaywidth(state_text) + (show_sb and 2 or 0)
    end

    if vim.fn.strdisplaywidth(left_text) + right_width() > max_content and show_sb then
      show_sb = false
    end
    if vim.fn.strdisplaywidth(left_text) + right_width() > max_content then
      left_text = "󰚩 " .. model_name:gsub("^Gemini%s+", "")
    end
    if vim.fn.strdisplaywidth(left_text) + right_width() > max_content and width < 32 then
      state_text = state_icon
    end

    local rw = right_width()
    local avail_left = math.max(2, max_content - rw)
    left_text = truncate_display(left_text, avail_left)
    local lw = vim.fn.strdisplaywidth(left_text)
    local fill = math.max(1, width - 8 - lw - rw)

    local line = new_line()
    add_seg(line, "╭─ ", "AntigravityStatusBorder")
    add_seg(line, left_text, "AntigravityStatusHeader")
    add_seg(line, " " .. string.rep("─", fill) .. " ", "AntigravityStatusBorder")
    add_seg(line, state_text, state_hl)
    if show_sb then
      add_seg(line, " 󰒃", "AntigravityStatusInfo")
    end
    add_seg(line, " ─╮", "AntigravityStatusBorder")
    table.insert(built, line)
  end

  -- Interior metric rows: Context + vertical 5h / 1w quota bars
  local rows = {}

  -- Row: Context
  do
    local cw = json_tbl(live and live.context_window)
    local used_pct = math.floor(math.max(0, math.min(100, json_num(cw and cw.used_percentage) or 0)) + 0.5)
    local max_tokens = json_num(cw and cw.context_window_size) or 0
    local cur_tokens = 0
    local cu = json_tbl(cw and cw.current_usage)
    if cu then
      local direct_total = json_num(cu.total_tokens)
      if direct_total and direct_total > 0 then
        cur_tokens = direct_total
      else
        cur_tokens = (json_num(cu.input_tokens) or 0)
          + (json_num(cu.cache_creation_input_tokens) or 0)
          + (json_num(cu.cache_read_input_tokens) or json_num(cu.cache_read_tokens) or 0)
      end
    end
    if cur_tokens == 0 and max_tokens > 0 and used_pct > 0 then
      cur_tokens = math.floor(max_tokens * used_pct / 100 + 0.5)
    end

    local detail
    if max_tokens > 0 then
      detail = wide_labels and string.format("%s / %s", M.format_tokens(cur_tokens), M.format_tokens(max_tokens))
        or string.format("%s/%s", M.format_tokens(cur_tokens), M.format_tokens(max_tokens))
    else
      detail = "—"
    end

    table.insert(rows, {
      label = wide_labels and "Context" or "Ctx",
      pct = used_pct,
      pct_text = string.format("%3d%%", used_pct),
      hl = ctx_hl(used_pct),
      detail = detail,
    })
  end

  -- Rows: Quota 5h & 1w stacked vertically
  do
    local q = json_tbl(st.quota)
    local selected = M.select_quota_groups(q and q.groups or {}, live, cfg_status.show_all_groups)
    local multi = #selected > 1

    if #selected > 0 then
      for _, g in ipairs(selected) do
        local prefix = multi and (group_short_label(g.name) .. " ") or (wide_labels and "Quota " or "")
        local b5 = g.five_hour
        local bw = g.weekly
        if b5 then
          table.insert(rows, {
            label = prefix .. "5h",
            pct = b5.pct,
            pct_text = string.format("%3d%%", b5.pct),
            hl = quota_hl(b5.pct),
            detail = M.format_countdown(b5.reset_ts, now) or "—",
          })
        end
        if bw then
          table.insert(rows, {
            label = prefix .. "1w",
            pct = bw.pct,
            pct_text = string.format("%3d%%", bw.pct),
            hl = quota_hl(bw.pct),
            detail = M.format_countdown(bw.reset_ts, now) or "—",
          })
        end
      end
    else
      local prefix = wide_labels and "Quota " or ""
      local placeholder = st.quota_fetching and "fetching…" or (st.quota_error and "unavailable" or "—")
      for _, win_label in ipairs({ "5h", "1w" }) do
        table.insert(rows, {
          label = prefix .. win_label,
          pct = 0,
          pct_text = "   —",
          hl = "AntigravityStatusMuted",
          detail = placeholder,
        })
      end
    end
  end

  -- Shared column widths inside inner_w with capped golden bar length + elastic right gap
  local max_label_w = 0
  local max_detail_w = 0
  for _, row in ipairs(rows) do
    max_label_w = math.max(max_label_w, vim.fn.strdisplaywidth(row.label))
    max_detail_w = math.max(max_detail_w, vim.fn.strdisplaywidth(row.detail))
  end

  local show_detail = inner_w >= 34
  local label_gap = inner_w >= 36 and 2 or 1
  local label_col_w = max_label_w + label_gap
  local pct_gap = wide_labels and 3 or (inner_w >= 34 and 2 or 1)
  local pct_col_w = 4
  local detail_gap = show_detail and 2 or 0
  local detail_col_w = show_detail and math.max(6, max_detail_w) or 0

  local avail_bar = inner_w - label_col_w - pct_gap - pct_col_w - detail_gap - detail_col_w
  if show_detail and avail_bar < 6 then
    show_detail = false
    detail_gap = 0
    detail_col_w = 0
    avail_bar = inner_w - label_col_w - pct_gap - pct_col_w
  end

  local bar_cols = math.max(4, math.min(max_bar, avail_bar))
  local glyph_w = math.max(1, vim.fn.strdisplaywidth(bar_filled))
  local bar_count = math.max(1, math.floor(bar_cols / glyph_w))
  local actual_bar_w = bar_count * glyph_w
  local elastic = math.max(0, inner_w - (label_col_w + actual_bar_w + pct_gap + pct_col_w + detail_gap + detail_col_w))

  local pad_str = string.rep(" ", side_pad)
  for _, row in ipairs(rows) do
    local line = new_line()
    add_seg(line, "│", "AntigravityStatusBorder")
    add_seg(line, pad_str, nil)
    add_seg(line, pad_right_display(row.label, label_col_w), "AntigravityStatusLabel")
    add_bar(line, row.pct, actual_bar_w, row.hl, bar_filled, bar_empty)
    add_seg(line, string.rep(" ", pct_gap + (show_detail and 0 or elastic)), nil)
    add_seg(line, row.pct_text, row.hl)
    if show_detail then
      add_seg(line, string.rep(" ", detail_gap + elastic), nil)
      add_seg(line, pad_left_display(row.detail, detail_col_w), "AntigravityStatusMuted")
    end
    add_seg(line, pad_str, nil)
    add_seg(line, "│", "AntigravityStatusBorder")
    table.insert(built, line)
  end

  -- Last Line: Clean rounded bottom closure (C2 minimal footer)
  do
    local line = new_line()
    add_seg(line, "╰" .. string.rep("─", math.max(0, width - 2)) .. "╯", "AntigravityStatusBorder")
    table.insert(built, line)
  end

  local lines = {}
  local highlights = {}
  for idx, entry in ipairs(built) do
    table.insert(lines, table.concat(entry.parts))
    for _, h in ipairs(entry.hls) do
      table.insert(highlights, { idx - 1, h[1], h[2], h[3] })
    end
  end

  return { lines = lines, highlights = highlights }
end

local function read_existing_statusline(settings_file)
  if type(settings_file) ~= "string" or settings_file == "" then
    return nil
  end
  if vim.fn.filereadable(settings_file) ~= 1 then
    return nil
  end
  local ok_read, flines = pcall(vim.fn.readfile, settings_file)
  if not ok_read or not flines then
    return nil
  end
  local ok_dec, decoded = pcall(vim.json.decode, table.concat(flines, "\n"))
  if not ok_dec or type(decoded) ~= "table" then
    return nil
  end
  local sl = json_tbl(decoded.statusLine)
  if not sl then
    return nil
  end
  if sl.enabled == false then
    return nil
  end
  if sl.type ~= nil and sl.type ~= "command" then
    return nil
  end
  local cmd = json_str(sl.command)
  if not cmd then
    return nil
  end
  return {
    command = cmd,
    stack_with_default = sl.stack_with_default,
  }
end

local function normalize_usage_cmd(usage_cmd, agy_exe)
  if type(usage_cmd) == "table" and #usage_cmd > 0 then
    return vim.deepcopy(usage_cmd)
  elseif type(usage_cmd) == "string" and vim.trim(usage_cmd) ~= "" then
    return { vim.o.shell, vim.o.shellcmdflag, usage_cmd }
  elseif type(agy_exe) == "string" and agy_exe ~= "" then
    return { agy_exe, "usage", "--json" }
  end
  return nil
end

function M.prepare_launch(raw_cmd)
  local cfg = config.values
  local scfg = cfg.status or {}

  M.state.generation = (M.state.generation or 0) + 1
  local gen = M.state.generation

  -- Clean up any previous IPC directory from an earlier agy instance
  M.stop_watcher()
  M.stop_quota_timer()
  if M.state.ipc_dir then
    pcall(vim.fn.delete, M.state.ipc_dir, "rf")
    M.state.ipc_dir = nil
    M.state.state_file = nil
    M.state.tmp_file = nil
  end

  M.state.live = nil
  M.state.quota = nil
  M.state.quota_fetching = false
  M.state.quota_pending = false
  M.state.quota_error = nil
  M.state.last_quota_fetch = nil
  M.state.user_hidden = false

  if not scfg.enabled then
    M.state.usage_cmd = nil
    return raw_cmd, gen
  end

  -- Always allocate an isolated IPC directory when status panel is enabled
  local dir = vim.fn.tempname() .. "_agy_status"
  vim.fn.mkdir(dir, "p", tonumber("0700", 8))
  M.state.ipc_dir = dir
  M.state.state_file = dir .. "/state.json"
  M.state.tmp_file = dir .. "/state.json.tmp"

  local parts
  if type(raw_cmd) == "string" then
    parts = vim.split(vim.trim(raw_cmd), "%s+", { trimempty = true })
  elseif type(raw_cmd) == "table" then
    parts = vim.deepcopy(raw_cmd)
  else
    return raw_cmd, gen
  end

  local exe = parts[1]
  local is_agy = type(exe) == "string" and vim.fn.fnamemodify(exe, ":t") == "agy"
  M.state.usage_cmd = normalize_usage_cmd(scfg.usage_cmd, is_agy and exe or nil)

  if not is_agy or scfg.inject_statusline == false then
    return raw_cmd, gen
  end

  for _, arg in ipairs(parts) do
    if arg == "--settings" or (type(arg) == "string" and arg:match("^%-%-settings=")) then
      return raw_cmd, gen
    end
  end

  local existing = read_existing_statusline(scfg.settings_file)
  local collector_cmd
  local stack_with_default = scfg.stack_with_default ~= false

  if existing then
    collector_cmd = string.format(
      "cat > %s && mv -f %s %s && sh -c %s < %s",
      shell_quote(M.state.tmp_file),
      shell_quote(M.state.tmp_file),
      shell_quote(M.state.state_file),
      shell_quote(existing.command),
      shell_quote(M.state.state_file)
    )
    if existing.stack_with_default ~= nil then
      stack_with_default = existing.stack_with_default
    end
  else
    collector_cmd = string.format(
      "cat > %s && mv -f %s %s",
      shell_quote(M.state.tmp_file),
      shell_quote(M.state.tmp_file),
      shell_quote(M.state.state_file)
    )
  end

  local settings_json = vim.json.encode({
    statusLine = {
      type = "command",
      command = collector_cmd,
      enabled = true,
      padding = 0,
      stack_with_default = stack_with_default,
    },
  })

  table.insert(parts, "--settings")
  table.insert(parts, settings_json)
  return parts, gen
end

function M.on_live_data(data)
  if type(data) ~= "table" then
    return
  end
  local prev_agent_state = json_str(M.state.live and M.state.live.agent_state)
  local next_agent_state = json_str(data.agent_state)
  M.state.live = data

  local conv_id = json_str(data.conversation_id) or json_str(data.session_id)
  if conv_id and M.state.on_conv_id then
    pcall(M.state.on_conv_id, conv_id)
  end

  M.render()

  -- Trigger debounced quota refresh when a turn completes (busy -> idle)
  if is_busy_state(prev_agent_state) and next_agent_state == "idle" then
    local debounce = tonumber((config.values.status or {}).quota_debounce) or 10
    local elapsed = os.time() - (M.state.last_quota_fetch or 0)
    if elapsed >= debounce then
      if M.state.quota_fetching then
        M.state.quota_pending = true
      else
        M.refresh_quota(false)
      end
    end
  end
end

local function read_state_file()
  local path = M.state.state_file
  if not path or vim.fn.filereadable(path) ~= 1 then
    return
  end
  local ok_read, lines = pcall(vim.fn.readfile, path)
  if not ok_read or not lines or #lines == 0 then
    return
  end
  local raw = table.concat(lines, "\n")
  if vim.trim(raw) == "" then
    return
  end
  local ok_dec, decoded = pcall(vim.json.decode, raw)
  if ok_dec and type(decoded) == "table" then
    M.on_live_data(decoded)
  end
end

function M.start_watcher(on_conv_id)
  M.stop_watcher()
  M.state.on_conv_id = on_conv_id
  local dir = M.state.ipc_dir
  if not dir or vim.fn.isdirectory(dir) ~= 1 then
    return
  end

  local watcher = vim.uv.new_fs_event()
  if not watcher then
    return
  end
  local read_timer = vim.uv.new_timer()
  M.state.watcher = watcher
  M.state.read_timer = read_timer

  local function schedule_read()
    if not read_timer or read_timer:is_closing() then
      return
    end
    pcall(function()
      read_timer:stop()
      read_timer:start(30, 0, function()
        vim.schedule(read_state_file)
      end)
    end)
  end

  watcher:start(dir, {}, function(err, filename)
    if err then
      return
    end
    if filename and filename ~= "state.json" then
      return
    end
    schedule_read()
  end)

  -- In case state.json was already written before watcher attached
  if M.state.state_file and vim.fn.filereadable(M.state.state_file) == 1 then
    vim.schedule(read_state_file)
  end
end

function M.stop_watcher()
  close_handle(M.state.read_timer)
  close_handle(M.state.watcher)
  M.state.read_timer = nil
  M.state.watcher = nil
end

function M.refresh_quota(force)
  local cmd = M.state.usage_cmd
  if not cmd then
    return false
  end
  if M.state.quota_fetching then
    if force then
      M.state.quota_pending = true
    end
    return false
  end
  M.state.quota_fetching = true
  M.state.quota_pending = false
  M.render()

  vim.system(cmd, { text = true }, function(res)
    vim.schedule(function()
      M.state.quota_fetching = false
      if res.code == 0 and res.stdout and vim.trim(res.stdout) ~= "" then
        local parsed, err = M.parse_usage_json(res.stdout)
        if parsed then
          M.state.quota = parsed
          M.state.quota_error = nil
          M.state.last_quota_fetch = os.time()
        else
          M.state.quota_error = err or "parse error"
        end
      else
        M.state.quota_error = "usage failed"
      end
      M.render()
      if M.state.quota_pending and M.is_open() then
        M.state.quota_pending = false
        M.refresh_quota(false)
      end
    end)
  end)
  return true
end

function M.start_quota_timer()
  M.stop_quota_timer()
  local scfg = config.values.status or {}
  local interval = tonumber(scfg.quota_interval)
  if not interval or interval <= 0 or not M.state.usage_cmd then
    return
  end
  local timer = vim.uv.new_timer()
  if not timer then
    return
  end
  M.state.quota_timer = timer
  local ms = math.floor(interval * 1000)
  timer:start(ms, ms, function()
    vim.schedule(function()
      if M.is_open() then
        M.refresh_quota(false)
      end
    end)
  end)
end

function M.stop_quota_timer()
  close_handle(M.state.quota_timer)
  M.state.quota_timer = nil
end

local function ensure_buf()
  if M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf) then
    return M.state.buf
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "antigravity_status"
  vim.b[buf].is_antigravity_status = true
  pcall(vim.api.nvim_buf_set_name, buf, "antigravity-status://panel")

  vim.keymap.set("n", "r", function()
    M.refresh_quota(true)
  end, { buffer = buf, silent = true, desc = "Refresh Antigravity quota status" })

  vim.keymap.set("n", "q", function()
    M.state.user_hidden = true
    M.close({ return_to_agy = true })
  end, { buffer = buf, silent = true, desc = "Hide Antigravity status window" })

  M.state.buf = buf
  return buf
end

local function set_wo_if_diff(win, opt, val)
  if vim.wo[win][opt] ~= val then
    vim.wo[win][opt] = val
  end
end

local function with_fillchar(fc, key, val)
  local parts = {}
  local found = false
  for item in (fc or ""):gmatch("[^,]+") do
    local k = item:match("^([^:]+):")
    if k == key then
      table.insert(parts, key .. ":" .. val)
      found = true
    elseif item ~= "" then
      table.insert(parts, item)
    end
  end
  if not found then
    table.insert(parts, key .. ":" .. val)
  end
  return table.concat(parts, ",")
end

local function sync_agy_separator(agy_win, hide)
  if not (agy_win and vim.api.nvim_win_is_valid(agy_win)) then
    return
  end
  local scfg = config.values.status or {}
  if hide then
    if not scfg.hide_split_separator then
      return
    end
    if vim.w[agy_win].agy_status_orig_fillchars == nil then
      vim.w[agy_win].agy_status_orig_fillchars = vim.wo[agy_win].fillchars
    end
    vim.wo[agy_win].fillchars = with_fillchar(vim.wo[agy_win].fillchars, "horiz", " ")
  elseif vim.w[agy_win].agy_status_orig_fillchars ~= nil then
    vim.wo[agy_win].fillchars = vim.w[agy_win].agy_status_orig_fillchars
    vim.w[agy_win].agy_status_orig_fillchars = nil
  end
end

function M.configure_win(win)
  local cfg = config.values
  vim.w[win].is_antigravity_status = true
  set_wo_if_diff(win, "winfixheight", true)
  set_wo_if_diff(win, "winfixwidth", true)
  pcall(set_wo_if_diff, win, "winfixbuf", true)
  set_wo_if_diff(win, "number", false)
  set_wo_if_diff(win, "relativenumber", false)
  set_wo_if_diff(win, "signcolumn", "no")
  set_wo_if_diff(win, "statuscolumn", "")
  set_wo_if_diff(win, "winbar", "")
  set_wo_if_diff(win, "cursorline", false)
  set_wo_if_diff(win, "list", false)
  set_wo_if_diff(win, "wrap", false)
  set_wo_if_diff(win, "spell", false)
  set_wo_if_diff(win, "sidescrolloff", 0)
  set_wo_if_diff(win, "scrolloff", 0)
  set_wo_if_diff(win, "fillchars", "eob: ")
  local pad = math.min(math.max(math.floor(tonumber(cfg.padding_left) or 0), 0), 9)
  set_wo_if_diff(win, "foldcolumn", tostring(pad))
  if pad > 0 then
    set_wo_if_diff(win, "winhighlight", "FoldColumn:Normal")
  end
end

local function desired_height(line_count)
  local scfg = config.values.status or {}
  local max_h = math.max(1, vim.o.lines - 6)
  if type(scfg.height) == "number" and scfg.height > 0 then
    return math.min(math.floor(scfg.height), max_h)
  end
  local n = tonumber(line_count) or M.state.last_line_count or 5
  return math.min(math.max(3, math.min(8, n)), max_h)
end

function M.win_id()
  if M.state.win and vim.api.nvim_win_is_valid(M.state.win) then
    return M.state.win
  end
  return nil
end

function M.buf_id()
  if M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf) then
    return M.state.buf
  end
  return nil
end

function M.is_open()
  return M.win_id() ~= nil
end

function M.is_user_hidden()
  return M.state.user_hidden == true
end

function M.state_dir()
  return M.state.ipc_dir
end

function M.state_file()
  return M.state.state_file
end

function M.render()
  local buf = M.buf_id()
  if not buf then
    return
  end
  local win = M.win_id()
  local pad = math.min(math.max(math.floor(tonumber(config.values.padding_left) or 0), 0), 9)
  local win_w = win and vim.api.nvim_win_get_width(win) or 64
  local pad_right = win_w >= 28 and pad or math.min(1, pad)
  local text_w = math.max(16, win_w - pad - pad_right)

  local rendered = M.build_lines(M.state, text_w, config.values.status)
  M.state.last_render_width = win_w
  M.state.last_line_count = #rendered.lines

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rendered.lines)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  for _, h in ipairs(rendered.highlights) do
    pcall(vim.api.nvim_buf_set_extmark, buf, M.ns, h[1], h[2], {
      end_col = h[3],
      hl_group = h[4],
    })
  end

  if win and (config.values.status or {}).height == "auto" then
    local target_h = desired_height(#rendered.lines)
    if vim.api.nvim_win_get_height(win) ~= target_h then
      M.syncing = true
      layout.lock_layout(80)
      pcall(vim.api.nvim_win_set_height, win, target_h)
      M.syncing = false
    end
  end
end

function M.open(agy_win)
  if not (agy_win and vim.api.nvim_win_is_valid(agy_win)) then
    return nil
  end
  M.state.agy_win = agy_win
  M.state.user_hidden = false

  local existing = M.win_id()
  if existing then
    sync_agy_separator(agy_win, true)
    M.configure_win(existing)
    M.render()
    M.start_quota_timer()
    return existing
  end

  local buf = ensure_buf()
  local target_h = desired_height(M.state.last_line_count)

  M.syncing = true
  layout.lock_layout(120)
  local ok, win = pcall(vim.api.nvim_open_win, buf, false, {
    split = "below",
    win = agy_win,
    height = target_h,
  })
  if ok and win and vim.api.nvim_win_is_valid(win) then
    M.state.win = win
    M.configure_win(win)
    sync_agy_separator(agy_win, true)
  end
  M.syncing = false

  if not M.is_open() then
    return nil
  end

  M.render()
  M.start_quota_timer()

  local interval = tonumber((config.values.status or {}).quota_interval) or 60
  local stale = not M.state.last_quota_fetch
    or (interval > 0 and (os.time() - M.state.last_quota_fetch) >= interval)
  if stale then
    M.refresh_quota(false)
  end

  return M.state.win
end

function M.close(opts)
  opts = opts or {}
  M.stop_quota_timer()
  local agy_win = M.state.agy_win
  sync_agy_separator(agy_win, false)
  local win = M.win_id()
  if not win then
    M.state.win = nil
    return
  end
  local was_current = vim.api.nvim_get_current_win() == win

  M.syncing = true
  layout.lock_layout(120)
  pcall(vim.api.nvim_win_close, win, true)
  M.state.win = nil
  if was_current and opts.return_to_agy and agy_win and vim.api.nvim_win_is_valid(agy_win) then
    pcall(vim.api.nvim_set_current_win, agy_win)
  end
  M.syncing = false
end

function M.toggle(agy_win)
  if M.is_open() then
    M.state.user_hidden = true
    M.close({ return_to_agy = true })
    return false
  end
  if not (agy_win and vim.api.nvim_win_is_valid(agy_win)) then
    vim.notify("Agy window is not open", vim.log.levels.INFO)
    return false
  end
  return M.open(agy_win) ~= nil
end

function M.restore_height()
  local win = M.win_id()
  if not win then
    return
  end
  local target_h = desired_height(M.state.last_line_count)
  if vim.api.nvim_win_get_height(win) ~= target_h then
    M.syncing = true
    pcall(vim.api.nvim_win_set_height, win, target_h)
    M.syncing = false
  end
  if vim.api.nvim_win_get_width(win) ~= M.state.last_render_width then
    M.render()
  end
end

function M.on_win_closed(closed_win)
  if closed_win and closed_win == M.state.win then
    M.state.win = nil
    M.stop_quota_timer()
    sync_agy_separator(M.state.agy_win, false)
  end
end

function M.on_agy_exit(gen)
  if gen and gen ~= M.state.generation then
    return
  end
  M.stop_watcher()
  M.stop_quota_timer()
  if M.state.ipc_dir then
    pcall(vim.fn.delete, M.state.ipc_dir, "rf")
    M.state.ipc_dir = nil
    M.state.state_file = nil
    M.state.tmp_file = nil
  end
  if M.state.live then
    M.state.live.agent_state = "exited"
    M.render()
  end
end

function M.cleanup()
  M.stop_watcher()
  M.stop_quota_timer()
  M.close()
  if M.state.ipc_dir then
    pcall(vim.fn.delete, M.state.ipc_dir, "rf")
    M.state.ipc_dir = nil
    M.state.state_file = nil
    M.state.tmp_file = nil
  end
  if M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf) then
    pcall(vim.api.nvim_buf_delete, M.state.buf, { force = true })
  end
  M.state.buf = nil
  M.state.agy_win = nil
  M.state.live = nil
  M.state.quota = nil
  M.state.quota_fetching = false
  M.state.quota_pending = false
  M.state.quota_error = nil
  M.state.last_quota_fetch = nil
  M.state.user_hidden = false
  M.state.usage_cmd = nil
end

return M
