-- Neovim context collection. This module never touches the network and never
-- prompts; callers decide how to handle unsaved buffers and empty selections.
local config = require("omp-bridge.config")
local util = require("omp-bridge.util")

local M = {}

function M.meta(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return nil, "当前缓冲区没有文件名，请先保存文件"
  end

  local cfg = config.get()
  local rel, root = util.rel_path(name, bufnr, cfg.context.root_markers)

  local cursor = { line = 1, col = 1 }
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) == bufnr then
    local pos = vim.api.nvim_win_get_cursor(win)
    cursor = { line = pos[1], col = pos[2] + 1 }
  end

  local filetype = vim.bo[bufnr].filetype

  return {
    bufnr = bufnr,
    path = name,
    rel_path = rel,
    root = root,
    filetype = (filetype ~= "" and filetype or "text"),
    cursor = cursor,
    unsaved = vim.bo[bufnr].modified,
    total_lines = vim.api.nvim_buf_line_count(bufnr),
  }
end

function M.file()
  local meta, err = M.meta()
  if not meta then
    return nil, err
  end
  local lines = vim.api.nvim_buf_get_lines(meta.bufnr, 0, -1, false)
  local content = table.concat(lines, "\n")
  return {
    kind = "file",
    meta = meta,
    lines = lines,
    content = content,
    byte_size = #content,
  }
end

-- Uses the most recent visual selection ('< and '>). Callers that run from a
-- Visual-mode mapping must leave Visual mode first; the marks are what make
-- the operation idempotent and independent of the active mode.
function M.selection()
  local bufnr = vim.api.nvim_get_current_buf()
  local start = vim.fn.getpos("'<")
  local finish = vim.fn.getpos("'>")

  if (start[1] ~= 0 and start[1] ~= bufnr) or (finish[1] ~= 0 and finish[1] ~= bufnr) then
    return nil, "最近的可视选区不属于当前缓冲区"
  end
  if start[2] == 0 or finish[2] == 0 then
    return nil, "没有可用的可视选区，请先在 Visual 模式下选择代码"
  end

  local start_lnum = math.min(start[2], finish[2])
  local end_lnum = math.max(start[2], finish[2])

  local vmode = vim.fn.visualmode()
  local sel_type = "v"
  if vmode == "V" then
    sel_type = "V"
  elseif vmode == "\22" then
    sel_type = "b"
  end

  local ok, lines = pcall(vim.fn.getregion, start, finish, { type = sel_type })
  if not ok then
    return nil, "无法读取可视选区：" .. tostring(lines)
  end
  if type(lines) ~= "table" or #lines == 0 then
    return nil, "可视选区为空"
  end

  local meta, err = M.meta(bufnr)
  if not meta then
    return nil, err
  end

  return {
    kind = "selection",
    meta = meta,
    lines = lines,
    start_line = start_lnum,
    end_line = end_lnum,
    mode = sel_type,
  }
end

function M.line()
  local meta, err = M.meta()
  if not meta then
    return nil, err
  end
  local lnum = meta.cursor.line
  local line = vim.api.nvim_buf_get_lines(meta.bufnr, lnum - 1, lnum, false)[1] or ""
  return {
    kind = "line",
    meta = meta,
    line_no = lnum,
    lines = { line },
  }
end

-- Selection plus `context.surrounding_lines` before/after. The selection is
-- included once; only the surrounding window is added.
function M.context()
  local sel, err = M.selection()
  if not sel then
    return nil, err
  end

  local cfg = config.get()
  local n = cfg.context.surrounding_lines
  local total = sel.meta.total_lines
  local window_start = math.max(1, sel.start_line - n)
  local window_end = math.min(total, sel.end_line + n)
  local lines = vim.api.nvim_buf_get_lines(sel.meta.bufnr, window_start - 1, window_end, false)

  return {
    kind = "context",
    meta = sel.meta,
    lines = lines,
    window_start = window_start,
    window_end = window_end,
    selection = {
      start_line = sel.start_line,
      end_line = sel.end_line,
      mode = sel.mode,
      lines = sel.lines,
    },
    surrounding = n,
  }
end

local DIAGNOSTIC_NAMES = {
  [vim.diagnostic.severity.ERROR] = "ERROR",
  [vim.diagnostic.severity.WARN] = "WARN",
  [vim.diagnostic.severity.INFO] = "INFO",
  [vim.diagnostic.severity.HINT] = "HINT",
}

function M.diagnostics()
  local meta, err = M.meta()
  if not meta then
    return nil, err
  end

  local items = vim.diagnostic.get(meta.bufnr)
  if #items == 0 then
    return nil, "当前文件没有 LSP 诊断信息"
  end

  local counts = { ERROR = 0, WARN = 0, INFO = 0, HINT = 0 }
  local list = {}

  for _, item in ipairs(items) do
    local severity = DIAGNOSTIC_NAMES[item.severity] or "UNKNOWN"
    if counts[severity] then
      counts[severity] = counts[severity] + 1
    end
    list[#list + 1] = {
      lnum = (item.lnum or 0) + 1,
      col = (item.col or 0) + 1,
      end_lnum = item.end_lnum and (item.end_lnum + 1) or nil,
      severity = severity,
      message = tostring(item.message or ""):gsub("[\r\n]+", " "),
      source = item.source,
      code = item.code,
    }
  end

  table.sort(list, function(a, b)
    if a.lnum == b.lnum then
      return a.col < b.col
    end
    return a.lnum < b.lnum
  end)

  return {
    kind = "diagnostics",
    meta = meta,
    diagnostics = list,
    counts = counts,
    total = #list,
  }
end

return M
