local agy = require("antigravity")
local layout = require("antigravity.layout")
local status = require("antigravity.status")
local terminal = require("antigravity.terminal")

local function reset_editor()
  status.cleanup()
  layout.clear_plan_margins()
  vim.cmd("silent! tabonly! | silent! only!")
  pcall(function()
    vim.wo.winfixbuf = false
    vim.wo.winfixwidth = false
    vim.wo.winfixheight = false
  end)
  vim.cmd("enew!")
  local cur = vim.api.nvim_get_current_buf()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= cur and vim.api.nvim_buf_is_valid(b) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
end

local function sample_usage_json(reset_5h, reset_wk)
  return vim.json.encode({
    conversation_id = "",
    status = "SUCCESS",
    command = {
      name = "usage",
      data = {
        groups = {
          {
            name = "Gemini Models",
            description = "Models within this group: Gemini Neon, Gemini Carbon, Gemini Helium, Gemini Hydrogen",
            buckets = {
              {
                id = "gemini-weekly",
                name = "Weekly Limit Remaining",
                window = "weekly",
                remaining_fraction = 0.70,
                reset_time = reset_wk,
              },
              {
                id = "gemini-5h",
                name = "Five Hour Limit Remaining",
                window = "5h",
                remaining_fraction = 0.58,
                reset_time = reset_5h,
              },
            },
          },
          {
            name = "Claude and GPT models",
            description = "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5",
            buckets = {
              {
                id = "3p-weekly",
                name = "Weekly Limit Remaining",
                window = "weekly",
                remaining_fraction = 1.0,
              },
              {
                id = "3p-5h",
                name = "Five Hour Limit Remaining",
                window = "5h",
                remaining_fraction = 0.92,
              },
            },
          },
        },
      },
    },
  })
end

