local M = {}

local specs = {
  "tests/terminal_spec.lua",
  "tests/plan_spec.lua",
  "tests/comments_spec.lua",
  "tests/status_spec.lua",
}

local total, passed, failed = 0, 0, 0

local function run_case(spec_name, name, fn)
  total = total + 1
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    io.write(string.format("  [PASS] %s :: %s\n", spec_name, name))
  else
    failed = failed + 1
    io.write(string.format("  [FAIL] %s :: %s\n         %s\n", spec_name, name, tostring(err)))
  end
end

function M.run_all()
  for _, path in ipairs(specs) do
    local chunk, load_err = loadfile(path)
    if not chunk then
      failed = failed + 1
      io.write(string.format("  [LOAD ERROR] %s: %s\n", path, tostring(load_err)))
    else
      local cases = chunk()
      for _, case in ipairs(cases) do
        run_case(path, case.name, case.fn)
      end
    end
  end

  io.write(string.format("\nSummary: %d passed, %d failed, %d total\n", passed, failed, total))
  if failed > 0 then
    vim.cmd("cquit 1")
  else
    vim.cmd("qa!")
  end
end

M.run_all()
