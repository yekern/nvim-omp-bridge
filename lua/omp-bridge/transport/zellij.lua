-- Zellij CLI transport. All invocations use argv arrays (never a shell), and
-- sends to the same pane are serialised so messages cannot interleave.
local config = require("omp-bridge.config")
local util = require("omp-bridge.util")

local M = {}

-- Test seams. Production code never sets these.
M._exec = nil
M.deps = {
  executable = nil,
  session = nil,
}
local queues = {}

local function zcfg()
  return config.get().zellij
end

local function executable(bin)
  if M.deps.executable then
    return M.deps.executable(bin)
  end
  return vim.fn.executable(bin)
end

function M.session()
  local z = zcfg()
  if type(z.session) == "string" and z.session ~= "" then
    return z.session
  end
  if M.deps.session then
    return M.deps.session()
  end
  local from_env = vim.env.ZELLIJ_SESSION_NAME
  if type(from_env) == "string" and from_env ~= "" then
    return from_env
  end
  return nil
end

function M.inside_zellij()
  return M.session() ~= nil
end

function M.check_env()
  local z = zcfg()
  if executable(z.bin) ~= 1 then
    return nil, ("Zellij 命令不存在：%s（请安装 Zellij 或检查 PATH）"):format(z.bin)
  end
  if not M.session() then
    return nil, "当前不在 Zellij 会话中（可通过 zellij.session 指定目标会话）"
  end
  return true
end

function M.build_command(args)
  local z = zcfg()
  local cmd = { z.bin }
  local session = M.session()
  if session then
    vim.list_extend(cmd, { "--session", session })
  end
  vim.list_extend(cmd, { "action" })
  vim.list_extend(cmd, args)
  return cmd
end

function M.parse_panes(stdout)
  if type(stdout) ~= "string" or vim.trim(stdout) == "" then
    return nil, "Zellij 未返回 Pane 列表"
  end

  local ok, data = pcall(vim.json.decode, stdout)
  if not ok or type(data) ~= "table" then
    return nil, "无法解析 Zellij Pane 列表（需要支持 list-panes --json 的 Zellij 版本）"
  end

  local panes = {}
  for _, pane in ipairs(data) do
    if type(pane) == "table" and type(pane.id) == "number" and not pane.is_plugin then
      panes[#panes + 1] = {
        id = "terminal_" .. pane.id,
        raw_id = pane.id,
        title = type(pane.title) == "string" and pane.title or "",
        command = type(pane.terminal_command) == "string" and pane.terminal_command or "",
        tab = type(pane.tab_name) == "string" and pane.tab_name or "",
        tab_id = type(pane.tab_id) == "number" and pane.tab_id or nil,
        tab_position = type(pane.tab_position) == "number" and pane.tab_position or nil,
        focused = pane.is_focused == true,
        exited = pane.exited == true,
        floating = pane.is_floating == true,
        is_plugin = false,
      }
    end
  end

  table.sort(panes, function(a, b)
    return a.raw_id < b.raw_id
  end)
  return panes
end

function M.parse_active_tab(stdout)
  if type(stdout) ~= "string" or vim.trim(stdout) == "" then
    return nil, "Zellij 未返回 Tab 列表"
  end

  local ok, data = pcall(vim.json.decode, stdout)
  if not ok or type(data) ~= "table" then
    return nil, "无法解析 Zellij Tab 列表"
  end

  for _, tab in ipairs(data) do
    if type(tab) == "table" and tab.active == true then
      return {
        id = tonumber(tab.tab_id) or tonumber(tab.position),
        name = type(tab.name) == "string" and tab.name or "",
        position = tonumber(tab.position),
      }
    end
  end

  return nil, "未找到当前激活的 Zellij Tab"
end

