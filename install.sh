#!/bin/bash
# ============================================================================
# TokenPlan Menubar - 一键安装脚本
#
# 在 macOS 菜单栏显示阿里云百炼 TokenPlan 额度用量（基于 SwiftBar + 百炼 CLI）。
#
# 用法:
#   bash install.sh              # 交互式安装（回车 = 全部默认）
#   bash install.sh --yes        # 非交互，全部默认（二进制 bl + JXA + brew/SwiftBar）
#   bash install.sh --doctor     # 环境体检，不安装任何东西
#   bash install.sh --uninstall  # 移除插件文件（不动 SwiftBar / bl / node 等已装软件）
#   bash install.sh --help
#
# 环境变量:
#   TOKENPLAN_PLUGIN_DIR   插件目录，默认 ~/SwiftBar
#   TOKENPLAN_THRESHOLD    低额度告警阈值（已用百分比），默认 85
#   SWIFTBAR_ZIP_URL       手动指定 SwiftBar 下载地址（GitHub API 不可达时用）
#
# 设计原则:
#   - 幂等：重复执行安全，已安装的组件自动跳过
#   - 不污染用户环境：缺 node/python 时绝不代为安装，自动回退到零依赖方案
#     （官方二进制 bl + macOS 自带 osascript JXA 解析）
#   - 每步失败都有降级路径和明确提示
# ============================================================================

# 若被 sh 调用，重新用 bash 执行（兼容 macOS 自带 bash 3.2，勿用 bash4 特性）
if [ -z "${BASH_VERSION:-}" ]; then
  exec /bin/bash "$0" "$@"
fi

set -u

VERSION="1.0.0"
PLUGIN_DIR="${TOKENPLAN_PLUGIN_DIR:-$HOME/SwiftBar}"
ALERT_THRESHOLD="${TOKENPLAN_THRESHOLD:-85}"
LOG_FILE="$HOME/Library/Logs/tokenplan-menubar-install.log"
BAILIAN_INSTALL_URL="https://bailian.aliyun.com/cli/install.sh"
SWIFTBAR_API_URL="https://api.github.com/repos/swiftbar/SwiftBar/releases/latest"
SWIFTBAR_PAGE_URL="https://github.com/swiftbar/SwiftBar/releases/latest"
CONSOLE_URL="https://bailian.console.aliyun.com/"
PLUGIN_NAME="tokenplan.10m.sh"

ASSUME_YES=0
MODE="install"

# ---------- 输出与日志 ----------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'
  C_CYN=$'\033[36m'; C_BLD=$'\033[1m'; C_OFF=$'\033[0m'
else
  C_RED=""; C_GRN=""; C_YEL=""; C_CYN=""; C_BLD=""; C_OFF=""
fi

_ts() { date '+%Y-%m-%d %H:%M:%S'; }
log()  { printf '[%s] %s\n' "$(_ts)" "$*" >> "$LOG_FILE" 2>/dev/null || true; }
say()  { printf '%s\n' "$*"; log "$*"; }
step() { printf '\n%s==>%s %s\n' "$C_CYN$C_BLD" "$C_OFF" "$*"; log "STEP: $*"; }
ok()   { printf '  %s[OK]%s %s\n' "$C_GRN" "$C_OFF" "$*"; log "OK: $*"; }
warn() { printf '  %s[!!]%s %s\n' "$C_YEL" "$C_OFF" "$*"; log "WARN: $*"; }
err()  { printf '  %s[XX]%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; log "ERROR: $*"; }
die()  { err "$*"; printf '\n安装中止。日志: %s\n' "$LOG_FILE"; exit 1; }

TMP_WORK=""
cleanup() { [ -n "$TMP_WORK" ] && [ -d "$TMP_WORK" ] && rm -rf "$TMP_WORK"; }
trap cleanup EXIT

usage() {
  sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

# ---------- 参数解析 ----------
while [ $# -gt 0 ]; do
  case "$1" in
    --yes|-y)      ASSUME_YES=1 ;;
    --doctor)      MODE="doctor" ;;
    --uninstall)   MODE="uninstall" ;;
    --help|-h)     usage ;;
    *) echo "未知参数: $1（--help 查看用法）"; exit 1 ;;
  esac
  shift
done

# ---------- 环境检测 ----------
HAS_BREW=0;  BREW_PATH=""
HAS_NODE=0;  NODE_PATH=""; NODE_DIR=""; NODE_VER_OK=0
HAS_BL=0;    BL_PATH=""; BL_NODE_DIR=""; BL_VERSION=""
HAS_SWIFTBAR=0; SWIFTBAR_APP=""
HAS_PY3=0;   PY3_PATH="/usr/bin/python3"
HAS_CLT=0
MACOS_MAJOR=0; ARCH=""

detect_os() {
  [ "$(uname -s)" = "Darwin" ] || die "本脚本仅支持 macOS。"
  local ver; ver="$(sw_vers -productVersion 2>/dev/null || echo 0)"
  MACOS_MAJOR="${ver%%.*}"
  ARCH="$(uname -m)"
  if [ "$MACOS_MAJOR" -lt 11 ] 2>/dev/null; then
    die "SwiftBar 2.x 需要 macOS 11+，当前系统版本 $ver 不受支持。"
  fi
}

detect_brew() {
  local p
  for p in "$(command -v brew 2>/dev/null)" /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -n "$p" ] && [ -x "$p" ]; then HAS_BREW=1; BREW_PATH="$p"; return; fi
  done
}

node_version_ok() { # $1=node路径; 要求 >= 18.17
  local v major minor
  v="$("$1" -v 2>/dev/null)" || return 1
  v="${v#v}"; major="${v%%.*}"; minor="$(printf '%s' "$v" | cut -d. -f2)"
  [ "$major" -gt 18 ] && return 0
  [ "$major" -eq 18 ] && [ "$minor" -ge 17 ] && return 0
  return 1
}

