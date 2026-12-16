# tokenplan-menubar

> 把阿里云百炼 **TokenPlan** 的月度额度用量，放进 macOS 菜单栏一眼可见。

![正常状态](docs/screenshots/05-normal-green.png)

- 🟢 菜单栏实时百分比 + 三级颜色预警（绿 / 橙 / 红）
- 📊 下拉查看已用 / 剩余 / 进度条 / 重置倒计时
- 🔔 用量 ≥ 85% 时弹 macOS 系统通知（每个计费周期仅一次）
- ⏰ 几乎零手动，运行期间自动刷新数据（默认 10 分钟，可配置其他刷新频率）；支持手动刷新（点击菜单栏图标）
- 🪶 默认方案**零额外依赖**：不需要你安装 node、python，不碰你已有环境
- 🔁 安装脚本完全幂等，可重复执行；支持体检（`--doctor`）与卸载（`--uninstall`）
- ⬆️ 内置更新：菜单栏下拉「检查更新」或 `bash install.sh --update`，就地升级并**保留你的解析器 / 阈值 / 刷新间隔等既有选择**
- 📜 日志一键可达：下拉「查看日志」子菜单内联最近 15 条日志，并可跳转 Terminal（`less` 翻页）或访达定位；日志超 1MB 自动截尾轮转

> 本项目为社区开源工具，与阿里云 / 百炼官方无关。凭据全部由官方百炼 CLI 管理，本项目不接触、不上传任何密钥。

---

## 为什么做这个

如果你在用阿里云百炼 / 千问 AI 的 **TokenPlan** 订阅，大概率遇到过这些痛点：

1. **查余额只能登控制台**。百炼控制台的订阅页才能看到 Credits 用量，每次都要开浏览器、登录、翻页面。
2. **coding 工具里看不到它**。例如 Qoder CN Desktop 侧边的「查看我的用量」只统计 Qoder 自家 Credits；TokenPlan 属于百炼侧独立计费（在 Qoder CN 中以 BYOK 自定义模型方式接入，费用由百炼 API 账户直接结算），因此**不会**出现在任何 Qoder 的用量面板里。
3. **额度耗尽是"硬阻断"**。TokenPlan 套餐与用量包都耗尽后，消耗 Credits 的调用会被直接阻断，**不会**自动转按量付费——等到调用报错才发现，工作流已经被打断。

于是有了这个小工具：菜单栏常驻一个 `TP 49%`，扫一眼就知道还能不能用、什么时候重置；自动刷新统计，快耗尽时系统通知提前提醒。

## 效果预览

| 场景 | 效果 |
| --- | --- |
| 正常（<60%） | ![green](docs/screenshots/05-normal-green.png) |
| 警告（60–85%） | ![orange](docs/screenshots/06-mid-orange.png) |
| 危险（≥85%，同时触发系统通知） | ![red](docs/screenshots/07-high-red-alert.png) |
| 未登录（附登录指引） | ![not-logged-in](docs/screenshots/02-not-logged-in.png) |
| 账号无 TokenPlan 配额 | ![no-quota](docs/screenshots/04-no-quota-data.png) |
| 查询失败（网络/超时，自动重试） | ![query-failed](docs/screenshots/01-query-failed.png) |
| 配额输出异常 | ![corrupt](docs/screenshots/03-usage-corrupt.png) |

每种状态下拉都有对应详情（已用/剩余/进度条/重置时间/操作入口），见 [docs/screenshots/](docs/screenshots/)。

## 快速开始

### 环境要求

- macOS 11 或更高（SwiftBar 的要求）
- 一个已订阅 TokenPlan 的阿里云账号
- **不需要**预先安装 node / python / 百炼 CLI / SwiftBar —— 安装脚本会按需装好，且默认路线零额外依赖

### 安装（一条命令）

```bash
bash <(curl -fsSL https://github.com/Jump-Boy/tokenplan-menubar/releases/latest/download/install.sh)
```

> 该地址指向**最新 Release 的稳定快照**（推荐）。若 Release 资产暂不可用，改用下方克隆方式或 `main` 分支开发通道：
> `bash <(curl -fsSL https://raw.githubusercontent.com/Jump-Boy/tokenplan-menubar/main/install.sh)`

或克隆后执行：

```bash
git clone https://github.com/Jump-Boy/tokenplan-menubar.git
cd tokenplan-menubar
bash install.sh
```

### 安装过程会发生什么

1. **环境检测**：报告 macOS / brew / node / python / 已有组件情况，只报告、不擅自改动
2. **选择安装方式**：回车 = 全默认（官方二进制百炼 CLI + 系统 JXA 解析 + Homebrew 装 SwiftBar）；输 `2` 可自定义（npm 安装 / python3 解析 / GitHub 直装 SwiftBar）
3. **安装组件**：已存在的组件自动跳过（幂等）
4. **浏览器 OAuth 登录**：自动打开阿里云授权页，用你的 TokenPlan 账号确认即可
5. **验证**：终端打印插件实测输出，菜单栏随即出现彩色百分比

