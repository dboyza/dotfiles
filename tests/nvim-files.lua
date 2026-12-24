-- Check palette loading, file autocommands, and language-server mappings.
local palette = require("config.palette")
assert(palette.iris:match("^#%x%x%x%x%x%x$"), "Neovim must read the shared palette through its linked config directory")

-- Section: Saving and reopening files
local temp = vim.fn.tempname()
local path = temp .. "/new folder/nested/file.txt"
vim.cmd.edit(vim.fn.fnameescape(path))
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two", "three" })
vim.cmd("silent write")
assert(vim.deep_equal(vim.fn.readfile(path), { "one", "two", "three" }), "saving must create missing folders")

vim.fn.setpos("'\"", { 0, 3, 2, 0 })
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.api.nvim_exec_autocmds("BufReadPost", { buffer = 0 })
assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 3, 1 }), "reopening must restore the last position")

-- Section: Language-server mappings, using an in-process server
local function attach(capabilities)
  local buf = vim.api.nvim_create_buf(true, false)
  local id = assert(vim.lsp.start({
    name = "fixture-" .. buf,
    cmd = function()
      return {
        request = function(method, _, callback)
          callback(nil, method == "initialize" and { capabilities = capabilities } or nil)
          return true, 1
        end,
        notify = function() return true end,
        is_closing = function() return false end,
        terminate = function() end,
      }
    end,
  }, { bufnr = buf }))
  assert(vim.wait(2000, function() return vim.lsp.buf_is_attached(buf, id) and vim.b[buf].changedtick end))
  local mapped = {}
  for _, entry in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do mapped[entry.lhs] = entry.desc end
  return mapped
end
local plain, hints = attach({}), attach({ inlayHintProvider = true })
for lhs, desc in pairs({ gd = "Go to definition", gr = "References", K = "Hover", [" rn"] = "Rename", [" ca"] = "Code action" }) do
  assert(plain[lhs] == desc, "language servers must map " .. lhs)
end
assert(not plain[" th"] and hints[" th"], "the inlay-hint toggle must appear only when the server supports it")

vim.fn.delete(temp, "rf")
print("Neovim palette, file saving, position restore, and language-server mappings passed")