detect_node() {
  local p
  for p in "$(command -v node 2>/dev/null)" /usr/local/bin/node /opt/homebrew/bin/node; do
    if [ -n "$p" ] && [ -x "$p" ]; then
      HAS_NODE=1; NODE_PATH="$p"; NODE_DIR="$(dirname "$p")"
      node_version_ok "$p" && NODE_VER_OK=1
      return
    fi
  done
}

bl_runtime_path() { # bl 运行所需 PATH：bl 目录 + node 目录(若需) + 常见位置兜底
  printf '%s:%s:/usr/local/bin:/opt/homebrew/bin:%s/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin' \
    "$(dirname "$BL_PATH")" "$BL_NODE_DIR" "$HOME"
}

bl_run() { PATH="$(bl_runtime_path)" "$BL_PATH" "$@"; }

bl_works() { # $1=bl路径 $2=额外PATH目录(可空)
  local path_prefix=""
  [ -n "${2:-}" ] && path_prefix="$2:"
  PATH="${path_prefix}/usr/local/bin:/opt/homebrew/bin:$HOME/.local/bin:/usr/bin:/bin" \
    "$1" --version >/dev/null 2>&1
}

detect_bl() {
  local p
  for p in "$(command -v bl 2>/dev/null)" \
           "$HOME/.local/bin/bl" /usr/local/bin/bl /opt/homebrew/bin/bl \
           "$HOME/.npm-global/bin/bl" "$HOME/.bailian/bin/bl"; do
    [ -n "$p" ] && [ -x "$p" ] || continue
    if bl_works "$p" ""; then
      HAS_BL=1; BL_PATH="$p"; BL_NODE_DIR=""
      BL_VERSION="$(PATH="/usr/local/bin:/opt/homebrew/bin:$HOME/.local/bin:/usr/bin:/bin" "$p" --version 2>/dev/null | head -1)"
      return
    fi
    # npm 安装的 bl 是 node 脚本，可能因 PATH 缺 node 而失败：找一个能救活它的 node 目录
    local nd
    for nd in "$NODE_DIR" /usr/local/bin /opt/homebrew/bin; do
      [ -n "$nd" ] && [ -d "$nd" ] || continue
      if bl_works "$p" "$nd"; then
        HAS_BL=1; BL_PATH="$p"; BL_NODE_DIR="$nd"
        BL_VERSION="$(PATH="$nd:/usr/bin:/bin" "$p" --version 2>/dev/null | head -1)"
        return
      fi
    done
    # 找到了 bl 但跑不起来（比如 npm 装的但 node 被删了）——记录后走二进制重装修复
    warn "检测到 $p 但无法运行（可能缺少 node），将用官方二进制方式修复安装。"
    BL_PATH=""
    return
  done
}

detect_swiftbar() {
  local p
  for p in /Applications/SwiftBar.app "$HOME/Applications/SwiftBar.app"; do
    if [ -d "$p" ]; then HAS_SWIFTBAR=1; SWIFTBAR_APP="$p"; return; fi
  done
}

detect_python3() {
  # /usr/bin/python3 在未装 Command Line Tools 的裸系统上是触发 GUI 安装的 stub，
  # 因此先用 xcode-select -p 判断 CLT，绝不直接执行 stub（避免弹窗打扰用户）。
  if xcode-select -p >/dev/null 2>&1; then
    HAS_CLT=1
    if [ -x /usr/bin/python3 ] && \
       /usr/bin/python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 6) else 1)' >/dev/null 2>&1; then
      HAS_PY3=1
    fi
  fi
}

detect_jxa() {
  # osascript 是 macOS 系统组件，理论上必在；仍验证 JXA 可用性
  /usr/bin/osascript -l JavaScript -e 'JSON.stringify({ok:1})' >/dev/null 2>&1
}

detect_all() {
  detect_os; detect_brew; detect_node; detect_bl; detect_swiftbar; detect_python3
}

report_env() {
  say "环境检测结果:"
  printf '  macOS          : %s (%s)\n' "$(sw_vers -productVersion)" "$ARCH"
  printf '  Homebrew       : %s\n' "$([ $HAS_BREW -eq 1 ] && echo "$BREW_PATH" || echo '未安装（可选，不影响默认方案）')"
  printf '  Node.js        : %s\n' "$([ $HAS_NODE -eq 1 ] && echo "$NODE_PATH ($($NODE_PATH -v 2>/dev/null))$([ $NODE_VER_OK -eq 1 ] || echo ' [<18.17，npm 方式不可用]')" || echo '未安装（可选，不影响默认方案）')"
  printf '  百炼 CLI (bl)  : %s\n' "$([ $HAS_BL -eq 1 ] && echo "$BL_PATH ($BL_VERSION)" || echo '未安装')"
  printf '  SwiftBar       : %s\n' "$([ $HAS_SWIFTBAR -eq 1 ] && echo "$SWIFTBAR_APP" || echo '未安装')"
  printf '  CLT + python3  : %s\n' "$([ $HAS_PY3 -eq 1 ] && echo "$PY3_PATH ($($PY3_PATH --version 2>&1))" || echo '不可用（可选，默认用系统 JXA 解析）')"
  printf '  osascript JXA  : %s\n' "$(detect_jxa && echo '可用（默认解析器）' || echo '不可用！')"
}

# ---------- 交互选择 ----------
# read_choice <默认值> <提示> <合法值列表...>；非 TTY 或 EOF 时返回默认值
read_choice() {
  local default="$1"; shift
  local prompt="$1"; shift
  local valid="$*"
  local ans i try
  if [ ! -t 0 ] || [ "$ASSUME_YES" -eq 1 ]; then
    printf '%s' "$default"
    return
  fi
  for try in 1 2 3; do
    # 提示语必须走 stderr：调用方用 $(...) 捕获 stdout 取答案，
    # 提示语若混入 stdout 会污染捕获值（曾导致选 1 却进入自定义分支）
    printf '%s' "$prompt" >&2
    IFS= read -r ans || { printf '%s' "$default"; return; }
    ans="$(printf '%s' "$ans" | tr -d '[:space:]')"
    [ -z "$ans" ] && { printf '%s' "$default"; return; }
    for i in $valid; do
      [ "$ans" = "$i" ] && { printf '%s' "$ans"; return; }
    done
    printf '  %s输入无效，请输入: %s%s\n' "$C_YEL" "$valid" "$C_OFF" >&2
  done
  printf '%s' "$default"
}

