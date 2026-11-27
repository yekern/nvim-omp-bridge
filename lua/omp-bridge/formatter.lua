-- Message formatting. Pure string building; no I/O, no external commands.
local config = require("omp-bridge.config")
local util = require("omp-bridge.util")

local M = {}

local function ctx_cfg()
  return config.get().context
end

local function language(filetype)
  local ft = type(filetype) == "string" and filetype or ""
  ft = ft:match("^[%w_+%-%.]+$")
  return ft or "text"
end

-- Prefix every line with its real line number. Indentation is preserved after
-- the `NNN | ` gutter.
local function number_lines(lines, first, width)
  local out = {}
  for i, line in ipairs(lines) do
    local number = tostring(first + i - 1)
    out[i] = string.rep(" ", width - #number) .. number .. " | " .. line
  end
  return out
end

local function code_block(lines, filetype, first_line, include_numbers)
  local lang = language(filetype)
  local fence = util.code_fence(table.concat(lines, "\n"))
  local body

  if include_numbers ~= false and ctx_cfg().include_line_numbers then
    local last_line = first_line + math.max(#lines, 1) - 1
    local width = #tostring(last_line)
    body = number_lines(lines, first_line, width)
  else
    body = lines
  end

  local out = { fence .. lang }
  vim.list_extend(out, body)
  out[#out + 1] = fence
  return out
end

local function file_info(meta, absolute)
  local cfg = ctx_cfg()
  local out = {}
  if cfg.include_file_path then
    out[#out + 1] = "文件：" .. (meta.rel_path or meta.path)
  end
  out[#out + 1] = ("当前光标：第 %d 行，第 %d 列"):format(meta.cursor.line, meta.cursor.col)
  if cfg.include_file_type then
    out[#out + 1] = "语言：" .. language(meta.filetype)
  end
  if absolute and cfg.include_file_path then
    out[#out + 1] = ""
    out[#out + 1] = "文件路径：" .. meta.path
  end
  return out
end

local function file_content_block(ctx, first_line)
  local out = { "文件内容：", "" }
  vim.list_extend(out, code_block(ctx.lines, ctx.meta.filetype, first_line or 1, false))
  return out
end

function M.file(ctx, opts)
  opts = opts or {}
  local meta = ctx.meta
  local out = { "请参考以下文件进行分析。", "" }
  vim.list_extend(out, file_info(meta, true))
  out[#out + 1] = ""

  if opts.path_only then
    out[#out + 1] = ("（文件内容未发送：共 %d 行，%s，超过 context.max_file_size。）"):format(
      meta.total_lines,
      util.human_size(ctx.byte_size or 0)
    )
    out[#out + 1] = ""
    out[#out + 1] = "请根据我的后续要求处理该文件。"
    return table.concat(out, "\n")
  end

  vim.list_extend(out, file_content_block(ctx, 1))
  out[#out + 1] = ""
  out[#out + 1] = "请根据我的后续要求处理该文件。"
  return table.concat(out, "\n")
end

function M.selection(ctx)
  local meta = ctx.meta
  local cfg = ctx_cfg()
  local out = { "请分析以下代码。", "" }
  if cfg.include_file_path then
    out[#out + 1] = "文件：" .. (meta.rel_path or meta.path)
  end
  out[#out + 1] = ("范围：%d-%d"):format(ctx.start_line, ctx.end_line)
  if cfg.include_file_type then
    out[#out + 1] = "语言：" .. language(meta.filetype)
  end
  out[#out + 1] = ""
  out[#out + 1] = "代码："
  out[#out + 1] = ""
  vim.list_extend(out, code_block(ctx.lines, meta.filetype, ctx.start_line))
  return table.concat(out, "\n")
end

function M.line(ctx)
  local meta = ctx.meta
  local cfg = ctx_cfg()
  local out = { "请参考以下代码行。", "" }
  if cfg.include_file_path then
    out[#out + 1] = "文件：" .. (meta.rel_path or meta.path)
  end
  out[#out + 1] = ("行号：%d"):format(ctx.line_no)
  if cfg.include_file_type then
    out[#out + 1] = "语言：" .. language(meta.filetype)
  end
  out[#out + 1] = ""
  out[#out + 1] = "代码："
  out[#out + 1] = ""
  vim.list_extend(out, code_block(ctx.lines, meta.filetype, ctx.line_no))
  return table.concat(out, "\n")
end

function M.context(ctx)
  local meta = ctx.meta
  local cfg = ctx_cfg()
  local out = { "请参考以下文件与代码上下文。", "" }
  if cfg.include_file_path then
    out[#out + 1] = "文件：" .. (meta.rel_path or meta.path)
  end
  if cfg.include_file_type then
    out[#out + 1] = "语言：" .. language(meta.filetype)
  end
  out[#out + 1] = ("当前光标：第 %d 行，第 %d 列"):format(meta.cursor.line, meta.cursor.col)
  out[#out + 1] = ("选区：%d-%d"):format(ctx.selection.start_line, ctx.selection.end_line)
  out[#out + 1] = ("上下文范围：%d-%d（选区前后各 %d 行）"):format(
    ctx.window_start,
    ctx.window_end,
    ctx.surrounding
  )
  out[#out + 1] = ""
  out[#out + 1] = "代码："
  out[#out + 1] = ""
  vim.list_extend(out, code_block(ctx.lines, meta.filetype, ctx.window_start))
  return table.concat(out, "\n")
end

function M.diagnostics(ctx)
  local meta = ctx.meta
  local cfg = ctx_cfg()
  local out = { "请分析以下 LSP 诊断并提供修复建议。", "" }
  if cfg.include_file_path then
    out[#out + 1] = "文件：" .. (meta.rel_path or meta.path)
    out[#out + 1] = "文件路径：" .. meta.path
  end
  if cfg.include_file_type then
    out[#out + 1] = "语言：" .. language(meta.filetype)
  end
  out[#out + 1] = ("诊断数量：%d（ERROR %d / WARN %d / INFO %d / HINT %d）"):format(
    ctx.total,
    ctx.counts.ERROR,
    ctx.counts.WARN,
    ctx.counts.INFO,
    ctx.counts.HINT
  )
  out[#out + 1] = ""
  out[#out + 1] = "诊断列表："
  out[#out + 1] = ""

  for _, item in ipairs(ctx.diagnostics) do
    local suffix = ""
    if item.source and item.source ~= "" then
      suffix = " (" .. item.source .. ")"
    end
    if item.code ~= nil and item.code ~= "" then
      suffix = suffix .. " [" .. tostring(item.code) .. "]"
    end
    out[#out + 1] = ("- [%s] %d:%d %s%s"):format(item.severity, item.lnum, item.col, item.message, suffix)
  end

  return table.concat(out, "\n")
end

-- Attachment blocks for :OmpPrompt. They carry context without repeating the
-- "please analyse" instruction from the standalone messages.
function M.attachment_file(ctx)
  local out = { "参考文件：", "" }
  vim.list_extend(out, file_info(ctx.meta, true))
  out[#out + 1] = ""
  vim.list_extend(out, file_content_block(ctx, 1))
  return table.concat(out, "\n")
end

function M.attachment_selection(ctx)
  local cfg = ctx_cfg()
  local out = { "参考代码选区：", "" }
  if cfg.include_file_path then
    out[#out + 1] = "文件：" .. (ctx.meta.rel_path or ctx.meta.path)
    out[#out + 1] = "文件路径：" .. ctx.meta.path
  end
  out[#out + 1] = ("范围：%d-%d"):format(ctx.start_line, ctx.end_line)
  if cfg.include_file_type then
    out[#out + 1] = "语言：" .. language(ctx.meta.filetype)
  end
  out[#out + 1] = ""
  out[#out + 1] = "代码："
  out[#out + 1] = ""
  vim.list_extend(out, code_block(ctx.lines, ctx.meta.filetype, ctx.start_line))
  return table.concat(out, "\n")
end

function M.prompt(text, blocks)
  local out = { text }
  for _, block in ipairs(blocks or {}) do
    out[#out + 1] = block
  end
  return table.concat(out, "\n\n")
end

return M
