-- Route editing, clipboard, and pane navigation across terminal layers.
local keymap = vim.keymap.set

-- Section: Direct macOS Command events

-- Enhanced terminal input can deliver Command directly instead of WezTerm's
-- translated Home/End events. Give both paths the same native Vim behavior.
if vim.fn.has("macunix") == 1 then
  local modes = { "n", "x", "s", "o", "i", "c", "t" }
  for _, key in ipairs({ "Left", "h" }) do
    keymap(modes, "<D-" .. key .. ">", "<Home>", { desc = "Move to beginning of line" })
  end
  for _, key in ipairs({ "Right", "l" }) do
    keymap(modes, "<D-" .. key .. ">", "<End>", { desc = "Move to end of line" })
  end
  local file_modes = { "n", "x", "s", "o", "i" }
  keymap(file_modes, "<D-Up>", "<C-Home>", { desc = "Move to beginning of file" })
  keymap(file_modes, "<D-Down>", "<C-End>", { desc = "Move to end of file" })
end

-- Section: Clipboard aliases
keymap({ "n", "x" }, "<leader>y", [["+y]], { desc = "Copy to clipboard" })
keymap("n", "<leader>Y", [["+Y]], { desc = "Copy line to clipboard" })
keymap({ "n", "x" }, "<leader>p", [["+p]], { desc = "Paste from clipboard" })

-- Section: Word motion and nested-pane decisions
local function move_word_back_in_line()
  vim.fn.search([[\<]], "bW", vim.fn.line("."))
end

local function move_word_forward_in_line()
  if vim.fn.search([[\<]], "W", vim.fn.line(".")) == 0 then
    local line = vim.api.nvim_get_current_line()
    vim.api.nvim_win_set_cursor(0, { vim.fn.line("."), #line })
  end
end

local function move_window_or_pane(key, direction)
  local current_window = vim.api.nvim_get_current_win()
  vim.cmd.wincmd(key)
  if vim.api.nvim_get_current_win() ~= current_window then
    return
  end

  -- Herdr can be nested inside tmux. Focus the nearest enclosing pane first.
  if vim.env.HERDR_ENV == "1" and vim.env.HERDR_PANE_ID and vim.fn.executable("herdr") == 1 then
    vim.fn.system({ "herdr", "pane", "focus", "--direction", direction, "--pane", vim.env.HERDR_PANE_ID })
  elseif vim.env.TMUX and vim.fn.executable("tmux") == 1 then
    vim.fn.system({ "tmux", "select-pane", "-" .. direction:sub(1, 1):upper() })
  end
end

-- Section: Portable motion and scrolling
local editing_modes, normal_modes = { "n", "x", "i" }, { "n", "x" }
for keys, modes in pairs({ ["<C-Left>"] = editing_modes, ["<A-Left>"] = editing_modes, ["<C-h>"] = normal_modes }) do
  keymap(modes, keys, move_word_back_in_line, { desc = "Move back one word on current line" })
end
for keys, modes in pairs({ ["<C-Right>"] = editing_modes, ["<A-Right>"] = editing_modes, ["<C-l>"] = normal_modes }) do
  keymap(modes, keys, move_word_forward_in_line, { desc = "Move forward one word on current line" })
end
for _, keys in ipairs({ "<C-Up>", "<C-k>" }) do
  keymap(normal_modes, keys, "5<C-y>", { desc = "Scroll up 5 lines" })
end
for _, keys in ipairs({ "<C-Down>", "<C-j>" }) do
  keymap(normal_modes, keys, "5<C-e>", { desc = "Scroll down 5 lines" })
end
keymap("i", "<C-Up>", "<C-o>5<C-y>", { desc = "Scroll up 5 lines" })
keymap("i", "<C-Down>", "<C-o>5<C-e>", { desc = "Scroll down 5 lines" })

-- Section: Buffer and pane navigation
keymap("n", "<leader>x", "<cmd>wq<cr>", { desc = "Save and quit" })
keymap("n", "<leader>[", "<cmd>bprevious<cr>", { desc = "Previous buffer" })
keymap("n", "<leader>]", "<cmd>bnext<cr>", { desc = "Next buffer" })
keymap("n", "<leader>bd", "<cmd>bdelete<cr>", { desc = "Delete buffer" })
keymap("n", "<leader>\\", "<cmd>vsplit<cr>", { desc = "Vertical split" })
keymap("n", "<leader>|", "<cmd>vsplit<cr>", { desc = "Vertical split" })
keymap("n", "<leader>-", "<cmd>split<cr>", { desc = "Horizontal split" })
for key, target in pairs({
  h = { "left", "left" }, j = { "down", "lower" }, k = { "up", "upper" }, l = { "right", "right" },
}) do
  keymap("n", "<A-" .. key .. ">", function()
    move_window_or_pane(key, target[1])
  end, { desc = "Move to " .. target[2] .. " window or enclosing pane" })
end
keymap("x", "J", ":move '>+1<cr>gv=gv", { desc = "Move selection down" })
keymap("x", "K", ":move '<-2<cr>gv=gv", { desc = "Move selection up" })

-- Section: Saving, terminal mode, and diagnostics
keymap("n", "<leader>w", "<cmd>write<cr>", { desc = "Save file" })
keymap("n", "<leader>q", "<cmd>quit<cr>", { desc = "Quit window" })
keymap("n", "<Esc>", "<cmd>nohlsearch<cr>", { desc = "Clear search highlight" })
keymap("t", "<Esc><Esc>", [[<C-\><C-n>]], { desc = "Exit terminal mode" })
keymap("n", "[d", function()
  vim.diagnostic.jump({ count = -1, float = true })
end, { desc = "Previous diagnostic" })
keymap("n", "]d", function()
  vim.diagnostic.jump({ count = 1, float = true })
end, { desc = "Next diagnostic" })
keymap("n", "<leader>dd", vim.diagnostic.open_float, { desc = "Line diagnostic" })
keymap("n", "<leader>dl", vim.diagnostic.setloclist, { desc = "Diagnostic list" })
keymap("n", "]q", "<cmd>cnext<cr>", { desc = "Next quickfix item" })
keymap("n", "[q", "<cmd>cprevious<cr>", { desc = "Previous quickfix item" })