choose_options() {
  # 输出三个变量到全局: OPT_CLI(binary|npm) OPT_PARSER(jxa|python3) OPT_SWIFTBAR(brew|github|skip)
  OPT_CLI="binary"; OPT_PARSER="jxa"
  if [ $HAS_SWIFTBAR -eq 1 ]; then
    OPT_SWIFTBAR="skip"
  elif [ $HAS_BREW -eq 1 ]; then
    OPT_SWIFTBAR="brew"
  else
    OPT_SWIFTBAR="github"
  fi

  local main
  printf '\n%s安装方式%s\n' "$C_BLD" "$C_OFF"
  echo "  1: 默认（官方二进制 bl + osascript/JXA 解析 + $([ $HAS_SWIFTBAR -eq 1 ] && echo '跳过 SwiftBar(已安装)' || ([ $HAS_BREW -eq 1 ] && echo 'Homebrew 安装 SwiftBar' || echo 'GitHub 直装 SwiftBar'))）"
  echo "  2: 自定义"
  main="$(read_choice 1 '请选择 [1]: ' 1 2)"

  [ "$main" = "1" ] && return

  printf '\n%s自定义选项%s（直接回车 = 该项默认）\n' "$C_BLD" "$C_OFF"

  echo "① 百炼 CLI 安装方式:"
  echo "   1: 官方二进制（默认，自包含、不依赖 node）"
  if [ $HAS_NODE -eq 1 ] && [ $NODE_VER_OK -eq 1 ]; then
    echo "   2: npm 安装（检测到 node $($NODE_PATH -v 2>/dev/null)）"
    OPT_CLI="$([ "$(read_choice 1 '   请选择 [1]: ' 1 2)" = "2" ] && echo npm || echo binary)"
  else
    echo "   2: npm 安装（不可用：未检测到 node >= 18.17，本脚本不会替你安装 node）"
    OPT_CLI="$(read_choice 1 '   请选择 [1]: ' 1)"
    OPT_CLI="binary"
  fi

  echo "② JSON 解析方式:"
  echo "   1: osascript -l JavaScript / JXA（默认，macOS 自带、零依赖）"
  if [ $HAS_PY3 -eq 1 ]; then
    echo "   2: 系统 python3（检测到 $PY3_PATH $($PY3_PATH --version 2>&1)）"
    OPT_PARSER="$([ "$(read_choice 1 '   请选择 [1]: ' 1 2)" = "2" ] && echo python3 || echo jxa)"
  else
    echo "   2: 系统 python3（不可用：未检测到可用的系统 python3/CLT，本脚本不会替你安装）"
    OPT_PARSER="$(read_choice 1 '   请选择 [1]: ' 1)"
    OPT_PARSER="jxa"
  fi

  if [ $HAS_SWIFTBAR -eq 1 ]; then
    echo "③ SwiftBar: 已安装（${SWIFTBAR_APP}），跳过。"
    OPT_SWIFTBAR="skip"
  else
    echo "③ SwiftBar 安装方式:"
    if [ $HAS_BREW -eq 1 ]; then
      echo "   1: Homebrew（默认）"
    else
      echo "   1: Homebrew（不可用：未检测到 brew，将自动改用 GitHub 直装）"
    fi
    echo "   2: GitHub Releases 直接下载（无需 brew）"
    local c; c="$(read_choice 1 '   请选择 [1]: ' 1 2)"
    if [ "$c" = "2" ]; then
      OPT_SWIFTBAR="github"
    elif [ $HAS_BREW -eq 1 ]; then
      OPT_SWIFTBAR="brew"
    else
      OPT_SWIFTBAR="github"
    fi
  fi
}

# ---------- 安装: 百炼 CLI ----------
find_bl_after_install() {
  local p
  for p in "$HOME/.local/bin/bl" /usr/local/bin/bl /opt/homebrew/bin/bl \
           "$(command -v bl 2>/dev/null)"; do
    [ -n "$p" ] && [ -x "$p" ] || continue
    if bl_works "$p" ""; then BL_PATH="$p"; BL_NODE_DIR=""; HAS_BL=1; return 0; fi
    if [ $HAS_NODE -eq 1 ] && bl_works "$p" "$NODE_DIR"; then
      BL_PATH="$p"; BL_NODE_DIR="$NODE_DIR"; HAS_BL=1; return 0
    fi
  done
  return 1
}

install_bl_binary() {
  step "安装百炼 CLI（官方二进制，无需 node）"
  say "  执行官方安装脚本: $BAILIAN_INSTALL_URL"
  if curl -fsSL "$BAILIAN_INSTALL_URL" | bash >>"$LOG_FILE" 2>&1; then
    ok "官方安装脚本执行完成"
  else
    err "官方安装脚本失败，详见日志: $LOG_FILE"
    return 1
  fi
  if find_bl_after_install; then
    BL_VERSION="$(bl_run --version 2>/dev/null | head -1)"
    ok "bl 就绪: $BL_PATH ($BL_VERSION)"
    return 0
  fi
  err "安装脚本执行完但未找到可运行的 bl（已检查 ~/.local/bin、/usr/local/bin 等）"
  return 1
}

