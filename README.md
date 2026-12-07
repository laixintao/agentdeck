# AgentDeck

原生 macOS Agent 看板。自动发现本机 tmux 中的 Codex、Claude Code、Hermes CLI、Antigravity CLI（`agy`）、自定义 Agent，以及 Hermes GUI 会话。

主界面以无间距的矩形分屏直接展示 Agent，不显示顶部标题和设置栏；通过 `⌘,` 打开设置。宽窗口每行 4 列，窄窗口自动调整为 2–3 列；所有分屏等宽、各行列边界对齐，末行不足时保留空白，不拉伸。分屏按行数平分窗口高度，最低 320 点，超出窗口时可滚动。分屏之间只有细分隔线，没有圆角、卡片外侧留白或边框跑马灯。每个分屏展示实时输出、Context 用量和常驻输入框；标题下方的等高状态条用蓝色“运行中”和动态波形表示工作中，橙色“等待你回答 / 确认”突出待处理的问题，其他状态也显示对应文字与颜色。没有通知、收件箱、菜单栏常驻项、搜索、新建、筛选和手动刷新入口。

卡片使用固定槽位，不随状态、输出或扫描顺序重新排序。会话关闭后保留空位，新会话优先使用空位；暂时隐藏的 Hermes 会话保留原槽位，恢复时回到原处。悬浮条与主界面显示同一批 Agent，使用单行紧凑排列，不保留空白槽位；仅在数量变化时调整宽度，左侧位置固定，状态刷新不重排。超过屏幕剩余宽度时显示总数和左右滚动提示。悬浮预览更新内容时保留视图和窗口位置。

主窗口不在前台时，主屏幕左下角显示半透明置顶悬浮条，每个 Agent 一个图标。拖动图标或空白处可移动整个悬浮条，位置会保留到下次启动，刷新不会复位；显示器断开时会移回可见区域。点击图标返回对应会话详情。悬浮条不会获取键盘焦点，支持多个 Space；主窗口回到前台后自动收起。关闭主窗口继续监控，`⌘Q` 完全退出 AgentDeck；退出 AgentDeck 不会停止 Agent。

## 安装

```bash
brew install --cask laixintao/tap/agentdeck
```

