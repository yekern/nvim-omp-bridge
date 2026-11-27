-- Minimal test bootstrap. Plenary is located via PLENARY_PATH or the default
-- lazy.nvim install path; tests are self-contained otherwise.
local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")

vim.opt.rtp:prepend(root)
vim.opt.swapfile = false
vim.opt.shadafile = "NONE"
vim.opt.undofile = false
vim.o.filetype = ""

local plenary = vim.env.PLENARY_PATH
if plenary == nil or plenary == "" then
  plenary = vim.fn.stdpath("data") .. "/lazy/plenary.nvim"
end

if vim.fn.isdirectory(plenary) == 0 then
  io.stderr:write("plenary.nvim not found; set PLENARY_PATH to its directory\n")
  vim.cmd("cquit 1")
end

vim.opt.rtp:append(plenary)
vim.cmd("runtime plugin/plenary.vim")