install_bl_npm() {
  step "安装百炼 CLI（npm 全局安装）"
  local prefix
  prefix="$("$NODE_DIR/npm" config get prefix 2>/dev/null)"
  if [ -z "$prefix" ] || [ ! -w "$prefix" ]; then
    warn "npm 全局目录不可写（prefix=${prefix}），不使用 sudo，回退到官方二进制方式。"
    return 1
  fi
  if PATH="$NODE_DIR:$PATH" "$NODE_DIR/npm" install -g bailian-cli >>"$LOG_FILE" 2>&1; then
    ok "npm install -g bailian-cli 完成"
  else
    warn "npm 安装失败（详见 ${LOG_FILE}），回退到官方二进制方式。"
    return 1
  fi
  find_bl_after_install && { ok "bl 就绪: $BL_PATH"; return 0; }
  warn "npm 安装后未找到可运行的 bl，回退到官方二进制方式。"
  return 1
}

install_bl() {
  if [ $HAS_BL -eq 1 ]; then
    step "百炼 CLI"
    ok "已安装，跳过: $BL_PATH ($BL_VERSION)"
    return 0
  fi
  if [ "$OPT_CLI" = "npm" ]; then
    install_bl_npm && return 0
    say "  → 降级为官方二进制安装"
  fi
  install_bl_binary && return 0
  die "百炼 CLI 安装失败。可手动执行: curl -fsSL $BAILIAN_INSTALL_URL | bash"
}

# ---------- 安装: SwiftBar ----------
install_swiftbar_brew() {
  step "安装 SwiftBar（Homebrew）"
  if "$BREW_PATH" install --cask swiftbar >>"$LOG_FILE" 2>&1; then
    detect_swiftbar
    [ $HAS_SWIFTBAR -eq 1 ] && { ok "SwiftBar 已安装: $SWIFTBAR_APP"; return 0; }
  fi
  warn "brew 安装 SwiftBar 失败（详见 ${LOG_FILE}），降级为 GitHub Releases 直装。"
  return 1
}

github_asset_url() { # $1=后缀(zip|dmg)
  local api ext="$1"
  if [ -n "${SWIFTBAR_ZIP_URL:-}" ] && [ "$ext" = "zip" ]; then
    printf '%s' "$SWIFTBAR_ZIP_URL"; return 0
  fi
  api="$(curl -fsSL --retry 2 --connect-timeout 10 "$SWIFTBAR_API_URL" 2>/dev/null)" || return 1
  printf '%s' "$api" \
    | grep -o '"browser_download_url": *"[^"]*"' \
    | sed 's/.*: *"//; s/"$//' \
    | grep -i "\\.${ext}\$" | head -1
}

place_app() { # $1=源app路径
  local target="/Applications"
  [ -w /Applications ] || { target="$HOME/Applications"; mkdir -p "$target"; }
  if [ -d "$target/SwiftBar.app" ]; then rm -rf "$target/SwiftBar.app"; fi
  ditto "$1" "$target/SwiftBar.app" || return 1
  # 去掉下载隔离属性，避免首次启动被 Gatekeeper 拦截（来源为官方 GitHub Release / brew）
  xattr -dr com.apple.quarantine "$target/SwiftBar.app" 2>/dev/null || true
  SWIFTBAR_APP="$target/SwiftBar.app"; HAS_SWIFTBAR=1
  return 0
}

install_swiftbar_github() {
  step "安装 SwiftBar（GitHub Releases 直装）"
  TMP_WORK="$(mktemp -d)"
  local url
  url="$(github_asset_url zip)"
  if [ -n "$url" ]; then
    say "  下载: $url"
    if curl -fsSL --retry 2 -o "$TMP_WORK/SwiftBar.zip" "$url"; then
      ditto -xk "$TMP_WORK/SwiftBar.zip" "$TMP_WORK/unzipped" 2>/dev/null
      local app; app="$(find "$TMP_WORK/unzipped" -maxdepth 3 -name 'SwiftBar.app' -print 2>/dev/null | head -1)"
      if [ -n "$app" ] && place_app "$app"; then ok "SwiftBar 已安装: $SWIFTBAR_APP"; return 0; fi
    fi
    warn "zip 包下载或解压失败。"
  else
    warn "未能从 GitHub API 获取 zip 下载地址（网络受限？可设置 SWIFTBAR_ZIP_URL 环境变量指定）。"
  fi
  url="$(github_asset_url dmg)"
  if [ -n "$url" ]; then
    say "  尝试 dmg: $url"
    if curl -fsSL --retry 2 -o "$TMP_WORK/SwiftBar.dmg" "$url"; then
      local mnt="$TMP_WORK/mnt"; mkdir -p "$mnt"
      if hdiutil attach -nobrowse -quiet "$TMP_WORK/SwiftBar.dmg" -mountpoint "$mnt" >/dev/null 2>&1; then
        local app; app="$(find "$mnt" -maxdepth 2 -name 'SwiftBar.app' -print 2>/dev/null | head -1)"
        local rc=1
        [ -n "$app" ] && place_app "$app" && rc=0
        hdiutil detach -quiet "$mnt" >/dev/null 2>&1 || true
        [ $rc -eq 0 ] && { ok "SwiftBar 已安装: $SWIFTBAR_APP"; return 0; }
      fi
    fi
  fi
  err "GitHub 直装失败。可手动到 $SWIFTBAR_PAGE_URL 下载后拖入 /Applications，再重跑本脚本。"
  return 1
}

install_swiftbar() {
  if [ $HAS_SWIFTBAR -eq 1 ]; then
    step "SwiftBar"
    ok "已安装，跳过: $SWIFTBAR_APP"
    return 0
  fi
  if [ "$OPT_SWIFTBAR" = "brew" ]; then
    install_swiftbar_brew && return 0
    say "  → 降级为 GitHub Releases 直装"
  fi
  install_swiftbar_github && return 0
  if [ "$OPT_SWIFTBAR" = "github" ] && [ $HAS_BREW -eq 1 ]; then
    say "  → 最后尝试 Homebrew 方式"
    install_swiftbar_brew && return 0
  fi
  die "SwiftBar 安装失败（brew 与 GitHub 两条路径均未成功）。"
}

