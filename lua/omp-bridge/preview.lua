-- Floating-window preview with explicit send choices.
local M = {}

local function close(state)
  if state.closed then
    return
  end
  state.closed = true
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    pcall(vim.api.nvim_win_close, state.win, true)
  end
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    pcall(vim.api.nvim_buf_delete, state.buf, { force = true })
  end
end

-- on_choose is called with "submit", "append", or nil (cancelled).
function M.open(text, opts, on_choose)
  opts = opts or {}
  on_choose = on_choose or function() end

  local lines = vim.split(text or "", "\n", { plain = true })
  if #lines == 0 then
    lines = { "" }
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = opts.filetype or "markdown"
  vim.bo[buf].bufhidden = "wipe"

  local ui = vim.api.nvim_list_uis()[1]
  local columns = ui and ui.width or 100
  local rows = ui and ui.height or 30
  local width = math.max(20, math.min(100, math.floor(columns * 0.8)))
  local height = math.max(5, math.min(#lines, math.floor(rows * 0.7)))

  local config = {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((rows - height) / 2) - 1),
    col = math.max(0, math.floor((columns - width) / 2)),
    style = "minimal",
    border = "rounded",
    title = opts.title or " OMP Bridge 预览 ",
    title_pos = "center",
    footer = " <CR> 发送并提交 · a 仅粘贴 · q / <Esc> 取消 ",
    footer_pos = "center",
  }

  local ok, win = pcall(vim.api.nvim_open_win, buf, true, config)
  if not ok then
    -- Older Neovim builds reject footer/title_pos; retry with the minimum.
    config.footer = nil
    config.footer_pos = nil
    config.title_pos = nil
    ok, win = pcall(vim.api.nvim_open_win, buf, true, config)
  end
  if not ok then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    vim.notify("[OMP Bridge] 无法打开预览窗口：" .. tostring(win), vim.log.levels.ERROR)
    return
  end

  local state = { buf = buf, win = win, closed = false }

  local function choose(choice)
    return function()
      if state.closed then
        return
      end
      close(state)
      on_choose(choice)
    end
  end

  vim.keymap.set("n", "<CR>", choose("submit"), { buffer = buf, nowait = true, silent = true })
  vim.keymap.set("n", "a", choose("append"), { buffer = buf, nowait = true, silent = true })
  vim.keymap.set("n", "q", choose(nil), { buffer = buf, nowait = true, silent = true })
  vim.keymap.set("n", "<Esc>", choose(nil), { buffer = buf, nowait = true, silent = true })

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      state.closed = true
    end,
  })
end

return M
