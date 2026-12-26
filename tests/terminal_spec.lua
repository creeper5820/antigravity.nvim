local agy = require("antigravity")
local layout = require("antigravity.layout")
local terminal = require("antigravity.terminal")

local function reset_editor()
  layout.clear_plan_margins()
  vim.cmd("silent! tabonly! | silent! only!")
  pcall(function()
    vim.wo.winfixbuf = false
    vim.wo.winfixwidth = false
  end)
  vim.cmd("enew!")
  local cur = vim.api.nvim_get_current_buf()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if b ~= cur and vim.api.nvim_buf_is_valid(b) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
end

return {
  {
    name = "default <leader>ao keymap and Explorer-like sidebar attrs",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "60" }, state_file)
      vim.o.columns = 200
      vim.o.lines = 40
      vim.g.mapleader = " "

      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        state_file = state_file,
      })

      local map = vim.fn.maparg(" ao", "n", false, true)
      assert(map and map.callback, "missing <leader>ao keymap")

      agy.toggle()
      local win = vim.api.nvim_get_current_win()
      local buf = vim.api.nvim_get_current_buf()
      assert(vim.wo[win].winfixwidth == true, "expected winfixwidth=true")
      assert(vim.wo[win].winfixbuf == true, "expected winfixbuf=true")
      assert(vim.bo[buf].buflisted == false, "expected buflisted=false")
      assert(vim.api.nvim_win_get_width(win) == 60, "expected saved width 60")

      agy.toggle()
      assert(vim.fn.bufwinid(buf) == -1, "window should hide on toggle")
      assert(vim.api.nvim_buf_is_valid(buf), "buffer should stay alive when hidden")

      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "foldcolumn padding matches PTY cols and sidescrolloff=0 prevents g_ scroll",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      local state_file = tmp .. "/width"
      local stty_out = tmp .. "/stty.txt"
      vim.fn.writefile({ "84" }, state_file)

      vim.opt.sidescrolloff = 8
      vim.o.columns = 200
      vim.o.lines = 40

      local line82 = string.rep("x", 82)
      agy.setup({
        cmd = { "sh", "-c", "stty size > " .. stty_out .. '; printf "%s\\n" "' .. line82 .. '"; sleep 2' },
        state_file = state_file,
        padding_left = 2,
      })

      agy.toggle()
      local win = vim.api.nvim_get_current_win()
      local buf = vim.api.nvim_get_current_buf()
      local ok = vim.wait(1000, function()
        return vim.fn.filereadable(stty_out) == 1 and #vim.fn.readfile(stty_out) > 0
      end, 20)
      assert(ok, "stty did not write")

      local pty_cols = tonumber(vim.fn.readfile(stty_out)[1]:match("%d+ (%d+)"))
      vim.cmd("redraw!")
      local info = vim.fn.getwininfo(win)[1]
      assert(info.textoff == 2, "expected textoff=2, got " .. tostring(info.textoff))
      assert(pty_cols == 82, "expected pty_cols=82 (84-2), got " .. tostring(pty_cols))

      vim.wait(400, function()
        for _, l in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
          if l:find("xxxxxxxx", 1, true) then
            return true
          end
        end
        return false
      end, 20)
      vim.cmd("stopinsert")
      vim.api.nvim_win_set_cursor(win, { 1, 0 })
      vim.api.nvim_feedkeys("g_", "mx", false)
      vim.cmd("redraw!")
      assert(vim.fn.winsaveview().leftcol == 0, "expected leftcol=0 on g_")

      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "width persists on intentional resize and is immune to VimResized / WinNew",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "84" }, state_file)
      vim.o.columns = 220
      vim.o.lines = 50

      agy.setup({
        cmd = { "sh", "-c", "sleep 3" },
        state_file = state_file,
      })

      agy.toggle()
      local win = vim.api.nvim_get_current_win()
      assert(vim.api.nvim_win_get_width(win) == 84, "initial width should be 84")

      -- Simulate OS shrink + LazyVim tabdo wincmd =
      vim.o.columns = 90
      vim.cmd("tabdo wincmd =")
      vim.api.nvim_exec_autocmds("VimResized", {})
      vim.api.nvim_exec_autocmds("WinResized", { data = { windows = { win } } })
      vim.wait(200, function()
        return false
      end)
      assert(vim.fn.readfile(state_file)[1] == "84", "shrink must not corrupt saved width")

      -- Simulate OS restore to 220
      vim.o.columns = 220
      vim.cmd("tabdo wincmd =")
      vim.api.nvim_exec_autocmds("VimResized", {})
      vim.wait(200, function()
        return vim.api.nvim_win_get_width(win) == 84
      end, 20)
      assert(vim.api.nvim_win_get_width(win) == 84, "width must restore to 84")

      -- Intentional user resize after lock expires
      vim.wait(200, function()
        return false
      end)
      vim.api.nvim_set_current_win(win)
      vim.cmd("vertical resize 70")
      vim.api.nvim_exec_autocmds("WinResized", { data = { windows = { win } } })
      assert(vim.fn.readfile(state_file)[1] == "70", "intentional resize must save 70")

      -- Opening another split (WinNew) must keep width 70
      vim.cmd("topleft vnew")
      vim.wait(200, function()
        return vim.api.nvim_win_get_width(win) == 70
      end, 20)
      assert(vim.api.nvim_win_get_width(win) == 70, "WinNew must preserve agy width 70")

      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "on_stdout captures current session plan without stealing focus from agy",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      local brain = tmp .. "/brain"
      local conv_id = "11111111-2222-3333-4444-555555555555"
      local conv_dir = brain .. "/" .. conv_id
      vim.fn.mkdir(conv_dir, "p")
      local plan_path = conv_dir .. "/live_plan.md"
      vim.fn.writefile({ "# Live Plan" }, plan_path)

      vim.o.columns = 220
      vim.o.lines = 40
      agy.setup({
        cmd = { "sh", "-c", "sleep 0.1; echo " .. plan_path .. "; sleep 1" },
        brain_dir = brain,
        state_file = tmp .. "/width",
      })
      agy.toggle()
      local agy_win = vim.api.nvim_get_current_win()

      local ok = vim.wait(2000, function()
        if terminal.current_conv_id() ~= conv_id then
          return false
        end
        for _, b in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_is_valid(b) and vim.b[b].is_antigravity_plan then
            return true
          end
        end
        return false
      end, 50)
      assert(ok, "on_stdout should bind conv_id and auto-open plan")
      assert(vim.api.nvim_get_current_win() == agy_win, "auto-open plan must NOT steal focus from agy")

      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "opening/closing plan and floats never calls redundant nvim_win_set_width on agy",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      local brain = tmp .. "/brain"
      local conv_dir = brain .. "/22222222-3333-4444-5555-666666666666"
      vim.fn.mkdir(conv_dir, "p")
      local plan_path = conv_dir .. "/no_resize.md"
      vim.fn.writefile({ "# No Resize Plan" }, plan_path)
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "80" }, state_file)

      vim.o.columns = 220
      vim.o.lines = 40
      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        brain_dir = brain,
        state_file = state_file,
        plan_max_width = 96,
      })

      agy.toggle()
      local agy_win = vim.api.nvim_get_current_win()
      assert(vim.api.nvim_win_get_width(agy_win) == 80)

      local orig_set_width = vim.api.nvim_win_set_width
      local agy_set_width_calls = 0
      vim.api.nvim_win_set_width = function(w, width)
        if w == agy_win then
          agy_set_width_calls = agy_set_width_calls + 1
        end
        return orig_set_width(w, width)
      end

      -- Open & refresh plan, plus open & close a floating window
      agy.open_plan(plan_path, { focus = false })
      agy.open_plan(plan_path, { focus = true })
      local fbuf = vim.api.nvim_create_buf(false, true)
      local fwin = vim.api.nvim_open_win(fbuf, true, {
        relative = "editor",
        row = 5,
        col = 5,
        width = 20,
        height = 5,
      })
      vim.api.nvim_win_close(fwin, true)
      vim.wait(150, function()
        return false
      end)

      vim.api.nvim_win_set_width = orig_set_width
      assert(agy_set_width_calls == 0, "expected 0 redundant set_width calls on agy, got " .. agy_set_width_calls)
      assert(vim.api.nvim_win_get_width(agy_win) == 80)

      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "leaving or resizing agy snaps to bottom from input zone, preserves manual scrollback",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "80" }, state_file)

      vim.o.columns = 200
      vim.o.lines = 40
      agy.setup({
        cmd = { "sh", "-c", "seq 1 200; sleep 2" },
        state_file = state_file,
      })

      agy.toggle()
      local agy_win = vim.api.nvim_get_current_win()
      local agy_buf = vim.api.nvim_get_current_buf()
      vim.wait(500, function()
        return vim.api.nvim_buf_line_count(agy_buf) >= 150
      end, 20)
      vim.cmd("stopinsert")
      local last = vim.api.nvim_buf_line_count(agy_buf)

      -- 1. Cursor at input box (last - 2), leave agy -> snaps to last line for native auto-follow
      vim.api.nvim_win_set_cursor(agy_win, { last - 2, 0 })
      vim.cmd("wincmd h")
      local snapped = vim.wait(200, function()
        return vim.api.nvim_win_get_cursor(agy_win)[1] == last
      end, 20)
      assert(snapped, "expected agy cursor snapped to bottom line " .. last .. " on WinLeave")

      -- 2. Manually scrolled up to line 20 in normal mode, leave & re-enter agy -> stays at line 20 in normal mode
      vim.api.nvim_set_current_win(agy_win)
      vim.cmd("stopinsert")
      vim.api.nvim_win_set_cursor(agy_win, { 20, 0 })
      vim.cmd("wincmd h")
      vim.wait(100, function()
        return false
      end)
      assert(vim.api.nvim_win_get_cursor(agy_win)[1] == 20, "manual scrollback at line 20 must be preserved on leave")
      vim.cmd("wincmd l")
      vim.wait(80, function()
        return false
      end)
      assert(vim.api.nvim_win_get_cursor(agy_win)[1] == 20, "manual scrollback at line 20 must be preserved on re-enter")
      assert(vim.fn.mode() == "n", "re-entering scrolled-up agy must stay in normal mode")

      -- 3. Resize while at input box (last - 2) -> snaps to last line
      vim.api.nvim_set_current_win(agy_win)
      vim.cmd("stopinsert")
      vim.api.nvim_win_set_cursor(agy_win, { last - 2, 0 })
      vim.wait(200, function()
        return false
      end)
      vim.cmd("vertical resize 72")
      vim.api.nvim_exec_autocmds("WinResized", { data = { windows = { agy_win } } })
      local ok = vim.wait(200, function()
        return vim.api.nvim_win_get_cursor(agy_win)[1] == last
      end, 20)
      assert(ok, "expected agy cursor anchored at bottom line " .. last .. " after resize")

      vim.fn.delete(tmp, "rf")
    end,
  },
}