# ---------- 生成插件文件 ----------
write_env_file() {
  cat > "$PLUGIN_DIR/.tokenplan-env" <<EOF
# 由 install.sh v$VERSION 于 $(_ts) 生成；插件运行时 source 本文件
BL='$BL_PATH'
BL_DIR='$(dirname "$BL_PATH")'
BL_NODE_DIR='$BL_NODE_DIR'
PARSER='$OPT_PARSER'
PYTHON3='$PY3_PATH'
ALERT_THRESHOLD='$ALERT_THRESHOLD'
EOF
  ok "环境配置: $PLUGIN_DIR/.tokenplan-env (解析器: $OPT_PARSER)"
}

write_wrapper() {
  cat > "$PLUGIN_DIR/$PLUGIN_NAME" <<'PLUGIN_EOF'
#!/bin/bash
# <xbar.title>TokenPlan 用量</xbar.title>
# <xbar.version>v1.0.0</xbar.version>
# <xbar.author>Jump-Boy</xbar.author>
# <xbar.author.github>Jump-Boy</xbar.author.github>
# <xbar.abouturl>https://github.com/Jump-Boy/tokenplan-menubar</xbar.abouturl>
# <xbar.desc>在菜单栏显示阿里云百炼 TokenPlan 的额度使用情况</xbar.desc>
# <xbar.dependencies>bash,osascript,bl(bailian-cli)</xbar.dependencies>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>
#
# 本文件由 install.sh 生成。所有本机相关路径都在同目录 .tokenplan-env 中，
# 本文件自身不含任何写死的用户环境路径。

DIR="$(cd "$(dirname "$0")" && pwd)"
ALERT_STATE="$DIR/.tokenplan-alert"

BL="bl"
BL_DIR=""
BL_NODE_DIR=""
PARSER="jxa"
PYTHON3="/usr/bin/python3"
ALERT_THRESHOLD=85
[ -f "$DIR/.tokenplan-env" ] && . "$DIR/.tokenplan-env"

# PATH 兜底覆盖常见安装位置，保证 bl（npm 版时还有 node）可被找到
export PATH="$BL_DIR:$BL_NODE_DIR:$HOME/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export NO_COLOR=1

AUTH_JSON="$("$BL" auth status --output json --timeout 45 2>/dev/null)"
USAGE_JSON="$("$BL" usage token-plan --output json --timeout 45 2>/dev/null)"

parse() {
  if [ "$PARSER" = "python3" ] && [ -x "$PYTHON3" ]; then
    "$PYTHON3" "$DIR/.tokenplan-parser.py" "$AUTH_JSON" "$USAGE_JSON" "$ALERT_THRESHOLD"
  else
    /usr/bin/osascript -l JavaScript "$DIR/.tokenplan-parser.js" "$AUTH_JSON" "$USAGE_JSON" "$ALERT_THRESHOLD"
  fi
}

# 解析器把告警意图输出为 @@ALERT@@<tag>@@<message> 指令行，由这里统一去重并弹系统通知
parse | while IFS= read -r line; do
  case "$line" in
    "@@ALERT@@"*)
      rest="${line#@@ALERT@@}"
      tag="${rest%%@@*}"
      msg="${rest#*@@}"
      if [ "$(cat "$ALERT_STATE" 2>/dev/null)" != "$tag" ]; then
        /usr/bin/osascript -e "display notification \"$msg\" with title \"TokenPlan 额度告警\" sound name \"Glass\"" >/dev/null 2>&1
        printf '%s' "$tag" > "$ALERT_STATE" 2>/dev/null
      fi
      ;;
    *) printf '%s\n' "$line" ;;
  esac
done
PLUGIN_EOF
  chmod +x "$PLUGIN_DIR/$PLUGIN_NAME"
  ok "插件入口: $PLUGIN_DIR/$PLUGIN_NAME"
}

