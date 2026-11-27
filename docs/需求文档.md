# nvim-omp-bridge
## Neovim 与 Oh My Pi TUI 上下文桥接插件

- 文档类型：产品需求与技术设计（PRD + TDD）
- 项目名称：nvim-omp-bridge
- 版本：v1.0
- 优先级：P0
- 目标平台：macOS / Linux
- 编辑器：Neovim
- 终端复用器：Zellij
- Agent：Oh My Pi（OMP）
- 实现语言：Lua

---

# 一、项目背景

目前开发环境采用以下架构：

- Zellij：负责终端分屏、Pane 管理和会话管理。
- Neovim：负责代码编辑、文件浏览、Git 操作。
- Oh My Pi：独立运行在 Zellij 的一个 Terminal Pane 中，使用原生 TUI 模式。

当前 Neovim 和 OMP 是两个相互独立的系统。

主要问题：

1. 在 Neovim 阅读代码时，无法直接将当前文件发送给正在运行的 OMP。
2. 选中一段代码后，需要手动复制，再切换到 OMP 粘贴。
3. 无法方便地将当前文件路径、代码行号、选区和上下文组合发送。
4. 频繁切换窗口、复制粘贴影响开发效率。
5. 如果通过 Neovim 再启动一个 OMP 进程，会形成两个独立会话，无法满足当前需求。

因此，需要开发一个 Neovim 插件，实现 Neovim 与现有 OMP TUI 会话之间的上下文桥接。

## 1.1 核心目标

**让 Neovim 成为 OMP 的上下文输入端。**

在 Neovim 中通过快捷键，将当前文件、代码选区、当前行、诊断信息等上下文，直接发送到 Zellij 中已经运行的 OMP TUI。

必须满足：

- 使用现有 OMP 进程。
- 使用现有 OMP 会话。
- 不重新启动 OMP。
- 不使用 ACP 替代 TUI。
- 不需要切换到 OMP Pane 手动粘贴。
- 不破坏 OMP 当前输入状态。
- 不要求修改 OMP 源码。

---

# 二、产品定位与设计原则

本插件只负责上下文采集和消息传递，不负责实现 AI Agent 功能。

职责边界：

| 模块 | 职责 |
|---|---|
| Neovim | 获取文件、代码选区、行号、诊断信息 |
| nvim-omp-bridge | 上下文整理、消息格式化、通信调度 |
| Zellij | 将消息发送到指定 Terminal Pane |
| OMP TUI | 接收消息并继续现有对话 |

核心设计原则：

1. 简单可靠：优先使用 Zellij 官方 CLI。
2. 会话复用：只连接已经运行的 OMP TUI。
3. 不侵入：不修改 OMP 内部实现。
4. 可扩展：通信层、上下文采集层、快捷键层解耦。
5. 安全：默认不执行任何来自代码内容的 Shell 命令。
6. 可控：自动提交与仅填充输入框必须支持独立配置。

---

# 三、功能需求

## 3.1 上下文采集

### F001：发送当前文件

快捷键：`<leader>aa`

获取：

- 当前文件绝对路径
- 相对项目根目录的路径
- 文件类型
- 文件完整内容
- 当前光标位置

消息格式：

```text
请参考以下文件进行分析。

文件：internal/tenant/service.go
当前光标：120
语言：go

文件路径：/absolute/path/internal/tenant/service.go

请根据我的后续要求处理该文件。
```

默认不在文件中进行任何修改。

对于超大文件，需要设置最大内容大小，超过限制时提供提示，并允许改为仅发送路径和行号。

### F002：发送视觉选区

快捷键：`<leader>as`

支持 Visual 模式。

获取：

- 文件路径
- 开始行
- 结束行
- 选中代码
- 文件类型

消息格式：

```text
请分析以下代码。

文件：internal/tenant/service.go
范围：120-145
语言：go

代码：

func CreateTenant(ctx context.Context) error {
    // ...
}
```

要求：

- 保留原始缩进。
- 保留多行内容。
- 正确处理中文、特殊字符。
- 不改变 Neovim 当前选区。
- 发送完成后恢复正常编辑状态。