return {
  {
    name = "status window splits below agy with shared width, fixed attrs, and no focus steal",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "72" }, state_file)
      vim.o.columns = 200
      vim.o.lines = 40

      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        state_file = state_file,
        padding_left = 2,
      })

      agy.toggle()
      local agy_win = vim.api.nvim_get_current_win()
      local agy_buf = vim.api.nvim_get_current_buf()
      local swin = status.win_id()
      local sbuf = status.buf_id()

      assert(vim.b[agy_buf].is_antigravity_terminal == true, "focus must remain on agy_win")
      assert(swin and vim.api.nvim_win_is_valid(swin), "status window should open below agy")
      assert(swin ~= agy_win, "status window must be separate from agy_win")
      assert(sbuf and vim.b[sbuf].is_antigravity_status == true, "expected status buffer flag")

      -- Geometry: directly below agy_win, exact same column and width
      local agy_pos = vim.api.nvim_win_get_position(agy_win)
      local st_pos = vim.api.nvim_win_get_position(swin)
      assert(st_pos[2] == agy_pos[2], "status_win must share exact column with agy_win")
      assert(st_pos[1] > agy_pos[1], "status_win must be positioned below agy_win")
      assert(vim.api.nvim_win_get_width(swin) == 72, "status_win width must match agy_win (72)")
      assert(vim.api.nvim_win_get_width(agy_win) == 72, "agy_win width must stay 72")
      assert(vim.api.nvim_win_get_height(swin) == 5, "default stacked dashboard height should be 5")

      -- Window & buffer isolation attributes (native horizontal split separator preserved by default)
      assert(vim.wo[swin].winfixheight == true, "expected winfixheight=true")
      assert(vim.wo[swin].winfixwidth == true, "expected winfixwidth=true")
      assert(vim.wo[swin].winfixbuf == true, "expected winfixbuf=true")
      assert(vim.bo[sbuf].buflisted == false, "expected buflisted=false")
      assert(vim.bo[sbuf].buftype == "nofile", "expected buftype=nofile")
      assert(vim.wo[swin].foldcolumn == "2", "expected foldcolumn aligned with padding_left=2")
      assert(not vim.wo[agy_win].fillchars:find("horiz: ", 1, true), "native agy horizontal split line should stay intact by default")

      status.cleanup()
      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "independent window focus navigation, q hide, :Agy status toggle, and close sync",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "72" }, state_file)
      vim.o.columns = 200
      vim.o.lines = 40

      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        state_file = state_file,
      })

      agy.toggle()
      local agy_win = vim.api.nvim_get_current_win()
      local swin = status.win_id()
      vim.cmd("stopinsert")

      -- Navigate down into status_win and back up to agy_win without focus conflict
      vim.cmd("wincmd j")
      assert(vim.api.nvim_get_current_win() == swin, "wincmd j should enter status_win")
      assert(vim.fn.mode() == "n", "status_win must stay in normal mode")
      vim.cmd("wincmd k")
      assert(vim.api.nvim_get_current_win() == agy_win, "wincmd k should return to agy_win")

      -- Press q inside status_win -> hides status_win and returns focus to agy_win
      vim.api.nvim_set_current_win(swin)
      vim.api.nvim_feedkeys("q", "mx", false)
      assert(not status.is_open(), "q should hide status_win")
      assert(vim.api.nvim_get_current_win() == agy_win, "hiding status_win must return focus to agy_win")

      -- Re-open via :Agy status -> opens below without stealing focus from agy_win
      vim.cmd("Agy status")
      assert(status.is_open(), ":Agy status should reopen status_win")
      assert(vim.api.nvim_get_current_win() == agy_win, ":Agy status must not steal focus from agy_win")

      -- Toggle agy OFF -> closes BOTH agy_win and status_win
      agy.toggle()
      assert(not status.is_open(), "toggling agy off must close status_win")
      assert(terminal.find_win() == nil, "toggling agy off must close agy_win")

      -- Toggle agy back ON -> restores BOTH agy_win and status_win with focus on agy_win
      agy.toggle()
      agy_win = terminal.find_win()
      assert(agy_win and status.is_open(), "toggling agy back on must restore both windows")
      assert(vim.api.nvim_get_current_win() == agy_win, "focus must remain on agy_win after reopen")

      -- Directly closing agy_win triggers WinClosed -> auto-closes status_win
      vim.cmd("stopinsert")
      vim.api.nvim_win_close(agy_win, false)
      local closed = vim.wait(300, function()
        return not status.is_open()
      end, 20)
      assert(closed, "closing agy_win directly must auto-close status_win")

      status.cleanup()
      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "fs_event watches atomic state.json updates, renders medium-square bars, and binds conv_id",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "72" }, state_file)
      vim.o.columns = 200
      vim.o.lines = 40

      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        state_file = state_file,
      })

      agy.toggle()
      local agy_win = vim.api.nvim_get_current_win()
      local sbuf = status.buf_id()
      local ipc_dir = status.state_dir()
      assert(ipc_dir and vim.fn.isdirectory(ipc_dir) == 1, "expected per-instance IPC dir")

      -- Simulate agy statusLine atomic write (tmp -> rename to state.json)
      local conv_id = "aaaaaaaa-1111-2222-3333-444444444444"
      local payload = vim.json.encode({
        conversation_id = conv_id,
        session_id = conv_id,
        model = { id = "Gemini Neon (XHigh)", display_name = "Gemini Neon (XHigh)" },
        agent_state = "idle",
        sandbox = { enabled = true },
        context_window = {
          total_input_tokens = 12400,
          total_output_tokens = 3800,
          context_window_size = 200000,
          used_percentage = 42,
          remaining_percentage = 58,
          current_usage = {
            input_tokens = 80000,
            cache_read_input_tokens = 4200,
          },
        },
      })
      local tmp_json = ipc_dir .. "/state.json.tmp"
      local dst_json = ipc_dir .. "/state.json"
      vim.fn.writefile({ payload }, tmp_json)
      assert(vim.uv.fs_rename(tmp_json, dst_json), "atomic rename failed")

      local updated = vim.wait(1000, function()
        local lines = vim.api.nvim_buf_get_lines(sbuf, 0, -1, false)
        return lines[1] and lines[1]:find("Gemini Neon", 1, true) ~= nil
      end, 25)
      assert(updated, "fs_event should ingest state.json and render status_buf")

      local lines = vim.api.nvim_buf_get_lines(sbuf, 0, -1, false)
      assert(lines[1]:find("^╭─") and lines[1]:find("─╮$"), "line 1 should be C2 rounded top border: " .. lines[1])
      assert(lines[1]:find("idle", 1, true), "line 1 should show idle state: " .. lines[1])
      assert(lines[2]:find("■", 1, true), "progress bar must use uniform ■ blocks")
      assert(not lines[2]:find("□", 1, true) and not lines[2]:find("█", 1, true), "must NOT use □ or █")
      assert(lines[2]:find("42%%"), "line 2 should show 42%%: " .. lines[2])
      assert(lines[2]:find("84.2k / 200k", 1, true), "line 2 should show token count: " .. lines[2])
      assert(
        lines[#lines] == "╰" .. string.rep("─", vim.fn.strdisplaywidth(lines[#lines]) - 2) .. "╯",
        "last line should be clean C2 rounded bottom border: " .. lines[#lines]
      )

      -- Verify dual-color highlights on the same uniform ■ bar (filled semantic hl + unfilled empty track hl)
      local marks = vim.api.nvim_buf_get_extmarks(sbuf, status.ns, { 1, 0 }, { 1, -1 }, { details = true })
      local has_filled_hl, has_empty_hl = false, false
      for _, m in ipairs(marks) do
        local hl = m[4] and m[4].hl_group
        local seg = lines[2]:sub(m[3] + 1, m[4].end_col)
        if hl == "AntigravityStatusOk" and seg:find("■", 1, true) then
          has_filled_hl = true
        elseif hl == "AntigravityStatusBarEmpty" and seg:find("■", 1, true) then
          has_empty_hl = true
        end
      end
      assert(has_filled_hl and has_empty_hl, "42%% ■ bar must have BOTH filled semantic hl and unfilled empty-track hl")

      assert(terminal.current_conv_id() == conv_id, "statusLine payload should bind agy_conv_id")
      assert(vim.api.nvim_get_current_win() == agy_win, "status update must never steal focus from agy_win")

      status.cleanup()
      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "async usage_cmd filters active model group (no 3P row), renders UTC countdowns, supports r & busy->idle debounce",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "72" }, state_file)

      local now = os.time()
      local reset_5h = os.date("!%Y-%m-%dT%H:%M:%SZ", now + 3 * 3600 + 39 * 60)
      local reset_wk = os.date("!%Y-%m-%dT%H:%M:%SZ", now + 22 * 3600)
      local usage_file = tmp .. "/usage.json"
      local counter_file = tmp .. "/calls.txt"
      vim.fn.writefile({ sample_usage_json(reset_5h, reset_wk) }, usage_file)

      local mock_script = tmp .. "/mock_usage.sh"
      vim.fn.writefile({
        "#!/bin/sh",
        "echo x >> " .. counter_file,
        "cat " .. usage_file,
      }, mock_script)
      vim.fn.setfperm(mock_script, "rwxr-xr-x")

      vim.o.columns = 200
      vim.o.lines = 40
      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        state_file = state_file,
        status = {
          quota_interval = 0,
          quota_debounce = 0,
          show_all_groups = false,
          usage_cmd = { mock_script },
        },
      })

      agy.toggle()
      local sbuf = status.buf_id()
      local swin = status.win_id()

      local loaded = vim.wait(1500, function()
        local lines = vim.api.nvim_buf_get_lines(sbuf, 0, -1, false)
        return lines[3] and lines[3]:find("58%%") ~= nil and lines[4] and lines[4]:find("70%%") ~= nil
      end, 30)
      assert(loaded, "async usage_cmd should populate stacked 5h and 1w quota rows")

      local lines = vim.api.nvim_buf_get_lines(sbuf, 0, -1, false)
      local joined = table.concat(lines, "\n")
      assert(lines[3]:find("5h", 1, true) and lines[3]:find("58%%"), "expected stacked 5h row with 58%% in: " .. lines[3])
      assert(lines[4]:find("1w", 1, true) and lines[4]:find("70%%"), "expected stacked 1w row with 70%% in: " .. lines[4])
      assert(lines[3]:find("3h3", 1, true), "expected 5h countdown ~3h38m/3h39m in: " .. lines[3])
      assert(lines[4]:find("21h", 1, true) or lines[4]:find("22h", 1, true), "expected 1w countdown ~22h in: " .. lines[4])
      assert(lines[3]:find("■", 1, true) and not lines[3]:find("□", 1, true), "5h bar must use uniform ■")
      assert(lines[4]:find("■", 1, true) and not lines[4]:find("□", 1, true), "1w bar must use uniform ■")
      assert(not joined:find("3P", 1, true), "3P quota row must NOT be displayed by default")
      assert(#lines == 5, "expected 5 lines (C2 top + Context + 5h + 1w + bottom), got " .. #lines)
      assert(
        lines[5] == "╰" .. string.rep("─", vim.fn.strdisplaywidth(lines[5]) - 2) .. "╯",
        "line 5 must be clean C2 bottom border"
      )

      -- Strict vertical alignment across Context, 5h, 1w rows (bar start, pct col, right border)
      local function bar_start_col(l)
        local b = l:find("■", 1, true)
        return b and vim.fn.strdisplaywidth(l:sub(1, b - 1)) or -1
      end
      local function pct_col(l)
        local p = l:find("%", 1, true)
        return p and vim.fn.strdisplaywidth(l:sub(1, p - 1)) or -1
      end
      assert(
        bar_start_col(lines[2]) == bar_start_col(lines[3]) and bar_start_col(lines[3]) == bar_start_col(lines[4]),
        "Context, 5h, and 1w bars must start at identical display column"
      )
      assert(
        pct_col(lines[2]) == pct_col(lines[3]) and pct_col(lines[3]) == pct_col(lines[4]),
        "Context, 5h, and 1w percentages must align at identical display column"
      )
      local w1 = vim.fn.strdisplaywidth(lines[1])
      for idx = 2, 5 do
        assert(
          vim.fn.strdisplaywidth(lines[idx]) == w1,
          string.format("line %d width (%d) must equal line 1 width (%d)", idx, vim.fn.strdisplaywidth(lines[idx]), w1)
        )
      end

      -- Manual refresh via `r` in status_win
      vim.cmd("stopinsert")
      vim.api.nvim_set_current_win(swin)
      vim.api.nvim_feedkeys("r", "mx", false)
      local refreshed = vim.wait(1500, function()
        return vim.fn.filereadable(counter_file) == 1
          and #vim.fn.readfile(counter_file) >= 2
          and not status.state.quota_fetching
      end, 30)
      assert(refreshed, "pressing r should trigger manual quota refresh")

      -- working -> idle state transition triggers debounced quota refresh
      status.on_live_data({
        model = { display_name = "Gemini Neon (XHigh)" },
        agent_state = "working",
        context_window = { used_percentage = 50, context_window_size = 200000 },
      })
      status.on_live_data({
        model = { display_name = "Gemini Neon (XHigh)" },
        agent_state = "idle",
        context_window = { used_percentage = 55, context_window_size = 200000 },
      })
      local post_turn = vim.wait(1500, function()
        return #vim.fn.readfile(counter_file) >= 3 and not status.state.quota_fetching
      end, 30)
      assert(post_turn, "working -> idle transition should trigger quota refresh")

      -- Switching active model to Claude switches the stacked 5h/1w rows to 3P values (92% / 100%)
      status.on_live_data({
        model = { display_name = "Claude Opus 5.5" },
        agent_state = "idle",
        context_window = { used_percentage = 20, context_window_size = 200000 },
      })
      local claude_lines = vim.api.nvim_buf_get_lines(sbuf, 0, -1, false)
      assert(claude_lines[3]:find("92%%"), "expected 3P 5h 92%% for Claude model: " .. claude_lines[3])
      assert(claude_lines[4]:find("100%%"), "expected 3P 1w 100%% for Claude model: " .. claude_lines[4])

      -- show_all_groups = true renders both Gem 5h/1w and 3P 5h/1w stacked rows
      local all_rendered = status.build_lines(status.state, 70, {
        show_all_groups = true,
        bar_filled = "■",
        bar_empty = "■",
      }, now)
      local all_txt = table.concat(all_rendered.lines, "\n")
      assert(all_txt:find("Gem 5h", 1, true) and all_txt:find("3P 5h", 1, true), "show_all_groups should render all groups")

      -- Pure UTC ISO-8601 parser & countdown check
      local t0 = status.parse_iso8601_utc("2026-12-30T10:00:00Z")
      local t1 = status.parse_iso8601_utc("2026-12-30T13:39:00Z")
      assert(t0 and t1 and (t1 - t0) == (3 * 3600 + 39 * 60), "UTC ISO-8601 diff must be exact")
      assert(status.format_countdown(t1, t0) == "3h39m", "expected 3h39m countdown")

      status.cleanup()
      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "responsive 3-tier layout, has_other_normal_win exclusion, and settings.json statusLine passthrough",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")

      local fake_state = {
        live = {
          conversation_id = "12345678-aaaa-bbbb-cccc-dddddddddddd",
          model = { display_name = "Gemini Neon (XHigh)" },
          agent_state = "idle",
          sandbox = { enabled = true },
          context_window = {
            total_input_tokens = 12400,
            total_output_tokens = 3800,
            context_window_size = 200000,
            used_percentage = 65,
          },
        },
        quota = status.parse_usage_json(sample_usage_json("2026-12-30T13:39:00Z", "2026-12-31T08:00:00Z")),
        last_quota_fetch = os.time(),
      }
      local base_now = status.parse_iso8601_utc("2026-12-30T10:00:00Z")

      for _, w in ipairs({ 90, 68, 48, 28 }) do
        local rendered = status.build_lines(fake_state, w, nil, base_now)
        assert(#rendered.lines == 5, "expected 5 lines for C2 rounded card at width " .. w)
        assert(rendered.lines[1]:find("^╭─") and rendered.lines[1]:find("─╮$"), "top border broken at width " .. w)
        assert(rendered.lines[5] == "╰" .. string.rep("─", w - 2) .. "╯", "bottom border broken at width " .. w)
        for i, line in ipairs(rendered.lines) do
          local dw = vim.fn.strdisplaywidth(line)
          assert(dw == w, string.format("line %d width %d ~= card width %d: %s", i, dw, w, line))
        end
      end

      -- Truecolor empty-track color computation & border bg=NONE isolation (no opaque FloatBorder patches)
      vim.o.background = "dark"
      vim.api.nvim_set_hl(0, "Normal", { bg = "#1a1b26", fg = "#c0caf5" })
      vim.api.nvim_set_hl(0, "FloatBorder", { fg = "#7aa2f7", bg = "#16161e" })
      vim.api.nvim_set_hl(0, "Comment", { fg = "#565f89", bg = "#16161e", italic = true })
      status.setup_highlights()

      local b_hl = vim.api.nvim_get_hl(0, { name = "AntigravityStatusBorder", link = false })
      assert(b_hl.fg == 0x7aa2f7 and b_hl.bg == nil, "border must inherit fg only with bg=NONE")
      local m_hl = vim.api.nvim_get_hl(0, { name = "AntigravityStatusMuted", link = false })
      assert(m_hl.fg == 0x565f89 and m_hl.bg == nil and not m_hl.italic, "muted must be upright with bg=NONE")

      local dark_groove = status.compute_empty_track_fg(0.16)
      assert(dark_groove == "#353747", "expected #353747 for TokyoNight blend, got " .. tostring(dark_groove))

      vim.api.nvim_set_hl(0, "Normal", { fg = "#cdd6f4" })
      local trans_groove = status.compute_empty_track_fg(0.16)
      assert(trans_groove:match("^#%x%x%x%x%x%x$"), "transparent fallback must return hex color: " .. tostring(trans_groove))

      -- Empty current_usage table with non-zero used_percentage falls back to percentage * max_tokens (no 0 / 1.0M)
      local fallback_ctx = status.build_lines({
        live = {
          model = { display_name = "Gemini Neon (XHigh)" },
          agent_state = "idle",
          context_window = {
            context_window_size = 1000000,
            used_percentage = 20,
            current_usage = {},
          },
        },
      }, 76, nil, base_now)
      assert(
        fallback_ctx.lines[2]:find("200k / 1.0M", 1, true),
        "20%% of 1.0M with empty current_usage must display 200k / 1.0M: " .. fallback_ctx.lines[2]
      )

      -- prepare_launch preserves existing user statusLine command from settings.json
      local fake_settings = tmp .. "/settings.json"
      vim.fn.writefile({
        vim.json.encode({
          statusLine = {
            type = "command",
            command = "~/.gemini/antigravity-cli/custom_sl.sh",
            enabled = true,
            stack_with_default = false,
          },
        }),
      }, fake_settings)

      agy.setup({
        cmd = "agy",
        state_file = tmp .. "/width",
        status = {
          settings_file = fake_settings,
          stack_with_default = true,
        },
      })

      local launch_cmd = status.prepare_launch("agy")
      assert(type(launch_cmd) == "table" and launch_cmd[1] == "agy", "expected list cmd starting with agy")
      assert(launch_cmd[2] == "--settings", "expected --settings injection")
      local injected = vim.json.decode(launch_cmd[3])
      assert(injected.statusLine.type == "command")
      assert(injected.statusLine.command:find("custom_sl.sh", 1, true), "must wrap user's existing statusLine command")
      assert(injected.statusLine.stack_with_default == false, "must honor user's existing stack_with_default")

      -- has_other_normal_win ignores status_win when only agy_win + status_win remain
      vim.o.columns = 200
      vim.o.lines = 40
      vim.fn.writefile({ "72" }, tmp .. "/width")
      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        state_file = tmp .. "/width",
      })
      local main_win = vim.api.nvim_get_current_win()
      agy.toggle()
      local agy_win = terminal.find_win()
      local swin = status.win_id()

      -- VimResized preserves agy width and status window height
      vim.o.lines = 36
      vim.cmd("tabdo wincmd =")
      vim.api.nvim_exec_autocmds("VimResized", {})
      local restored = vim.wait(300, function()
        return vim.api.nvim_win_get_width(agy_win) == 72 and vim.api.nvim_win_get_height(swin) == 5
      end, 20)
      assert(restored, "VimResized must preserve agy width (72) and status height (5)")

      assert(layout.has_other_normal_win(agy_win) == true, "main_win counts as other normal win")
      vim.api.nvim_win_close(main_win, true)
      assert(layout.has_other_normal_win(agy_win) == false, "status_win must NOT count as other normal win")

      -- PersistenceSavePre cleans up status window and buffer
      local sbuf = status.buf_id()
      vim.api.nvim_exec_autocmds("User", { pattern = "PersistenceSavePre" })
      assert(not status.is_open(), "PersistenceSavePre must close status window")
      assert(not vim.api.nvim_buf_is_valid(sbuf), "PersistenceSavePre must wipe status buffer")

      status.cleanup()
      vim.fn.delete(tmp, "rf")
    end,
  },
}
