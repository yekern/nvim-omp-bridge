-- Configuration management for nvim-omp-bridge.
local M = {}

M.MODES = {
  auto_submit = true,
  append = true,
  preview = true,
}

M.MODE_LIST = { "auto_submit", "append", "preview" }

M.NOTIFICATION_LEVELS = {
  debug = true,
  info = true,
  warn = true,
  error = true,
}

M.PANE_SCOPES = {
  tab = true,
  session = true,
}

local function defaults()
  return {
    enabled = true,
    transport = "zellij",

    zellij = {
      bin = "zellij",
      -- nil: use $ZELLIJ_SESSION_NAME (the session Neovim runs in).
      session = nil,
      timeout_ms = 5000,
      enter_timeout_ms = 3000,
    },

    target_pane = {
      id = nil,
      title = nil,
    },

    -- Automatic discovery and the no-argument picker are scoped to the
    -- active Zellij tab. Explicit IDs/titles still work across tabs.
    pane_scope = "tab",

    -- After a successful paste (and Enter), focus the target Zellij pane so
    -- the OMP input/response is visible. Set false to keep Neovim focused.
    focus_after_send = true,

    send_mode = "auto_submit",

    context = {
      include_file_path = true,
      include_file_type = true,
      include_line_numbers = true,

      surrounding_lines = 10,

      -- 512 KiB. Zellij passes the message as a single argv string; on macOS
      -- ARG_MAX is 1 MiB including the environment, so 1 MiB messages are not
      -- reliably deliverable.
      max_file_size = 512 * 1024,
      max_message_size = 768 * 1024,

      -- Project-root markers used for the relative path in messages.
      root_markers = { ".git", "go.mod", "package.json", "pyproject.toml", "Cargo.toml" },
      confirm_unsaved = true,
    },

    keymaps = {
      enabled = true,
      file = "<leader>aa",
      selection = "<leader>as",
      line = "<leader>al",
      context = "<leader>ac",
      diagnostics = "<leader>ad",
      prompt = "<leader>ap",
      select_pane = "<leader>at",
      status = "<leader>ai",
    },

    notifications = {
      enabled = true,
      level = "info",
    },

    -- Heuristics used only for labelling/discovery. Never used to widen
    -- the set of panes that may receive a message without confirmation.
    omp_detection = {
      commands = { "omp" },
      title_patterns = { "^π" },
    },

    -- A terminal pane that is not recognised as OMP must be confirmed once
    -- per session before the first send.
    confirm_non_omp_pane = true,

    -- In-memory metadata only (kind, pane, size, result); never message text
    -- or file contents. Disabled by default.
    history = {
      enabled = false,
      max = 50,
    },

    debug = false,
  }
end

local current = defaults()

function M.defaults()
  return vim.deepcopy(defaults())
end

function M.setup(opts)
  local base = defaults()
  if opts ~= nil and type(opts) ~= "table" then
    vim.notify("[OMP Bridge] setup() 参数必须是 table，已忽略", vim.log.levels.ERROR)
    opts = nil
  end
  current = vim.tbl_deep_extend("force", base, opts or {})
  return current
end

function M.get()
  return current
end

function M.reset()
  current = defaults()
  return current
end

local function is_number(v)
  return type(v) == "number" and v == v
end