### F003：发送当前行

快捷键：`<leader>al`

发送当前光标所在行的代码及文件位置。

### F004：发送文件 + 选区上下文

快捷键：`<leader>ac`

获取：

- 当前文件路径
- 文件类型
- 当前选区
- 选区前后一定范围的代码
- 当前光标位置

默认上下文范围：

前后各 10 行。

如果选区较大，优先保留完整选区，不重复发送选区内部内容。

### F005：发送 LSP 诊断

快捷键：`<leader>ad`

获取当前文件的 LSP diagnostics：

- ERROR
- WARN
- INFO
- HINT

发送诊断消息时包含：

- 文件路径
- 行号
- 列号
- 诊断级别
- 诊断内容

需要兼容 Neovim 原生 vim.diagnostic API。

没有诊断信息时，给出友好提示。

### F006：发送自定义指令

快捷键：`<leader>ap`

打开 Neovim 输入框，允许输入自定义问题。

支持附带上下文：

- 无上下文
- 当前文件
- 当前选区
- 当前文件 + 选区

例如：

```text
请检查这段代码是否存在并发安全问题。
```

---

# 四、通信层设计

## 4.1 第一版采用 Zellij CLI

通信方式：

```bash
zellij action paste \
  --pane-id terminal_3 \
  "需要发送的上下文内容"
```

发送后：

```bash
zellij action send-keys \
  --pane-id terminal_3 \
  Enter
```

官方参考：

https://zellij.dev/documentation/cli-actions.html

https://zellij.dev/documentation/cli-recipes.html

其中：

- paste：使用 bracketed paste 发送多行文本。
- send-keys：发送 Enter 等按键。

必须注意：

Zellij paste 成功不代表 OMP 一定已经接收并处理消息。

需要在真实 OMP TUI 环境中验证多行粘贴和 Enter 行为。

不得仅凭 CLI 返回成功就显示 Agent 已经收到消息。

## 4.2 通信适配器

设计独立的 transport 模块：

```text
lua/omp_bridge/
├── init.lua
├── config.lua
├── context.lua
├── formatter.lua
├── transport/
│   ├── init.lua
│   └── zellij.lua
├── pane.lua
├── commands.lua
├── keymaps.lua
├── notify.lua
└── util.lua
```

各模块职责：

| 文件 | 职责 |
|---|---|
| init.lua | 插件入口 |
| config.lua | 配置管理 |
| context.lua | 获取 Neovim 上下文 |
| formatter.lua | 格式化发送内容 |
| transport/zellij.lua | Zellij CLI 通信 |
| pane.lua | Pane 定位和验证 |
| commands.lua | 用户命令 |
| keymaps.lua | 快捷键 |
| notify.lua | 状态通知 |
| util.lua | 通用工具 |

通信层必须独立，后续允许扩展其他 Transport，但第一版只实现 Zellij。

## 4.3 Pane 定位

这是整个项目最重要的设计之一。

不能将 `terminal_3` 写死在插件代码中。

支持三种方式：

1. 用户手动指定 Pane ID。
2. 用户指定 Pane 标题或名称，由插件匹配。
3. 用户手动选择当前 Zellij Session 中的 Terminal Pane。

推荐优先级：

手动 Pane ID > 指定标题匹配 > 手动选择。

可以使用：

```bash
zellij action list-panes
```

获取当前 Session 的 Pane 信息。

如果当前 Zellij 版本支持 JSON 输出，优先使用 JSON 解析。

注意：

- 只允许选择 Terminal Pane。
- 不允许向 Neovim 所在 Pane 发送消息。
- 不允许未经确认向其他普通 Shell Pane 发送消息。
- 多个匹配结果时要求用户选择。
- 目标 Pane 不存在时提示重新配置。
- 不得静默切换到其他 Pane。

建议配置：

```lua
target_pane = {
    id = "terminal_3",
    title = nil,
}
```

标题匹配作为可选增强能力。

## 4.4 发送流程

