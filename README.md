# antigravity.nvim

Open and toggle `agy` in a persistent right-hand vertical split in Neovim, with a bufferline tab and automatic width persistence across restarts and reboots.

## Installation (`lazy.nvim`)

```lua
{
  "creeper5820/antigravity.nvim",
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
  keymap = "<leader>ta", -- set to false to disable
})
```

## Usage

- `<leader>ta` (or `:AntigravityToggle`): Toggle the `agy` vertical split. Closing the split keeps `agy` running in the background and visible in your bufferline.
- Resize the split (e.g. `<C-Left>` / `<C-Right>`): Width is automatically saved to `state_file` and restored next time you open it, even after restarting Neovim or rebooting.
