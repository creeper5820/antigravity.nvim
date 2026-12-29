local M = {}

M.defaults = {
  cmd = "agy",
  position = "botright",
  default_width_ratio = 0.4,
  min_width = 20,
  state_file = vim.fn.stdpath("state") .. "/antigravity_win_width",
  keymap = "<leader>ao",
  plan_keymap = "<leader>tp",
  brain_dir = vim.fn.expand("~/.gemini/antigravity-cli/brain"),
  auto_open_plan = true,
  auto_insert = true,
  buflisted = false,
  plan_max_width = 96,
  padding_left = 2,
  comment_icon = "󰆉",
  status_keymap = false,
  status = {
    enabled = true,
    height = "auto",
    stack_with_default = true,
    inject_statusline = true,
    quota_interval = 60,
    quota_debounce = 10,
    show_all_groups = false,
    bar_filled = "■",
    bar_empty = "■",
    max_bar_width = 48,
    bar_empty_blend = 0.16,
    hide_split_separator = false,
    usage_cmd = nil,
    settings_file = vim.fn.expand("~/.gemini/antigravity-cli/settings.json"),
  },
}

M.values = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.values = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  return M.values
end

return M
