-- User-facing notifications. All messages are prefixed and can be disabled.
local config = require("omp-bridge.config")

local M = {}

local LEVELS = {
  debug = vim.log.levels.DEBUG,
  info = vim.log.levels.INFO,
  warn = vim.log.levels.WARN,
  error = vim.log.levels.ERROR,
}

local PREFIX = "[OMP Bridge] "

local function show(message, level)
  local cfg = config.get()
  if not cfg.notifications.enabled then
    return
  end
  local threshold = LEVELS[cfg.notifications.level] or vim.log.levels.INFO
  if level < threshold then
    return
  end
  vim.notify(PREFIX .. message, level)
end

function M.info(message)
  show(message, vim.log.levels.INFO)
end

function M.warn(message)
  show(message, vim.log.levels.WARN)
end

function M.error(message)
  show(message, vim.log.levels.ERROR)
end

function M.debug(message)
  if not config.get().debug then
    return
  end
  show("[debug] " .. message, vim.log.levels.INFO)
end

return M
