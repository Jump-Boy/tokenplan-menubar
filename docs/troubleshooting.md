# 配置与故障排查

## 1. 菜单栏状态速查

| 显示 | 含义 | 处置 |
| --- | --- | --- |
| `TP n%` 绿（<60） | 正常 | 无 |
| `TP n%` 橙（60–85） | 偏多 | 关注 |
| `TP n%` 红（≥85） | 临近耗尽，已弹系统通知（每周期一次） | 考虑购用量包；TokenPlan 耗尽会**阻断**调用 |
| `TP !` 橙 | 未登录 | 终端执行 `bl auth login --oauth` |
| `TP ?` 红 | 已登录但配额输出无法解析 | 点下拉里「刷新」；持续出现请提 issue 并附日志 |
| `TP x` 灰 | bl 无输出（网络/超时/CLI 缺失） | 一般下轮自愈；检查网络或 `--doctor` |
| `TP -` 灰 | 账号无 TokenPlan 配额数据 | 确认订阅是否在该阿里云账号下 |

## 2. 菜单栏看不到图标

- **被 Ice 等菜单栏管理工具收纳**：本项目状态项可能被放进 Ice 的隐藏/常显分区，展开 Ice 才能看到；截图演示同理
- **SwiftBar 未运行**：`open -a SwiftBar`
- **插件目录未注册**：`bash install.sh --doctor` 查看；或 SwiftBar 首启时手动选择 `~/SwiftBar`
- **插件被禁用**：SwiftBar 菜单中检查插件启用状态

## 3. 登录与凭据

- **是否需要反复登录？** 不需要。官方 bl 使用 OAuth2 refresh token：access token 约 1 小时寿命，到期前 30 秒自动续期并落盘 `~/.bailian/`。只有 refresh 会话失效（长期不用/被吊销）才需重新 `bl auth login --oauth`
- **`auth status` 说已登录但查询失败？** 安装脚本与 `--doctor` 已内置"配额探针"识别这种半死登录态并引导重登；手动处理直接重跑 `bl auth login --oauth`
- **凭据在哪？** 全部由官方 bl 管理（`~/.bailian/oauth/` 存 token，`config.json` 仅元数据）。本项目脚本不读取密钥内容

## 4. 安装相关

| 问题 | 处置 |
| --- | --- |
| 菜单栏定时显示 `TP ?` 但终端手动正常 | 代理工具向 GUI 进程注入了 bl 不支持的协议代理（如 socks5），报 `UnsupportedProxyProtocol`；v1.3.0 起插件调用 bl 前清除代理变量。诊断看日志行 `usage_err=` 字段 |
| GitHub API 不可达（直装 SwiftBar 失败） | 设置 `SWIFTBAR_ZIP_URL=<zip 地址>` 后重跑；或先装 brew 走 brew 路线 |
| 没有 brew | 自动走 GitHub Releases 直装；两者都失败时脚本会给出官方下载页 |
| 没有 node / python | **不影响默认路线**（官方二进制 bl + 系统 JXA）；自定义选项里对应项会灰显原因 |
| `/usr/bin/python3` 弹 CLT 安装框 | 脚本已规避（先用 `xcode-select -p` 判断，不执行 stub）；若你自选 python3 解析路线需先装 CLT |
| 中文 locale 报 unbound variable | v1.0.0 已修复（全角括号变量名）；若仍遇到请确认用的是最新 install.sh |
| 想换插件目录 | 安装前设置 `TOKENPLAN_PLUGIN_DIR=/your/dir` |
| 想换告警阈值 | 安装前 `TOKENPLAN_THRESHOLD=70`；或安装后改 `~/SwiftBar/.tokenplan-env` 的 `ALERT_THRESHOLD` |
| 想换刷新频率 | 安装时 `TOKENPLAN_INTERVAL=5m bash install.sh`（数字 + s/m/h/d）；旧间隔的插件文件会被自动清理，不会残留双图标 |
| 想更新到新版本 | 菜单栏下拉「检查更新」，或 `bash install.sh --update`；解析器 / 阈值 / 间隔等既有选择自动继承，不会被默认值覆盖 |
| 想切换解析器 | 改 `~/SwiftBar/.tokenplan-env` 的 `PARSER=jxa|python3`（两版输出一致），或重装时在自定义菜单里选 |

## 5. 卸载

```bash
bash install.sh --uninstall   # 仅删插件文件组（wrapper/解析器/更新器/env）+ 清除 SwiftBar 目录注册
```

彻底清理（可选，手动）：

```bash
brew uninstall --cask swiftbar                 # 或删 /Applications/SwiftBar.app
rm -f ~/.local/bin/bl && rm -rf ~/.local/share/bailian-cli   # 二进制版 bl
npm uninstall -g bailian-cli                   # npm 版 bl
rm -rf ~/.bailian                              # 登录态（谨慎）
```

## 6. 通知与反馈

- **收不到系统通知横幅、设置里也找不到 SwiftBar / Script Editor？** 已知 macOS 怪癖：`osascript display notification` 的归属登记异常，部分机器上横幅被静默抑制且设置 UI 无对应开关。本项目因此采用分层反馈：菜单栏颜色（永远可见）→ 下拉「上次检查」状态行（永远可见）→ 更新检查结果用模态对话框（不依赖通知权限，4 秒自动关闭）→ 系统横幅仅作为低额度告警的尽力而为通道
- **低额度告警想要横幅？** 在通知设置正常的机器上默认即有；被抑制的机器上以菜单栏变红 + 每周期一次的状态为准

## 7. 日志与诊断

| 目标 | 位置 |
| --- | --- |
| 菜单内查看 | 下拉「查看日志」子菜单：内联**当日**日志最近 15 条；子项可在 Terminal 打开当日全量（`less +G`）或打开日志目录 |
| 统一日志目录 | `~/Library/Logs/tokenplan-menubar/`：按天分文件 `tokenplan-menubar-YYYYMMDD.log`；安装 / 更新 / 插件每轮查询合一；查询行含 bl **原始输出全文**（压平单行、密钥字段脱敏、4KB/字段保险丝）与触发来源 `src=swiftbar/manual` |
| 轮转与归档 | 单文件超 512KB 自动 gzip 归档为 `tokenplan-menubar-YYYYMMDD-HHMMSS.log.gz`，保留最近 14 个；旧版单文件日志首次运行时自动迁移为 `legacy-install-*.log.gz` |
| SwiftBar 插件加载诊断 | `~/Library/Application Support/SwiftBar/Diagnostics/latest-system-report.txt`（排查"菜单栏多了/少了图标"的第一现场） |
| 一键体检 | `bash install.sh --doctor` |
