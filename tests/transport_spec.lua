local config = require("omp-bridge.config")
local zellij = require("omp-bridge.transport.zellij")

local function setup_env(session)
  config.setup({
    zellij = {
      bin = "zellij",
      session = nil,
      timeout_ms = 100,
      enter_timeout_ms = 50,
    },
    context = { max_message_size = 1024 },
  })
  zellij.deps.executable = function()
    return 1
  end
  zellij.deps.session = function()
    return session
  end
end

describe("zellij transport", function()
  before_each(function()
    config.reset()
    zellij._reset()
  end)

  after_each(function()
    zellij._reset()
    config.reset()
  end)

  it("parses terminal panes and ignores plugin panes", function()
    local json = vim.json.encode({
      { id = 3, is_plugin = false, title = "π > work", terminal_command = "omp --no-session", tab_name = "dev", tab_id = 4, tab_position = 1, exited = false },
      { id = 7, is_plugin = true, title = "zellij:link" },
      { id = 9, is_plugin = false, title = "shell", terminal_command = nil, tab_name = "dev", tab_id = 5, tab_position = 2, exited = true },
    })
    local panes, err = zellij.parse_panes(json)
    assert.is_nil(err)
    assert.equals(2, #panes)
    assert.equals("terminal_3", panes[1].id)
    assert.equals("π > work", panes[1].title)
    assert.equals("omp --no-session", panes[1].command)
    assert.equals("dev", panes[1].tab)
    assert.equals(4, panes[1].tab_id)
    assert.equals(1, panes[1].tab_position)
    assert.equals("terminal_9", panes[2].id)
    assert.equals(5, panes[2].tab_id)
    assert.is_true(panes[2].exited)
  end)

  it("rejects malformed list output", function()
    local panes, err = zellij.parse_panes("not json")
    assert.is_nil(panes)
    assert.matches("无法解析", err)
  end)

  it("parses the active tab", function()
    local json = vim.json.encode({
      { tab_id = 1, position = 0, name = "one", active = false },
      { tab_id = 7, position = 1, name = "OMP", active = true },
    })
    local tab, err = zellij.parse_active_tab(json)
    assert.is_nil(err)
    assert.equals(7, tab.id)
    assert.equals("OMP", tab.name)
    assert.equals(1, tab.position)

    local none, none_err = zellij.parse_active_tab(vim.json.encode({ { tab_id = 1, active = false } }))
    assert.is_nil(none)
    assert.matches("未找到当前激活", none_err)
  end)

  it("queries list-tabs for the active tab", function()
    setup_env("dev")
    local seen
    zellij._exec = function(args, _, cb)
      seen = args
      cb({
        ok = true,
        code = 0,
        stdout = vim.json.encode({
          { tab_id = 2, position = 0, name = "first", active = false },
          { tab_id = 3, position = 1, name = "active", active = true },
        }),
      })
    end

    local tab, err
    zellij.active_tab(function(result, tab_err)
      tab = result
      err = tab_err
    end)
    assert.is_nil(err)
    assert.equals(3, tab.id)
    assert.equals("active", tab.name)
    assert.same({ "zellij", "--session", "dev", "action", "list-tabs", "--json" }, seen)
  end)

  it("builds argv arrays with an explicit session", function()
    config.setup({ zellij = { session = "dev", bin = "zellij" } })
    zellij.deps.session = function()
      return "dev"
    end
    assert.same(
      { "zellij", "--session", "dev", "action", "paste", "--pane-id", "terminal_3", "hi" },
      zellij.build_command({ "paste", "--pane-id", "terminal_3", "hi" })
    )
  end)

  it("uses the ambient session and omits --session when none is known", function()
    setup_env("ambient")
    assert.same(
      { "zellij", "--session", "ambient", "action", "send-keys", "--pane-id", "terminal_2", "Enter" },
      zellij.build_command({ "send-keys", "--pane-id", "terminal_2", "Enter" })
    )

    zellij.deps.session = function()
      return nil
    end
    assert.same(
      { "zellij", "action", "list-panes", "--json", "-c", "-s", "-t" },
      zellij.build_command({ "list-panes", "--json", "-c", "-s", "-t" })
    )
  end)

  it("reports a missing CLI and a missing session", function()
    config.setup({ zellij = { session = nil } })
    zellij.deps.executable = function()
      return 0
    end
    zellij.deps.session = function()
      return nil
    end
    local ok, err = zellij.check_env()
    assert.is_nil(ok)
    assert.matches("命令不存在", err)

    zellij.deps.executable = function()
      return 1
    end
    ok, err = zellij.check_env()
    assert.is_nil(ok)
    assert.matches("不在 Zellij", err)
  end)

  it("pastes with bracketed paste and sends Enter when submitting", function()
    setup_env("dev")
    local calls = {}
    zellij._exec = function(args, timeout, cb)
      calls[#calls + 1] = { args = args, timeout = timeout }
      cb({ ok = true, code = 0, stdout = "", stderr = "" })
    end

    local result
    zellij.send({ pane_id = "3", text = "中文\nline2", submit = true }, function(res)
      result = res
    end)

    assert.equals(2, #calls)
    assert.same({ "zellij", "--session", "dev", "action", "paste", "--pane-id", "terminal_3", "中文\nline2" }, calls[1].args)
    assert.same({ "zellij", "--session", "dev", "action", "send-keys", "--pane-id", "terminal_3", "Enter" }, calls[2].args)
    assert.is_true(result.ok)
    assert.is_true(result.paste_ok)
    assert.is_true(result.submit_ok)
  end)

  it("focuses the target pane after an append", function()
    setup_env("dev")
    local calls = {}
    zellij._exec = function(args, _, cb)
      calls[#calls + 1] = args
      cb({ ok = true, code = 0 })
    end
    local result
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = false, focus = true }, function(res)
      result = res
    end)
    assert.equals(2, #calls)
    assert.same({ "zellij", "--session", "dev", "action", "focus-pane-id", "terminal_1" }, calls[2])
    assert.is_true(result.ok)
    assert.is_true(result.focus_requested)
    assert.is_true(result.focus_ok)
  end)

  it("focuses the target after submitting Enter", function()
    setup_env("dev")
    local calls = {}
    zellij._exec = function(args, _, cb)
      calls[#calls + 1] = args
      cb({ ok = true, code = 0 })
    end
    local result
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = true, focus = true }, function(res)
      result = res
    end)
    assert.equals(3, #calls)
    assert.equals("send-keys", calls[2][5])
    assert.equals("focus-pane-id", calls[3][5])
    assert.is_true(result.ok)
    assert.is_true(result.focus_ok)
  end)

  it("reports focus failure without failing a successful send", function()
    setup_env("dev")
    local call = 0
    zellij._exec = function(_, _, cb)
      call = call + 1
      if call == 3 then
        cb({ ok = false, code = 1, error = "focus exploded" })
      else
        cb({ ok = true, code = 0 })
      end
    end
    local result
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = true, focus = true }, function(res)
      result = res
    end)
    assert.is_true(result.ok)
    assert.is_false(result.focus_ok)
    assert.matches("focus exploded", result.focus_error)
  end)

  it("switches to the target tab before focusing", function()
    setup_env("dev")
    local calls = {}
    zellij._exec = function(args, _, cb)
      calls[#calls + 1] = args
      cb({ ok = true, code = 0 })
    end
    local result
    zellij.send({
      pane_id = "terminal_1",
      text = "hello",
      submit = false,
      focus = true,
      focus_tab_id = 7,
    }, function(res)
      result = res
    end)
    assert.equals(3, #calls)
    assert.equals("go-to-tab-by-id", calls[2][5])
    assert.equals("7", calls[2][6])
    assert.equals("focus-pane-id", calls[3][5])
    assert.equals("terminal_1", calls[3][6])
    assert.is_true(result.focus_ok)
  end)

  it("does not focus when paste failed", function()
    setup_env("dev")
    local calls = 0
    zellij._exec = function(_, _, cb)
      calls = calls + 1
      cb({ ok = false, code = 1, error = "paste exploded" })
    end
    local result
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = true, focus = true }, function(res)
      result = res
    end)
    assert.equals(1, calls)
    assert.is_false(result.focus_requested)
    assert.is_nil(result.focus_ok)
  end)

  it("does not send Enter in append mode", function()
    setup_env("dev")
    local calls = {}
    zellij._exec = function(args, _, cb)
      calls[#calls + 1] = args
      cb({ ok = true, code = 0 })
    end

    local result
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = false }, function(res)
      result = res
    end)

    assert.equals(1, #calls)
    assert.is_true(result.ok)
    assert.is_false(result.submit_ok)
  end)

  it("does not attempt Enter when paste fails", function()
    setup_env("dev")
    local calls = {}
    zellij._exec = function(args, _, cb)
      calls[#calls + 1] = args
      cb({ ok = false, code = 1, error = "paste exploded" })
    end

    local result
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = true }, function(res)
      result = res
    end)

    assert.equals(1, #calls)
    assert.is_false(result.ok)
    assert.is_false(result.paste_ok)
    assert.matches("粘贴失败", result.error)
  end)

  it("reports a distinct partial failure when Enter fails after paste", function()
    setup_env("dev")
    local call = 0
    zellij._exec = function(_, _, cb)
      call = call + 1
      if call == 1 then
        cb({ ok = true, code = 0 })
      else
        cb({ ok = false, code = 1, error = "enter exploded" })
      end
    end

    local result
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = true }, function(res)
      result = res
    end)

    assert.is_false(result.ok)
    assert.is_true(result.paste_ok)
    assert.is_false(result.submit_ok)
    assert.matches("Enter 失败", result.error)
  end)

  it("serialises sends to the same pane and preserves order", function()
    setup_env("dev")
    local pending = {}
    zellij._exec = function(args, _, cb)
      pending[#pending + 1] = { args = args, cb = cb }
    end

    local results = {}
    zellij.send({ pane_id = "terminal_1", text = "one", submit = false }, function(res)
      results[#results + 1] = "one:" .. tostring(res.ok)
    end)
    zellij.send({ pane_id = "terminal_1", text = "two", submit = false }, function(res)
      results[#results + 1] = "two:" .. tostring(res.ok)
    end)

    assert.equals(1, #pending)
    assert.equals(2, zellij.queue_depth("terminal_1"))
    assert.equals(0, zellij.queue_depth("terminal_2"))

    pending[1].cb({ ok = true, code = 0 })
    assert.equals(2, #pending)
    assert.matches("two$", pending[2].args[#pending[2].args])
    assert.same({ "one:true" }, results)

    pending[2].cb({ ok = true, code = 0 })
    assert.same({ "one:true", "two:true" }, results)
    assert.equals(0, zellij.queue_depth("terminal_1"))
  end)

  it("allows independent panes to proceed in parallel", function()
    setup_env("dev")
    local pending = {}
    zellij._exec = function(args, _, cb)
      pending[#pending + 1] = { args = args, cb = cb }
    end

    zellij.send({ pane_id = "terminal_1", text = "one", submit = false }, function() end)
    zellij.send({ pane_id = "terminal_2", text = "two", submit = false }, function() end)

    assert.equals(2, #pending)
    assert.equals(2, zellij.queue_depth())
  end)

  it("rejects NUL bytes and oversized messages before touching Zellij", function()
    setup_env("dev")
    local executed = false
    zellij._exec = function(_, _, cb)
      executed = true
      cb({ ok = true, code = 0 })
    end

    local first, second
    zellij.send({ pane_id = "terminal_1", text = "a\0b", submit = false }, function(res)
      first = res
    end)
    config.setup({
      zellij = { session = "dev", bin = "zellij", timeout_ms = 100, enter_timeout_ms = 50 },
      context = { max_message_size = 4 },
    })
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = false }, function(res)
      second = res
    end)

    assert.is_false(executed)
    assert.matches("NUL", first.error)
    assert.matches("消息超长", second.error)
  end)

  it("rejects invalid pane ids and empty messages", function()
    setup_env("dev")
    local first, second
    zellij.send({ pane_id = "nope", text = "x", submit = false }, function(res)
      first = res
    end)
    zellij.send({ pane_id = "terminal_1", text = "", submit = false }, function(res)
      second = res
    end)
    assert.matches("无效的目标 Pane", first.error)
    assert.matches("消息为空", second.error)
  end)

  it("refuses to send when the environment check fails", function()
    setup_env(nil)
    local executed = false
    zellij._exec = function(_, _, cb)
      executed = true
      cb({ ok = true, code = 0 })
    end
    local result
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = false }, function(res)
      result = res
    end)
    assert.is_false(executed)
    assert.matches("不在 Zellij", result.error)
  end)

  it("turns executor timeouts into an error without retrying", function()
    setup_env("dev")
    local calls = 0
    zellij._exec = function(_, _, cb)
      calls = calls + 1
      cb({ ok = false, code = 0, timed_out = true, error = "Zellij 命令超时（100 ms）" })
    end
    local result
    zellij.send({ pane_id = "terminal_1", text = "hello", submit = true }, function(res)
      result = res
    end)
    assert.equals(1, calls)
    assert.is_false(result.ok)
    assert.is_true(result.timed_out)
  end)
end)
