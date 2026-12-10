dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  highlight = { mode = "disabled" },
  render = { validate = false },
})
local api = vim.api
local sessions = require("vimoi.render")
local source = api.nvim_create_buf(false, true)
vim.bo[source].filetype = "gotmpl"
vim.b[source].vimoi_template_filetype = "lua"
local output = sessions.get(source).buf
local ordinary = api.nvim_create_buf(false, true)
-- Both help translations provide the same executable capability-based setup.
local function example(path)
  return assert(require("vimoi.core.util").read_file(path):match("%*vimoi%-lsp%-events%*.- >lua\n(.-)\n<"))
end
local code = example("doc/vimoi.txt")
assert(code == example("doc/vimoi.cnx"))
assert(loadstring(code))()
local events = {}
api.nvim_create_autocmd("User", {
  pattern = { "VimoiLspAttach", "VimoiLspDetach" },
  callback = function(event)
    events[#events + 1] = { name = event.match, data = event.data }
    if event.match == "VimoiLspAttach" then
      local client = assert(vim.lsp.get_client_by_id(event.data.client_id))
      assert(client:supports_method("textDocument/documentHighlight", event.data.output_buf))
    end
  end,
})

-- Use Neovim's actual client lifecycle with an in-process test server.
local function start(name)
  local id = assert(vim.lsp.start({
    name = name,
    cmd = function(dispatchers)
      local closing = false
      return {
        request = function(method, _, callback)
          vim.schedule(function()
            callback(nil, method == "initialize" and {
              capabilities = { textDocumentSync = 1, documentHighlightProvider = true },
            } or nil)
          end)
          return true, 1
        end,
        notify = function()
          return true
        end,
        is_closing = function()
          return closing
        end,
        terminate = function()
          closing = true
          dispatchers.on_exit(0, 0)
        end,
      }
    end,
  }, { bufnr = output }))
  assert(vim.wait(3000, function()
    return vim.lsp.get_client_by_id(id).initialized and events[#events] and events[#events].data.client_id == id
  end))
  return id
end
local function check(index, name, id, buf)
  local event = assert(events[index], "missing event " .. index)
  assert(event.name == "VimoiLsp" .. name, vim.inspect(event))
  assert(vim.deep_equal(event.data, { bufnr = source, output_buf = buf, client_id = id }), vim.inspect(event))
end

local first = start("vimoi-events-first")
check(1, "Attach", first, output)
local second = start("vimoi-events-second")
check(2, "Attach", second, output)
assert(#events == 2)
assert(#api.nvim_get_autocmds({ group = "host_highlights", buffer = source }) == 5)

-- Ordinary buffers and the template source itself do not emit host events.
assert(vim.lsp.buf_attach_client(ordinary, first))
assert(vim.lsp.buf_attach_client(source, first))
assert(#events == 2)
vim.lsp.buf_detach_client(ordinary, first)
vim.lsp.buf_detach_client(source, first)
assert(#events == 2)

vim.lsp.buf_detach_client(output, first)
check(3, "Detach", first, output)
assert(vim.lsp.buf_is_attached(output, second))
assert(vim.lsp.buf_attach_client(output, first))
check(4, "Attach", first, output)

-- Buffer destruction emits detach for both clients; replacement has a new ID.
local retired = output
api.nvim_buf_delete(output, { force = true })
assert(#events == 6)
local detached = {}
for index = 5, 6 do
  local id = events[index].data.client_id
  check(index, "Detach", id, retired)
  detached[id] = true
end
assert(detached[first] and detached[second])
output = sessions.get(source).buf
assert(output ~= retired)
assert(vim.lsp.buf_attach_client(output, first))
check(7, "Attach", first, output)

-- Source teardown still forwards its rendered buffer's final detach.
api.nvim_buf_delete(source, { force = true })
check(8, "Detach", first, output)
assert(#events == 8)
vim.lsp.stop_client({ first, second }, true)
print(
  "Host LSP events: native attach/detach, payload, multiple clients, ordinary buffers, output replacement and source teardown"
)
