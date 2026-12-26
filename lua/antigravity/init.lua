local M = {}

local defaults = {
  cmd = "agy",
  position = "botright",
  default_width_ratio = 0.4,
  min_width = 20,
  state_file = vim.fn.stdpath("state") .. "/antigravity_win_width",
  keymap = "<leader>ta",
}

local config = vim.deepcopy(defaults)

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
  vim.cmd("terminal " .. config.cmd)
  local new_buf = vim.api.nvim_get_current_buf()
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

  if config.keymap then
    vim.keymap.set("n", config.keymap, M.toggle, {
      desc = "Toggle Antigravity (agy) terminal split",
    })
  end
end

return M