local function default_exec(args, timeout_ms, cb)
  if executable(args[1]) ~= 1 then
    cb({ ok = false, error = "命令不存在：" .. tostring(args[1]) })
    return
  end

  local stdout, stderr = {}, {}
  local done = false
  local timed_out = false
  local timer
  local job

  local function finish(code, signal)
    if done then
      return
    end
    done = true
    if timer then
      pcall(vim.fn.timer_stop, timer)
    end
    local out = table.concat(stdout, "\n")
    local err = table.concat(stderr, "\n")
    local result = {
      ok = code == 0 and not timed_out,
      code = code,
      signal = signal,
      timed_out = timed_out,
      stdout = out,
      stderr = err,
    }
    if timed_out then
      result.error = ("Zellij 命令超时（%d ms）"):format(timeout_ms)
    elseif code ~= 0 then
      result.error = ("Zellij 命令失败（exit %s）：%s"):format(
        tostring(code),
        util.truncate(err ~= "" and err or out, 300)
      )
    end
    cb(result)
  end

  local ok, id = pcall(vim.fn.jobstart, args, {
    stdout_buffered = true,
    stderr_buffered = true,
    on_stdout = function(_, data)
      if data then
        vim.list_extend(stdout, data)
      end
    end,
    on_stderr = function(_, data)
      if data then
        vim.list_extend(stderr, data)
      end
    end,
    on_exit = function(_, code, signal)
      finish(code, signal)
    end,
  })

  if not ok or type(id) ~= "number" or id <= 0 then
    cb({ ok = false, error = "无法启动 Zellij 命令" })
    return
  end

  job = id
  timer = vim.fn.timer_start(timeout_ms, function()
    if done then
      return
    end
    timed_out = true
    local stopped = pcall(vim.fn.jobstop, job)
    if not stopped then
      finish(-1, 0)
    end
  end)
end

function M.exec(args, timeout_ms, cb)
  local called = false
  local function done(result)
    if called then
      return
    end
    called = true
    cb(result)
  end

  local ok, err = pcall(M._exec or default_exec, args, timeout_ms, done)
  if not ok then
    done({ ok = false, error = "执行 Zellij 命令失败：" .. tostring(err) })
  end
end

function M.list_panes(cb)
  local ok, err = M.check_env()
  if not ok then
    cb(nil, err)
    return
  end

  M.exec(M.build_command({ "list-panes", "--json", "-c", "-s", "-t" }), zcfg().timeout_ms, function(result)
    if not result.ok then
      cb(nil, result.error or "无法获取 Zellij Pane 列表")
      return
    end
    local panes, parse_err = M.parse_panes(result.stdout)
    if not panes then
      cb(nil, parse_err)
      return
    end
    cb(panes)
  end)
end

function M.active_tab(cb)
  local ok, err = M.check_env()
  if not ok then
    cb(nil, err)
    return
  end

  M.exec(M.build_command({ "list-tabs", "--json" }), zcfg().timeout_ms, function(result)
    if not result.ok then
      cb(nil, result.error or "无法获取 Zellij Tab 列表")
      return
    end
    local tab, parse_err = M.parse_active_tab(result.stdout)
    if not tab then
      cb(nil, parse_err)
      return
    end
    cb(tab)
  end)
end

function M.focus(pane_id, tab_id, cb)
  if type(tab_id) == "function" then
    cb = tab_id
    tab_id = nil
  end
  cb = cb or function() end

  local pid = util.normalize_pane_id(pane_id)
  if not pid then
    cb(false, "无效的目标 Pane ID：" .. tostring(pane_id))
    return
  end
  local ok, err = M.check_env()
  if not ok then
    cb(false, err)
    return
  end

  local function focus_pane()
    M.exec(M.build_command({ "focus-pane-id", pid }), zcfg().enter_timeout_ms, function(result)
      if not result.ok then
        cb(false, result.error or "无法切换 Zellij 焦点")
        return
      end
      cb(true)
    end)
  end

  if tab_id == nil then
    focus_pane()
    return
  end

  M.exec(M.build_command({ "go-to-tab-by-id", tostring(tab_id) }), zcfg().enter_timeout_ms, function(result)
    if not result.ok then
      cb(false, "切换 Tab 失败：" .. (result.error or "未知错误"))
      return
    end
    focus_pane()
  end)
end

