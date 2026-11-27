-- Non-destructive keymap installation. Existing user mappings are never
-- overwritten; a mapping created by this plugin is replaced on re-setup.
local config = require("omp-bridge.config")
local util = require("omp-bridge.util")

local M = {}

local created = {}

local function ours(mode, lhs)
  local current = vim.fn.maparg(lhs, mode, false, true)
  return type(current) == "table"
    and type(current.desc) == "string"
    and vim.startswith(current.desc, "OMP:")
end

function M.clear()
  for _, mapping in ipairs(created) do
    if ours(mapping.mode, mapping.lhs) then
      pcall(vim.keymap.del, mapping.mode, mapping.lhs)
    end
  end
  created = {}
end

local function set(mode, lhs, rhs, desc)
  if lhs == nil or lhs == false or lhs == "" then
    return false
  end
  if type(lhs) ~= "string" then
    util.log("快捷键配置不是字符串，已跳过：%s", tostring(lhs))
    return false
  end

  local existing = vim.fn.maparg(lhs, mode, false, true)
  if type(existing) == "table" and next(existing) ~= nil then
    util.log("快捷键 %s（%s）已被占用，跳过", lhs, mode)
    return false
  end

  local ok, err = pcall(vim.keymap.set, mode, lhs, rhs, {
    desc = "OMP: " .. desc,
    silent = true,
    noremap = true,
  })
  if not ok then
    util.log("设置快捷键 %s（%s）失败：%s", lhs, mode, tostring(err))
    return false
  end
  created[#created + 1] = { mode = mode, lhs = lhs }
  return true
end

-- Leaving Visual mode first makes the '< and '> marks authoritative, and
-- avoids leaving a pending <Esc> that could dismiss a later prompt.
local function visual(fn)
  return function()
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    fn()
  end
end

local function call(method)
  return function()
    require("omp-bridge")[method]()
  end
end

function M.setup()
  M.clear()

  local cfg = config.get()
  if not cfg.enabled or not cfg.keymaps.enabled then
    return
  end

  local km = cfg.keymaps
  set("n", km.file, call("send_file"), "发送当前文件")
  set("x", km.selection, visual(call("send_selection")), "发送选区")
  set("n", km.line, call("send_line"), "发送当前行")
  set("n", km.context, call("send_context"), "发送文件与代码上下文")
  set("x", km.context, visual(call("send_context")), "发送文件与代码上下文")
  set("n", km.diagnostics, call("send_diagnostics"), "发送 LSP 诊断")
  set("n", km.prompt, call("prompt"), "自定义指令")
  set("n", km.select_pane, call("select_pane"), "选择目标 Pane")
  set("n", km.status, call("status"), "查看桥接状态")
end

return M