### 常用命令

```bash
bash install.sh --doctor      # 环境体检：组件、登录态、插件实测输出
bash install.sh --update      # 检查 GitHub 新版并就地更新（保留现有配置选择）
bash install.sh --uninstall   # 仅移除本插件文件，不动 SwiftBar / bl / node 等
open -g "swiftbar://refreshallplugins"   # 手动刷新菜单栏
```

安装完成后，日常更新入口就在菜单栏下拉的「检查更新」：拉取远程安装脚本 → 比对版本 → 有新版则静默重装（继承你的配置）→ 模态对话框汇报结果。远程地址按 **Release 稳定通道 → main 开发通道** 顺序自动回退（可用 `TOKENPLAN_INSTALL_URL` 覆盖），发版流程见 [docs/releasing.md](docs/releasing.md)。

更多配置（刷新频率、告警阈值、解析器切换、插件目录）与故障排查见 [docs/troubleshooting.md](docs/troubleshooting.md)。

## 它是如何工作的

一句话：**官方百炼 CLI 取数 + SwiftBar 渲染 + 一个自生成的菜单栏插件**。

```
┌─────────────┐  每 10 分钟   ┌──────────────────────┐
│  SwiftBar   │ ──────────▶ │ tokenplan.10m.sh     │
│ (菜单栏宿主) │ ◀────────── │  wrapper（纯 bash）   │
└─────────────┘   协议文本    │   ├─ bl auth status  │
                              │   ├─ bl usage        │
                              │   │   token-plan     │
                              │   └─ 解析器(JXA/py3)  │
                              └──────────┬───────────┘
                                         │ OAuth（access token 1h，
                              ┌──────────▼───────────┐
                              │ 百炼 CLI (bl) 官方    │
                              │ refresh token 自动续期│
                              └──────────────────────┘
```

- **为什么用官方百炼 CLI**：官方维护、结构化 `--output json`、内置标准 OAuth2 refresh token 自动续期（无需反复登录），避免爬控制台网页的脆弱方案 → [docs/design.md](docs/design.md)
- **为什么用 SwiftBar**：脚本即插件、零编译、成熟稳定；对比原生 Swift App / "灵动岛"形态的实现成本低一个数量级 → [docs/design.md](docs/design.md)
- **为什么默认组合零依赖**：考虑到你的 node / python 环境可能各有用途甚至略混乱，默认路线（官方二进制 bl + macOS 自带 osascript JXA）**不安装、不修改**任何语言运行时；缺组件时自动降级而非代装 → [docs/design.md](docs/design.md)

## 测试

本项目经过系统化测试，包括**多次完整真机从 0 演练**（卸载全部组件与登录态后全新安装）、6 种状态 × 2 种解析器的一致性矩阵、expect 驱动的交互菜单测试，以及过程中发现并修复的 5 个真实缺陷（含 SwiftBar 插件加载规则、JXA stdout、中文 locale 变量名等隐蔽问题）。

详见 [docs/testing.md](docs/testing.md)。仓库内还自带演示工具 `demo/run-demo.sh`，可用 mock 数据复现全部状态栏效果并自动截屏，见 [docs/testing.md#演示工具](docs/testing.md#演示工具)。

## 安全与隐私

- 登录凭据（OAuth token）由**官方百炼 CLI** 存储在 `~/.bailian/`，本项目脚本不读取、不复制、不上传
- 安装脚本只做三件事：装组件（可选路线均需你确认）、在 `~/SwiftBar/` 生成插件、注册 SwiftBar 插件目录
- 不使用 sudo；不修改你的 shell 配置；不安装 node / python
- 菜单 bar 数据仅来自本机对官方 CLI 的调用

## 目录结构

```
tokenplan-menubar/
├── install.sh            # 一键安装 / 体检 / 卸载（单文件，bash 3.2 兼容）
├── docs/
│   ├── design.md         # 设计思路与方案取舍
│   ├── testing.md        # 测试报告与演示工具说明
│   ├── troubleshooting.md# 配置与故障排查
│   └── screenshots/      # 各场景状态栏效果图
└── demo/
    ├── run-demo.sh       # 场景演示驱动（mock 数据 + 自动截屏）
    ├── mock/bl           # mock 版百炼 CLI
    └── scenarios/        # 各场景预置 JSON
```

## License

[MIT](LICENSE)

## 致谢

- [SwiftBar](https://github.com/swiftbar/SwiftBar) — macOS 菜单栏插件宿主
- [阿里云百炼 CLI](https://bailian.aliyun.com/cli/install.md) — 官方数据与鉴权能力
