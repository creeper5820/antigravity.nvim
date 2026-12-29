<div align="center">

# 🌌 antigravity.nvim

**让 Antigravity CLI (`agy`) 无缝融入你的 Neovim / LazyVim 工作流**

[![Neovim](https://img.shields.io/badge/Neovim-0.10%2B-57A143?style=for-the-badge&logo=neovim&logoColor=white)](https://neovim.io)
[![Lua](https://img.shields.io/badge/Lua-2C2D72?style=for-the-badge&logo=lua&logoColor=white)](https://www.lua.org)
[![LazyVim](https://img.shields.io/badge/LazyVim-Ready-89B4FA?style=for-the-badge&logo=neovim&logoColor=1E1E2E)](https://www.lazyvim.org)
[![Tests](https://img.shields.io/github/actions/workflow/status/creeper5820/antigravity.nvim/test.yml?branch=main&style=for-the-badge&label=Tests)](https://github.com/creeper5820/antigravity.nvim/actions)

右侧固定侧边栏 · 底部常驻状态面板 · 宽度永久记忆 · 自动居中渲染计划 · 交互式行内评审回传

</div>

---

## ✨ 核心特性

| 特性 | 说明 |
| :--- | :--- |
| 🪟 **Explorer 风格侧边栏** | 原生 `winfixwidth` + `winfixbuf` + `buflisted = false`，关闭全部代码 buffer 也不会把 `agy` 撑满全屏，内置左侧呼吸感留白 |
| 📊 **底部常驻状态信息窗** | 在 `agy` 正下方独立分屏，通过会话级 `--settings` 实时监听上下文占用、模型与 Agent 状态，配合异步 `agy usage --json` 展示当前模型分组的 5h/周额度与重置倒计时，不抢焦点、三档宽度自适应 |
| 💾 **宽度跨重启 / 跨关机记忆** | 监听 `WinResized` 自动将宽度写入 `stdpath("state")`，用 `<C-Left>` / `<C-Right>` 调完即生效，重启系统依旧如初 |
| ⚡ **零轮询 · 多实例精准隔离** | 通过 `jobstart` 的 `on_stdout` 直接监听当前 `agy` 子进程输出；多开 Neovim 并行跑多个 `agy` 或恢复历史会话，**绝不串台、绝不误弹旧计划** |
| 📖 **居中沉浸式计划阅读视图** | 可选集成 `render-markdown.nvim`，自动限制居中阅读宽度（默认 `96` 列）、关闭 `MD013` 诊断干扰、禁用光标处反隐藏，纯阅读体验拉满 |
| 󰆉 **交互式行内评审回传** | 在只读计划里直接按 `c` 写行内虚拟评论、按 `s` 二次确认直传回 `agy` 且保留计划窗继续追更、按 `q` 二次确认干净退出 |

---

## 🧭 工作流一览

```mermaid
flowchart LR
    A["<leader>ao 打开 agy 侧边栏"] --> B["agy 生成/更新 /plan"]
    B -->|"on_stdout 单实例捕获"| C["主编辑区自动居中渲染 Markdown"]
    C -->|"c 添加行内虚拟评论"| C
    C -->|"s 二次确认提交"| D["chansend 直传回当前 agy"]
    D -->|"保留计划窗口"| B
    C -->|"q 二次确认退出"| E["保留布局并关闭计划"]
```

---

## 📦 安装（`lazy.nvim`）

```lua
return {
  {
    "creeper5820/antigravity.nvim",
    dependencies = {
      -- 可选：用于在只读计划视图中获得精美渲染效果
      { "MeanderingProgrammer/render-markdown.nvim", optional = true },
    },
    opts = {},
  },
}
```

> [!TIP]
> 插件 **100% 自包含**：无需修改全局 `GEMINI.md`，无需安装任何外部脚本，无需额外 CLI 依赖（仅需本机已安装 `agy`）。

---

## ⌨️ 快捷键与命令

### 全局操作

| 快捷键 / 命令 | 功能 |
| :--- | :--- |
| `<leader>ao` / `:agy toggle` | 打开或隐藏右侧 `agy` 侧边栏及底部状态窗（隐藏后会话在后台保活） |
| `:agy status` | 单独开关 `agy` 底部的常驻状态窗口 |
| `:agy status-refresh` | 立即异步刷新账户额度信息 |
| `<leader>tp` / `:agy open-plan` | 打开历史计划选择器（当前会话计划置顶并标注 `[current]`） |
| `:agy open-plan <path>` | 以只读居中评审视图打开指定 Markdown 计划 |
| `<C-Left>` / `<C-Right>` | 调整 `agy` 侧边栏宽度并自动持久化保存 |

### 计划评审模式（Buffer 局部）

| 按键 | 模式 | 功能 |
| :---: | :---: | :--- |
| `c` | `n` / `x` | 在光标下方打开**独立多行悬浮编辑窗**添加评论；在已有评论行按 `c` 可选编辑 / 新增 / 删除 |
| `<CR>` | `n` | 直接在悬浮窗中编辑当前行已有评论 |
| `d` | `n` | 删除当前行评论 |
| `C` | `n` | 打开本计划所有评论列表，选中任意一条跳转并编辑 |
| `]c` / `[c` | `n` | 跳转到下一条 / 上一条评论 |
| `s` | `n` | 二次确认后将全部评论（无评论则发送批准）提交给 `agy`，**清空已提交评论并保留计划窗口** |
| `q` | `n` | 二次确认后仅退出并关闭计划 buffer（不发送任何内容，不破坏窗口布局） |

> 悬浮评论编辑器内支持完整 Neovim 编辑体验（多行、粘贴、撤销、Markdown 高亮）：`<C-s>` 或 `:w` 保存关闭（清空内容保存即删除），`q` / `<Esc>` 取消。

### 底部状态窗口（Buffer 局部）

| 按键 | 模式 | 功能 |
| :---: | :---: | :--- |
| `r` | `n` | 立即手动刷新账户额度用量 |
| `q` | `n` | 临时隐藏状态窗口并将焦点还回 `agy`（可通过 `:Agy status` 重新打开） |

---

## ⚙️ 完整配置项

以下为全部默认配置，按需覆写即可：

```lua
require("antigravity").setup({
  cmd = "agy",                                                -- 启动命令（支持 string 或 string[]）
  position = "botright",                                      -- 分屏位置
  default_width_ratio = 0.4,                                  -- 首次打开默认宽度占比
  min_width = 20,                                             -- 最小宽度（列）
  state_file = vim.fn.stdpath("state") .. "/antigravity_win_width", -- 宽度持久化文件
  keymap = "<leader>ao",                                      -- 开关 agy 侧边栏（false 禁用）
  plan_keymap = "<leader>tp",                                 -- 打开计划选择器（false 禁用）
  brain_dir = vim.fn.expand("~/.gemini/antigravity-cli/brain"), -- Antigravity brain 目录
  auto_open_plan = true,                                      -- 检测到新/更新计划时在主编辑区静默打开（不抢焦点）
  auto_insert = true,                                         -- 切入 agy 窗口时自动进入 Terminal 输入模式
  buflisted = false,                                          -- 与 Explorer 一致不占代码 tab；设为 true 则显示在 bufferline
  plan_max_width = 96,                                        -- 计划居中阅读宽度（列）；设为 0 或 false 关闭居中
  padding_left = 2,                                           -- agy 侧边栏左侧内边距（列）；设为 0 关闭
  comment_icon = "󰆉",                                        -- 行内评论 Nerd Font 图标
  status_keymap = false,                                      -- 单独开关底部状态窗的快捷键（如 "<leader>as"）
  status = {
    enabled = true,                                           -- 打开 agy 时自动在底部附带常驻圆角状态卡片
    height = "auto",                                          -- 默认 5 行（show_all_groups = true 时自动扩展）或固定正整数
    stack_with_default = true,                                -- 保留 agy 原生底栏；设为 false 隐藏 agy 内部状态栏
    inject_statusline = true,                                 -- 启动 agy 时通过临时 --settings 注入实时状态采集器
    quota_interval = 60,                                      -- 后台刷新额度间隔（秒）；0 或 false 禁用定时刷新
    quota_debounce = 10,                                      -- 对话回合结束（busy->idle）刷新额度的最小防抖（秒）
    show_all_groups = false,                                  -- 默认仅展示当前模型所属额度分组；设为 true 显示全部
    bar_filled = "■",                                         -- 进度条已填充字符（语义高亮色）
    bar_empty = "■",                                          -- 进度条未填充字符（自动混色 16% 低对比度暗槽）
    max_bar_width = 48,                                       -- 进度条最大格数上限，超宽屏下保持比例
    bar_empty_blend = 0.16,                                   -- 未填充暗槽相对背景的前景混色比例
    hide_split_separator = false,                             -- 保留原生窗口水平分割线；设为 true 可隐藏上方 agy 窗口的 horiz 分割线
    usage_cmd = nil,                                          -- 默认自动推导为 { agy_bin, "usage", "--json" }
    settings_file = vim.fn.expand("~/.gemini/antigravity-cli/settings.json"), -- 自动透传已有自定义 statusLine
  },
})
```

---

## 💡 设计细节

- **多 `agy` 并行零串台**：每个 Neovim 实例只消费自己 `jobstart` 启动的 `agy` 子进程 PTY `stdout`，捕获到 `brain/<conv-id>/<file>.md` 时才绑定当前会话并触发打开。
- **恢复旧会话不乱弹**：启动终端时记录 `term_start_time`，恢复历史会话回放旧消息时仅绑定 `conv-id` 供选择器标记 `[current]`，只对 `mtime >= term_start_time` 的新/更新计划自动弹窗。
- **无感跨过居中留白**：宽屏下计划左右两侧的透明留白窗自带 `WinEnter` 焦点透传，`<C-h>` / `<C-l>` 直接在 Explorer ↔ 计划正文 ↔ `agy` 之间丝滑跳转；切到其他代码 tab 时自动销毁留白恢复全宽。
- **不影响普通 Markdown 编辑**：对 `render-markdown.nvim` 的 `anti_conceal = false` 和 `vim.diagnostic` 禁用仅作用于只读计划 buffer，平时编辑 Markdown 体验原封不动。

---

## 🏗️ 项目结构与测试

```text
lua/antigravity/
├── init.lua       # 公开 API 门面、autocmd / 命令 / 快捷键装配
├── config.lua     # 默认配置与合并管理
├── layout.lua     # 宽度持久化、布局锁、计划居中留白、会话临时缓存清理
├── terminal.lua   # agy 侧边栏、foldcolumn 零溢出留白、on_stdout 隔离捕获
├── status.lua     # 底部常驻状态窗口、--settings statusLine 监听、异步额度与三档响应式渲染
├── plan.lua       # nofile 只读计划视图、render-markdown 集成与计划选择器
└── comments.lua   # 光标下多行悬浮评论编辑器、虚拟行渲染与增删改查
tests/
├── run.lua           # 零依赖无头 Neovim 测试运行器
├── terminal_spec.lua # 侧边栏属性、PTY 宽度、sidescrolloff、缩放免疫、on_stdout
├── plan_spec.lua     # nofile 视图、居中留白、焦点透传、会话清理
├── comments_spec.lua # 悬浮评论编辑器、编辑/删除/跳转、提交清空
└── status_spec.lua   # 底部状态窗分屏几何、独立焦点、fs_event、异步额度与三档自适应
```

本地运行全套自动化测试：

```sh
make test
```

---

<div align="center">
Made with ❤️ for Neovim & Antigravity CLI
</div>
