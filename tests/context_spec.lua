local config = require("omp-bridge.config")
local context = require("omp-bridge.context")
local formatter = require("omp-bridge.formatter")

local function temp_root()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/sub", "p")
  vim.fn.mkdir(dir .. "/.git", "p")
  return dir
end

local function new_buffer(name, lines, filetype)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, name)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_win_set_buf(0, buf)
  if filetype then
    vim.bo[buf].filetype = filetype
  end
  vim.bo[buf].modified = false
  return buf
end

local function leave_visual()
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
end

describe("context", function()
  local root

  before_each(function()
    config.reset()
    root = temp_root()
  end)

  after_each(function()
    if root then
      vim.fn.delete(root, "rf")
    end
  end)

  it("collects file path, relative path, cursor, type and content", function()
    local path = root .. "/sub/service.go"
    local buf = new_buffer(path, { "package sub", "", "func X() {}", "\t中文 := \"值\"" }, "go")
    vim.api.nvim_win_set_cursor(0, { 4, 3 })

    local ctx, err = context.file()
    assert.is_nil(err)
    assert.equals(vim.fn.resolve(path), ctx.meta.path)
    assert.equals("sub/service.go", ctx.meta.rel_path)
    assert.equals("go", ctx.meta.filetype)
    assert.equals(4, ctx.meta.cursor.line)
    assert.equals(4, ctx.meta.cursor.col)
    assert.equals("package sub\n\nfunc X() {}\n\t中文 := \"值\"", ctx.content)
    assert.equals(4, ctx.meta.total_lines)
    assert.is_false(ctx.meta.unsaved)
    assert.is_true(vim.api.nvim_buf_is_valid(buf))
  end)

  it("rejects unnamed buffers", function()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_win_set_buf(0, buf)
    local ctx, err = context.file()
    assert.is_nil(ctx)
    assert.matches("没有文件名", err)
  end)

  it("collects the current line", function()
    new_buffer(root .. "/sub/a.lua", { "first", "\tsecond 中文", "third" }, "lua")
    vim.api.nvim_win_set_cursor(0, { 2, 1 })
    local ctx, err = context.line()
    assert.is_nil(err)
    assert.equals(2, ctx.line_no)
    assert.same({ "\tsecond 中文" }, ctx.lines)
  end)

  it("collects a charwise visual selection preserving indentation and Chinese", function()
    new_buffer(root .. "/sub/b.go", {
      "line one",
      "\tline two 中文",
      "\t\tline three",
      "line four",
    }, "go")
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.cmd("normal! 2G0v3G$")
    leave_visual()

    local ctx, err = context.selection()
    assert.is_nil(err)
    assert.same({ "\tline two 中文", "\t\tline three" }, ctx.lines)
    assert.equals(2, ctx.start_line)
    assert.equals(3, ctx.end_line)
    assert.equals("v", ctx.mode)
  end)

  it("reports an empty selection when no Visual marks exist", function()
    new_buffer(root .. "/sub/nomarks.go", { "a", "b" }, "go")
    local ctx, err = context.selection()
    assert.is_nil(ctx)
    assert.matches("没有可用的可视选区", err)
  end)

  it("builds a context window without duplicating the selection", function()
    config.setup({ context = { surrounding_lines = 1 } })
    new_buffer(root .. "/sub/c.go", {
      "l1", "l2", "l3", "l4", "l5", "l6", "l7",
    }, "go")
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    vim.cmd("normal! 3GV4G")
    leave_visual()

    local ctx, err = context.context()
    assert.is_nil(err)
    assert.equals(2, ctx.window_start)
    assert.equals(5, ctx.window_end)
    assert.same({ "l2", "l3", "l4", "l5" }, ctx.lines)
    assert.equals(3, ctx.selection.start_line)
    assert.equals(4, ctx.selection.end_line)
    assert.equals(1, ctx.surrounding)
  end)

  it("reads vim.diagnostic items and flattens multi-line messages", function()
    local buf = new_buffer(root .. "/sub/d.go", { "a", "b", "c" }, "go")
    local ns = vim.api.nvim_create_namespace("omp-bridge-test")
    vim.diagnostic.set(ns, buf, {
      { lnum = 1, col = 2, severity = vim.diagnostic.severity.WARN, message = "second", source = "gopls" },
      { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, message = "first\nline", source = "gopls", code = "E1" },
    })

    local ctx, err = context.diagnostics()
    assert.is_nil(err)
    assert.equals(2, ctx.total)
    assert.equals(1, ctx.counts.ERROR)
    assert.equals(1, ctx.counts.WARN)
    assert.equals(1, ctx.diagnostics[1].lnum)
    assert.equals("first line", ctx.diagnostics[1].message)
    assert.equals("E1", ctx.diagnostics[1].code)
    assert.equals(2, ctx.diagnostics[2].lnum)
    vim.diagnostic.reset(ns, buf)
  end)

  it("reports no diagnostics as an error", function()
    local buf = new_buffer(root .. "/sub/e.go", { "x" }, "go")
    local ns = vim.api.nvim_create_namespace("omp-bridge-empty")
    vim.diagnostic.reset(ns, buf)
    local ctx, err = context.diagnostics()
    assert.is_nil(ctx)
    assert.matches("没有 LSP 诊断", err)
  end)
end)

