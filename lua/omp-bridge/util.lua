-- Small, dependency-free helpers shared by the bridge modules.
local M = {}

function M.byte_len(s)
  return type(s) == "string" and #s or 0
end

function M.human_size(bytes)
  bytes = tonumber(bytes) or 0
  if bytes >= 1024 * 1024 then
    return string.format("%.1f MB", bytes / 1024 / 1024)
  elseif bytes >= 1024 then
    return string.format("%.1f KB", bytes / 1024)
  end
  return string.format("%d B", bytes)
end

function M.basename(path)
  if type(path) ~= "string" or path == "" then
    return ""
  end
  return vim.fs.basename(path)
end

-- Accepts 3, "3", "terminal_3", "plugin_2". Returns nil for anything else.
function M.normalize_pane_id(value)
  if type(value) == "number" and value >= 0 and value % 1 == 0 then
    return "terminal_" .. value
  end
  if type(value) ~= "string" then
    return nil
  end
  local v = vim.trim(value)
  if v:match("^terminal_%d+$") or v:match("^plugin_%d+$") then
    return v
  end
  local n = tonumber(v)
  if n and n >= 0 and n % 1 == 0 then
    return "terminal_" .. n
  end
  return nil
end

-- Returns a path relative to the buffer's project root, plus the root itself.
-- Falls back to the absolute path when it is not below the root.
function M.rel_path(abs, bufnr, markers)
  local root
  if bufnr then
    local ok, found = pcall(vim.fs.root, bufnr, markers)
    if ok then
      root = found
    end
  end
  if type(root) ~= "string" or root == "" then
    root = vim.fn.getcwd()
  end
  if type(root) ~= "string" or root == "" then
    return abs, nil
  end
  root = root:gsub("/+$", "")
  if abs == root then
    return vim.fs.basename(abs), root
  end
  local prefix = root .. "/"
  if vim.startswith(abs, prefix) then
    return abs:sub(#prefix + 1), root
  end
  return abs, root
end

-- A fence longer than any backtick run in the payload, so arbitrary file
-- contents cannot terminate the code block early.
function M.code_fence(text)
  local longest = 0
  for run in (text or ""):gmatch("`+") do
    if #run > longest then
      longest = #run
    end
  end
  return string.rep("`", math.max(3, longest + 1))
end

function M.truncate(text, max)
  text = type(text) == "string" and text or tostring(text)
  text = text:gsub("%s+", " ")
  if #text <= max then
    return text
  end
  return text:sub(1, math.max(1, max - 1)) .. "…"
end

-- Only logs when config.debug is enabled. Used for non-fatal diagnostics such
-- as skipped keymaps and stale pane caches.
function M.log(fmt, ...)
  local ok_cfg, config = pcall(require, "omp-bridge.config")
  if not ok_cfg or not config.get().debug then
    return
  end
  local ok, msg = pcall(string.format, fmt, ...)
  vim.notify("[OMP Bridge][debug] " .. (ok and msg or tostring(fmt)), vim.log.levels.INFO)
end

return M