write_parser_jxa() {
  # 必须用点前缀隐藏文件：SwiftBar 会把插件目录里任何可执行文件当插件加载
  # （诊断报告实测：_parser.py 曾被加载为独立菜单项并输出 "TP x"）
  cat > "$PLUGIN_DIR/.tokenplan-parser.js" <<'JXA_EOF'
// TokenPlan 菜单栏解析器（JXA 版）—— macOS 自带 osascript 运行，零依赖
// 用法: osascript -l JavaScript .tokenplan-parser.js <authJson> <usageJson> <alertThreshold>
// 只输出 SwiftBar 协议文本；告警以 @@ALERT@@ 指令行交给外层 shell 处理。
// 注意：JXA 的 console.log 走 stderr，而 SwiftBar 只读 stdout，
// 因此必须用 NSFileHandle 直写标准输出。
ObjC.import("Foundation");
var _stdout = $.NSFileHandle.fileHandleWithStandardOutput;
function emit(s) {
  _stdout.writeData($(s).dataUsingEncoding($.NSUTF8StringEncoding));
}
function run(argv) {
  var authRaw = argv[0] || "";
  var usageRaw = argv[1] || "";
  var threshold = parseFloat(argv[2]);
  if (!isFinite(threshold) || threshold <= 0) threshold = 85;

  var lines = [];
  function jload(s) { try { return JSON.parse(s); } catch (e) { return null; } }
  function pad(n) { return n < 10 ? "0" + n : "" + n; }
  function tail() {
    lines.push("---");
    lines.push("刷新 | refresh=true");
    lines.push("打开百炼控制台 | href=https://bailian.console.aliyun.com/");
  }
  function done() { emit(lines.join("\n") + "\n"); }

  var auth = jload(authRaw);
  if (!auth || typeof auth.authenticated === "undefined") {
    lines.push("TP x | color=gray");
    lines.push("---");
    lines.push("本次查询失败（网络/超时/CLI 缺失），稍后自动重试 | color=gray");
    if (!authRaw) lines.push("bl 无输出：请确认已安装且 .tokenplan-env 路径正确 | size=11 color=gray");
    tail(); done(); return;
  }
  if (!auth.authenticated) {
    lines.push("TP ! | color=orange");
    lines.push("---");
    lines.push("未登录百炼 CLI | color=orange");
    lines.push("请在终端执行: bl auth login --oauth | size=12");
    tail(); done(); return;
  }

  var data = jload(usageRaw);
  if (!data) {
    lines.push("TP ? | color=red");
    lines.push("---");
    lines.push("额度查询失败，输出无法解析 | color=red");
    tail(); done(); return;
  }
  if (data.hasQuotaData === false) {
    lines.push("TP - | color=gray");
    lines.push("---");
    lines.push("当前账号无 TokenPlan 配额数据 | color=gray");
    tail(); done(); return;
  }

  var pct = (typeof data.per1MonthPercentage === "number" ? data.per1MonthPercentage : 0) * 100;
  var color = pct < 60 ? "green" : (pct < threshold ? "orange" : "red");
  lines.push("TP " + pct.toFixed(0) + "% | color=" + color);
  lines.push("---");
  lines.push("TokenPlan 本月额度 | size=13");
  lines.push("已用: " + pct.toFixed(1) + "%   剩余: " + (100 - pct).toFixed(1) + "%");

  var filled = Math.round(pct / 10);
  if (filled < 0) filled = 0;
  if (filled > 10) filled = 10;
  var bar = "";
  for (var i = 0; i < 10; i++) bar += (i < filled ? "\u2588" : "\u2591");
  lines.push(bar + " | font=Menlo size=13 color=" + color);

  var resetMs = data.per1MonthResetTime;
  if (typeof resetMs === "number" && resetMs > 0) {
    var d = new Date(resetMs);
    var days = Math.floor((resetMs - Date.now()) / 86400000);
    lines.push("重置时间: " + d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate()) +
               " " + pad(d.getHours()) + ":" + pad(d.getMinutes()) + "（" + days + " 天后）");
    if (pct >= threshold) {
      lines.push("@@ALERT@@" + resetMs + "-" + threshold +
                 "@@TokenPlan 本月额度已用 " + pct.toFixed(0) + "%，重置前请注意用量");
    }
  }

  var now = new Date();
  lines.push("查询于: " + pad(now.getHours()) + ":" + pad(now.getMinutes()) + ":" + pad(now.getSeconds()));
  tail(); done();
}
JXA_EOF
  ok "JXA 解析器: $PLUGIN_DIR/.tokenplan-parser.js"
}

