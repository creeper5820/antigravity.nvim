local agy = require("antigravity")
local comments = require("antigravity.comments")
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
    name = "floating multi-line comment editor, <CR> edit, ]c/[c jump, d delete, s submit & clear",
    fn = function()
      reset_editor()
      local tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      local plan_path = tmp .. "/review.md"
      vim.fn.writefile({ "# Title", "Line 2", "Line 3", "Line 4", "Line 5" }, plan_path)

      vim.o.columns = 180
      vim.o.lines = 40
      agy.setup({ state_file = tmp .. "/width" })

      local orig_send = agy.send_to_agy
      local sent_payload = nil
      agy.send_to_agy = function(txt)
        sent_payload = txt
        return true
      end

      assert(agy.open_plan(plan_path) == true)
      local pwin = vim.api.nvim_get_current_win()
      local pbuf = vim.api.nvim_get_current_buf()

      -- 1. Press c -> opens floating editor, write 2 lines, save with <C-s>
      vim.api.nvim_win_set_cursor(pwin, { 1, 0 })
      vim.api.nvim_feedkeys("c", "mx", false)
      local fwin = vim.api.nvim_get_current_win()
      local fbuf = vim.api.nvim_get_current_buf()
      assert(fwin ~= pwin, "expected floating editor")
      local fcfg = vim.api.nvim_win_get_config(fwin)
      assert(fcfg.relative == "win" and fcfg.win == pwin)
      assert(vim.bo[fbuf].buftype == "acwrite")

      vim.cmd("stopinsert")
      vim.api.nvim_buf_set_lines(fbuf, 0, -1, false, { "First line", "Second line" })
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-s>", true, false, true), "mx", false)
      assert(vim.api.nvim_get_current_win() == pwin)
      local marks = vim.api.nvim_buf_get_extmarks(pbuf, comments.ns, 0, -1, { details = true })
      assert(#marks == 1 and #marks[1][4].virt_lines == 2)
      assert(marks[1][4].virt_lines[1][1][1]:find("󰆉", 1, true))

      -- 2. Press <CR> -> edit existing comment & save via :write
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "mx", false)
      fbuf = vim.api.nvim_get_current_buf()
      local pre = vim.api.nvim_buf_get_lines(fbuf, 0, -1, false)
      assert(pre[1] == "First line" and pre[2] == "Second line")
      vim.api.nvim_buf_set_lines(fbuf, 0, -1, false, { "Updated 1", "Updated 2" })
      vim.cmd("write")
      assert(vim.api.nvim_get_current_win() == pwin)
      assert(comments.get(pbuf)[1].text == "Updated 1\nUpdated 2")

      -- 3. Add comment on L4 & test ]c / [c jump
      vim.api.nvim_win_set_cursor(pwin, { 4, 0 })
      vim.api.nvim_feedkeys("c", "mx", false)
      vim.cmd("stopinsert")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "L4 note" })
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-s>", true, false, true), "mx", false)
      assert(#comments.get(pbuf) == 2)

      vim.api.nvim_win_set_cursor(pwin, { 1, 0 })
      vim.api.nvim_feedkeys("]c", "mx", false)
      assert(vim.api.nvim_win_get_cursor(pwin)[1] == 4)
      vim.api.nvim_feedkeys("[c", "mx", false)
      assert(vim.api.nvim_win_get_cursor(pwin)[1] == 1)

      -- 4. Delete L4 with d
      vim.api.nvim_win_set_cursor(pwin, { 4, 0 })
      vim.api.nvim_feedkeys("d", "mx", false)
      assert(#comments.get(pbuf) == 1)

      -- 5. Submit with s -> formatted multi-line payload, clears comments, stays open
      local orig_confirm = vim.fn.confirm
      vim.fn.confirm = function()
        return 1
      end
      vim.api.nvim_feedkeys("s", "mx", false)
      vim.fn.confirm = orig_confirm
      agy.send_to_agy = orig_send

      assert(sent_payload and sent_payload:find("- L1: Updated 1\n  Updated 2", 1, true))
      assert(#comments.get(pbuf) == 0, "comments must be cleared after s")
      assert(#vim.api.nvim_buf_get_extmarks(pbuf, comments.ns, 0, -1, {}) == 0)
      assert(vim.api.nvim_buf_is_valid(pbuf) and vim.fn.bufwinid(pbuf) ~= -1)

      vim.fn.delete(tmp, "rf")
    end,
  },
}
