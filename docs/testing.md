# 测试报告

测试贯穿整个开发过程，原则是：**每个声明过的行为都有对应验证**，缺陷修复必须带"复现 → 修复 → 回归"三段证据。以下为截至 v1.0.0 的测试记录。

## 1. 测试环境

| 项 | 值 |
| --- | --- |
| 机型/系统 | MacBook（arm64），macOS 15.7.3 |
| Shell | zsh（`zh_CN.UTF-8`）；安装脚本兼容 macOS 自带 bash 3.2 |
| 菜单栏宿主 | SwiftBar 2.1.1 (597)，状态项由 Ice 收纳管理 |
| 百炼 CLI | npm 版 2.18.1 → 2.22.0；官方二进制版 2.22.0（演练中验证） |
| 解析器 | osascript JXA（默认）与系统 python3 3.9.6（备选）双实现 |

## 2. 安装链路测试

| 用例 | 方法 | 结果 |
| --- | --- | --- |
| 默认全流程（`--yes`） | 非交互执行 | ✅ 组件跳过/安装、插件生成、SwiftBar 注册启动、验证输出 |
| 幂等重复安装 | 连续多次执行 | ✅ 已装组件全部"跳过"，插件文件覆盖更新 |
| 卸载 → 重装循环 | `--uninstall` 后 `--yes` | ✅ 文件清空后完整恢复 |
| `--doctor` 体检 | 裸机 / 半装 / 全装三种状态 | ✅ 各组件状态与登录态探针报告正确 |
| 交互菜单：选 1（默认） | expect 同步驱动 pty | ✅ 不进入自定义分支，直接默认组合 |
| 交互菜单：选 2 → 子选择 | expect 输入 `2/2/2` | ✅ 子选择真实生效（`CLI=npm 解析器=python3`） |
| 非法输入 | 输入 `9`、空行、EOF | ✅ 三次重试后回默认；EOF/非 TTY 直接默认 |
| 中文 locale | `LC_ALL=zh_CN.UTF-8` 全流程 | ✅（修复全角括号变量名缺陷后） |
| `--update` 远程比对 | 远程版本 = / 新于 / 旧于本地三态 | ✅ 同版提示"已是最新"；新版就地重跑；本地更新时跳过 |
| 配置继承 | 现有 env 改为 `python3` + 阈值 70 后重装 | ✅ 继承生效且不被默认值覆盖；卸载后重装则回默认 |
| 间隔变更 | `TOKENPLAN_INTERVAL=5m` 重装 | ✅ 生成 `tokenplan.5m.sh` 并自动清理旧 `10m` 文件，无双图标 |
| 菜单栏「检查更新」 | 直接执行 updater 脚本 | ✅ 拉取远程、比对版本、通知结果并触发刷新 |
| 并发重复点击 | 活 pid 占锁后二次调用 | ✅ 第二次跳过并留痕（日志 + 状态行） |
| 更新通道回退 | Release 资产尚不存在时执行 `--update` / updater | ✅ Release 404 秒回退 main，日志记录命中通道；本地版本新于远程时安全跳过 |
| 网络挂死兜底 | raw.githubusercontent 间歇不可达期间实测 | ✅ `--connect-timeout 10 --max-time 30 --retry 1` 将单通道最坏耗时限制在 ~60s；陈旧锁（死 pid）接管与活锁跳过均留痕且释放锁 |
| 反馈通道实测 | 横幅三路由（直发/Finder/System Events）与模态对话框对比 | ✅ 该测试机横幅全抑制、模态可见 → 定稿分层反馈设计 |

## 3. 解析器一致性矩阵

用 mock 数据对 JXA 与 python3 两版解析器逐状态对比（只捕获 stdout，与 SwiftBar 读取方式一致）：

| 场景 | 输入 | 两版输出首行 | 一致 |
| --- | --- | --- | --- |
| bl 无输出 | auth/usage 均空 | `TP x \| color=gray` | ✅ |
| 未登录 | `authenticated:false` | `TP ! \| color=orange` | ✅ |
| 配额输出损坏 | usage=`not-json` | `TP ? \| color=red` | ✅ |
| 无配额数据 | `hasQuotaData:false` | `TP - \| color=gray` | ✅ |
| 正常（40.5% 舍入边界） | `per1MonthPercentage:0.405` | `TP 41% \| color=green` | ✅ |
| 高用量（91%） | `0.91` | `TP 91% \| color=red` + `@@ALERT@@` 指令 | ✅ |

舍入规则专门对齐过：python 的 `%.0f` 是银行家舍入（40.5→40），JS `toFixed` 是四舍五入（40.5→41），已在 python 版实现 half-up 对齐，保证两版显示逐字符一致。

## 4. 告警链路测试

