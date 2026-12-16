# 设计思路与方案取舍

本文记录 tokenplan-menubar 的需求分析、候选方案对比与关键实现决策。测试与缺陷记录见 [testing.md](testing.md)，配置与排障见 [troubleshooting.md](troubleshooting.md)。

## 1. 需求与约束

**核心需求**：在 macOS 上以最低打扰的方式持续可见 TokenPlan 月度额度（已用百分比、重置时间），并在临近耗尽时主动提醒。

**约束**：

- 数据源必须可靠：TokenPlan 配额由百炼侧管理，Qoder 等 coding 工具的用量面板不包含它（BYOK 自定义模型独立计费）
- 不侵入用户环境：开发者机器的 node / python 环境往往各有用途（pyenv、nvm、brew 混用常见），工具不得代为安装或修改语言运行时
- 凭据安全：不自行处理 OAuth 密钥存储
- 可维护：个人/小团队开源项目，实现成本必须可控

## 2. 候选方案对比

### 2.1 展示形态

| 方案 | 结论 | 理由 |
| --- | --- | --- |
| 手动登百炼控制台 | ❌ 现状痛点 | 每次开浏览器登录翻页面，无法"扫一眼" |
| macOS 原生 Swift App（MenuBarExtra） | ❌ | 体验上限最高，但需要 Xcode 工具链、签名分发、自实现轮询与通知；对一个菜单栏小工具而言成本高一个数量级 |
| "灵动岛"/Notch 形态（NotchNook 等第三方壳） | ❌ | Mac 无原生灵动岛 API，依赖第三方付费壳软件，受众窄、依赖链长 |
| launchd 定时脚本 + 系统通知 | ⚠️ 备选 | 零依赖但平时不可见，只有告警时出现；不满足"实时可见" |
| xbar | ⚠️ | 可行但项目活跃度与 macOS 新版本适配不如 SwiftBar |
| **SwiftBar** | ✅ 采用 | 脚本即插件（bash/python/js 皆可）、零编译、成熟稳定、社区活跃；插件协议简单（stdout 即菜单） |

### 2.2 数据源

| 方案 | 结论 | 理由 |
| --- | --- | --- |
| 爬百炼控制台网页 | ❌ | 登录态 cookie 管理脆弱，页面改版即失效 |
| 自实现 OAuth + OpenAPI 调用 | ❌ | 需自行维护 token 存储/续期/签名，安全面大 |
| **官方百炼 CLI（`bl`）** | ✅ 采用 | 官方维护；`bl usage token-plan --output json` 直接给出配额窗口；内置标准 OAuth2 授权码 + refresh token 流程，access token（约 1 小时）到期前 30 秒自动续期并落盘，用户无需反复登录 |

官方 CLI 的续期逻辑（`bailian-cli-core` 内 `getCredential`/`Ci`）要点：

- 触发条件：`expiresAt <= now + 30s`（提前量避免请求中途失效）
- 刷新：`POST https://oauth.aliyun.com/v1/token`，`grant_type=refresh_token`（RFC 6749 §6）
- 防撕裂：`refreshPending` 标记 + 单飞互斥锁；刷新中断会要求重新登录而非留下半死状态
- 存储分层：真实 token 在 `~/.bailian/oauth/<session>`，`config.json` 仅存元数据

这意味着本项目**永远不需要碰密钥**，也解释了"为什么装一次就能一直用"。

## 3. 零侵入的默认组合

安装脚本提供自定义选项，但**默认组合**的选择原则是"尽量不依赖、绝不代装"：

| 组件 | 默认选择 | 为什么 |
| --- | --- | --- |
| 百炼 CLI | **官方二进制安装** | 自包含二进制，**不需要 node**；npm 路线要求 node ≥ 18.17，而用户 node 可能由 nvm/pyenv 式工具管理、版本不定 |
| JSON 解析 | **osascript -l JavaScript（JXA）** | macOS 系统自带，**不需要 python**；系统 `/usr/bin/python3` 在未装 Command Line Tools 的裸机上是触发 GUI 安装的 stub，不能依赖 |
| SwiftBar | **Homebrew 优先，GitHub Releases 直装兜底** | 有 brew 用 brew（升级/卸载体验好）；无 brew 或 brew 失败时从官方 Release 下载 zip/dmg 安装 |

配套纪律：

- 检测到缺 node / python **只降级、不代装**；npm 全局目录不可写时不用 sudo，直接降级二进制路线
- 所有本机相关路径在安装时探测后写入 `~/SwiftBar/.tokenplan-env`，插件脚本本身不含任何写死路径
- 幂等：重复执行安全；`--uninstall` 只删自己的文件

自定义选项（安装时输 `2`）：npm 安装 bl / 系统 python3 解析 / GitHub 直装 SwiftBar——仅在检测到对应条件可用时才可选。

## 4. 插件架构

安装时在 `~/SwiftBar/` 生成四个文件：

| 文件 | 角色 |
| --- | --- |
| `tokenplan.10m.sh` | SwiftBar 插件入口（纯 bash）：组装 PATH、调用 `bl`、把两份 JSON 交给解析器、处理告警指令 |
| `.tokenplan-env` | 安装时生成的环境配置（bl 路径、node 目录、解析器选择、告警阈值） |
| `.tokenplan-parser.js` | JXA 解析器：JSON → SwiftBar 协议文本 |
| `.tokenplan-parser.py` | 系统 python3 解析器（与 JXA 版输出逐行一致，含四舍五入规则对齐） |

