# nvim-omp-bridge

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Neovim](https://img.shields.io/badge/Neovim-%3E%3D0.10-57A143?logo=neovim&logoColor=white)](https://neovim.io)

GitHub: <https://github.com/yekern/nvim-omp-bridge>

把 Neovim 里的当前文件、选区、当前行、LSP 诊断和自定义指令，直接送进 **已经运行在 Zellij 里的 Oh My Pi（OMP）TUI**。

## 效果

真实 Neovim 配置中按 `<leader>a`，which-key 会列出 OMP Bridge 的快捷键；右侧是同一个 Zellij session 中的 OMP Pane：

![Neovim 中查看 OMP Bridge 快捷键](assets/screenshot-keymaps.png)

选择代码后预览并发送；右侧 OMP 收到同一份文件与选区上下文：

![Neovim 预览并发送到 OMP](assets/screenshot-workflow.png)

> 示例工作区在隔离 Zellij session 中生成，代码和对话均为演示数据。左右内容来自真实 Neovim / OMP 终端输出，为便于排版合成为并排布局。

它不启动新的 OMP、不修改 OMP 源码、不使用 ACP/RPC，也不要求你切到 OMP Pane 手动粘贴。通信只依赖 Zellij 官方 CLI：

```text
zellij action paste     --pane-id terminal_N "<message>"
zellij action send-keys --pane-id terminal_N Enter        # 仅 auto_submit / preview 确认时
```

> `paste` 的 CLI 成功只代表文本已交给 Zellij，**不代表 OMP 已经接收或处理**。插件的成功通知措辞刻意保留了这一点，也不会自动重试。

## 环境要求

| 组件 | 要求 | 实测版本 |
|---|---|---|
| Neovim | >= 0.10（使用 `vim.fs.root`、`getregion`） | 0.12.6（LuaJIT 2.1.1794214635） |
| Zellij | 支持 `action list-panes --json`；无旧版表格解析回退 | 0.46.1 |
| OMP | 原生 TUI，运行在目标 Zellij session 中 | 19.2.1 |
| 平台 | macOS / Linux | macOS arm64 |

## 安装

lazy.nvim：

```lua
{
    "yekern/nvim-omp-bridge",
    config = function()
        require("omp-bridge").setup({
            transport = "zellij",
            target_pane = {
                id = "terminal_3", -- 也可以留空，让插件自动发现唯一的 OMP Pane
            },
        })
    end,
}
```

手动安装时，把仓库放到 `runtimepath` 中即可；`lua/`、`plugin/`、`doc/` 都按标准布局组织。

## 快速开始

1. 在 Zellij 的一个 Pane 里启动 OMP TUI（保持它运行）。
2. 在另一个 Pane 里打开 Neovim，调用 `setup()`。
3. 执行 `:OmpSelectPane` 选择目标 Pane，或配置 `target_pane.id`。
4. 在代码中按 `<leader>aa`，或执行 `:OmpSendFile`。
5. 确认 OMP Pane 的输入框出现内容。

`:OmpDebug` 会打印当前环境、Session、Pane 列表以及 OMP/self 识别结果；`<leader>ai` 或 `:OmpStatus` 查看桥接状态。

## 快捷键

默认前缀为 `<leader>a`。所有快捷键都可关闭或改键；**已被用户占用的按键不会被覆盖**（插件只删除自己创建且 `desc` 以 `OMP:` 开头的映射）。

| 快捷键 | 功能 | 模式 |
|---|---|---|
| `<leader>aa` | 发送当前文件 | Normal |
| `<leader>as` | 发送选中代码 | Visual |
| `<leader>al` | 发送当前行 | Normal |
| `<leader>ac` | 发送文件与代码上下文 | Normal / Visual |
| `<leader>ad` | 发送 LSP 诊断 | Normal |
| `<leader>ap` | 自定义指令 | Normal |
| `<leader>at` | 选择 OMP 目标 Pane | Normal |
| `<leader>ai` | 查看桥接状态 | Normal |

## 命令

| 命令 | 说明 |
|---|---|
| `:OmpSendFile [mode]` | 发送当前文件 |
| `:OmpSendSelection [mode]` | 发送最近一次 Visual 选区 |
| `:OmpSendLine [mode]` | 发送当前行 |
| `:OmpSendContext [mode]` | 发送选区 + 前后各 `surrounding_lines` 行 |
| `:OmpSendDiagnostics [mode]` | 发送当前缓冲区的 `vim.diagnostic` 结果 |
| `:OmpPrompt [context] [mode]` | 输入自定义指令；context 可为 `none`、`file`、`selection`、`file_selection` |
| `:OmpSelectPane [pane_id\|all]` | 默认在当前 Tab 交互选择；`all` 查看整个 session；也可直接指定 Pane ID |
| `:OmpStatus` | Transport / Session / Scope / Target / Mode / Focus / Queue / 最近发送与错误 |
| `:OmpHistory` | 查看可选的发送元数据历史（默认关闭） |
| `:OmpPreview [kind]` | 重放上一条消息的预览；带 kind 时按指定类型重新生成 |
| `:OmpDebug` | 输出环境变量与 Pane 列表诊断 |

`mode` 可为 `auto_submit`、`append`、`preview`；省略时使用配置中的 `send_mode`。

## 配置

```lua
require("omp-bridge").setup({
    enabled = true,
    transport = "zellij",

    zellij = {
        bin = "zellij",
        -- nil 表示使用 Neovim 所在 session（$ZELLIJ_SESSION_NAME）
        session = nil,
        timeout_ms = 5000,
        enter_timeout_ms = 3000,
    },

    target_pane = {
        -- 手动指定优先；不要写死 terminal_3，按实际 Pane 配置
        id = nil,
        -- 可选：标题包含匹配（普通子串，大小写不敏感）
        title = nil,
    },

    -- 自动发现和无参数选择器的范围：tab（当前激活 Tab）| session
    pane_scope = "tab",

    -- 发送成功后把 Zellij 焦点切到目标 Pane（跨 Tab 会先切 Tab）
    focus_after_send = true,

    send_mode = "auto_submit", -- auto_submit | append | preview

    context = {
        include_file_path = true,
        include_file_type = true,
        include_line_numbers = true,

        surrounding_lines = 10,

        max_file_size = 512 * 1024,
        -- Zellij 把消息作为一个 argv 字符串传入；macOS ARG_MAX 约 1 MiB
        -- （含环境），因此默认限制为 768 KiB，而不是 1 MiB。
        max_message_size = 768 * 1024,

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
        level = "info", -- debug | info | warn | error
    },

    -- 仅用于标记和自动发现；不会因此跳过非 OMP Pane 的确认
    omp_detection = {
        commands = { "omp" },
        title_patterns = { "^π" },
    },

    -- 非 OMP terminal Pane 每个 session 首次发送前确认一次
    confirm_non_omp_pane = true,

    -- 仅当前 Neovim 会话内的元数据历史：类型、Pane、大小、结果。
    -- 不记录消息正文或文件内容；默认关闭。
    history = {
        enabled = false,
        max = 50,
    },

    debug = false,
})
```

`setup()` 可重复调用；命令在插件加载时注册，因此不调用 `setup()` 也能通过命令使用默认配置（但没有快捷键）。

## 目标 Pane 定位

默认 `pane_scope = "tab"`：**自动发现和无参数选择器只查看当前激活的 Zellij Tab**，不会把其他 Tab 里的 OMP Pane 混进来。

优先级从高到低：

1. 本次调用的 `pane_id`（API）或 `:OmpSelectPane terminal_N` 的结果（可跨 Tab）；
2. `target_pane.id`（显式配置，可跨 Tab）；
3. `target_pane.title`（显式配置，可跨 Tab；多个匹配时让用户选择）；
4. 上一次成功解析的 Pane：
   - 显式选择（Picker / ID / 配置）跨 Tab 保持有效；
   - 自动发现的缓存只在同一 Tab 有效，切 Tab 后会重新发现；
5. 当前 Tab 内恰好一个 OMP Pane 时直接使用；多个时让用户选择；
6. 当前 Tab 没有 OMP、但其他 Tab 有时，直接报错并提示 `:OmpSelectPane all`，**不会跨 Tab 静默绑定**；
7. 当前 Tab 没有识别出 OMP 时，列出当前 Tab 的可用 terminal Pane 让用户选择。

交互选择：

```vim
:OmpSelectPane          " 当前激活 Tab
:OmpSelectPane all      " 整个 session（也可写 session）
:OmpSelectPane terminal_20  " 直接指定，可跨 Tab
```

硬性约束：

- 只接受 terminal pane，plugin pane 永不作为目标。
- 拒绝 Neovim 自身所在的 Pane（`$ZELLIJ_PANE_ID`）和正在运行 Neovim 的 Pane。
- 非 OMP Pane 每个 session 首次发送前必须确认；选择框会排除自身、Neovim 和已退出的 Pane。
- 显式选择/配置的 Pane 不存在时直接报错并提示重新选择，**不会静默切换**到其他 Pane。

需要恢复旧的“整个 session 自动发现”行为时设置：

```lua
pane_scope = "session"
```

会话作用域：Pane ID 和 Tab ID 都只在对应 Zellij session 内有效。默认使用 Neovim 所在 session；跨 session 时显式设置 `zellij.session`。

## 发送模式

| 模式 | 行为 |
|---|---|
| `auto_submit` | paste 后发送 `Enter`，提交 OMP 输入框现有全部内容 |
| `append` | 只 paste，不按 Enter，适合先补充指令再自行提交 |
| `preview` | 在浮窗中预览最终消息；`<CR>` 发送并提交，`a` 仅粘贴，`q`/`<Esc>` 取消 |

注意：

- 插件**不会清空** OMP 输入框，也不会在失败后自动重试。
- 如果 OMP 输入框里已有内容，插件只会追加；`auto_submit`/preview 的 `<CR>` 会连同这些已有内容一起提交。需要更精细控制时用 `append`。
- Zellij `paste` 使用 bracketed paste；多行、中文、反斜杠和制表符按原样进入 OMP。
- 发送成功后默认把 Zellij 键盘焦点切到目标 Pane（`focus_after_send = true`）；目标在其他 Tab 时会先切 Tab。设为 `false` 可保持 Neovim 焦点。它不会移动系统鼠标指针。

## 消息格式

当前文件（F001）：

````text
请参考以下文件进行分析。

文件：internal/tenant/service.go
当前光标：第 120 行，第 5 列
语言：go

文件路径：/absolute/path/internal/tenant/service.go

文件内容：

```go
...
```

请根据我的后续要求处理该文件。
````

选区（F002）使用 `范围：120-145`，并默认在代码前加真实行号（`120 | ...`），保留缩进；上下文（F004）只发送选区加前后窗口，不重复选区；诊断（F005）按 `[ERROR]/[WARN]/[INFO]/[HINT]` 列出级别、行列和来源；自定义指令（F006）可附 `none|file|selection|file_selection` 上下文。

安全细节：

- 所有 Zellij 调用使用 `argv` 数组，不经过 shell，不做字符串拼接。
- 代码内容永远不会被当作命令执行。
- 消息包含 NUL 字节会被拒绝。
- 超过 `max_file_size` 时询问是否退化为“仅路径和行号”；超过 `max_message_size` 直接拒绝。
- 同一 Pane 的发送串行排队，不同 Pane 并行；单条命令超时会终止作业并报错，不重试。

## 自动化测试

```bash
make test
# 可用 PLENARY_PATH 指定 plenary.nvim，默认查找
# ~/.local/share/nvim/lazy/plenary.nvim
```

2026-11-27 实测结果（Neovim 0.12.6）：**67 passed / 0 failed / 0 errors**

| 测试文件 | 覆盖点 | 通过 |
|---|---|---|
| `tests/context_spec.lua` | 文件/行/选区/上下文窗口/诊断、中文与缩进、空选区、无文件名、格式化边界（围栏、行号、路径开关） | 16 |
| `tests/pane_spec.lua` | 显式/配置/标题/缓存优先级、当前 Tab 自动发现、跨 Tab 不静默切换、session 作用域、选择器 Tab 过滤、自身与 Neovim Pane 拒绝、非 OMP 确认缓存 | 23 |
| `tests/transport_spec.lua` | JSON Pane/Tab 解析、active tab 查询、argv 构造、bracketed paste + Enter、append、失败分支、发送后聚焦/跨 Tab 聚焦、同 Pane 串行/不同 Pane 并行、NUL/超长、环境检查、超时 | 22 |
| `tests/prompt_spec.lua` | 预设 prompt、`vim.ui.input` 回调（不依赖返回值）、取消、空输入、超长消息、可选元数据历史的关闭/上限 | 6 |

测试回退行为：`tests/minimal_init.lua` 通过 `PLENARY_PATH` 或 lazy.nvim 默认目录加载 plenary；找不到时直接失败退出。

## 真实环境测试记录

测试环境：macOS arm64、Zellij 0.46.1、Neovim 0.12.6、OMP 19.2.1。为避免污染正在使用的对话，真实测试在**独立的 detached Zellij session** 中进行，OMP 以 `omp --no-session --cwd /tmp` 启动，Neovim 通过 `--listen` 驱动真实 UI；插件没有启动任何 OMP 进程，只向已存在的 Pane 发送。测试结束后 session 已删除。

| # | 场景 | 操作 | 结果 |
|---|---|---|---|
| 1 | 当前文件 | `:OmpSendFile`（append） | OMP 输入框出现粘贴块；提交后 transcript 显示完整绝对/相对路径、`语言：go`、中文注释、制表符和 ``a\b\c`` 原样保留 |
| 2 | 可视选区 | 真实 nvim UI 中 `10GVj` + `<leader>as` | OMP 收到选区；`:OmpPreview` 显示 `范围：10-11` 和 `10 |` 行号、缩进正确 |
| 3 | 自动提交 | `:OmpSendLine auto_submit` | OMP transcript 出现“请参考以下代码行 / 行号：12 / 代码：”并触发模型回复 |
| 4 | 预览提交 | `:OmpPreview line` 后按 `<CR>` | 预览浮窗显示消息，确认后消息进入 transcript |
| 5 | 自定义指令 | `:OmpPrompt none append` + 输入 `summary please` | 输入框与预览显示纯文本消息，OMP 输入框出现对应内容 |
| 6 | 文件 + 上下文 | `10GV2j` + `:OmpSendContext` | 预览显示 `选区：10-12`、`上下文范围：8-14（选区前后各 2 行）`、行号与文件名 |
| 7 | 未保存缓冲区 | 修改缓冲区后 `:OmpSendFile`，按 `y` | 出现确认；确认后发送缓冲区内容（含 `// UNSAVED`） |
| 8 | 文件过大 | 临时把 `max_file_size` 设为 10 B 后发送 | 出现“仅发送路径和行号”确认；按 `y` 后 transcript 出现 `（文件内容未发送：共 19 行…）` |
| 9 | 非 OMP Pane | `:OmpSelectPane terminal_0` 后发送，按 `n` | 出现确认；取消后 shell Pane 内容未变化 |
| 10 | 发送到自身 | `:OmpSelectPane terminal_9`（Neovim Pane） | 拒绝并提示“拒绝向 Neovim 自身所在的 Pane 发送消息” |
| 11 | 选择器 | 无参数 `:OmpSelectPane` | 列表把 `[OMP]` 排在最前，输入编号后成功选择 |
| 12 | 状态 | `:OmpStatus` | 显示 session、target、mode、`zellij 0.46.1`、队列、最近发送、Connected、OMP panes |
| 13 | 无诊断 | `:OmpSendDiagnostics` | 提示“当前文件没有 LSP 诊断信息” |
| 14 | 多消息 | 连续发送文件、选区、上下文、自定义指令 | 同一 Pane 串行，OMP 输入框按追加顺序显示粘贴块；无交叉 |
| 15 | 当前 Tab 自动发现 | 真实 `dev` session 中模拟 Neovim Pane 19，默认 `pane_scope = "tab"` 解析 | 选中 active Tab #6 的 `terminal_20`，忽略“客服Sass”Tab 的 `terminal_14` |

未在真实环境验证的部分：目标 Pane 被外部删除后的发送失败、Zellij 命令超时、跨 session 发送；这些路径由 `tests/transport_spec.lua` 和 `tests/pane_spec.lua` 覆盖。

## 已知限制

- **CLI 没有 OMP 接收回执**。插件无法知道 OMP 是否真正入队/开始处理，只能知道 paste 和 Enter 的进程退出码。不要据此认为 Agent 已接受任务。
- **提交会带上 OMP 输入框已有内容**。插件禁止自动清空输入框；append 模式可以避免误提交。
- **消息通过 argv 传递**，受系统 `ARG_MAX` 限制；默认上限 768 KiB（macOS 约 1 MiB 含环境）。更大内容请发文件路径/选区。
- **Zellij 旧版本无 JSON 输出时不可用**；当前只实现 `list-panes --json`。
- **Pane ID 和 Tab ID 是 session 作用域的**；跨 session 需要配置 `zellij.session`。
- **自动发现默认只看当前激活 Tab**；OMP 在其他 Tab 时使用 `:OmpSelectPane all`，或设置 `pane_scope = "session"`。
- **焦点切换只移动 Zellij 键盘焦点**，不会移动系统鼠标指针；无 attached client 的后台 session 可能无法聚焦。
- **OMP 检测是启发式**（命令名 `omp`、标题前缀 `π`）。检测失败不会导致误发：非 OMP Pane 仍需确认；检测失败最多导致无法自动发现，需要手动选择。
- **通知依赖 `vim.notify`**。默认实现下，超长/多行通知可能在窄 Pane 触发 hit-enter 提示；使用 noice/fidget 等通知插件体验更好。发送本身是异步的，不会阻塞编辑。
- **发送历史默认关闭且仅保存在内存**。开启 `history.enabled` 后只记录类型、Pane、大小、提交模式和结果，不记录消息正文；Neovim 退出即丢失。
- **没有结果回传/Agent 状态面板**。PRD 中的后续方向（RPC 事件、文件监听）未实现。
- **未做 Windows 适配**；目标平台为 macOS/Linux。
- 不支持按字符精确重放“块选择”的矩形高亮；选区内容通过 `getregion` 获取，行号显示覆盖选区行范围。

## 架构

```text
plugin/omp-bridge.lua          加载时注册命令（无需 setup 也可用）
lua/omp-bridge/init.lua        setup、发送流水线、预览/状态/调试 API
lua/omp-bridge/config.lua      默认值、合并、校验
lua/omp-bridge/context.lua     文件/选区/行/上下文/诊断采集
lua/omp-bridge/formatter.lua   纯字符串格式化与围栏处理
lua/omp-bridge/pane.lua        Pane 定位、过滤、确认、选择
lua/omp-bridge/transport/      transport 注册表
lua/omp-bridge/transport/zellij.lua
                               argv 构造、JSON 解析、异步 job、超时、串行队列
lua/omp-bridge/preview.lua     预览浮窗（CR 提交 / a 仅粘贴 / q 取消）
lua/omp-bridge/commands.lua    用户命令与补全
lua/omp-bridge/keymaps.lua     不覆盖用户映射的快捷键安装
lua/omp-bridge/notify.lua      统一前缀与级别过滤
lua/omp-bridge/state.lua       仅内存状态（目标 Pane、最后消息/结果）
lua/omp-bridge/util.lua        路径、大小、Pane ID、围栏等工具
```

发送链：`context → formatter → size checks → pane.resolve → transport.send → Zellij paste/Enter → 通知`。Transport 只依赖 `check_env/list_panes/send/queue_depth` 接口，后续接入其他复用器时不需要改上下文层。

## 安全

- 用户代码只作为 argv 元素传给 Zellij，不进入 shell；没有 `os.execute`、没有临时 shell 脚本。
- 粘贴失败不会触发 Enter；Enter 失败会明确报告“内容可能已进入输入框”，并提示不要重复提交。
- 目标 Pane 校验包含自身、Neovim、plugin、退出状态；非 OMP 需要显式确认。
- 消息长度、文件大小、NUL 字节、空选区、空消息都会在发送前拒绝/询问。

## 文档

- 使用说明：本 README
- Vim 内帮助：`:help omp-bridge`（[doc/omp-bridge.txt](doc/omp-bridge.txt)）
- 产品需求与技术设计：[doc/PRD.md](doc/PRD.md)

## License

MIT，见 [LICENSE](LICENSE)。
