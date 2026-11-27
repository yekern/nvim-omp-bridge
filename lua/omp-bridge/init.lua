-- Public API and send pipeline.
local config = require("omp-bridge.config")
local context = require("omp-bridge.context")
local formatter = require("omp-bridge.formatter")
local notify = require("omp-bridge.notify")
local pane = require("omp-bridge.pane")
local preview = require("omp-bridge.preview")
local state = require("omp-bridge.state")
local transport = require("omp-bridge.transport")
local util = require("omp-bridge.util")

local M = {}

local LABELS = {
  file = "当前文件",
  selection = "选区",
  line = "当前行",
  context = "文件上下文",
  diagnostics = "LSP 诊断",
  prompt = "自定义指令",
}

local ATTACHMENTS = {
  none = "无上下文",
  file = "当前文件",
  selection = "当前选区",
  file_selection = "当前文件 + 选区",
}

local ATTACHMENT_ORDER = { "none", "file", "selection", "file_selection" }

local COLLECTORS = {
  file = context.file,
  selection = context.selection,
  line = context.line,
  context = context.context,
  diagnostics = context.diagnostics,
}

local function parse_mode(mode)
  if mode == nil or mode == "" then
    return config.get().send_mode
  end
  if config.MODES[mode] then
    return mode
  end
  return nil, "未知发送模式：" .. tostring(mode) .. "（可选 auto_submit / append / preview）"
end

local function ensure_unsaved_ok(ctx, opts)
  if opts.allow_unsaved then
    return true
  end
  if not ctx.meta or not ctx.meta.unsaved then
    return true
  end
  if not config.get().context.confirm_unsaved then
    return true
  end
  local choice = vim.fn.confirm(
    "当前文件未保存，是否发送缓冲区内容？\n" .. (ctx.meta.rel_path or ctx.meta.path),
    "&Yes：发送缓冲区内容\n&No：取消",
    2
  )
  return choice == 1
end