function M._run_send(pane_id, text, submit, focus, focus_tab_id, done)
  local z = zcfg()

  local function finish(result)
    result.focus_requested = focus == true
    if not focus or not result.paste_ok then
      done(result)
      return
    end
    M.focus(pane_id, focus_tab_id, function(ok, err)
      result.focus_ok = ok == true
      if not ok then
        result.focus_error = err or "无法切换 Zellij 焦点"
      end
      done(result)
    end)
  end

  M.exec(M.build_command({ "paste", "--pane-id", pane_id, text }), z.timeout_ms, function(pasted)
    if not pasted.ok then
      done({
        ok = false,
        pane_id = pane_id,
        paste_ok = false,
        submit_ok = false,
        submit_requested = submit == true,
        focus_requested = false,
        timed_out = pasted.timed_out == true,
        error = "粘贴失败：" .. (pasted.error or "未知错误"),
      })
      return
    end

    if not submit then
      finish({
        ok = true,
        pane_id = pane_id,
        paste_ok = true,
        submit_ok = false,
        submit_requested = false,
      })
      return
    end

    M.exec(M.build_command({ "send-keys", "--pane-id", pane_id, "Enter" }), z.enter_timeout_ms, function(entered)
      if not entered.ok then
        finish({
          ok = false,
          pane_id = pane_id,
          paste_ok = true,
          submit_ok = false,
          submit_requested = true,
          timed_out = entered.timed_out == true,
          error = "粘贴成功，但发送 Enter 失败：" .. (entered.error or "未知错误"),
        })
        return
      end
      finish({
        ok = true,
        pane_id = pane_id,
        paste_ok = true,
        submit_ok = true,
        submit_requested = true,
      })
    end)
  end)
end

local function pump(pane_id)
  local queue = queues[pane_id]
  if not queue or queue.busy then
    return
  end

  local item = table.remove(queue.items, 1)
  if not item then
    return
  end

  queue.busy = true
  local finished = false
  local function done(result)
    if finished then
      return
    end
    finished = true
    queue.busy = false
    pcall(item.cb, result)
    pump(pane_id)
  end

  local ok, err = pcall(item.run, done)
  if not ok then
    done({ ok = false, error = "内部错误：" .. tostring(err) })
  end
end

function M.send(opts, cb)
  cb = cb or function() end
  opts = opts or {}

  local text = opts.text
  if type(text) ~= "string" or text == "" then
    cb({ ok = false, error = "消息为空" })
    return
  end
  if text:find("\0", 1, true) then
    cb({ ok = false, error = "消息包含 NUL 字节，无法通过 Zellij CLI 发送" })
    return
  end

  local limit = config.get().context.max_message_size
  if #text > limit then
    cb({
      ok = false,
      error = ("消息超长：%d 字节，超过限制 %d 字节"):format(#text, limit),
    })
    return
  end

  local pane_id = util.normalize_pane_id(opts.pane_id)
  if not pane_id then
    cb({ ok = false, error = "无效的目标 Pane ID：" .. tostring(opts.pane_id) })
    return
  end

  local ok, err = M.check_env()
  if not ok then
    cb({ ok = false, error = err })
    return
  end

  local queue = queues[pane_id]
  if not queue then
    queue = { items = {}, busy = false }
    queues[pane_id] = queue
  end

  queue.items[#queue.items + 1] = {
    run = function(done)
      M._run_send(pane_id, text, opts.submit == true, opts.focus == true, opts.focus_tab_id, done)
    end,
    cb = cb,
  }

  pump(pane_id)
end

function M.queue_depth(pane_id)
  if pane_id then
    local queue = queues[util.normalize_pane_id(pane_id) or pane_id]
    if not queue then
      return 0
    end
    return #queue.items + (queue.busy and 1 or 0)
  end

  local total = 0
  for _, queue in pairs(queues) do
    total = total + #queue.items + (queue.busy and 1 or 0)
  end
  return total
end

function M.cli_version()
  local z = zcfg()
  if executable(z.bin) ~= 1 then
    return nil
  end
  local ok, out = pcall(vim.fn.system, { z.bin, "--version" })
  if not ok or vim.v.shell_error ~= 0 then
    return nil
  end
  return vim.trim(out)
end

function M._reset()
  queues = {}
  M._exec = nil
  M.deps.executable = nil
  M.deps.session = nil
end

return M
