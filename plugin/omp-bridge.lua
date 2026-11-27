if vim.g.loaded_omp_bridge == 1 then
  return
end
vim.g.loaded_omp_bridge = 1

if vim.fn.has("nvim-0.10") == 0 then
  vim.notify("[OMP Bridge] 需要 Neovim >= 0.10", vim.log.levels.ERROR)
  return
end

require("omp-bridge.commands").define()