write_parser_py() {
  cat > "$PLUGIN_DIR/.tokenplan-parser.py" <<'PY_EOF'
#!/usr/bin/python3
# TokenPlan 菜单栏解析器（系统 python3 版，仅标准库）
# 用法: python3 .tokenplan-parser.py <authJson> <usageJson> <alertThreshold>
# 只输出 SwiftBar 协议文本；告警以 @@ALERT@@ 指令行交给外层 shell 处理。
import json, sys, math, datetime

auth_raw = sys.argv[1] if len(sys.argv) > 1 else ""
usage_raw = sys.argv[2] if len(sys.argv) > 2 else ""
try:
    threshold = float(sys.argv[3])
except Exception:
    threshold = 85.0

def r0(x):  # 与 JS toFixed(0) 一致的四舍五入（远离零），保证两种解析器显示相同
    return int(math.floor(abs(x) + 0.5)) * (1 if x >= 0 else -1)

def r1(x):
    return math.floor(abs(x) * 10 + 0.5) / 10 * (1 if x >= 0 else -1)

lines = []

def jload(s):
    try:
        return json.loads(s)
    except Exception:
        return None

def tail():
    lines.append("---")
    lines.append("刷新 | refresh=true")
    lines.append("打开百炼控制台 | href=https://bailian.console.aliyun.com/")

def done():
    print("\n".join(lines))
    sys.exit(0)

auth = jload(auth_raw)
if not auth or "authenticated" not in auth:
    lines.append("TP x | color=gray")
    lines.append("---")
    lines.append("本次查询失败（网络/超时/CLI 缺失），稍后自动重试 | color=gray")
    tail(); done()
if not auth.get("authenticated"):
    lines.append("TP ! | color=orange")
    lines.append("---")
    lines.append("未登录百炼 CLI | color=orange")
    lines.append("请在终端执行: bl auth login --oauth | size=12")
    tail(); done()

data = jload(usage_raw)
if not data:
    lines.append("TP ? | color=red")
    lines.append("---")
    lines.append("额度查询失败，输出无法解析 | color=red")
    tail(); done()
if data.get("hasQuotaData") is False:
    lines.append("TP - | color=gray")
    lines.append("---")
    lines.append("当前账号无 TokenPlan 配额数据 | color=gray")
    tail(); done()

pct = float(data.get("per1MonthPercentage") or 0) * 100
color = "green" if pct < 60 else ("orange" if pct < threshold else "red")
lines.append("TP %d%% | color=%s" % (r0(pct), color))
lines.append("---")
lines.append("TokenPlan 本月额度 | size=13")
lines.append("已用: %.1f%%   剩余: %.1f%%" % (r1(pct), r1(100 - pct)))

filled = max(0, min(10, int(round(pct / 10))))
lines.append("\u2588" * filled + "\u2591" * (10 - filled) + " | font=Menlo size=13 color=" + color)

reset_ms = data.get("per1MonthResetTime")
if isinstance(reset_ms, (int, float)) and reset_ms > 0:
    d = datetime.datetime.fromtimestamp(reset_ms / 1000)
    days = int((d - datetime.datetime.now()).total_seconds() // 86400)
    lines.append("重置时间: %s（%d 天后）" % (d.strftime("%Y-%m-%d %H:%M"), days))
    if pct >= threshold:
        lines.append("@@ALERT@@%d-%g@@TokenPlan 本月额度已用 %d%%，重置前请注意用量"
                     % (int(reset_ms), threshold, r0(pct)))

now = datetime.datetime.now()
lines.append("查询于: %s" % now.strftime("%H:%M:%S"))
tail(); done()
PY_EOF
  ok "python3 解析器: $PLUGIN_DIR/.tokenplan-parser.py"
}

generate_plugin() {
  step "生成菜单栏插件"
  mkdir -p "$PLUGIN_DIR" || die "无法创建插件目录: $PLUGIN_DIR"
  # 清理旧版非隐藏解析器：SwiftBar 会把它们当独立插件加载（曾导致菜单栏多出 TP x 与 ? 两项）
  local legacy
  for legacy in "$PLUGIN_DIR/_parser.js" "$PLUGIN_DIR/_parser.py"; do
    [ -e "$legacy" ] && rm -f "$legacy" && ok "已清理旧版残留: $legacy"
  done
  write_env_file
  write_wrapper
  write_parser_jxa
  write_parser_py
}

# ---------- SwiftBar 配置与启动 ----------
configure_swiftbar() {
  step "配置并启动 SwiftBar"
  defaults write com.ameba.SwiftBar PluginDirectory -string "$PLUGIN_DIR" 2>/dev/null \
    && ok "插件目录已注册: $PLUGIN_DIR" \
    || warn "写入 SwiftBar 偏好失败，首次启动 SwiftBar 时请手动选择目录: $PLUGIN_DIR"
  if pgrep -x SwiftBar >/dev/null 2>&1; then
    ok "SwiftBar 已在运行"
  else
    open -a "$SWIFTBAR_APP" 2>/dev/null || open -a SwiftBar 2>/dev/null \
      || warn "SwiftBar 启动失败，请手动打开: $SWIFTBAR_APP"
    sleep 2
  fi
  open -g "swiftbar://refreshallplugins" 2>/dev/null || true
}

# ---------- OAuth 登录 ----------
oauth_step() {
  step "百炼账号登录（OAuth）"
  local auth_json probe
  auth_json="$(bl_run auth status --output json --timeout 30 2>/dev/null)"
  case "$auth_json" in
    *'"authenticated": true'*|*'"authenticated":true'*)
      # auth status 不校验会话可用性（曾出现钥匙串残留凭据导致"已登录"但查询必失败），
      # 因此必须用一次只读配额查询做探针，探针失败则要求重新登录
      probe="$(bl_run usage token-plan --output json --timeout 30 2>/dev/null)"
      case "$probe" in
        *"per1MonthPercentage"*|*"hasQuotaData"*)
          ok "已登录，跳过。"
          return 0 ;;
        *)
          warn "auth status 显示已登录，但配额探针查询失败（可能存在残留/失效登录态），需要重新登录。" ;;
      esac ;;
  esac
  if [ ! -t 0 ] || [ "$ASSUME_YES" -eq 1 ]; then
    warn "当前为非交互模式，跳过登录。请之后在终端执行: bl auth login --oauth"
    return 0
  fi
  printf '  需要登录阿里云百炼（将打开浏览器授权，使用你购买 TokenPlan 的账号）。\n'
  local c; c="$(read_choice 1 '  现在登录吗？1: 立即登录  2: 跳过 [1]: ' 1 2)"
  if [ "$c" = "2" ]; then
    warn "已跳过。之后请在终端执行: bl auth login --oauth"
    return 0
  fi
  bl_run auth login --oauth
  auth_json="$(bl_run auth status --output json --timeout 30 2>/dev/null)"
  case "$auth_json" in
    *'"authenticated": true'*|*'"authenticated":true'*) ok "登录成功。" ;;
    *) warn "登录状态未确认。若菜单栏稍后仍显示 TP !，请在终端重跑: bl auth login --oauth" ;;
  esac
}

# ---------- 验证 ----------
verify_plugin() {
  step "验证插件输出"
  # SwiftBar 只读插件 stdout；stderr 单独收集用于诊断（JXA 曾踩坑：console.log 走 stderr）
  local err_file out first
  err_file="$(mktemp)"
  out="$("$PLUGIN_DIR/$PLUGIN_NAME" 2>"$err_file")"
  first="$(printf '%s' "$out" | head -1)"
  printf '%s\n' "$out" | sed 's/^/  | /'
  if [ -s "$err_file" ]; then
    warn "插件 stderr 输出（仅供诊断，SwiftBar 不会显示）:"
    sed 's/^/  ! /' "$err_file"
  fi
  rm -f "$err_file"
  case "$first" in
    "TP !"*|"TP ?"*|"TP x"*)
      warn "插件可运行但状态异常（首行: $first）。! = 未登录（执行 bl auth login --oauth）；? / x = 查询失败（下轮自动重试）" ;;
    "TP "*) ok "插件工作正常。菜单栏见: ${first%% |*}" ;;
    *) warn "插件 stdout 异常（首行: ${first:-空}），请查看上方输出与日志 $LOG_FILE" ;;
  esac
  # verify 是直接执行插件脚本，不经过 SwiftBar；菜单栏显示的是 SwiftBar 缓存的旧输出。
  # 登录态可能在 configure_swiftbar 那次刷新之后才就绪，因此这里再触发一次刷新。
  open -g "swiftbar://refreshallplugins" 2>/dev/null || true
}

