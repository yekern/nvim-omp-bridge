local config = require("omp-bridge.config")
local pane = require("omp-bridge.pane")
local state = require("omp-bridge.state")

local function make_pane(id, overrides)
  return vim.tbl_extend("force", {
    id = "terminal_" .. id,
    raw_id = id,
    title = "",
    command = "",
    tab = "tab one",
    tab_id = 1,
    focused = false,
    exited = false,
    floating = false,
    is_plugin = false,
  }, overrides or {})
end

describe("pane", function()
  local panes
  local selected

  local function use(panes_list)
    panes = panes_list
    pane.deps.list_panes = function(cb)
      local copy = {}
      for i, item in ipairs(panes_list) do
        copy[i] = vim.deepcopy(item)
      end
      cb(copy)
    end
  end

  local function resolve(opts)
    local got, err
    pane.resolve(opts or {}, function(result, resolve_err)
      got = result
      err = resolve_err
    end)
    return got, err
  end

  before_each(function()
    config.reset()
    state.pane = nil
    state.pane_explicit = false
    state.confirmed_panes = {}
    selected = nil
    pane.deps.self_pane_id = function()
      return "terminal_99"
    end
    pane.deps.active_tab = function(cb)
      cb({ id = 1, name = "tab one", position = 0 })
    end
    pane.deps.confirm = function()
      return true
    end
    pane.deps.select = function(items, cb)
      selected = items
      cb(items[1])
    end
  end)

  after_each(function()
    pane.deps.list_panes = nil
    pane.deps.select = nil
    pane.deps.confirm = nil
    pane.deps.self_pane_id = nil
    pane.deps.current_session = nil
    pane.deps.active_tab = nil
  end)

  it("classifies OMP by title pattern and by command, and nvim panes", function()
    local omp = pane.classify(make_pane(1, { title = "π > work" }), nil)
    local omp_cmd = pane.classify(make_pane(2, { title = "named", command = "/usr/local/bin/omp --no-session" }), nil)
    local nvim = pane.classify(make_pane(3, { title = "nvim" }), nil)
    local self = pane.classify(make_pane(99, { title = "nvim" }), "terminal_99")
    local shell = pane.classify(make_pane(4, { title = "maple@host:~/code" }), nil)

    assert.is_true(omp.is_omp)
    assert.is_true(omp_cmd.is_omp)
    assert.is_true(nvim.is_nvim)
    assert.is_true(self.is_self)
    assert.is_false(shell.is_omp)
  end)

  it("uses an explicit pane id before configured target and cache", function()
    use({
      make_pane(1, { title = "π one" }),
      make_pane(2, { title = "π two", tab = "tab two", tab_id = 2 }),
    })
    config.setup({ target_pane = { id = "terminal_1" } })
    state.pane = make_pane(2)

    local target, err = resolve({ pane_id = "terminal_2" })
    assert.is_nil(err)
    assert.equals("terminal_2", target.id)
    assert.equals("terminal_2", state.pane.id)
  end)

  it("does not fall back when the configured pane is missing", function()
    use({ make_pane(1, { title = "π one" }) })
    config.setup({ target_pane = { id = "terminal_42" } })

    local target, err = resolve()
    assert.is_nil(target)
    assert.matches("目标 Pane 不存在：terminal_42", err)
    assert.is_nil(selected)
  end)

  it("matches a configured title and asks the user when several match", function()
    use({
      make_pane(1, { title = "omp backend" }),
      make_pane(2, { title = "OMP frontend" }),
    })
    config.setup({ target_pane = { title = "omp" } })

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_1", target.id)
    assert.equals(2, #selected)
  end)

  it("auto-discovers a unique OMP pane without prompting", function()
    use({
      make_pane(1, { title = "π > session" }),
      make_pane(2, { title = "maple@host:~/code" }),
    })

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_1", target.id)
    assert.is_nil(selected)
  end)

  it("prefers OMP panes in the active tab over other tabs", function()
    use({
      make_pane(1, { title = "π active", tab_id = 1 }),
      make_pane(2, { title = "π other tab", tab = "tab two", tab_id = 2 }),
    })

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_1", target.id)
    assert.is_nil(selected)
  end)

  it("does not silently pick an OMP pane from another tab", function()
    use({
      make_pane(1, { title = "shell", tab_id = 1 }),
      make_pane(2, { title = "π other tab", tab = "tab two", tab_id = 2 }),
    })

    local target, err = resolve()
    assert.is_nil(target)
    assert.matches("当前 Tab 未发现 OMP Pane", err)
    assert.matches("terminal_2", err)
    assert.matches("OmpSelectPane all", err)
    assert.is_nil(selected)
  end)

  it("can discover across tabs when pane_scope is session", function()
    use({
      make_pane(1, { title = "shell", tab_id = 1 }),
      make_pane(2, { title = "π other tab", tab = "tab two", tab_id = 2 }),
    })
    config.setup({ pane_scope = "session" })

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_2", target.id)
  end)

  it("prompts when several OMP panes are discovered", function()
    use({
      make_pane(1, { title = "π one" }),
      make_pane(2, { title = "π two" }),
      make_pane(3, { title = "shell" }),
    })

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_1", target.id)
    assert.equals(2, #selected)
    assert.equals("terminal_1", selected[1].pane.id)
    assert.equals("terminal_2", selected[2].pane.id)
  end)

  it("falls back to all usable panes when no OMP pane is recognised", function()
    use({
      make_pane(1, { title = "shell one" }),
      make_pane(2, { title = "shell two", command = "zsh" }),
      make_pane(3, { title = "nvim" }),
      make_pane(99, { title = "π self" }),
      make_pane(4, { title = "exited", exited = true }),
    })

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_1", target.id)
    assert.equals(2, #selected)
  end)

  it("refuses the pane Neovim itself runs in", function()
    use({ make_pane(99, { title = "π self" }) })
    config.setup({ target_pane = { id = "terminal_99" } })

    local target, err = resolve()
    assert.is_nil(target)
    assert.matches("Neovim 自身", err)
  end)

  it("does not treat a same-numbered pane in another session as self", function()
    use({ make_pane(99, { title = "π other session" }) })
    config.setup({
      zellij = { session = "omp-shot" },
      target_pane = { id = "terminal_99" },
    })
    pane.deps.current_session = function()
      return "nvim-shot"
    end
    pane.deps.self_pane_id = function()
      return "terminal_99"
    end

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_99", target.id)
  end)

  it("refuses panes running Neovim", function()
    use({ make_pane(3, { title = "nvim", command = "nvim" }) })
    config.setup({ target_pane = { id = "terminal_3" } })

    local target, err = resolve()
    assert.is_nil(target)
    assert.matches("正在运行 Neovim", err)
  end)

  it("requires one confirmation per non-OMP pane", function()
    use({ make_pane(1, { title = "plain shell" }) })
    config.setup({ target_pane = { id = "terminal_1" } })

    local confirmations = 0
    pane.deps.confirm = function()
      confirmations = confirmations + 1
      return false
    end

    local target, err = resolve()
    assert.is_nil(target)
    assert.matches("已取消发送", err)
    assert.equals(1, confirmations)

    pane.deps.confirm = function()
      confirmations = confirmations + 1
      return true
    end

    target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_1", target.id)
    assert.equals(2, confirmations)

    target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_1", target.id)
    assert.equals(2, confirmations, "confirmation is cached for the session")
  end)

  it("uses the cached pane when it still exists", function()
    use({ make_pane(2, { title = "π cached" }), make_pane(3, { title = "π other" }) })
    state.pane = make_pane(3, { title = "π other" })

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_3", target.id)
    assert.is_nil(selected)
  end)

  it("re-discovers when an auto-selected cached pane disappeared", function()
    use({ make_pane(2, { title = "π live" }) })
    state.pane = make_pane(7, { title = "gone" })

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_2", target.id)
    assert.is_nil(selected)
  end)

  it("errors when an explicitly selected cached pane disappeared", function()
    use({ make_pane(2, { title = "π live" }) })
    state.pane = make_pane(7, { title = "gone" })
    state.pane_explicit = true

    local target, err = resolve()
    assert.is_nil(target)
    assert.matches("上次选择的目标 Pane terminal_7 已不存在", err)
  end)

  it("follows the active tab when an auto-selected cached pane is in another tab", function()
    use({
      make_pane(2, { title = "π active", tab_id = 1 }),
      make_pane(3, { title = "π other", tab = "tab two", tab_id = 2 }),
    })
    state.pane = make_pane(3, { title = "π other", tab_id = 2 })
    state.pane_explicit = false

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_2", target.id)
  end)

  it("keeps an explicitly selected pane when switching tabs", function()
    use({
      make_pane(2, { title = "π active", tab_id = 1 }),
      make_pane(3, { title = "π other", tab = "tab two", tab_id = 2 }),
    })
    state.pane = make_pane(3, { title = "π other", tab_id = 2 })
    state.pane_explicit = true

    local target, err = resolve()
    assert.is_nil(err)
    assert.equals("terminal_3", target.id)
  end)

  it("selects and caches an explicit pane", function()
    use({ make_pane(1, { title = "π one" }), make_pane(2, { title = "shell" }) })
    local got, err
    pane.select({ pane_id = "2" }, function(result, select_err)
      got = result
      err = select_err
    end)
    assert.is_nil(err)
    assert.equals("terminal_2", got.id)
    assert.equals("terminal_2", state.pane.id)
    assert.is_true(state.pane_explicit)
  end)

  it("excludes self, nvim and exited panes from the picker and sorts OMP first", function()
    use({
      make_pane(1, { title = "shell" }),
      make_pane(2, { title = "π omp" }),
      make_pane(3, { title = "nvim" }),
      make_pane(99, { title = "π self" }),
      make_pane(4, { title = "dead", exited = true }),
    })
    local items
    pane.deps.select = function(list, cb)
      items = list
      cb(list[1])
    end

    local got, err
    pane.select({}, function(result, select_err)
      got = result
      err = select_err
    end)
    assert.is_nil(err)
    assert.equals("terminal_2", got.id)
    assert.equals(2, #items)
    assert.equals("terminal_2", items[1].pane.id)
    assert.equals("terminal_1", items[2].pane.id)
  end)

  it("scopes the picker to the active tab unless all_tabs is set", function()
    use({
      make_pane(1, { title = "π active", tab_id = 1 }),
      make_pane(2, { title = "π other", tab = "tab two", tab_id = 2 }),
    })

    local first_items
    pane.deps.select = function(list, cb)
      first_items = list
      cb(list[1])
    end
    pane.select({}, function() end)
    assert.equals(1, #first_items)
    assert.equals("terminal_1", first_items[1].pane.id)

    local all_items
    pane.deps.select = function(list, cb)
      all_items = list
      cb(list[1])
    end
    pane.select({ all_tabs = true }, function() end)
    assert.equals(2, #all_items)
  end)

  it("reports when the active tab has no selectable pane", function()
    use({
      make_pane(1, { title = "nvim", command = "nvim", tab_id = 1 }),
      make_pane(2, { title = "shell", tab = "tab two", tab_id = 2 }),
    })

    local got, err
    pane.select({}, function(result, select_err)
      got = result
      err = select_err
    end)
    assert.is_nil(got)
    assert.matches("当前 Tab 没有可选择的 Terminal Pane", err)
    assert.matches("OmpSelectPane all", err)
  end)
end)