describe("formatter", function()
  before_each(function()
    config.reset()
  end)

  local function file_ctx(overrides)
    local ctx = {
      kind = "file",
      meta = {
        path = "/proj/internal/tenant/service.go",
        rel_path = "internal/tenant/service.go",
        filetype = "go",
        cursor = { line = 12, col = 5 },
        total_lines = 3,
        unsaved = false,
      },
      lines = { "package tenant", "", "func Create() {}" },
      content = "package tenant\n\nfunc Create() {}",
      byte_size = 37,
    }
    return vim.tbl_deep_extend("force", ctx, overrides or {})
  end

  it("formats a full file with path, cursor, language and content", function()
    local message = formatter.file(file_ctx())
    assert.matches("请参考以下文件进行分析", message)
    assert.matches("文件：internal/tenant/service.go", message)
    assert.matches("文件路径：/proj/internal/tenant/service.go", message)
    assert.matches("当前光标：第 12 行，第 5 列", message)
    assert.matches("语言：go", message)
    assert.is_truthy(message:find("```go\npackage tenant\n\nfunc Create() {}\n```", 1, true))
    assert.matches("请根据我的后续要求处理该文件。", message)
  end)

  it("formats path-only fallback for oversized files", function()
    local message = formatter.file(file_ctx(), { path_only = true })
    assert.matches("文件内容未发送", message)
    assert.matches("/proj/internal/tenant/service.go", message)
    assert.is_nil(message:find("package tenant", 1, true))
  end)

  it("uses a longer fence when the payload contains backticks", function()
    local ctx = file_ctx({
      lines = { "```lua", "print(1)", "```" },
      content = "```lua\nprint(1)\n```",
      byte_size = 20,
    })
    local message = formatter.file(ctx)
    assert.is_truthy(message:find("````go\n```lua", 1, true))
    assert.is_truthy(message:find("```\n````", 1, true))
  end)

  it("formats a selection with line numbers and preserved indentation", function()
    local ctx = {
      kind = "selection",
      meta = { path = "/proj/x.go", rel_path = "x.go", filetype = "go", cursor = { line = 2, col = 1 } },
      lines = { "\tfunc A() {", "\t\treturn", "\t}" },
      start_line = 9,
      end_line = 11,
      mode = "V",
    }
    local message = formatter.selection(ctx)
    assert.matches("范围：9%-11", message)
    assert.is_truthy(message:find(" 9 | \tfunc A() {", 1, true))
    assert.is_truthy(message:find("10 | \t\treturn", 1, true))
    assert.is_truthy(message:find("11 | \t}", 1, true))
  end)

  it("omits line numbers and file paths when configured", function()
    config.setup({
      context = { include_line_numbers = false, include_file_path = false, include_file_type = false },
    })
    local ctx = {
      kind = "line",
      meta = { path = "/proj/x.go", rel_path = "x.go", filetype = "go", cursor = { line = 1, col = 1 } },
      line_no = 5,
      lines = { "local x = 1" },
    }
    local message = formatter.line(ctx)
    assert.matches("行号：5", message)
    assert.is_nil(message:find("文件：", 1, true))
    assert.is_nil(message:find("语言：", 1, true))
    assert.is_nil(message:find("5 | ", 1, true))
    assert.matches("local x = 1", message)
  end)

  it("formats context with its window range", function()
    local ctx = {
      kind = "context",
      meta = { path = "/proj/x.go", rel_path = "x.go", filetype = "go", cursor = { line = 12, col = 3 } },
      lines = { "a", "b", "c" },
      window_start = 10,
      window_end = 12,
      selection = { start_line = 11, end_line = 11, mode = "V", lines = { "b" } },
      surrounding = 1,
    }
    local message = formatter.context(ctx)
    assert.matches("选区：11%-11", message)
    assert.matches("上下文范围：10%-12（选区前后各 1 行）", message)
    assert.matches("10 | a", message)
    assert.matches("12 | c", message)
  end)

  it("formats diagnostics with severity counts", function()
    local ctx = {
      kind = "diagnostics",
      meta = {
        path = "/proj/x.go",
        rel_path = "x.go",
        filetype = "go",
        cursor = { line = 1, col = 1 },
      },
      total = 2,
      counts = { ERROR = 1, WARN = 1, INFO = 0, HINT = 0 },
      diagnostics = {
        { lnum = 3, col = 7, severity = "ERROR", message = "bad", source = "gopls", code = "E1" },
        { lnum = 9, col = 1, severity = "WARN", message = "小心", source = "gopls" },
      },
    }
    local message = formatter.diagnostics(ctx)
    assert.matches("诊断数量：2（ERROR 1 / WARN 1 / INFO 0 / HINT 0）", message)
    assert.matches("%- %[ERROR%] 3:7 bad %(gopls%) %[E1%]", message)
    assert.matches("%- %[WARN%] 9:1 小心 %(gopls%)", message)
  end)

  it("joins prompt text with attachment blocks", function()
    local message = formatter.prompt("请检查并发安全", { "参考文件：\n...", "参考代码选区：\n..." })
    assert.matches("^请检查并发安全\n\n参考文件：", message)
    assert.matches("参考代码选区：", message)
  end)
end)