**为什么解析器是隐藏文件（点前缀）**：SwiftBar 会把插件目录里**任何可执行文件**当作插件加载（并自动 chmod +x），曾导致 `_parser.py` 被加载为独立菜单项输出 `TP x`、`_parser.js` 执行失败显示 `?`。隐藏文件不在扫描范围（`.tokenplan-env` 同理）。

**状态机**（菜单栏标题）：

| 显示 | 含义 | 用户动作 |
| --- | --- | --- |
| `TP n%` 绿/橙/红 | 本月已用百分比（<60 / 60–85 / ≥85） | 无 |
| `TP !` 橙 | 未登录 | 终端执行 `bl auth login --oauth` |
| `TP ?` 红 | 已登录但配额输出无法解析 | 一般下轮自愈；持续则提 issue |
| `TP x` 灰 | bl 无输出（网络/超时/CLI 缺失） | 等待自动重试 |
| `TP -` 灰 | 账号无 TokenPlan 配额数据 | 确认订阅 |

**告警协议**：解析器在已用 ≥ 阈值时输出一行 `@@ALERT@@<tag>@@<消息>` 指令，wrapper 负责去重（状态文件按"重置时间戳-阈值"打 tag，每计费周期仅弹一次）并调用 `osascript` 弹系统通知。把"决策"与"副作用"分离，使两种解析器保持纯函数式、输出可逐行对比测试。

**更新机制（v1.1.0+）**：安装时额外生成隐藏脚本 `.tokenplan-updater.sh`（内嵌当前版本与远程地址），wrapper 在下拉菜单输出「检查更新」项（SwiftBar `bash=` 指令 + `terminal=false` 后台静默执行）。 updater 流程：原子锁防并发（`~/.tokenplan-update.lock`，锁内 pid 死亡自动接管陈旧锁）→ 拉取远程 `install.sh` → 比对 `VERSION` → 有新版则以 `--yes` 就地重跑（继承现有 env 选择）→ 触发菜单栏刷新。命令行等价入口为 `install.sh --update`（与菜单共用同一把锁）。**获取通道**按「`TOKENPLAN_INSTALL_URL` 覆盖 > Release 稳定通道（`releases/latest/download/install.sh`）> main 开发通道」顺序回退：Release 是不可变快照，避免 main 的移动靶特性把坏推送直接打给所有已装用户；尚无 Release 或资产不可达时自动回退 main 保证任何时期可用；命中通道写入日志。发版流程见 [releasing.md](releasing.md)。**继承规则**：重装/更新时从现有 `.tokenplan-env` 与插件文件名继承解析器、阈值、间隔，不被默认值覆盖；`--uninstall` 会删除 env，因此"卸载后重装"回到全新默认——两种语义各自符合直觉。

**反馈通道分层**（按可靠性排序，实测结论见 [testing.md](testing.md)）：

1. 菜单栏标题颜色 —— 永远可见（红/橙/绿即状态）
2. 下拉「上次检查: …」状态行 —— 永远可见，更新检查的六种结果均落盘 `.tokenplan-update-status`
3. 下拉「查看日志」子菜单 —— 内联最近 15 条日志（渲染时快照，不怕文件变长），附「在终端打开完整日志」（`less +G`）与「在访达中显示」两个动作项；日志超 1MB 自动截尾轮转（保留后 512KB）
3. 模态对话框（`display dialog`，4 秒自动关闭）—— 更新检查结果的主反馈，**不依赖系统通知权限**
4. 系统通知横幅 —— 仅低额度告警使用，且为"尽力而为"：部分 macOS 机器上 osascript 通知归属异常（设置中无对应 App 可开启），横幅会被静默抑制

## 5. 关键实现陷阱（摘要）

完整现象/根因/修复见 [testing.md](testing.md#发现并修复的真实缺陷)。这里只列结论性约束，供二次开发者注意：

1. **JXA 的 `console.log` 走 stderr**，而 SwiftBar 只读插件 stdout → 必须用 `NSFileHandle` 直写标准输出
2. **SwiftBar 加载任何可执行文件为插件** → 辅助文件必须隐藏或不可执行
3. **UTF-8 locale 下 bash 会把多字节字符并入变量名**（`$VERSION（` → 未定义变量）→ 中文文案紧邻变量时必须 `${VAR}`
4. **捕获函数返回值时提示语不能走 stdout** → 交互提示一律 stderr
5. **菜单栏刷新时机**：登录态可能在 SwiftBar 上次刷新之后才就绪 → 安装验证后必须再触发一次 `swiftbar://refreshallplugins`
6. **macOS 裸机的 `/usr/bin/python3` 是 CLT stub** → 先用 `xcode-select -p` 判断，绝不直接执行（会弹 GUI 安装框打扰用户）

## 6. 目录结构

```
tokenplan-menubar/
├── install.sh            # 单文件安装器（bash 3.2 兼容；install/update/doctor/uninstall 四模式）
├── docs/                 # 设计 / 测试 / 排障 / 截图
└── demo/                 # mock 百炼 CLI + 场景 JSON + 演示驱动（自动截屏）
```
