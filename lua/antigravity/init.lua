local config = require("antigravity.config")
local layout = require("antigravity.layout")
local plan = require("antigravity.plan")
local status = require("antigravity.status")
local terminal = require("antigravity.terminal")

local M = {}

function M.send_to_agy(text)
  return terminal.send(text)
end

function M.open_plan(filepath, opts)
  return plan.open(filepath, function(payload)
    return M.send_to_agy(payload)
  end, opts)
end

function M.pick_plan()
  return plan.pick(terminal.current_conv_id(), function(path)
    return M.open_plan(path, { focus = true })
  end)
end

function M.toggle()
  return terminal.toggle(function(path)
    return M.open_plan(path, { focus = false })
  end)
end

function M.toggle_status()
  return status.toggle(terminal.find_win())
end

function M.refresh_status()
  return status.refresh_quota(true)
end

local function setup_autocmds()
  local group = vim.api.nvim_create_augroup("AntigravityWindow", { clear = true })

  vim.api.nvim_create_autocmd("WinLeave", {
    group = group,
    callback = function()
      local w = vim.api.nvim_get_current_win()
      if not vim.w[w].agy_pad_side then
        layout.prev_win = w
      end
      local buf = vim.api.nvim_win_get_buf(w)
      if vim.b[buf].is_antigravity_terminal then
        if vim.fn.mode() == "t" or terminal.is_at_bottom(w, buf) then
          vim.schedule(function()
            if vim.api.nvim_get_current_win() ~= w then
              terminal.scroll_to_bottom(w, buf)
            end
          end)
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    nested = true,
    callback = function()
      layout.passthrough_margin_focus()
      if layout.margin_state.syncing or not config.values.auto_insert then
        return
      end
      local win = vim.api.nvim_get_current_win()
      local buf = vim.api.nvim_win_get_buf(win)
      if vim.b[buf].is_antigravity_terminal and layout.prev_win ~= win and terminal.is_at_bottom(win, buf) then
        vim.defer_fn(function()
          if
            vim.api.nvim_win_is_valid(win)
            and vim.api.nvim_get_current_win() == win
            and vim.api.nvim_win_get_buf(win) == buf
            and vim.b[buf].is_antigravity_terminal
            and terminal.is_at_bottom(win, buf)
            and vim.fn.mode() ~= "t"
          then
            vim.cmd("startinsert")
          end
        end, 20)
      end
    end,
  })

  vim.api.nvim_create_autocmd({ "BufWinEnter", "BufEnter" }, {
    group = group,
    callback = function(ev)
      if layout.margin_state.syncing then
        return
      end
      local win = vim.api.nvim_get_current_win()
      if vim.w[win].agy_pad_side then
        return
      end
      if vim.b[ev.buf].is_antigravity_terminal then
        vim.schedule(function()
          if vim.api.nvim_win_is_valid(win) and vim.api.nvim_buf_is_valid(ev.buf) then
            terminal.configure_win(win, ev.buf)
          end
        end)
      elseif vim.b[ev.buf].is_antigravity_plan then
        vim.wo[win].conceallevel = 2
        vim.wo[win].concealcursor = "nvic"
        vim.schedule(function()
          layout.sync_plan_margins(win)
        end)
      elseif win == layout.margin_state.plan_win then
        layout.clear_plan_margins()
      end
    end,
  })

  vim.api.nvim_create_autocmd("WinNew", {
    group = group,
    callback = function()
      if layout.margin_state.syncing or layout.restoring_agy or status.syncing then
        return
      end
      local win = vim.api.nvim_get_current_win()
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        return
      end
      layout.lock_layout(120)
      vim.schedule(terminal.restore_width)
    end,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      local closed = tonumber(ev.match)
      local closed_is_agy = false
      if closed and vim.api.nvim_win_is_valid(closed) then
        if vim.api.nvim_win_get_config(closed).relative ~= "" then
          return
        end
        local cbuf = vim.api.nvim_win_get_buf(closed)
        closed_is_agy = vim.b[cbuf].is_antigravity_terminal == true
      end
      if closed then
        status.on_win_closed(closed)
      end
      if closed_is_agy then
        vim.schedule(function()
          status.close()
        end)
      end
      if closed and closed == layout.margin_state.plan_win then
        vim.schedule(layout.clear_plan_margins)
      end
      if not layout.margin_state.syncing and not layout.restoring_agy and not status.syncing then
        layout.lock_layout(120)
        vim.schedule(terminal.restore_width)
      end
    end,
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "PersistenceSavePre",
    callback = function()
      layout.cleanup_ephemeral_bufs(true)
    end,
  })

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      status.cleanup()
      layout.cleanup_ephemeral_bufs(true)
    end,
  })

  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      status.setup_highlights()
    end,
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "PersistenceLoadPost",
    callback = function()
      vim.schedule(function()
        layout.cleanup_ephemeral_bufs(true)
      end)
    end,
  })

  vim.api.nvim_create_autocmd("SessionLoadPost", {
    group = group,
    callback = function()
      vim.schedule(function()
        layout.cleanup_ephemeral_bufs(true)
      end)
    end,
  })

  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      layout.last_columns = vim.o.columns
      layout.lock_layout(150)
      vim.schedule(terminal.restore_width)
    end,
  })

  vim.api.nvim_create_autocmd("WinResized", {
    group = group,
    callback = function()
      if layout.margin_state.syncing or layout.restoring_agy or status.syncing then
        return
      end
      if vim.o.columns ~= layout.last_columns then
        layout.last_columns = vim.o.columns
        layout.lock_layout(150)
        vim.schedule(terminal.restore_width)
        return
      end
      if layout.is_layout_locked() then
        return
      end
      local wins = vim.v.event and vim.v.event.windows or { vim.api.nvim_get_current_win() }
      local status_win = status.win_id()
      local need_status_render = false
      for _, win in ipairs(wins) do
        if vim.api.nvim_win_is_valid(win) then
          local buf = vim.api.nvim_win_get_buf(win)
          if vim.b[buf].is_antigravity_terminal then
            if layout.has_other_normal_win(win) then
              layout.save_width(vim.api.nvim_win_get_width(win))
            end
            if vim.fn.mode() == "t" or terminal.is_at_bottom(win, buf) then
              vim.schedule(function()
                terminal.scroll_to_bottom(win, buf)
              end)
            end
            need_status_render = true
          elseif status_win and win == status_win then
            need_status_render = true
          end
        end
      end
      if need_status_render and status.is_open() then
        vim.schedule(status.render)
      end
      if layout.margin_state.plan_win and vim.api.nvim_win_is_valid(layout.margin_state.plan_win) then
        vim.schedule(function()
          layout.sync_plan_margins(layout.margin_state.plan_win)
        end)
      end
    end,
  })