-- Returns a list of human readable warnings. Invalid values fall back to the
-- default value for that field so a typo never breaks the whole plugin.
function M.validate(cfg)
  local warnings = {}
  local def = defaults()
  local function warn(fmt, ...)
    warnings[#warnings + 1] = string.format(fmt, ...)
  end

  if type(cfg.enabled) ~= "boolean" then
    warn("enabled 必须是 boolean")
    cfg.enabled = def.enabled
  end

  if type(cfg.transport) ~= "string" or cfg.transport == "" then
    warn("transport 必须是非空字符串")
    cfg.transport = def.transport
  end

  if not M.MODES[cfg.send_mode] then
    warn("send_mode 无效：%s（可选 auto_submit / append / preview）", tostring(cfg.send_mode))
    cfg.send_mode = def.send_mode
  end

  if type(cfg.target_pane) ~= "table" then
    warn("target_pane 必须是 table")
    cfg.target_pane = def.target_pane
  else
    if cfg.target_pane.id ~= nil and type(cfg.target_pane.id) ~= "string" and type(cfg.target_pane.id) ~= "number" then
      warn("target_pane.id 必须是字符串或数字")
      cfg.target_pane.id = nil
    end
    if cfg.target_pane.title ~= nil and type(cfg.target_pane.title) ~= "string" then
      warn("target_pane.title 必须是字符串")
      cfg.target_pane.title = nil
    end
  end

  if not M.PANE_SCOPES[cfg.pane_scope] then
    warn("pane_scope 无效：%s（可选 tab / session）", tostring(cfg.pane_scope))
    cfg.pane_scope = def.pane_scope
  end

  if type(cfg.focus_after_send) ~= "boolean" then
    warn("focus_after_send 必须是 boolean")
    cfg.focus_after_send = def.focus_after_send
  end

  if type(cfg.zellij) ~= "table" then
    warn("zellij 必须是 table")
    cfg.zellij = def.zellij
  else
    if type(cfg.zellij.bin) ~= "string" or cfg.zellij.bin == "" then
      warn("zellij.bin 必须是非空字符串")
      cfg.zellij.bin = def.zellij.bin
    end
    if cfg.zellij.session ~= nil and (type(cfg.zellij.session) ~= "string" or cfg.zellij.session == "") then
      warn("zellij.session 必须是字符串或 nil")
      cfg.zellij.session = nil
    end
    if not is_number(cfg.zellij.timeout_ms) or cfg.zellij.timeout_ms <= 0 then
      warn("zellij.timeout_ms 必须是正数")
      cfg.zellij.timeout_ms = def.zellij.timeout_ms
    end
    if not is_number(cfg.zellij.enter_timeout_ms) or cfg.zellij.enter_timeout_ms <= 0 then
      warn("zellij.enter_timeout_ms 必须是正数")
      cfg.zellij.enter_timeout_ms = def.zellij.enter_timeout_ms
    end
  end

  if type(cfg.context) ~= "table" then
    warn("context 必须是 table")
    cfg.context = def.context
  else
    for _, key in ipairs({ "include_file_path", "include_file_type", "include_line_numbers", "confirm_unsaved" }) do
      if type(cfg.context[key]) ~= "boolean" then
        warn("context.%s 必须是 boolean", key)
        cfg.context[key] = def.context[key]
      end
    end
    if not is_number(cfg.context.surrounding_lines) or cfg.context.surrounding_lines < 0 then
      warn("context.surrounding_lines 必须是非负数")
      cfg.context.surrounding_lines = def.context.surrounding_lines
    end
    if not is_number(cfg.context.max_file_size) or cfg.context.max_file_size <= 0 then
      warn("context.max_file_size 必须是正数")
      cfg.context.max_file_size = def.context.max_file_size
    end
    if not is_number(cfg.context.max_message_size) or cfg.context.max_message_size <= 0 then
      warn("context.max_message_size 必须是正数")
      cfg.context.max_message_size = def.context.max_message_size
    end
    if type(cfg.context.root_markers) ~= "table" then
      warn("context.root_markers 必须是列表")
      cfg.context.root_markers = def.context.root_markers
    end
  end

  if type(cfg.keymaps) ~= "table" then
    warn("keymaps 必须是 table")
    cfg.keymaps = def.keymaps
  else
    if type(cfg.keymaps.enabled) ~= "boolean" then
      warn("keymaps.enabled 必须是 boolean")
      cfg.keymaps.enabled = def.keymaps.enabled
    end
    for key, value in pairs(cfg.keymaps) do
      if key ~= "enabled" and value ~= false and value ~= nil and type(value) ~= "string" then
        warn("keymaps.%s 必须是字符串、false 或 nil", key)
        cfg.keymaps[key] = def.keymaps[key]
      end
    end
  end

  if type(cfg.notifications) ~= "table" then
    warn("notifications 必须是 table")
    cfg.notifications = def.notifications
  else
    if type(cfg.notifications.enabled) ~= "boolean" then
      warn("notifications.enabled 必须是 boolean")
      cfg.notifications.enabled = def.notifications.enabled
    end
    if not M.NOTIFICATION_LEVELS[cfg.notifications.level] then
      warn("notifications.level 无效：%s", tostring(cfg.notifications.level))
      cfg.notifications.level = def.notifications.level
    end
  end

  if type(cfg.omp_detection) ~= "table" then
    warn("omp_detection 必须是 table")
    cfg.omp_detection = def.omp_detection
  else
    for _, key in ipairs({ "commands", "title_patterns" }) do
      if type(cfg.omp_detection[key]) ~= "table" then
        warn("omp_detection.%s 必须是列表", key)
        cfg.omp_detection[key] = def.omp_detection[key]
      end
    end
    for _, pattern in ipairs(cfg.omp_detection.title_patterns or {}) do
      local ok = type(pattern) == "string" and pcall(string.find, "", pattern)
      if not ok then
        warn("omp_detection.title_patterns 含无效 Lua 模式：%s", tostring(pattern))
      end
    end
  end

  if type(cfg.confirm_non_omp_pane) ~= "boolean" then
    warn("confirm_non_omp_pane 必须是 boolean")
    cfg.confirm_non_omp_pane = def.confirm_non_omp_pane
  end

  if type(cfg.history) ~= "table" then
    warn("history 必须是 table")
    cfg.history = def.history
  else
    if type(cfg.history.enabled) ~= "boolean" then
      warn("history.enabled 必须是 boolean")
      cfg.history.enabled = def.history.enabled
    end
    if not is_number(cfg.history.max) or cfg.history.max < 1 or cfg.history.max % 1 ~= 0 then
      warn("history.max 必须是正整数")
      cfg.history.max = def.history.max
    end
  end

  if type(cfg.debug) ~= "boolean" then
    warn("debug 必须是 boolean")
    cfg.debug = def.debug
  end

  return warnings
end

return M
