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
  active_tab = nil,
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

local function get_active_tab(cb)
  if M.deps.active_tab then
    return M.deps.active_tab(cb)
  end
  local t, err = transport.get(config.get().transport)
  if not t then
    cb(nil, err)
    return
  end
  if type(t.active_tab) ~= "function" then
    cb(nil, "transport 不支持 Tab 查询")
    return
  end
  t.active_tab(cb)
end

local function usable(pane)
  return not pane.is_self and not pane.is_nvim and not pane.exited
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
    local tab_scope = cfg.pane_scope ~= "session"

    local function proceed(active_tab_id)
      local function finish(pane, explicit)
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
        state.pane_explicit = explicit == true
        cb(pane)
      end

      local function choose(candidates, explicit, empty_message)
        local items = {}
        for _, pane in ipairs(candidates) do
          items[#items + 1] = { pane = pane, label = pane_label(pane) }
        end
        if #items == 0 then
          cb(nil, empty_message or "没有可用的目标 Pane（已排除 Neovim 自身和 plugin Pane）")
          return
        end
        if #items == 1 then
          finish(items[1].pane, explicit)
          return
        end
        select(items, function(choice)
          if not choice then
            cb(nil, "未选择目标 Pane")
            return
          end
          finish(choice.pane, explicit)
        end)
      end

      -- Explicit targets are allowed to cross tabs.
      local target
      local resolve_err

      if opts.pane_id then
        target, resolve_err = find_by_id(panes, opts.pane_id)
        if not target then
          cb(nil, resolve_err)
          return
        end
        finish(target, true)
        return
      end

      if cfg.target_pane.id then
        target, resolve_err = find_by_id(panes, cfg.target_pane.id)
        if not target then
          cb(nil, resolve_err)
          return
        end
        finish(target, true)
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
          finish(matches[1], true)
        else
          choose(matches, true)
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

        if state.pane_explicit then
          if cached then
            finish(cached, true)
          else
            cb(
              nil,
              ("上次选择的目标 Pane %s 已不存在\n请使用 :OmpSelectPane 重新选择"):format(state.pane.id)
            )
          end
          return
        end

        if cached and (not tab_scope or active_tab_id == nil or cached.tab_id == active_tab_id) then
          finish(cached, false)
          return
        end
        util.log("自动目标 %s 已消失或不在当前 Tab，重新发现", state.pane.id)
      end

      local omp_panes = {}
      local usable_panes = {}
      local other_tab_omp = {}
      for _, pane in ipairs(panes) do
        if usable(pane) then
          local in_scope = not tab_scope or active_tab_id == nil or pane.tab_id == active_tab_id
          if in_scope then
            usable_panes[#usable_panes + 1] = pane
            if pane.is_omp then
              omp_panes[#omp_panes + 1] = pane
            end
          elseif pane.is_omp then
            other_tab_omp[#other_tab_omp + 1] = pane
          end
        end
      end

      if #omp_panes == 1 then
        finish(omp_panes[1], false)
        return
      end
      if #omp_panes > 1 then
        choose(omp_panes, false)
        return
      end

      if tab_scope and active_tab_id ~= nil and #other_tab_omp > 0 then
        local labels = {}
        for i, pane in ipairs(other_tab_omp) do
          if i > 3 then
            labels[#labels + 1] = "…"
            break
          end
          labels[#labels + 1] = ("%s（tab: %s）"):format(pane.id, pane.tab ~= "" and pane.tab or "?")
        end
        cb(
          nil,
          ("当前 Tab 未发现 OMP Pane。\n其他 Tab：%s\n使用 :OmpSelectPane all 查看整个 session，或 :OmpSelectPane <pane_id> 指定。"):format(
            table.concat(labels, ", ")
          )
        )
        return
      end

      local empty_message = tab_scope and active_tab_id ~= nil
          and "当前 Tab 没有可用的目标 Pane（已排除 Neovim 自身和 plugin Pane）"
        or "没有可用的目标 Pane（已排除 Neovim 自身和 plugin Pane）"
      choose(usable_panes, false, empty_message)
    end

    if tab_scope then
      get_active_tab(function(tab, tab_err)
        if tab then
          proceed(tonumber(tab.id))
        else
          util.log("无法获取当前激活 Tab，回退到整个 session：%s", tostring(tab_err))
          proceed(nil)
        end
      end)
    else
      proceed(nil)
    end
  end)
end

-- :OmpSelectPane. With opts.pane_id it validates and caches that pane;
-- otherwise it shows the interactive picker (active tab by default, whole
-- session with opts.all_tabs).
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
      state.pane_explicit = true
      cb(pane)
      return
    end

    local cfg = config.get()
    local all_tabs = opts.all_tabs == true or cfg.pane_scope == "session"

    local function show(active_tab_id)
      local items = {}
      for _, pane in ipairs(panes) do
        if usable(pane) and (all_tabs or active_tab_id == nil or pane.tab_id == active_tab_id) then
          items[#items + 1] = { pane = pane, label = pane_label(pane) }
        end
      end
      if #items == 0 then
        if all_tabs then
          cb(nil, "没有可选择的 Terminal Pane")
        else
          cb(nil, "当前 Tab 没有可选择的 Terminal Pane\n使用 :OmpSelectPane all 查看整个 session")
        end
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
        state.pane_explicit = true
        cb(choice.pane)
      end)
    end

    if all_tabs then
      show(nil)
      return
    end

    get_active_tab(function(tab, tab_err)
      if tab then
        show(tonumber(tab.id))
      else
        util.log("无法获取当前激活 Tab，选择器回退到整个 session：%s", tostring(tab_err))
        show(nil)
      end
    end)
  end)
end

function M.label(pane)
  return pane_label(pane)
end

return M