end

local function setup_commands_and_keymaps()
  local cfg = config.values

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
    elseif sub == "status" then
      M.toggle_status()
    elseif sub == "status-refresh" then
      M.refresh_status()
    else
      vim.notify("Unknown Agy subcommand: " .. sub, vim.log.levels.WARN)
    end
  end, {
    nargs = "*",
    complete = function(_, line)
      local parts = vim.split(line, "%s+", { trimempty = true })
      if #parts <= 2 then
        return { "toggle", "open-plan", "status", "status-refresh" }
      end
      return {}
    end,
    desc = "Antigravity (agy) commands: toggle | open-plan [path] | status | status-refresh",
  })

  vim.cmd([[cnoreabbrev <expr> agy (getcmdtype() == ':' && getcmdline() == 'agy') ? 'Agy' : 'agy']])

  if cfg.keymap then
    vim.keymap.set("n", cfg.keymap, M.toggle, {
      desc = "Toggle Antigravity (agy) terminal split",
    })
  end

  if cfg.plan_keymap then
    vim.keymap.set("n", cfg.plan_keymap, M.pick_plan, {
      desc = "Open Antigravity plan picker",
    })
  end

  if cfg.status_keymap then
    vim.keymap.set("n", cfg.status_keymap, M.toggle_status, {
      desc = "Toggle Antigravity bottom status window",
    })
  end
end

function M.setup(opts)
  config.setup(opts)
  status.setup_highlights()
  layout.last_columns = vim.o.columns
  setup_autocmds()
  setup_commands_and_keymaps()
end

return M