标准发送流程：

1. Neovim 获取上下文。
2. 校验上下文是否为空。
3. 格式化消息。
4. 检查 Zellij 是否运行。
5. 检查目标 Pane 是否存在。
6. 检查目标 Pane 类型。
7. 检查消息长度。
8. 调用 Zellij paste。
9. 根据提交模式决定是否发送 Enter。
10. 根据 CLI 执行结果提示用户。

发送过程必须使用异步 Job，不能阻塞 Neovim 主线程。

同一目标 Pane 的发送任务必须串行化，避免多条消息交错。

## 4.5 输入安全

特别注意：

- 不要将用户代码拼接成 Shell 命令执行。
- 调用 CLI 时使用参数数组，不使用 Shell 字符串拼接。
- 正确处理引号、反斜杠、换行、中文和特殊字符。
- 不使用临时 Shell 脚本作为默认发送方式。
- 发送失败时不能自动重复提交，避免重复执行 Agent 任务。
- 禁止自动清空 OMP 输入框。

---

# 五、发送模式

必须提供三种模式。

## 5.1 auto_submit

发送后自动按 Enter。

适合已经明确知道要执行的任务。

## 5.2 append

只把内容放入 OMP 输入框，不自动提交。

用户可以继续补充指令，再自行提交。

## 5.3 preview

在 Neovim 中预览最终发送内容，用户确认后发送。

默认配置建议：

```lua
send_mode = "auto_submit"
```

但用户可以按单次发送操作覆盖默认模式。

重要：必须验证 bracketed paste 在当前 OMP TUI 输入组件中的实际表现。如果 OMP 不接受多行 bracketed paste，不得退化为不安全的盲目字符注入，应明确提示并提供兼容方案。

---

# 六、快捷键设计

默认使用 `<leader>a` 前缀。

| 快捷键 | 功能 | 模式 |
|---|---|---|
| `<leader>aa` | 发送当前文件 | Normal |
| `<leader>as` | 发送选中代码 | Visual |
| `<leader>al` | 发送当前行 | Normal |
| `<leader>ac` | 发送文件与代码上下文 | Normal / Visual |
| `<leader>ad` | 发送 LSP 诊断 | Normal |
| `<leader>ap` | 自定义问题 | Normal |
| `<leader>at` | 选择 OMP 目标 Pane | Normal |
| `<leader>ai` | 查看当前桥接状态 | Normal |

所有快捷键都必须支持关闭和自定义。

不能覆盖用户已经配置的快捷键。

---

# 七、配置设计

推荐配置：

```lua
require("omp-bridge").setup({
    enabled = true,

    transport = "zellij",

    target_pane = {
        id = "terminal_3",
        title = nil,
    },

    send_mode = "auto_submit",

    context = {
        include_file_path = true,
        include_file_type = true,
        include_line_numbers = true,

        surrounding_lines = 10,

        max_file_size = 512 * 1024,
        max_message_size = 1024 * 1024,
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
})
```

注意：

以上为建议配置，实际实现需要根据 Neovim Lua API 进行验证。

配置项必须有默认值和文档说明。

---

# 八、用户交互设计

插件不需要创建复杂 UI。

尽量遵循 Neovim 原生交互方式。

通知示例：

成功：

```text
[OMP Bridge] 已发送当前文件
目标：terminal_3
文件：internal/tenant/service.go
```

失败：

```text
[OMP Bridge] 发送失败
原因：目标 Pane 不存在
请使用 :OmpSelectPane 重新选择
```

状态：

```text
[OMP Bridge]
Transport: Zellij
Session: dev
Target: terminal_3
Status: Connected
Mode: auto_submit
```

建议提供以下命令：

```vim
:OmpSendFile
:OmpSendSelection
:OmpSendLine
:OmpSendContext
:OmpSendDiagnostics
:OmpPrompt
:OmpSelectPane
:OmpStatus
:OmpPreview
```

---

# 九、异常处理

必须覆盖以下情况：