summary() {
  printf '\n%s================ 安装完成 ================%s\n' "$C_GRN$C_BLD" "$C_OFF"
  printf '  插件目录   : %s\n' "$PLUGIN_DIR"
  printf '  bl CLI     : %s\n' "$BL_PATH"
  printf '  解析器     : %s\n' "$([ "$OPT_PARSER" = "python3" ] && echo "系统 python3 ($PY3_PATH)" || echo 'osascript JXA（系统自带）')"
  printf '  SwiftBar   : %s\n' "$SWIFTBAR_APP"
  printf '  刷新频率   : 每 10 分钟（可在插件文件名 tokenplan.10m.sh 中修改）\n'
  printf '  告警阈值   : 已用 ≥ %s%% 时弹系统通知（每计费周期一次）\n' "$ALERT_THRESHOLD"
  printf '  安装日志   : %s\n' "$LOG_FILE"
  printf '\n  常用命令:\n'
  printf '    体检      : bash %s --doctor\n' "$0"
  printf '    卸载插件  : bash %s --uninstall\n' "$0"
  printf '    手动刷新  : open -g "swiftbar://refreshallplugins"\n'
  printf '%s========================================%s\n\n' "$C_GRN$C_BLD" "$C_OFF"
}

# ---------- doctor ----------
doctor() {
  detect_all
  printf '\n%sTokenPlan Menubar 体检报告%s (v%s)\n' "$C_BLD" "$C_OFF" "$VERSION"
  report_env
  printf '\n组件状态:\n'
  [ $HAS_BL -eq 1 ]        && ok "bl CLI: $BL_PATH ($BL_VERSION)"        || err "bl CLI 未安装或不可运行"
  detect_jxa               && ok "JXA 解析器可用"                          || err "JXA 不可用（异常系统）"
  [ $HAS_PY3 -eq 1 ]       && ok "系统 python3 可用: $PY3_PATH"           || warn "系统 python3 不可用（默认方案不需要）"
  [ $HAS_SWIFTBAR -eq 1 ]  && ok "SwiftBar: $SWIFTBAR_APP"               || err "SwiftBar 未安装"
  if [ -f "$PLUGIN_DIR/.tokenplan-env" ]; then
    ok "插件环境文件存在: $PLUGIN_DIR/.tokenplan-env"
    sed 's/^/     /' "$PLUGIN_DIR/.tokenplan-env" | grep -v '^#'
  else
    warn "插件环境文件缺失（尚未安装或已卸载）"
  fi
  [ -x "$PLUGIN_DIR/$PLUGIN_NAME" ] && ok "插件脚本存在: $PLUGIN_DIR/$PLUGIN_NAME" || err "插件脚本缺失"
  local reg; reg="$(defaults read com.ameba.SwiftBar PluginDirectory 2>/dev/null)"
  [ "$reg" = "$PLUGIN_DIR" ] && ok "SwiftBar 插件目录已注册" || warn "SwiftBar 插件目录未注册或指向他处: ${reg:-无}"
  if [ $HAS_BL -eq 1 ]; then
    printf '\n登录状态:\n'
    local a; a="$(bl_run auth status --output json --timeout 30 2>/dev/null)"
    case "$a" in
      *'"authenticated": true'*|*'"authenticated":true'*)
        local pb; pb="$(bl_run usage token-plan --output json --timeout 30 2>/dev/null)"
        case "$pb" in
          *"per1MonthPercentage"*|*"hasQuotaData"*) ok "百炼已登录（会话可用）" ;;
          *) warn "auth status 显示已登录但配额探针失败：登录态失效/残留，请执行 bl auth login --oauth" ;;
        esac ;;
      *) warn "未登录或查询失败。登录命令: bl auth login --oauth" ;;
    esac
  fi
  if [ -x "$PLUGIN_DIR/$PLUGIN_NAME" ]; then
    printf '\n插件实测输出:\n'
    "$PLUGIN_DIR/$PLUGIN_NAME" 2>&1 | sed 's/^/  | /'
  fi
  printf '\n日志: %s\n\n' "$LOG_FILE"
}

# ---------- uninstall ----------
uninstall() {
  say "卸载 TokenPlan Menubar 插件（不会删除 SwiftBar、bl、node 等已安装软件）"
  local f
  for f in "$PLUGIN_DIR/$PLUGIN_NAME" \
           "$PLUGIN_DIR/.tokenplan-parser.js" "$PLUGIN_DIR/.tokenplan-parser.py" \
           "$PLUGIN_DIR/_parser.js" "$PLUGIN_DIR/_parser.py" \
           "$PLUGIN_DIR/.tokenplan-env" "$PLUGIN_DIR/.tokenplan-alert"; do
    if [ -e "$f" ]; then rm -f "$f" && ok "已删除: $f"; fi
  done
  defaults delete com.ameba.SwiftBar PluginDirectory 2>/dev/null \
    && ok "已清除 SwiftBar 插件目录注册" || true
  open -g "swiftbar://refreshallplugins" 2>/dev/null || true
  printf '\n如需彻底清理（可选，自行执行）:\n'
  printf '  SwiftBar      : brew uninstall --cask swiftbar   （或删除 /Applications/SwiftBar.app）\n'
  printf '  百炼 CLI      : rm -f ~/.local/bin/bl && rm -rf ~/.bailian   （二进制安装方式）\n'
  printf '                  npm uninstall -g bailian-cli                  （npm 安装方式）\n'
}

# ---------- main ----------
main_install() {
  printf '%s\n' "$C_BLD"
  printf '  ╔══════════════════════════════════════════╗\n'
  printf '  ║   TokenPlan Menubar 一键安装  v%-8s ║\n' "$VERSION"
  printf '  ║   阿里云百炼 TokenPlan 额度 · macOS 菜单栏   ║\n'
  printf '  ╚══════════════════════════════════════════╝\n'
  printf '%s\n' "$C_OFF"
  mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
  say "安装开始 v${VERSION}（日志: ${LOG_FILE}）"

  detect_all
  report_env
  detect_jxa || die "osascript JXA 不可用，无法继续（macOS 系统组件异常）。"

  choose_options
  say "选项: CLI=$OPT_CLI  解析器=$OPT_PARSER  SwiftBar=$OPT_SWIFTBAR"

  install_bl
  install_swiftbar
  generate_plugin
  configure_swiftbar
  oauth_step
  verify_plugin
  summary
}

case "$MODE" in
  install)   main_install ;;
  doctor)    doctor ;;
  uninstall) uninstall ;;
esac
