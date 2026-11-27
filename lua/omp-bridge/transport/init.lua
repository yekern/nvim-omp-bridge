-- Transport registry. The bridge core only talks to this interface.
local config = require("omp-bridge.config")

local M = {}

local cache = {}

-- A transport must provide:
--   check_env() -> ok, err
--   list_panes(cb) -> cb(panes, err)          panes: { id, title, command, tab, ... }
--   send({ pane_id, text, submit }, cb) -> cb({ ok, paste_ok, submit_ok, error, ... })
--   queue_depth([pane_id]) -> number
-- It may also provide session() and cli_version() for :OmpStatus.
function M.get(name)
  name = name or config.get().transport
  if type(name) ~= "string" or not name:match("^[%w_%-]+$") then
    return nil, "无效的 transport：" .. tostring(name)
  end
  if cache[name] then
    return cache[name]
  end

  local ok, mod = pcall(require, "omp-bridge.transport." .. name)
  if not ok then
    return nil, "未找到 transport：" .. name
  end
  cache[name] = mod
  return mod
end

function M.register(name, mod)
  cache[name] = mod
end

return M