| 场景 | 处理方式 |
|---|---|
| 不在 Zellij 环境 | 提示当前环境不支持 |
| Zellij 命令不存在 | 提示安装或 PATH 配置 |
| Zellij Session 不存在 | 提示连接 Session |
| 目标 Pane 不存在 | 提示重新选择 |
| 目标 Pane 类型错误 | 拒绝发送 |
| 目标 Pane 是自身 | 拒绝发送 |
| 多个目标 Pane | 让用户选择 |
| 文件未保存 | 明确提示是否发送缓冲区内容 |
| 空选区 | 提示用户重新选择 |
| 文件过大 | 允许仅发送路径和行号 |
| 消息超长 | 拒绝发送并提示 |
| CLI 执行超时 | 取消任务并提示 |
| 粘贴失败 | 提示错误，不自动重试 |
| 多条消息同时发送 | 串行队列 |
| OMP 输入框未就绪 | 不得声称发送成功，提供重试入口 |

---

# 十、项目目录

建议使用标准 Neovim 插件结构：

```text
nvim-omp-bridge/
├── lua/
│   └── omp-bridge/
│       ├── init.lua
│       ├── config.lua
│       ├── context.lua
│       ├── formatter.lua
│       ├── pane.lua
│       ├── commands.lua
│       ├── keymaps.lua
│       ├── notify.lua
│       ├── util.lua
│       └── transport/
│           ├── init.lua
│           └── zellij.lua
├── plugin/
│   └── omp-bridge.lua
├── doc/
│   └── omp-bridge.txt
├── tests/
│   ├── context_spec.lua
│   ├── formatter_spec.lua
│   ├── pane_spec.lua
│   └── transport_spec.lua
├── README.md
├── LICENSE
└── .luarc.json
```

测试框架可采用 plenary.nvim。

---

# 十一、开发阶段

## B1：基础通信能力（必须完成）

目标：先实现最核心的上下文发送。

任务：

1. 插件基础结构。
2. Neovim 配置入口。
3. Zellij 环境检测。
4. Pane 查询。
5. 手动指定 Pane。
6. 当前文件采集。
7. Visual 选区采集。
8. 消息格式化。
9. Zellij paste 通信。
10. 自动提交和仅填充模式。
11. 基础错误提示。

验收标准：

- Neovim 可以连接现有 OMP TUI Pane。
- 不会重新启动 OMP。
- 可以发送当前文件。
- 可以发送视觉选区。
- 中文、多行、特殊字符正常。
- OMP 收到消息后可以继续当前对话。
- 不影响 Neovim 编辑。
- 不影响 OMP 当前会话。

## B2：上下文增强

1. 当前行发送。
2. 文件与选区上下文发送。
3. LSP 诊断发送。
4. 自定义指令输入。
5. 消息预览。
6. 文件大小限制。
7. 消息长度限制。
8. 异步发送队列。

## B3：体验增强

1. Pane 自动发现。
2. Pane 标题匹配。
3. 目标 Pane 选择器。
4. 桥接状态查看。
5. 发送历史记录（仅本地元数据，默认关闭）。
6. 更详细的日志和调试模式。

---

# 十二、测试与验收

必须进行真实环境测试，不能只通过 Mock 测试就认为功能完成。

测试环境：

- macOS
- Neovim
- Zellij
- 原生 OMP TUI
- Go 项目代码
- 中文内容

重点测试：

### 测试 1：当前文件

在 Neovim 打开一个 Go 文件，执行：

```vim
:OmpSendFile
```

预期：

OMP 当前输入框收到文件路径和文件内容，当前会话不变。

### 测试 2：视觉选区

选中 20 行代码，执行：

```vim
:OmpSendSelection
```

预期：

OMP 收到完整代码，缩进和行号正确。

### 测试 3：特殊字符

测试内容：

```go
func TestBridge() {
    message := "中文测试"
    path := `a\b\c`
    fmt.Println(message, path)
}
```

预期：

不发生字符丢失、转义错误和 Shell 注入。

### 测试 4：目标 Pane 错误

将 Pane ID 修改为不存在的值。

预期：

