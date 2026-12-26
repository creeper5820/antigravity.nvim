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
}

M.values = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.values = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  return M.values
end

return M