-- Returns "send" (content fits), "path_only", or nil when the user aborts.
local function ensure_file_size(ctx, opts)
  if opts.path_only then
    return "path_only"
  end
  local limit = config.get().context.max_file_size
  if #ctx.content <= limit then
    return "send"
  end
  local choice = vim.fn.confirm(
    ("文件过大：%s（限制 %s）。\n改为仅发送路径和行号？"):format(
      util.human_size(#ctx.content),
      util.human_size(limit)
    ),
    "&Yes：仅发送路径和行号\n&No：取消",
    1
  )
  if choice == 1 then
    return "path_only"
  end
  return nil
end

local function record_history(result, kind, target, submit)
  local cfg = config.get()
  if not cfg.history.enabled then
    return
  end
  state.history[#state.history + 1] = {
    at = os.time(),
    kind = kind,
    pane = target.id,
    submit = submit == true,
    bytes = result.bytes or 0,
    ok = result.ok == true,
    error = result.ok and nil or util.truncate(result.error or "未知错误", 200),
  }
  while #state.history > cfg.history.max do
    table.remove(state.history, 1)
  end
end

local function report_send(result, kind, target, submit)
  local label = LABELS[kind] or kind
  record_history(result, kind, target, submit)

  if result.ok then
    state.last_send = {
      at = os.time(),
      kind = kind,
      pane = target.id,
      submit = submit == true,
      bytes = result.bytes,
    }
    state.last_error = nil
    if submit then
      notify.info(("已将「%s」粘贴到 → %s 并发送 Enter（未确认 OMP 已接收）"):format(label, target.id))
    else
      notify.info(("已将「%s」粘贴到 → %s（未提交；未确认 OMP 已接收）"):format(label, target.id))
    end
    if result.focus_requested and not result.focus_ok then
      notify.warn("消息已发送，但切换 Zellij 焦点失败：" .. tostring(result.focus_error or "未知错误"))
    end
    return
  end

  state.last_error = result
  local lines = {
    "发送失败",
    "目标：" .. target.id,
    "原因：" .. (result.error or "未知错误"),
  }
  if result.paste_ok and not result.submit_ok then
    lines[#lines + 1] = "注意：内容可能已进入 OMP 输入框，请在该 Pane 中确认，勿重复提交。"
  elseif not result.paste_ok then
    lines[#lines + 1] = "未发送任何内容。"
  end
  lines[#lines + 1] = "不会自动重试。"
  notify.error(table.concat(lines, "\n"))
end

-- Internal: send an already formatted message. Exposed for :OmpPreview replay
-- and tests; normal callers use the kind-specific functions.
function M._send(message, kind, target, submit)
  local t, err = transport.get(config.get().transport)
  if not t then
    notify.error(err or "未找到 transport")
    return
  end
  local bytes = #message
  local focus = config.get().focus_after_send == true
  t.send({
    pane_id = target.id,
    text = message,
    submit = submit == true,
    focus = focus,
    focus_tab_id = target.tab_id,
  }, function(result)
    result.bytes = bytes
    report_send(result, kind, target, submit)
  end)
end

local function deliver(message, kind, mode, opts)
  pane.resolve({ pane_id = opts.pane_id }, function(target, err)
    if not target then
      notify.error("无法确定目标 Pane\n" .. (err or "未知错误"))
      return
    end

    if mode == "preview" then
      preview.open(message, {
        title = (" OMP Bridge 预览 → %s "):format(target.id),
      }, function(choice)
        if not choice then
          return
        end
        M._send(message, kind, target, choice == "submit")
      end)
      return
    end

    M._send(message, kind, target, mode == "auto_submit")
  end)
end

function M._dispatch(kind, opts)
  opts = opts or {}
  if not config.get().enabled then
    notify.warn("插件已禁用（enabled = false）")
    return
  end

  local mode, mode_err = parse_mode(opts.mode)
  if not mode then
    notify.error(mode_err)
    return
  end

  local collect = COLLECTORS[kind]
  if not collect then
    notify.error("未知的上下文类型：" .. tostring(kind))
    return
  end

  local ctx, err = collect(opts)
  if not ctx then
    notify.error(err or "无法获取上下文")
    return
  end

  if (kind == "file" or kind == "context") and not ensure_unsaved_ok(ctx, opts) then
    return
  end

  local action = "send"
  if kind == "file" then
    action = ensure_file_size(ctx, opts)
    if not action then
      return
    end
  end

  local message = formatter[kind](ctx, { path_only = action == "path_only" })
  if type(message) ~= "string" or message == "" then
    notify.error("格式化后的消息为空")
    return
  end

  local limit = config.get().context.max_message_size
  if #message > limit then
    notify.error(
      ("消息超长：%s，超过限制 %s，已拒绝发送。\n可缩小选区范围或调整 context.max_message_size。"):format(
        util.human_size(#message),
        util.human_size(limit)
      )
    )
    return
  end

  state.last_message = { text = message, kind = kind, at = os.time() }
  deliver(message, kind, mode, opts)
end

function M.send_file(opts)
  M._dispatch("file", opts)
end

function M.send_selection(opts)
  M._dispatch("selection", opts)
end

function M.send_line(opts)
  M._dispatch("line", opts)
end

function M.send_context(opts)
  M._dispatch("context", opts)
end

function M.send_diagnostics(opts)
  M._dispatch("diagnostics", opts)
end

function M.send(kind, opts)
  if kind == "prompt" then
    return M.prompt(opts)
  end
  return M._dispatch(kind, opts)
end

function M.prompt(opts)
  opts = opts or {}
  if not config.get().enabled then
    notify.warn("插件已禁用（enabled = false）")
    return
  end

  local mode, mode_err = parse_mode(opts.mode)
  if not mode then
    notify.error(mode_err)
    return
  end

  local function with_text(text)
    if type(text) ~= "string" or vim.trim(text) == "" then
      notify.warn("指令为空，已取消")
      return
    end

    local function continue(attachment)
      local blocks = {}

      if attachment == "file" or attachment == "file_selection" then
        local file_ctx, file_err = context.file()
        if not file_ctx then
          notify.error(file_err or "无法读取当前文件")
          return
        end
        if not ensure_unsaved_ok(file_ctx, opts) then
          return
        end
        local limit = config.get().context.max_file_size
        if #file_ctx.content > limit then
          notify.error(
            ("文件过大：%s（限制 %s）。\n请调整 context.max_file_size 或改用选区。"):format(
              util.human_size(#file_ctx.content),
              util.human_size(limit)
            )
          )
          return
        end
        blocks[#blocks + 1] = formatter.attachment_file(file_ctx)
      end

      if attachment == "selection" or attachment == "file_selection" then
        local sel_ctx, sel_err = context.selection()
        if not sel_ctx then
          notify.error(sel_err or "无法读取选区")
          return
        end
        blocks[#blocks + 1] = formatter.attachment_selection(sel_ctx)
      end

      local message = formatter.prompt(text, blocks)
      local limit = config.get().context.max_message_size
      if #message > limit then
        notify.error(
          ("消息超长：%s，超过限制 %s，已拒绝发送。"):format(
            util.human_size(#message),
            util.human_size(limit)
          )
        )
        return
      end

      state.last_message = { text = message, kind = "prompt", at = os.time() }
      deliver(message, "prompt", mode, opts)
    end

    local attachment = opts.context or opts.attachment
    if attachment == "file+selection" then
      attachment = "file_selection"
    end

    if attachment ~= nil then
      if not ATTACHMENTS[attachment] then
        notify.error("未知上下文类型：" .. tostring(attachment))
        return
      end
      continue(attachment)
      return
    end

    vim.ui.select(ATTACHMENT_ORDER, {
      prompt = "附加上下文",
      format_item = function(key)
        return ATTACHMENTS[key]
      end,
    }, function(choice)
      if choice == nil then
        notify.warn("未选择上下文，已取消")
        return
      end
      continue(choice)
    end)
  end

  local preset = opts.prompt or opts.text
  if preset ~= nil then
    with_text(preset)
    return
  end

  vim.ui.input({ prompt = "OMP 指令: " }, function(input)
    if input == nil then
      return
    end
    with_text(input)
  end)
end

function M.history()
  return vim.deepcopy(state.history)
end

function M.show_history()
  local cfg = config.get()
  if not cfg.history.enabled then
    notify.info("发送历史未启用（history.enabled = false）")
    return
  end

  local entries = state.history
  if #entries == 0 then
    notify.info("暂无发送记录")
    return
  end

  local lines = { ("发送历史（仅本地元数据，共 %d 条）"):format(#entries) }
  for _, entry in ipairs(entries) do
    local status = entry.ok and "ok" or ("失败：" .. tostring(entry.error or "未知"))
    lines[#lines + 1] = ("%s  %s → %s  %s  %s  %s"):format(
      os.date("%m-%d %H:%M:%S", entry.at),
      entry.kind,
      entry.pane,
      entry.submit and "submit" or "append",
      util.human_size(entry.bytes or 0),
      status
    )
  end
  notify.info(table.concat(lines, "\n"))
end

function M.select_pane(pane_id, opts)
  opts = opts or {}
  pane.select({ pane_id = pane_id, all_tabs = opts.all_tabs == true }, function(target, err)
    if not target then
      notify.error("选择目标 Pane 失败\n" .. (err or "未知错误"))
      return
    end
    notify.info(
      ("已选择目标 Pane：%s [%s]\n%s（tab: %s）"):format(
        target.id,
        target.is_omp and "OMP" or "非 OMP",
        target.title ~= "" and target.title or "（无标题）",
        target.tab ~= "" and target.tab or "-"
      )
    )
  end)
end

function M.status()
  local cfg = config.get()
  local t, err = transport.get(cfg.transport)
  if not t then
    notify.error(err or "未找到 transport")
    return
  end

  local target_name
  if state.pane then
    target_name = state.pane.id
  elseif cfg.target_pane.id then
    target_name = tostring(cfg.target_pane.id)
  elseif cfg.target_pane.title then
    target_name = "标题匹配：" .. cfg.target_pane.title
  else
    target_name = "（自动发现/选择）"
  end

  local lines = {
    "Transport: " .. cfg.transport,
    "Session: " .. tostring(type(t.session) == "function" and t.session() or "（未设置）"),
    "Scope: " .. cfg.pane_scope,
    "Target: " .. target_name,
    "Mode: " .. cfg.send_mode,
    "Focus: " .. (cfg.focus_after_send and "on" or "off"),
    "CLI: " .. tostring(type(t.cli_version) == "function" and t.cli_version() or "未知"),
    "Queue: " .. tostring(type(t.queue_depth) == "function" and t.queue_depth() or 0),
  }

  if state.last_send then
    lines[#lines + 1] = ("Last send: %s → %s（%s，%s）"):format(
      state.last_send.kind,
      state.last_send.pane,
      state.last_send.submit and "submit" or "append",
      util.human_size(state.last_send.bytes or 0)
    )
  end
  if state.last_error then
    lines[#lines + 1] = "Last error: " .. tostring(state.last_error.error)
  end

  if type(t.list_panes) ~= "function" then
    lines[#lines + 1] = "Status: Unknown"
    notify.info(table.concat(lines, "\n"))
    return
  end

  t.list_panes(function(panes, list_err)
    if not panes then
      lines[#lines + 1] = "Status: Unavailable（" .. tostring(list_err) .. "）"
      notify.info(table.concat(lines, "\n"))
      return
    end

    lines[#lines + 1] = "Status: Connected"
    pane.classify_all(panes)

    local omp = {}
    local current
    for _, p in ipairs(panes) do
      if p.is_omp then
        omp[#omp + 1] = p.id .. (p.tab ~= "" and ("（" .. p.tab .. "）") or "")
      end
      if state.pane and p.id == state.pane.id then
        current = p
      end
    end

    if current then
      lines[#lines + 1] = ("Target state: %s%s（tab: %s）"):format(
        current.id,
        current.is_omp and " [OMP]" or " [未识别为 OMP]",
        current.tab ~= "" and current.tab or "-"
      )
    else
      lines[#lines + 1] = "Target state: 尚未解析"
    end
    lines[#lines + 1] = #omp > 0 and ("OMP panes: " .. table.concat(omp, ", ")) or "OMP panes: 未发现"

    notify.info(table.concat(lines, "\n"))
  end)
end

function M.preview(kind, opts)
  opts = opts or {}
  if kind ~= nil and kind ~= "" then
    if not COLLECTORS[kind] then
      notify.error("未知上下文类型：" .. tostring(kind))
      return
    end
    opts.mode = "preview"
    M._dispatch(kind, opts)
    return
  end

  local last = state.last_message
  if not last then
    notify.error("没有可预览的消息。请先执行一次发送，或使用 :OmpPreview file|selection|line|context|diagnostics")
    return
  end

  pane.resolve({}, function(target, err)
    if not target then
      notify.error("无法确定目标 Pane\n" .. (err or "未知错误"))
      return
    end
    preview.open(last.text, {
      title = (" OMP Bridge 预览 → %s "):format(target.id),
    }, function(choice)
      if choice then
        M._send(last.text, last.kind, target, choice == "submit")
      end
    end)
  end)
end

-- Environment/pane dump for troubleshooting target selection.
function M.debug()
  local cfg = config.get()
  local t, err = transport.get(cfg.transport)
  if not t then
    notify.error(err or "未找到 transport")
    return
  end

  local configured = vim.inspect(cfg.target_pane):gsub("%s+", " ")
  local lines = {
    "ZELLIJ_SESSION_NAME: " .. tostring(vim.env.ZELLIJ_SESSION_NAME or "（空）"),
    "ZELLIJ_PANE_ID: " .. tostring(vim.env.ZELLIJ_PANE_ID or "（空）"),
    ("zellij: %s（executable=%s）"):format(cfg.zellij.bin, tostring(vim.fn.executable(cfg.zellij.bin))),
    "send_mode: " .. cfg.send_mode,
    "target_pane: " .. configured,
  }

  t.list_panes(function(panes, list_err)
    if not panes then
      lines[#lines + 1] = "panes: ERROR " .. tostring(list_err)
      notify.info(table.concat(lines, "\n"))
      return
    end

    pane.classify_all(panes)
    for _, p in ipairs(panes) do
      lines[#lines + 1] = ("%s | %s | cmd=%s | tab=%s | omp=%s | self=%s"):format(
        p.id,
        p.title ~= "" and p.title or "-",
        p.command ~= "" and p.command or "-",
        p.tab ~= "" and p.tab or "-",
        tostring(p.is_omp),
        tostring(p.is_self)
      )
    end
    notify.info(table.concat(lines, "\n"))
  end)
end

function M.setup(opts)
  config.setup(opts)
  local warnings = config.validate(config.get())
  require("omp-bridge.commands").define()
  require("omp-bridge.keymaps").setup()
  for _, warning in ipairs(warnings) do
    notify.warn("配置警告：" .. warning)
  end
  return M
end

return M
