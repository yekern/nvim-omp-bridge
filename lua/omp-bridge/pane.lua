-- Pane discovery, validation and selection.
local config = require("omp-bridge.config")
local state = require("omp-bridge.state")
local transport = require("omp-bridge.transport")
local util = require("omp-bridge.util")

local M = {}

-- Test seams. All take the production defaults when unset.
M.deps = {
  list_panes = nil,
  select = nil,
  confirm = nil,
  self_pane_id = nil,
  current_session = nil,
}

local function current_session()
  if M.deps.current_session then
    return M.deps.current_session()
  end
  return vim.env.ZELLIJ_SESSION_NAME
end

local function target_session()
  local z = config.get().zellij or {}
  if type(z.session) == "string" and z.session ~= "" then
    return z.session
  end
  return current_session()
end

local function list_panes(cb)
  if M.deps.list_panes then
    return M.deps.list_panes(cb)
  end
  local t, err = transport.get(config.get().transport)
  if not t then
    cb(nil, err)
    return
  end
  t.list_panes(cb)
end

local function select(items, cb)
  if M.deps.select then
    return M.deps.select(items, cb)
  end
  vim.ui.select(items, {
    prompt = "选择 OMP 目标 Pane",
    format_item = function(item)
      return item.label
    end,
  }, cb)
end

local function confirm(message)
  if M.deps.confirm then
    return M.deps.confirm(message)
  end
  return vim.fn.confirm(message, "&Yes：仍要发送\n&No：取消", 2) == 1
end

local function self_pane_id()
  local current = current_session()
  local target = target_session()
  if current and target and current ~= target then
    -- Pane IDs are session-scoped; terminal_0 in another session is not us.
    return nil
  end
  if M.deps.self_pane_id then
    return util.normalize_pane_id(M.deps.self_pane_id())
  end
  return util.normalize_pane_id(vim.env.ZELLIJ_PANE_ID)
end

local function pane_command_basename(command)
  if type(command) ~= "string" or command == "" then
    return ""
  end
  local first = command:match("^%s*(%S+)")
  return util.basename(first or ""):lower()
end

local function matches_omp(pane)
  local detection = config.get().omp_detection or {}
  local command = pane_command_basename(pane.command)

  for _, candidate in ipairs(detection.commands or {}) do
    if type(candidate) == "string" and candidate ~= "" then
      if command == candidate:lower() or command == util.basename(candidate):lower() then
        return true
      end
    end
  end

  local title = pane.title or ""
  for _, pattern in ipairs(detection.title_patterns or {}) do
    if type(pattern) == "string" then
      local ok, found = pcall(string.find, title, pattern)
      if ok and found then
        return true
      end
    end
  end

  return false
end

function M.classify(pane, self_id)
  if not pane then
    return pane
  end
  pane.is_self = self_id ~= nil and pane.id == self_id
  local command = pane_command_basename(pane.command)
  local title = (pane.title or ""):lower()
  pane.is_nvim = command == "nvim" or command == "vim" or command == "vi" or title == "nvim"
  pane.is_omp = matches_omp(pane)
  return pane
end

function M.classify_all(panes)
  local self_id = self_pane_id()
  for _, pane in ipairs(panes) do
    M.classify(pane, self_id)
  end
  return panes
end

local function pane_label(pane)
  local kind
  if pane.is_omp then
    kind = "OMP"
  elseif pane.is_nvim then
    kind = "nvim"
  elseif type(pane.command) == "string" and pane.command ~= "" then
    kind = "shell"
  else
    kind = "terminal"
  end
  local title = type(pane.title) == "string" and pane.title ~= "" and pane.title or "（无标题）"
  return ("%s  [%s]  %s  ·  tab: %s"):format(
    pane.id,
    kind,
    util.truncate(title, 70),
    type(pane.tab) == "string" and pane.tab ~= "" and pane.tab or "-"
  )
end

function M.validate(pane)
  if pane.is_plugin then
    return false, "目标是 plugin Pane，拒绝发送：" .. tostring(pane.id)
  end
  if pane.is_self then
    return false, "拒绝向 Neovim 自身所在的 Pane 发送消息：" .. pane.id
  end
  if pane.is_nvim then
    return false, "目标 Pane 正在运行 Neovim，拒绝发送：" .. pane.id
  end
  if pane.exited then
    return false, "目标 Pane 已退出：" .. pane.id
  end
  return true
end

local function ensure_confirmed(pane)
  local cfg = config.get()
  if pane.is_omp or not cfg.confirm_non_omp_pane then
    return true
  end
  if state.confirmed_panes[pane.id] then
    return true
  end

  local message = ("目标 Pane %s 未被识别为 OMP。\n标题：%s\n命令：%s\n\n仍要向该 Pane 发送消息？"):format(
    pane.id,
    pane.title ~= "" and pane.title or "（无标题）",
    pane.command ~= "" and pane.command or "（未知）"
  )
  if not confirm(message) then
    return false, "已取消发送"
  end
  state.confirmed_panes[pane.id] = true
  return true
end

