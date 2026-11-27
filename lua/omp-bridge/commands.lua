-- User commands. Defined at plugin load so they work even before setup();
-- config is read lazily at call time.
local config = require("omp-bridge.config")
local notify = require("omp-bridge.notify")

local M = {}

local ATTACHMENTS = {
  none = true,
  file = true,
  selection = true,
  file_selection = true,
  ["file+selection"] = true,
}

local ATTACHMENT_ORDER = { "none", "file", "selection", "file_selection" }
local PREVIEW_KINDS = { "file", "selection", "line", "context", "diagnostics" }

local function tokens(args)
  local out = {}
  for token in (args or ""):gmatch("%S+") do
    out[#out + 1] = token
  end
  return out
end

local function mode_complete(arglead)
  local out = {}
  for _, mode in ipairs(config.MODE_LIST) do
    if vim.startswith(mode, arglead) then
      out[#out + 1] = mode
    end
  end
  return out
end

local function parse_send(args)
  local mode
  for _, token in ipairs(tokens(args)) do
    if config.MODES[token] then
      mode = token
    else
      return nil, "未知参数：" .. token .. "（可选 auto_submit / append / preview）"
    end
  end
  return { mode = mode }
end

local function parse_prompt(args)
  local mode
  local attachment
  for _, token in ipairs(tokens(args)) do
    if config.MODES[token] then
      mode = token
    elseif ATTACHMENTS[token] then
      attachment = token == "file+selection" and "file_selection" or token
    else
      return nil, "未知参数：" .. token
    end
  end
  return { mode = mode, context = attachment }
end

local function api()
  return require("omp-bridge")
end

local function send_command(name, method, desc)
  vim.api.nvim_create_user_command(name, function(cmd)
    local opts, err = parse_send(cmd.args)
    if not opts then
      notify.error(err)
      return
    end
    api()[method](opts)
  end, {
    nargs = "*",
    desc = desc,
    force = true,
    complete = function(arglead)
      return mode_complete(arglead)
    end,
  })
end

function M.define()
  send_command("OmpSendFile", "send_file", "OMP: 发送当前文件 [auto_submit|append|preview]")
  send_command("OmpSendSelection", "send_selection", "OMP: 发送最近的可视选区 [auto_submit|append|preview]")
  send_command("OmpSendLine", "send_line", "OMP: 发送当前行 [auto_submit|append|preview]")
  send_command("OmpSendContext", "send_context", "OMP: 发送文件与代码上下文 [auto_submit|append|preview]")
  send_command("OmpSendDiagnostics", "send_diagnostics", "OMP: 发送当前文件 LSP 诊断 [auto_submit|append|preview]")

  vim.api.nvim_create_user_command("OmpPrompt", function(cmd)
    local opts, err = parse_prompt(cmd.args)
    if not opts then
      notify.error(err)
      return
    end
    api().prompt(opts)
  end, {
    nargs = "*",
    desc = "OMP: 自定义指令 [none|file|selection|file_selection] [send_mode]",
    force = true,
    complete = function(arglead)
      local out = mode_complete(arglead)
      for _, key in ipairs(ATTACHMENT_ORDER) do
        if vim.startswith(key, arglead) then
          out[#out + 1] = key
        end
      end
      return out
    end,
  })

  vim.api.nvim_create_user_command("OmpSelectPane", function(cmd)
    local args = tokens(cmd.args)
    if #args > 1 then
      notify.error("用法：:OmpSelectPane [terminal_N|all]")
      return
    end
    local arg = args[1]
    if arg == "all" or arg == "session" then
      api().select_pane(nil, { all_tabs = true })
    else
      api().select_pane(arg)
    end
  end, {
    nargs = "?",
    desc = "OMP: 选择目标 Pane（默认当前 Tab；all 查看整个 session）",
    force = true,
    complete = function(arglead)
      if vim.startswith("all", arglead) then
        return { "all" }
      end
      return {}
    end,
  })

  vim.api.nvim_create_user_command("OmpStatus", function()
    api().status()
  end, {
    nargs = 0,
    desc = "OMP: 查看桥接状态",
    force = true,
  })

  vim.api.nvim_create_user_command("OmpPreview", function(cmd)
    local args = tokens(cmd.args)
    local kind = args[1]
    if kind then
      local ok = false
      for _, candidate in ipairs(PREVIEW_KINDS) do
        if candidate == kind then
          ok = true
          break
        end
      end
      if not ok then
        notify.error("未知上下文类型：" .. kind)
        return
      end
    end
    api().preview(kind)
  end, {
    nargs = "*",
    desc = "OMP: 预览待发送内容（无参数时重放上一条消息）",
    force = true,
    complete = function(arglead)
      local out = {}
      for _, kind in ipairs(PREVIEW_KINDS) do
        if vim.startswith(kind, arglead) then
          out[#out + 1] = kind
        end
      end
      return out
    end,
  })

  vim.api.nvim_create_user_command("OmpHistory", function()
    api().show_history()
  end, {
    nargs = 0,
    desc = "OMP: 查看发送历史元数据（需 history.enabled）",
    force = true,
  })

  vim.api.nvim_create_user_command("OmpDebug", function()
    api().debug()
  end, {
    nargs = 0,
    desc = "OMP: 输出环境与 Pane 诊断信息",
    force = true,
  })
end

return M
