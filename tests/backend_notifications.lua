---@diagnostic disable: duplicate-set-field -- Capture real backend notifications.
if not vim.env.VIMOI_TEST_CONFORM or not vim.env.VIMOI_TEST_LINT then
  print("SKIP backend notification comparison: set VIMOI_TEST_CONFORM and VIMOI_TEST_LINT")
  return
end
vim.opt.runtimepath:append(vim.env.VIMOI_TEST_CONFORM)
vim.opt.runtimepath:append(vim.env.VIMOI_TEST_LINT)
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  highlight = { mode = "disabled" },
  render = { validate = false },
})
local api = vim.api
local util = require("vimoi.core.util")
local sessions = require("vimoi.render")
local await = dofile("tests/helpers/await.lua")
local source_map = require("vimoi.render.source_map")
local messages = {}
vim.notify = function(message, level)
  messages[#messages + 1] =
    { message = message:gsub("fixture%-native", "fixture"):gsub("fixture%-vimoi", "fixture"), level = level }
end
local function drain()
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(vim.wait(1000, function()
    return done
  end))
end
local function template(ft)
  local source = api.nvim_create_buf(false, true)
  util.set_buffer_text(source, "local x=1\n")
  vim.bo[source].filetype = "gotmpl"
  local trace = assert(await(source_map.trace, util.buffer_text(source)))
  require("vimoi.editor.highlight").configure_template_buffer(source, ft)
  return source, sessions.update(source, trace)
end

-- Execute the adapter published in both help translations.
local function adapter(path)
  return assert(util.read_file(path):match("formatter = (function%(bufnr%).-return not ran or err == nil\n%s*end),"))
end
local code = adapter("doc/vimoi.txt")
assert(code == adapter("doc/vimoi.cnx"))
local formatter = assert(loadstring("return " .. code))()
for _, scenario in ipairs({ "unconfigured", "missing", "failed" }) do
  local baseline
  for _, mode in ipairs({ "native", "vimoi" }) do
    package.loaded["conform"] = nil
    package.loaded["conform.runner"] = nil
    local conform = require("conform")
    conform.setup({
      formatters_by_ft = { vimoi_test = scenario ~= "unconfigured" and { "fixture" } or {} },
      formatters = {
        fixture = { command = scenario == "missing" and "/vimoi-nonexistent-formatter" or "false" },
      },
    })
    local source, state = template("vimoi_test")
    messages = {}
    for _ = 1, 3 do
      if mode == "native" then
        conform.format({ bufnr = state.buf, async = false })
      else
        local result = require("vimoi.api").format({ buf = source, gotmpl = false, formatter = formatter })
        if scenario == "failed" then
          assert(
            result == nil,
            vim.inspect({
              result = result,
              messages = messages,
              ft = vim.bo[state.buf].filetype,
              formatters = conform.list_formatters(state.buf),
            })
          )
        else
          assert(result == false)
        end
        assert(vim.wait(3000, function()
          return sessions.is_current(source, state.map)
        end))
      end
      drain()
    end
    assert(util.buffer_text(source) == "local x=1\n")
    assert(#messages == (scenario == "unconfigured" and 0 or 1), vim.inspect(messages))
    if mode == "native" then
      baseline = vim.deepcopy(messages)
    else
      assert(vim.deep_equal(messages, baseline), scenario .. ": " .. vim.inspect(messages))
    end
  end
end

local lint = require("lint")
lint.linters_by_ft.vimoi_test = { "fixture" }
for _, scenario in ipairs({ "missing", "exception" }) do
  local baseline
  for _, mode in ipairs({ "native", "vimoi" }) do
    lint.linters.fixture = {
      stdin = true,
      cmd = scenario == "missing" and "/vimoi-nonexistent-linter" or function()
        error("fixture-" .. mode, 0)
      end,
      parser = function()
        return {}
      end,
    }
    local source, state = template("vimoi_test")
    messages = {}
    for index = 1, 3 do
      if mode == "native" then
        api.nvim_buf_call(state.buf, function()
          lint.try_lint()
        end)
      else
        local text = "local x=" .. index .. "\n"
        util.set_buffer_text(source, text)
        sessions.update(source, assert(await(source_map.trace, text)))
        require("vimoi.editor.diagnostic").update(source)
      end
    end
    assert(#messages == (scenario == "missing" and 3 or 1), vim.inspect(messages))
    if mode == "native" then
      baseline = vim.deepcopy(messages)
    else
      assert(vim.deep_equal(messages, baseline), scenario .. ": " .. vim.inspect(messages))
    end
  end
end
print(
  "Native backend notification parity: Conform unconfigured/missing/failed; nvim-lint missing executable/Lua exception"
)