| 用例 | 方法 | 结果 |
| --- | --- | --- |
| 触发 | 阈值临时调至 30（实际用量 41%） | ✅ 弹系统通知，状态文件写入 tag |
| 去重 | 连续两次运行 | ✅ 第二次静默 |
| 重新武装 | 恢复阈值 85 并清除状态 | ✅ 状态文件不残留误抑制 |
| 指令隔离 | 检查 `@@ALERT@@` 行不进入菜单栏文本 | ✅ wrapper 过滤后仅副作用 |

## 5. 真机从 0 演练（×2）

方法：卸载插件 → 卸载 bl（npm / 二进制两种布局分别验证）→ 退出并 `brew uninstall --cask swiftbar` → 移走 `~/.bailian` 登录态 → `--doctor` 确认裸机 → 全新执行 `install.sh` → 浏览器 OAuth → 验证。

| 轮次 | 执行者 | 覆盖路径 | 结果 |
| --- | --- | --- | --- |
| 第一次 | 代理 expect 驱动 + 人工浏览器授权 | 二进制 bl + brew SwiftBar + OAuth | ✅ 全程通过；暴露"刷新时序"缺陷（见 §6#5） |
| 第二次 | 本人终端交互 | 同上 + 真实菜单交互体验 | ✅ 通过；确认修复后的探针与自动刷新生效 |

演练同时验证了：裸机检测输出、官方二进制安装脚本落点（`~/.local/bin/bl` + `~/.local/share/bailian-cli`）、brew cask 安装与 purge、SwiftBar 首启目录注册不弹框。

## 6. 发现并修复的真实缺陷

| # | 现象 | 根因 | 修复 | 回归验证 |
| --- | --- | --- | --- | --- |
| 1 | 菜单栏空白（JXA 路线） | JXA `console.log` 输出到 **stderr**，SwiftBar 只读 stdout | 解析器改用 `NSFileHandle` 直写 stdout；验证步骤分离 stdout/stderr 防再被掩盖 | 矩阵全绿 |
| 2 | 菜单栏多出 `TP x` 与 `?` 两项 | SwiftBar 把插件目录**任何可执行文件**当插件加载（并自动 chmod +x） | 解析器改隐藏文件 `.tokenplan-parser.*`；安装时清理旧残留 | SwiftBar 诊断报告 `Loaded Plugins: 1` |
| 3 | zsh 下 `install.sh` 报 `VERSION: unbound variable` | UTF-8 locale 下 bash 把全角括号并入变量名（`$VERSION（`） | 6 处改 `${VAR}`；全脚本扫描同类隐患 | `LC_ALL=zh_CN.UTF-8` 全流程 |
| 4 | 菜单选 1 却进入自定义分支 | `read_choice` 提示语走 stdout，被 `$(...)` 捕获污染答案 | 提示语与错误提示改 stderr | expect 双路径验证 |
| 5 | 登录成功后菜单栏仍显示旧红色 | SwiftBar 刷新发生在 OAuth 之前，验证不经过 SwiftBar | 验证后补一次 `swiftbar://refreshallplugins` | 第二次演练登录后立即变绿 |
| 6（增强） | 残留/半死登录态被误判"已登录" | `bl auth status` 不校验会话可用性 | 登录后状态增加只读配额探针，失败即引导重登 | 演练中复现并验证 |
| 7（增强） | `TP ?/!/x` 被报成"插件工作正常" | 验证只判断首行前缀 `TP ` | 状态分级：异常态给告警与处置指引 | 裸机 doctor 输出 |

## 7. 演示工具

`demo/run-demo.sh` 用 **mock 版百炼 CLI**（`demo/mock/bl`，按子命令返回 `demo/scenarios/` 预置 JSON）逐场景刷新 SwiftBar 并截屏，产出 `docs/screenshots/` 全部效果图。三种模式：

| 模式 | 条件 | 行为 |
| --- | --- | --- |
| `auto` | 终端 App 有辅助功能权限 | System Events 合成点击展开菜单、截屏、Esc 收起 |
| `assist` | 无权限 + 交互终端（默认） | 每场景提示人工点开菜单 → 回车截屏 → Esc → 回车 |
| `titles` | 非交互环境自动退化 | 只截状态栏条带 |

安全设计：演示 env 带 `tokenplan-demo-env` 标记，**仅备份非演示 env**（曾发生残留 mock env 被误当真实备份的事故，已修）；结束自动恢复真实 env 并清除告警状态。

## 8. 已知限制

- 下拉菜单自动截屏需要辅助功能权限；无权限时用 `assist` 模式人工配合
- 低额度通知横幅受 macOS 专注模式/通知设置抑制；触发本身有状态文件留痕可验证
- SwiftBar GitHub Releases 直装路径依赖 GitHub API（不可达时可用 `SWIFTBAR_ZIP_URL` 指定），该路径在演练机器（有 brew）未强制触发
- 状态项若被 Ice 等菜单栏管理工具收纳，截屏需在其可见分区内进行