也可以从 [GitHub Releases](https://github.com/laixintao/agentdeck/releases) 下载对应 Apple Silicon 或 Intel 的 DMG / ZIP。要求 macOS 14+。安装包提供 `SHA256SUMS` 和 GitHub 构建来源证明。

应用采用 ad-hoc 签名，尚未经过 Apple 公证。首次打开如被拦截，按 [Apple 的说明](https://support.apple.com/zh-cn/102445)在「系统设置 → 隐私与安全性」中选择「仍要打开」。

更新：`brew upgrade --cask laixintao/tap/agentdeck`。

## 从源码运行

要求 macOS 14+、Swift 6 / Xcode。终端 Agent 需要 tmux（`brew install tmux`）；Hermes GUI 使用本地 Gateway。

```bash
make run
```

`make run` 编译当前源码的 debug 版本，并直接启动项目内的 `dist/AgentDeck.app`。`make build` 构建 release 版本。

可把 `dist/AgentDeck.app` 拖到「应用程序」。本地构建采用 ad-hoc 签名，没有 Developer ID 公证，二进制按当前 Mac 架构构建，无第三方 Swift 依赖。

`⌘,` 打开设置。直接在卡片底部输入消息，按 Return 或点击箭头发送；旁边的停止按钮可中断任务。各 Agent 的草稿独立保留，与详情页共用，发送成功后才清空。点击名称旁的跳转按钮，直接定位对应 tmux pane（Hermes 会话打开 Hermes）。等待权限确认时，也可从输入框旁打开原应用处理。点击卡片标题查看完整输出或退出 Agent。主界面预览和详情支持文本选择；详情可以暂停跟随输出。

卡片项目名下显示 tmux session 名称，过长时中间省略，悬停可查看全名；Hermes GUI 会话不显示 tmux 标签。标题的跳转按钮旁显示 tmux 分屏缩略图，高亮当前 pane，图下的 window 圆点与悬停预览保持一致。左下角悬浮条保留原来的 Agent 图标及状态徽标，悬停后展示 tmux 位置和分屏图。

左下角悬浮条：最左侧的小房子打开主界面。悬停查看名字、工作目录、最新输出、状态和 Context。预览宽 480 点，输出区域高 252 点，显示最近 24 行并使用 12 点字号。终端分屏图位于预览右上角，session 名称放在图下；高亮目标 pane，保留 pane ID 标签。图下每个圆点代表该 session 的一个 window，亮点表示 Agent 所在窗口；包括没有 Agent 的窗口，按真实编号排序。窗口放大时仍显示完整分屏布局。单击直接定位原终端的 tmux pane（Hermes GUI 打开 Hermes），右键可查看详情。预览随输出更新，拖动图标仍只移动悬浮条。

- **打开 tmux**：优先复用同一 socket 已连接的本地终端 client，切到准确的 session、window 和 pane，并聚焦原来的终端。Ghostty、Terminal 和 iTerm2 按 TTY 定位标签页；多个 client 时优先选已显示目标 pane / session 的，再按最近使用时间选择。没有可复用的本地 client 时才新开 Terminal。卡片的右键菜单也有这个入口；复制连接命令仍可另开 client。
- **退出 Agent**：点击详情中的电源按钮，确认后先中断任务，再退出该 Agent 的进程，保留 tmux pane 并回到 shell。直接占用 pane 根进程的 Agent 退出后会在原 pane 恢复默认 shell。不结束 tmux server、共享 Codex daemon 或其他 Agent；进程身份已变化时拒绝退出。Hermes GUI 使用会话关闭接口，保留聊天记录。

## 状态与图标

- Codex：command 图标与旋转轨迹。
- Claude：旋转、呼吸的星芒。
- Hermes：使用 Hermes Desktop 官方图标原文件，运行时轻微摆动。
- Antigravity：青绿色 A 图标，运行时轻微浮动。
- 工作中：蓝色“运行中”状态条、动态波形和 Agent 图标动画。
- 等待回答 / 确认：橙色“等待你回答 / 确认”状态条、问号图标，以及琥珀色脉冲与暂停徽标。
- 完成：绿色对勾；异常：红色感叹号。空闲、完成状态不持续动画。

主界面刚完成的分屏显示绿色“已完成”状态条、对勾和淡绿色背景。绿色强调按实际完成时间在 2 分钟内逐渐淡出，最终恢复普通配色，保留中性的“已完成”文字。刷新和输出变化不会重置淡出时间；开始新任务或等待回答时立即显示新状态。

遵循 macOS「减少动态效果」及「减少透明度」。约每 2 秒读取一次状态。持续观察到明确的就绪输入框后，工作 / 等待状态恢复为空闲；新发送的输入有 5 秒保护期。单纯没有输出不会推断空闲，回到提示符也不等于任务成功完成。Hermes 的空闲计时页脚刷新不会被当作工作。连接暂时失败保留上次状态，错误在设置中展示。

完成只依据明确事件：Codex `task_complete`、Claude `turn_duration`、完成 hook、Hermes Gateway 完成事件，或 Agent 正常退出。单个工具完成、Claude 的一条 `end_turn` 回复都不等于整个任务结束。无法精确关联会话日志时保留运行 / 未知状态，不猜测完成；已经完成后，普通输出变化不会重新触发运行状态。Codex 已关联的当前会话事件优先于 pane 级 hook（未关联时回退到 hook），避免旧会话的延迟 hook 覆盖新任务。

Claude 在空闲时自动压缩上下文产生的摘要和仅供 transcript 展示的消息，不视为新任务，保留之前的任务状态。

Codex 的 `Queued follow-up inputs` 中有待回答 question 时，即使同时显示 `Working`，图标也显示等待回答；回答后随终端状态恢复。

支持 Codex 闪烁的 `Action Required` 标题和 Codex / Claude 的问题选择弹窗，等待回答时仍可关联 Codex 会话和 Context。电脑唤醒或解锁后立即重新扫描，忽略恢复前迟到的扫描结果；短暂离线的 pane 再次出现后会恢复显示。tmux 空响应或进程快照缺失不会被当成 Agent 已退出，关闭其他 tmux session 不影响存活会话的识别。

## Context 与实时输出

- **Codex**：优先用终端当前会话标题和工作目录唯一匹配本机只读会话索引，并校验 rollout 日志中的会话 ID 和目录，支持多个终端共享 app-server daemon。旧版 CLI 可回退到交互进程直接打开的唯一 rollout 文件，不读取共享后台服务或嵌套 agent 的文件来猜测归属。重名、日志缺失或索引不一致时不匹配。读取 `last_token_usage.total_tokens / model_context_window`，不使用累计消耗。
- **Claude**：根据 PID 注册文件、UTC 进程启动时间和 session ID 关联 transcript。用量为最近一次输入 token，包含 cache read / creation；上限读取本机当前模型目录的 `runtime.max_input_tokens`，尊重进程 context 上限配置。上限不可用时仍显示已用 token 数。预览读取文本和工具调用，不展示 thinking 数据。
- **Hermes GUI**：使用 `session.stats` 的 `context_tokens / context_length`，可回退到输出事件中的 `context_used / context_max`。
- 终端还支持显式状态栏：`81% context left`、`Context: 42% used`、`Context: 32k / 128k`。完全缺少数据时显示 `—`，悬浮提示说明来源。

卡片直接滚动显示最新输出。总览和输出区域隐藏滚动条及轨道，仍支持滚轮和触控板滚动。总览、悬浮预览和详情的渲染输出均过滤输入提示及占位文字、带会话标题的分隔线、快捷键和耗时 / 工具统计页脚；保留实际回复、执行输出和代码块中的原文。点击标题展开详情。数据来源和原始 token 数可通过 Context 悬浮提示查看。

总览、详情和悬浮预览支持 Markdown：标题、加粗 / 斜体、删除线、链接、嵌套列表、引用、代码块和表格。保留终端换行；代码块和宽表格可横向滚动。详情的 `{}` 按钮可切换原始输出，「复制输出」始终复制原文。

## Hermes GUI

默认读取 `~/.hermes/gateway.sock` 或其私有路径指针，校验权限和同用户 socket 对端，通过短期 ticket 连接 Gateway 的 loopback WebSocket。

兼容 Gateway 将桌面和终端会话的来源归一化为 `local` 的行为；只读查询本地会话的创建来源（policy source / created_source），区分 GUI 与 CLI / TUI，避免终端会话重复显示成 GUI 卡片。旧版缺少来源信息时仍保留 `local` 会话。

- `session.active_list` 发现活跃会话与工作 / 等待状态。
- 不展示接口明确报告「没有消息且空闲」的 GUI 空会话；刚开始工作或等待回答的会话即使消息数为零也保留。只过滤显示，不关闭或删除 Hermes 会话。
- Hermes 连续 10 分钟没有消息或实际活动时，从主界面和悬浮图标隐藏；新交互后自动恢复。计时读取本地 `state.db` 中对应会话的活动 / 消息时间，并跟踪新消息、工具及确认事件；轮询、用量刷新和历史事件重放不重置计时。仅影响显示，不改变会话状态，也不关闭或删除会话。
- `session.stats`、`session.events.since` 获取 Context、工具调用、输出及完成事件。
- 被动扫描不 attach、不刷新策略，也不启动或重启 Hermes。
- 用户发送 / 中断时才调用 `session.resume`，再调用 `prompt.submit` 或带当前 execution generation 的 `session.interrupt`。
- 「打开 Hermes」先按 profile 和 session ID 匹配终端 breadcrumb；若会话仍在 tmux 中，直接定位对应 pane，否则激活 Hermes 桌面应用。桌面版尚未确认可用的会话 deep link，详情菜单可复制 session ID。
- 已验证本机安装版本的 `session-authority-v1` 协议。旧版及远程 Gateway 暂不支持。

```bash
./dist/AgentDeck.app/Contents/MacOS/agentdeckctl scan --hermes
```

Hermes 官方图标复制自安装源码的 `apps/desktop/assets/icon.png`，未经修改；许可见 `Resources/Hermes-LICENSE`。

## 终端精确状态

Hermes CLI 在 tmux 中可自动发现，兼容直接启动、`python -m hermes_cli.main`、Python 管理环境的 `runpy` 重启包装器和 Node TUI。卡片可直接发送消息、中断、退出及跳转到对应 pane；读取 `☤` 状态栏中的 Context 用量，估算值会在提示中标明。存活的终端会话不会套用 GUI 的 10 分钟无活动隐藏规则。后台 `gateway run`、更新及安装命令不作为终端 Agent 显示。

Antigravity CLI 支持 `agy` 包装器和原生 `antigravity` 进程，在 tmux 中自动发现，支持输入、中断、退出和跳转。根据当前输入框、执行提示及确认弹窗区分空闲、工作与等待；不安装全局 hooks，也不把回到输入框推断为成功完成。过滤输入框占位文字和快捷键页脚，保留回复中的 Markdown 引用。ACP、远程后台服务、更新等管理命令及 print 模式不作为交互会话显示。Context 仅使用明确显示的终端用量，没有数据时显示 `—`。

现有终端会话可以直接观察；通过 helper 启动后还能接收精确 hook 状态：

```bash
/path/to/AgentDeck.app/Contents/MacOS/agentdeckctl run --kind codex -- codex
/path/to/AgentDeck.app/Contents/MacOS/agentdeckctl run --kind claude -- claude
/path/to/AgentDeck.app/Contents/MacOS/agentdeckctl run --kind custom --title "任务" -- /path/to/agent
```

Codex 使用本次启动的 `notify` 配置；Claude 使用本次启动的 `--settings` hooks。不会修改磁盘上的全局配置，也不重启已运行会话。状态事件仅供图标判断，不发送通知。

经典 Hermes CLI 可在设置中点击「接入 CLI hooks」。安装器备份 `config.yaml`，保留已有 hooks，加入 `pre_llm_call`、`post_llm_call`、`on_human_input_request`、`on_human_input_resolved`。通过 `terminal-sessions/tty-*` 的 session ID 关联 pane；不修改 `hooks_auto_accept`。下次启动按 Hermes 提示批准观察 hooks。GUI 无需安装这些 hooks。

通用状态回调：

```bash
agentdeckctl event --state working
agentdeckctl event --state waiting
agentdeckctl event --state completed
agentdeckctl event --state failed
```

## 本地数据与操作

只读取目标 pane、精确匹配的会话日志 / 元数据及 Hermes 本地接口。无需 API Key；从进程环境仅提取 context 上限字段，不输出或保存其他字段。不会上传内容到外部服务。

终端约 120 行历史、最多 2 MB 会话日志尾部和 Hermes 有界事件输出仅在内存中处理。`~/Library/Application Support/AgentDeck/events` 的无正文状态事件保留 7 天，`state.json` 仅保存事件去重游标；不生成通知历史。

tmux 扫描显式使用 UTF-8 输出，从 Finder、Dock 或登录启动时无需配置终端语言环境。设置中的「连接状态」显示连接数、可见 Agent 数、最近扫描时间和 tmux 路径；无法解析的扫描结果会报告错误并保留上次状态。

终端发送使用独立的 tmux buffer 和 bracketed paste，等待粘贴处理后单独发送 Enter，以提交新消息。不会改动系统剪贴板或已有 tmux buffer。拒绝控制字符 / 多行文本；输入前及提交前复核进程身份，避免发到已退出 Agent 的 shell。发送失败保留输入框里的消息。「打开 tmux」通过终端的 AppleScript 接口聚焦原标签页，可能需要 macOS 自动化授权；其他终端会激活所属应用。远程 SSH 与 control-mode client 不用于窗口复用。也可复制连接命令手动使用其他终端。

## 版本发布

安装版本工具：`pipx install bump2version==1.0.1`。在干净的 `main` 分支执行：

```bash
make release                  # 内部调用 bumpversion，递增 patch 并原子推送 main 和版本标签
make release VERSION=0.2.0    # 指定更高版本
```

也可以直接使用 bumpversion，然后一次推送分支和标签：

```bash
bumpversion patch            # 同时更新 VERSION、Info.plist，创建提交和 vX.Y.Z 标签
git push --atomic origin main "v$(cat VERSION)"
```

`v*` 标签触发 GitHub Actions。流程运行测试，分别构建 macOS 14+ 的 Apple Silicon / Intel 应用，验证签名、版本、架构及 ZIP/DMG 内容，生成 `SHA256SUMS` 和构建来源证明，再发布 GitHub Release。发行资产命名遵循 [Homebrew tap 发布规范](https://github.com/laixintao/homebrew-tap/blob/main/docs/RELEASE_STANDARD.md)。已公开的 Release 不会被覆盖；失败的 draft 可以重跑对应版本的 Release workflow。

`make release` 推送失败时保留本地提交和标签，并给出精确重试命令。使用该命令重试，不要再次 bump。Homebrew tap 使用现有的六小时自动同步机制，无需跨仓库 token。

## 开发与验证

```bash
./scripts/test.sh
./scripts/build-app.sh debug
open -n dist/AgentDeck.app --args --demo
```

测试脚本自动使用完整 Xcode 的 XCTest。隔离的 tmux / 模拟 Gateway 测试覆盖发现、字面量输入、Context、PID 复用、事件回放及中断，不操作真实用户会话。

原生界面与悬浮条验证（debug）：

```bash
AGENTDECK_DATA_DIR="$PWD/artifacts/runtime-data" \
  dist/AgentDeck.app/Contents/MacOS/AgentDeck \
  --verify-runtime "$PWD/artifacts/runtime-report.json"
```

验证状态、输入、去重、详情路由，以及悬浮条在最小化 / 隐藏 / 恢复主界面时的行为、主屏幕左下角定位、图标和空白处拖动、位置持久化、屏幕边界、置顶和不抢焦点。报告与悬浮条预览写入指定 artifacts 目录。