明确提示目标 Pane 不存在，不影响其他 Pane。

### 测试 5：现有会话复用

在 OMP 中先进行一段对话，再通过 Neovim 发送文件。

预期：

消息进入原有对话，而不是启动新的 OMP 会话。

### 测试 6：多次发送

连续发送三个不同文件。

预期：

消息完整、有序，不出现内容交叉。

### 测试 7：编辑器响应

发送较大的代码上下文。

预期：

Neovim 不发生明显卡顿，界面保持可操作。

---

# 十三、明确禁止的实现方式

以下方案不符合本项目要求：

1. 不允许在 Neovim 内启动新的 OMP TUI。
2. 不允许使用 ACP 代替当前 TUI。
3. 不允许通过 OMP RPC 创建新会话来实现第一版功能。
4. 不允许修改 OMP 源码。
5. 不允许使用剪贴板作为唯一通信方式。
6. 不允许要求用户每次手动切换到 OMP Pane。
7. 不允许依赖固定的 terminal_3 作为唯一方案。
8. 不允许通过模拟鼠标点击实现。
9. 不允许将代码内容拼接为 Shell 命令执行。
10. 不允许在没有确认发送结果时显示 Agent 已收到消息。

---

# 十四、后续扩展方向

第一版不实现，但架构应保留扩展能力。

1. Git 集成：将当前 Diff、Staged Diff 发送给 OMP。
2. LSP 集成：将诊断信息、符号定义、引用发送给 OMP。
3. 多文件上下文：一次选择多个文件并发送。
4. 多 Agent 路由：支持向不同 Zellij Pane 中的 Agent 发送任务。
5. OMP 结果回传：探索通过 OMP RPC、事件或文件变更监听获取任务结果。
6. Agent 状态面板：在 Neovim 中显示多个 Agent 的运行状态。

特别注意：后续的状态同步和结果回传属于独立能力，不应假设 Zellij paste 能提供 Agent 执行状态。

---

# 十五、交付要求

最终必须交付：

1. 完整 Neovim 插件源码。
2. README 中文使用文档。
3. 安装与配置说明。
4. 快捷键说明。
5. 完整配置示例。
6. 自动化测试。
7. 真实 Zellij + OMP TUI 测试记录。
8. 已知限制说明。

README 至少提供 Lazy.nvim 安装方式：

```lua
{
    "your-name/nvim-omp-bridge",
    config = function()
        require("omp-bridge").setup({
            transport = "zellij",
            target_pane = {
                id = "terminal_3",
            },
        })
    end,
}
```

---

# 十六、交给 AI Agent 的执行指令

请先完整阅读本需求和技术设计文档。

不要直接开始堆代码，按以下顺序执行：

**第一阶段：技术验证**

1. 检查当前 Neovim 版本及 Lua API。
2. 检查 Zellij CLI 当前版本。
3. 验证 list-panes、paste、send-keys 的真实行为。
4. 使用一个真实运行的 OMP TUI 测试 bracketed paste。
5. 验证多行中文代码能否完整进入 OMP 输入框。
6. 验证 Enter 是否能够正确提交。
7. 明确记录技术限制和风险。

如果发现通信方式存在问题，先给出替代方案，不要擅自改变项目目标。

**第二阶段：架构实现**

按照模块划分实现，不要将所有逻辑写进 init.lua。

优先完成 B1，保证核心链路稳定。

**第三阶段：测试**

先进行单元测试，再进行真实环境集成测试。

重点关注多行粘贴、特殊字符、Pane 定位和会话复用。

**第四阶段：代码审查**

检查：

- Lua 代码质量。
- 异步任务处理。
- 参数安全。
- 资源释放。
- 错误处理。
- 快捷键冲突。
- 跨平台兼容性。

**第五阶段：交付**

整理 README、配置示例、测试记录和已知限制。

不要为了追求功能数量牺牲第一版的稳定性。

最终目标不是做一个复杂的 AI IDE 插件，而是做一个轻量、可靠、无感的 Neovim 到 OMP TUI 上下文桥接工具。

