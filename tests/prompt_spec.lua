local config = require("omp-bridge.config")
local bridge = require("omp-bridge")
local pane = require("omp-bridge.pane")
local state = require("omp-bridge.state")
local zellij = require("omp-bridge.transport.zellij")

local function omp_pane()
  return {
    id = "terminal_5",
    raw_id = 5,
    title = "π > prompt test",
    command = "omp --no-session",
    tab = "test",
    exited = false,
    is_plugin = false,
  }
end

describe("prompt pipeline", function()
  local calls
  local notifications
  local original_notify
  local original_input

  before_each(function()
    calls = {}
    notifications = {}
    original_notify = vim.notify
    original_input = vim.ui.input
    vim.notify = function(message)
      notifications[#notifications + 1] = message
    end

    config.setup({
      zellij = { session = "test", bin = "zellij", timeout_ms = 100, enter_timeout_ms = 50 },
      target_pane = {},
      pane_scope = "session",
      send_mode = "append",
      focus_after_send = false,
      notifications = { enabled = true, level = "info" },
    })
    state.pane = nil
    state.pane_explicit = false
    state.confirmed_panes = {}
    state.last_message = nil
    state.history = {}

    pane.deps.list_panes = function(cb)
      cb({ omp_pane() })
    end
    pane.deps.self_pane_id = function()
      return "terminal_9"
    end

    zellij._reset()
    zellij.deps.executable = function()
      return 1
    end
    zellij.deps.session = function()
      return "test"
    end
    zellij._exec = function(args, _, cb)
      calls[#calls + 1] = { args = args }
      cb({ ok = true, code = 0 })
    end
  end)

  after_each(function()
    vim.notify = original_notify
    vim.ui.input = original_input
    pane.deps.list_panes = nil
    pane.deps.self_pane_id = nil
    zellij._reset()
    config.reset()
  end)

  local function sent_text()
    if #calls == 0 then
      return nil
    end
    return calls[1].args[#calls[1].args]
  end

  it("sends a preset prompt through the normal pipeline", function()
    bridge.prompt({ prompt = "检查并发安全", context = "none", mode = "append" })
    assert.equals("检查并发安全", sent_text())
    assert.is_truthy(table.concat(notifications, "\n"):find("已将「自定义指令」", 1, true))
    assert.equals(0, #bridge.history(), "history is disabled by default")
  end)

  it("uses the vim.ui.input callback instead of a return value", function()
    local captured
    vim.ui.input = function(_, on_confirm)
      captured = on_confirm
    end

    bridge.prompt({ context = "none", mode = "append" })
    assert.equals("function", type(captured))
    assert.is_nil(sent_text(), "nothing is sent before confirmation")

    captured("来自输入框")
    assert.equals("来自输入框", sent_text())
  end)

  it("cancels cleanly when the input callback gets nil", function()
    local captured
    vim.ui.input = function(_, on_confirm)
      captured = on_confirm
    end

    bridge.prompt({ context = "none", mode = "append" })
    captured(nil)
    assert.is_nil(sent_text())
    assert.equals(0, #calls)
  end)

  it("rejects empty input", function()
    local captured
    vim.ui.input = function(_, on_confirm)
      captured = on_confirm
    end

    bridge.prompt({ context = "none", mode = "append" })
    captured("   ")
    assert.is_nil(sent_text())
    assert.is_truthy(table.concat(notifications, "\n"):find("指令为空", 1, true))
  end)

  it("rejects messages over context.max_message_size", function()
    config.get().context.max_message_size = 8
    bridge.prompt({ prompt = "a message that is too long", context = "none", mode = "append" })
    assert.is_nil(sent_text())
    assert.equals(0, #calls)
    assert.is_truthy(table.concat(notifications, "\n"):find("消息超长", 1, true))
  end)

  it("records metadata only and caps the optional history", function()
    config.get().history.enabled = true
    config.get().history.max = 2

    bridge.prompt({ prompt = "secret one", context = "none", mode = "append" })
    bridge.prompt({ prompt = "secret two", context = "none", mode = "append" })
    bridge.prompt({ prompt = "secret three", context = "none", mode = "append" })

    local entries = bridge.history()
    assert.equals(2, #entries)
    assert.equals("prompt", entries[1].kind)
    assert.equals("terminal_5", entries[1].pane)
    assert.is_false(entries[1].submit)
    assert.is_true(entries[1].ok)
    assert.is_true(entries[1].bytes > 0)
    assert.is_nil(entries[1].text)
    assert.is_nil(entries[1].message)
    assert.is_nil(entries[2].text)
  end)
end)
