# antigravity.nvim

Open and toggle `agy` in a persistent right-hand sidebar split in Neovim, with Explorer-like fixed window behavior, automatic width persistence across restarts/reboots, and an interactive centered Markdown plan viewer & review mode.

## Installation (`lazy.nvim`)

```lua
{
  "creeper5820/antigravity.nvim",
  dependencies = {
    { "MeanderingProgrammer/render-markdown.nvim", optional = true },
  },
  opts = {},
}
```

## Configuration

Default options:

```lua
require("antigravity").setup({
  cmd = "agy",
  position = "botright",
  default_width_ratio = 0.4,
  min_width = 20,
  state_file = vim.fn.stdpath("state") .. "/antigravity_win_width",
  keymap = "<leader>ao", -- set to false to disable
  plan_keymap = "<leader>tp", -- set to false to disable
  brain_dir = vim.fn.expand("~/.gemini/antigravity-cli/brain"),
  auto_open_plan = true,
  buflisted = false, -- sidebar behavior like Explorer; set true to show in bufferline
  plan_max_width = 96, -- centered reading width for plan view; set 0/false to disable
  padding_left = 2, -- left inner padding (columns) for the agy terminal split
  comment_icon = "󰆉", -- Nerd Font icon for inline review comments
})
```

## Usage

- `<leader>ao` / `:agy toggle`: Toggle the `agy` sidebar split (`winfixwidth` + `winfixbuf`, matching Explorer behavior). Closing the split keeps `agy` running in the background.
- Resize the split (e.g. `<C-Left>` / `<C-Right>`): Width is automatically saved to `state_file` and restored across Neovim restarts and reboots.
- `<leader>tp` / `:agy open-plan [path]`: Pick and open an Antigravity plan in a centered read-only rendered Markdown view (`render-markdown.nvim` if installed, diagnostics disabled).
- **Auto-open plans (multi-instance isolated)**: Each `agy` terminal monitors only its own PTY `stdout` for newly written/updated `brain/<conv-id>/*.md` paths (`mtime >= term_start_time`), so multiple parallel `agy` sessions and resumed sessions never interfere with each other.
- **Plan review keymaps** (inside the plan buffer):
  - `c` (`n` / `x`): Add an inline review comment on the current line or visual selection.
  - `s` (`n`): Confirm and submit all comments (or approval if none) directly to `agy`, clearing submitted comments while keeping the plan buffer open.
  - `q` (`n`): Confirm and quit the plan buffer without submitting.
