local agy = require("antigravity")
local layout = require("antigravity.layout")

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
    name = "nofile plan buffer, centered 96-col margins, concealcursor, diagnostics off, live reload",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      local brain = tmp .. "/brain"
      local conv_dir = brain .. "/aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
      vim.fn.mkdir(conv_dir, "p")
      local plan_path = conv_dir .. "/demo_plan.md"
      vim.fn.writefile({ "# Plan v1", "", "Body text" }, plan_path)
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "60" }, state_file)

      vim.o.columns = 220
      vim.o.lines = 50
      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        brain_dir = brain,
        state_file = state_file,
        plan_max_width = 96,
      })

      agy.toggle()
      local agy_win = vim.api.nvim_get_current_win()

      assert(agy.open_plan(plan_path) == true)
      local pwin = vim.api.nvim_get_current_win()
      local pbuf = vim.api.nvim_get_current_buf()
      assert(vim.bo[pbuf].buftype == "nofile", "expected buftype=nofile")
      assert(vim.bo[pbuf].readonly == true and vim.bo[pbuf].modifiable == false)
      assert(vim.bo[pbuf].filetype == "markdown")
      assert(vim.wo[pwin].conceallevel == 2 and vim.wo[pwin].concealcursor == "nvic")
      assert(vim.diagnostic.is_enabled({ bufnr = pbuf }) == false)
      assert(vim.api.nvim_win_get_width(pwin) == 96, "expected centered width 96")

      -- Margin focus passthrough
      vim.cmd("wincmd l")
      assert(vim.api.nvim_get_current_win() == agy_win, "wincmd l should skip right margin to agy")
      vim.cmd("wincmd h")
      assert(vim.api.nvim_get_current_win() == pwin, "wincmd h should skip right margin to plan")

      -- Reload on disk update reuses buffer
      vim.fn.writefile({ "# Plan v2", "Updated" }, plan_path)
      assert(agy.open_plan(plan_path) == true)
      assert(vim.api.nvim_get_current_buf() == pbuf)
      assert(vim.api.nvim_buf_get_lines(pbuf, 0, 1, false)[1] == "# Plan v2")

      -- Switching to regular buffer clears margins (keeps main + agy + status = 3 wins)
      vim.cmd("enew")
      vim.wait(100, function()
        return layout.margin_state.left_win == nil and layout.margin_state.right_win == nil
      end, 20)
      assert(layout.margin_state.left_win == nil and layout.margin_state.right_win == nil, "margins should clear")
      assert(#vim.api.nvim_list_wins() == 3, "expected main + agy + status windows")

      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "closing sole plan buffer via q keeps main window and agy width intact",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      local brain = tmp .. "/brain"
      local conv_dir = brain .. "/bbbbbbbb-cccc-dddd-eeee-ffffffffffff"
      vim.fn.mkdir(conv_dir, "p")
      local plan_path = conv_dir .. "/sole_plan.md"
      vim.fn.writefile({ "# Sole" }, plan_path)
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "60" }, state_file)

      vim.o.columns = 200
      vim.o.lines = 40
      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        brain_dir = brain,
        state_file = state_file,
      })

      agy.toggle()
      local agy_win = vim.api.nvim_get_current_win()
      local agy_buf = vim.api.nvim_get_current_buf()
      agy.open_plan(plan_path)
      local pbuf = vim.api.nvim_get_current_buf()

      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if b ~= pbuf and b ~= agy_buf and vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted then
          pcall(vim.api.nvim_buf_delete, b, { force = true })
        end
      end

      local orig_confirm = vim.fn.confirm
      vim.fn.confirm = function()
        return 1
      end
      vim.api.nvim_feedkeys("q", "mx", false)
      vim.fn.confirm = orig_confirm

      assert(not vim.api.nvim_buf_is_valid(pbuf), "plan buf should be deleted")
      assert(#vim.api.nvim_list_wins() == 3, "main, agy, and status windows must stay open")
      assert(vim.api.nvim_win_get_width(agy_win) == 60, "agy must not expand to fullscreen")

      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "PersistenceSavePre and SessionLoadPost clean ephemeral plan and prompt buffers",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      local brain = tmp .. "/brain"
      local conv_dir = brain .. "/cccccccc-dddd-eeee-ffff-000000000000"
      vim.fn.mkdir(conv_dir, "p")
      local plan_path = conv_dir .. "/session_plan.md"
      local prompt_path = tmp .. "/antigravity-prompt-xyz.md"
      vim.fn.writefile({ "# Session Plan" }, plan_path)
      vim.fn.writefile({ "temp prompt" }, prompt_path)

      agy.setup({ brain_dir = brain, state_file = tmp .. "/width" })
      agy.open_plan(plan_path)
      local pbuf = vim.api.nvim_get_current_buf()
      vim.cmd("badd " .. vim.fn.fnameescape(prompt_path))

      vim.api.nvim_exec_autocmds("User", { pattern = "PersistenceSavePre" })
      assert(not vim.api.nvim_buf_is_valid(pbuf), "plan buf should be wiped before session save")
      assert(vim.fn.bufnr(prompt_path) == -1, "prompt buf should be wiped before session save")

      -- Simulate stale session load
      vim.cmd("badd " .. vim.fn.fnameescape(plan_path))
      vim.cmd("badd " .. vim.fn.fnameescape(prompt_path))
      vim.api.nvim_exec_autocmds("SessionLoadPost", {})
      vim.wait(100, function()
        return vim.fn.bufnr(plan_path) == -1 and vim.fn.bufnr(prompt_path) == -1
      end, 20)
      assert(vim.fn.bufnr(plan_path) == -1, "stale brain file should be cleaned after SessionLoadPost")
      assert(vim.fn.bufnr(prompt_path) == -1, "stale prompt file should be cleaned after SessionLoadPost")

      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "nested WinEnter passthrough triggers Snacks Explorer box->list redirect",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      local brain = tmp .. "/brain"
      local conv_dir = brain .. "/dddddddd-eeee-ffff-0000-111111111111"
      vim.fn.mkdir(conv_dir, "p")
      local plan_path = conv_dir .. "/nested_plan.md"
      vim.fn.writefile({ "# Nested Test" }, plan_path)

      vim.o.columns = 220
      vim.o.lines = 50
      agy.setup({ brain_dir = brain, state_file = tmp .. "/width", plan_max_width = 96 })

      -- Simulate Snacks Explorer: left snacks_layout_box + floating snacks_picker_list
      vim.cmd("topleft 30vnew")
      local box_win = vim.api.nvim_get_current_win()
      local box_buf = vim.api.nvim_get_current_buf()
      vim.bo[box_buf].buftype = "nofile"
      vim.bo[box_buf].filetype = "snacks_layout_box"
      vim.wo[box_win].winfixwidth = true

      local list_buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_lines(list_buf, 0, -1, false, { "file1.lua", "file2.lua", "file3.lua" })
      vim.bo[list_buf].filetype = "snacks_picker_list"
      local list_win = vim.api.nvim_open_win(list_buf, false, {
        relative = "win",
        win = box_win,
        row = 0,
        col = 0,
        width = 30,
        height = 40,
      })

      local left_picker = false
      local aug = vim.api.nvim_create_augroup("MockSnacksExplorer", { clear = true })
      vim.api.nvim_create_autocmd("WinLeave", {
        group = aug,
        callback = function()
          left_picker = vim.api.nvim_get_current_win() == list_win
        end,
      })
      vim.api.nvim_create_autocmd("WinEnter", {
        group = aug,
        buffer = box_buf,
        nested = true,
        callback = function()
          if left_picker then
            vim.cmd("wincmd l")
          else
            vim.api.nvim_set_current_win(list_win)
          end
        end,
      })

      -- Open centered plan in main window
      assert(agy.open_plan(plan_path) == true)
      local pwin = vim.api.nvim_get_current_win()
      assert(vim.api.nvim_win_get_width(pwin) == 96)

      -- Moving left from plan crosses left margin -> box_win -> redirects into list_win!
      vim.cmd("wincmd h")
      assert(
        vim.api.nvim_get_current_win() == list_win,
        "expected focus in explorer list_win, got win=" .. vim.api.nvim_get_current_win()
      )

      -- Moving right from list_win crosses left margin -> lands back in plan!
      vim.cmd("wincmd l")
      assert(
        vim.api.nvim_get_current_win() == pwin,
        "expected focus back in plan win, got win=" .. vim.api.nvim_get_current_win()
      )

      vim.api.nvim_del_augroup_by_id(aug)
      vim.fn.delete(tmp, "rf")
    end,
  },
  {
    name = "opening plan on LazyVim snacks_dashboard replaces middle dashboard instead of splitting left of Explorer",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      local brain = tmp .. "/brain"
      local conv_dir = brain .. "/eeeeeeee-ffff-0000-1111-222222222222"
      vim.fn.mkdir(conv_dir, "p")
      local plan_path = conv_dir .. "/dash_plan.md"
      vim.fn.writefile({ "# Dashboard Plan" }, plan_path)
      local state_file = tmp .. "/width"
      vim.fn.writefile({ "80" }, state_file)

      vim.o.columns = 240
      vim.o.lines = 50
      agy.setup({
        cmd = { "sh", "-c", "sleep 2" },
        brain_dir = brain,
        state_file = state_file,
        plan_max_width = 96,
      })

      -- Middle window starts as snacks_dashboard (buftype=nofile)
      local dash_win = vim.api.nvim_get_current_win()
      local dash_buf = vim.api.nvim_get_current_buf()
      vim.bo[dash_buf].buftype = "nofile"
      vim.bo[dash_buf].filetype = "snacks_dashboard"

      -- Left Explorer + right agy
      vim.cmd("topleft 40vnew")
      local exp_win = vim.api.nvim_get_current_win()
      vim.bo.buftype = "nofile"
      vim.bo.filetype = "snacks_layout_box"
      vim.wo[exp_win].winfixwidth = true
      vim.api.nvim_set_current_win(dash_win)
      agy.toggle()

      assert(agy.open_plan(plan_path, { focus = true }) == true)
      local pwin = vim.api.nvim_get_current_win()
      assert(pwin == dash_win, "plan must replace middle dashboard win, not create a split left of Explorer")
      local exp_col = vim.api.nvim_win_get_position(exp_win)[2]
      local plan_col = vim.api.nvim_win_get_position(pwin)[2]
      assert(plan_col > exp_col, "plan must be to the right of Explorer")

      vim.fn.delete(tmp, "rf")
    end,
  },
}