local function find_by_id(panes, id)
  local pane_id = util.normalize_pane_id(id)
  if not pane_id then
    return nil, "无效的 Pane ID：" .. tostring(id)
  end
  for _, pane in ipairs(panes) do
    if pane.id == pane_id then
      return pane
    end
  end
  return nil, "目标 Pane 不存在：" .. pane_id .. "\n请使用 :OmpSelectPane 重新选择"
end

-- Resolves the target pane, honouring: explicit id > configured id > configured
-- title > last resolved pane > unique discovered OMP pane > interactive choice.
function M.resolve(opts, cb)
  opts = opts or {}

  list_panes(function(panes, list_err)
    if not panes then
      cb(nil, list_err)
      return
    end
    M.classify_all(panes)
    local cfg = config.get()

    local function finish(pane)
      local ok, err = M.validate(pane)
      if not ok then
        cb(nil, err)
        return
      end
      local confirmed, confirm_err = ensure_confirmed(pane)
      if not confirmed then
        cb(nil, confirm_err)
        return
      end
      state.pane = pane
      cb(pane)
    end

    local function choose(candidates)
      local items = {}
      for _, pane in ipairs(candidates) do
        items[#items + 1] = { pane = pane, label = pane_label(pane) }
      end
      if #items == 0 then
        cb(nil, "没有可用的目标 Pane（已排除 Neovim 自身和 plugin Pane）")
        return
      end
      if #items == 1 then
        finish(items[1].pane)
        return
      end
      select(items, function(choice)
        if not choice then
          cb(nil, "未选择目标 Pane")
          return
        end
        finish(choice.pane)
      end)
    end

    local target
    local resolve_err

    if opts.pane_id then
      target, resolve_err = find_by_id(panes, opts.pane_id)
      if not target then
        cb(nil, resolve_err)
        return
      end
      finish(target)
      return
    end

    if cfg.target_pane.id then
      target, resolve_err = find_by_id(panes, cfg.target_pane.id)
      if not target then
        cb(nil, resolve_err)
        return
      end
      finish(target)
      return
    end

    if cfg.target_pane.title and cfg.target_pane.title ~= "" then
      local needle = cfg.target_pane.title:lower()
      local matches = {}
      for _, pane in ipairs(panes) do
        if (pane.title or ""):lower():find(needle, 1, true) then
          matches[#matches + 1] = pane
        end
      end
      if #matches == 0 then
        cb(nil, "未找到标题匹配的 Pane：" .. cfg.target_pane.title .. "\n请使用 :OmpSelectPane 重新选择")
        return
      end
      if #matches == 1 then
        finish(matches[1])
      else
        choose(matches)
      end
      return
    end

    if state.pane then
      local cached
      for _, pane in ipairs(panes) do
        if pane.id == state.pane.id then
          cached = pane
          break
        end
      end
      if cached then
        finish(cached)
        return
      end
      cb(
        nil,
        ("上次的目标 Pane %s 已不存在\n请使用 :OmpSelectPane 重新选择"):format(state.pane.id)
      )
      return
    end

    local omp_panes = {}
    local usable = {}
    for _, pane in ipairs(panes) do
      if not pane.is_self and not pane.is_nvim and not pane.exited then
        usable[#usable + 1] = pane
        if pane.is_omp then
          omp_panes[#omp_panes + 1] = pane
        end
      end
    end

    if #omp_panes == 1 then
      finish(omp_panes[1])
      return
    end
    if #omp_panes > 1 then
      choose(omp_panes)
      return
    end
    choose(usable)
  end)
end

-- :OmpSelectPane. With opts.pane_id it validates and caches that pane;
-- otherwise it always shows the interactive picker.
function M.select(opts, cb)
  opts = opts or {}

  list_panes(function(panes, list_err)
    if not panes then
      cb(nil, list_err)
      return
    end
    M.classify_all(panes)

    if opts.pane_id then
      local pane, err = find_by_id(panes, opts.pane_id)
      if not pane then
        cb(nil, err)
        return
      end
      local ok, verr = M.validate(pane)
      if not ok then
        cb(nil, verr)
        return
      end
      state.pane = pane
      cb(pane)
      return
    end

    local items = {}
    for _, pane in ipairs(panes) do
      if not pane.is_self and not pane.is_nvim and not pane.exited then
        items[#items + 1] = { pane = pane, label = pane_label(pane) }
      end
    end
    if #items == 0 then
      cb(nil, "没有可选择的 Terminal Pane")
      return
    end

    table.sort(items, function(a, b)
      if a.pane.is_omp ~= b.pane.is_omp then
        return a.pane.is_omp
      end
      return a.pane.raw_id < b.pane.raw_id
    end)

    select(items, function(choice)
      if not choice then
        cb(nil, "未选择目标 Pane")
        return
      end
      local ok, verr = M.validate(choice.pane)
      if not ok then
        cb(nil, verr)
        return
      end
      state.pane = choice.pane
      cb(choice.pane)
    end)
  end)
end

function M.label(pane)
  return pane_label(pane)
end

return M
