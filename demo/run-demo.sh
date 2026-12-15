#!/bin/bash
# 场景演示驱动：用 mock bl 逐场景刷新 SwiftBar 并截屏「状态项 + 展开的下拉详情」，产出文档配图。
#
# 用法:
#   bash demo/run-demo.sh              # 自动检测模式（见下）
#   DEMO_MODE=auto   bash demo/run-demo.sh   # 仅全自动（需辅助功能权限，无权限则报错退出）
#   DEMO_MODE=assist bash demo/run-demo.sh   # 仅半自动（每个场景人工点菜单+回车）
#   DEMO_MODE=titles bash demo/run-demo.sh   # 仅截状态栏标题（不展开菜单）
#
# 模式说明:
#   auto   : 用 System Events 合成点击展开/收起菜单。需要给「执行本脚本的终端 App」
#            授予 系统设置 → 隐私与安全性 → 辅助功能 权限。
#   assist : 不需要任何权限。每个场景脚本刷新后暂停，提示你手动点开菜单栏 TP 项，
#            回终端按回车截屏；再按回车前请先关掉菜单（Esc）。
#   titles : 只截状态栏条带，不展开菜单（非 TTY 环境默认退化到此模式）。
#
# 产出: docs/screenshots/NN-场景名.png
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MOCK="$ROOT/demo/mock"
SCN="$ROOT/demo/scenarios"
OUT="$ROOT/docs/screenshots"
ENV_FILE="$HOME/SwiftBar/.tokenplan-env"
ENV_BAK="$ROOT/demo/.tokenplan-env.backup"
# 截屏区域：状态项(约 x1170) + 其下展开的下拉菜单
SHOT="-R1100,0,628,440"
STRIP="-R1100,0,628,44"

MODE="${DEMO_MODE:-}"
mkdir -p "$OUT"

# 仅当当前 env 不是演示环境时才备份，避免把上次残留的 mock env 当成"真实备份"
if ! grep -q 'tokenplan-demo-env' "$ENV_FILE" 2>/dev/null; then
  cp "$ENV_FILE" "$ENV_BAK"
else
  echo "检测到残留演示环境，使用既有备份恢复路径"
fi

# ---------- 模式判定 ----------
AUTO_OK=0
if osascript -e 'tell application "System Events" to tell process "SwiftBar" to get name of every menu bar' >/dev/null 2>&1; then
  AUTO_OK=1
fi
if [ -z "$MODE" ]; then
  if [ $AUTO_OK -eq 1 ]; then MODE=auto
  elif [ -t 0 ]; then MODE=assist
  else MODE=titles; echo "非交互环境且无辅助功能权限，退化为 titles 模式"; fi
fi
if [ "$MODE" = "auto" ] && [ $AUTO_OK -eq 0 ]; then
  echo "错误: auto 模式需要辅助功能权限。" >&2
  echo "请到 系统设置 → 隐私与安全性 → 辅助功能，把运行本脚本的终端 App 加入并勾选，" >&2
  echo "或改用: DEMO_MODE=assist bash demo/run-demo.sh" >&2
  exit 1
fi
echo "== 演示模式: $MODE =="

pgrep -x Ice >/dev/null 2>&1 || echo "警告: Ice 未运行，状态项可能不可见（本机器上状态项由 Ice 收纳）"

# ---------- 菜单开合 ----------
open_menu() {
  if [ "$MODE" = "auto" ]; then
    osascript -e 'tell application "System Events" to tell process "SwiftBar"
      try
        click menu bar item 1 of menu bar 2
      on error
        click menu bar item 1 of menu bar 1
      end try
    end tell' >/dev/null 2>&1
    sleep 1
  elif [ "$MODE" = "assist" ]; then
    printf '  → 请点开菜单栏的 TP 状态项展开下拉，完成后回这里按回车…'
    IFS= read -r _ || true
    echo ""
  fi
}

close_menu() {
  if [ "$MODE" = "auto" ]; then
    osascript -e 'tell application "System Events" to key code 53' >/dev/null 2>&1
    sleep 0.5
  elif [ "$MODE" = "assist" ]; then
    printf '  → 请关闭菜单（Esc 或点别处），然后按回车继续…'
    IFS= read -r _ || true
    echo ""
  fi
}

# ---------- 基础操作 ----------
write_demo_env() {
  cat > "$ENV_FILE" <<EOF
# tokenplan-demo-env（run-demo.sh 生成，结束后自动恢复）
BL='$MOCK/bl'
BL_DIR='$MOCK'
BL_NODE_DIR=''
PARSER='jxa'
PYTHON3='/usr/bin/python3'
ALERT_THRESHOLD='85'
EOF
}

set_scene() { # $1=auth场景文件(空串=无输出) $2=usage场景文件(空串=无输出)
  if [ -n "$1" ]; then cp "$SCN/$1" "$MOCK/auth.json"; else : > "$MOCK/auth.json"; fi
  if [ -n "$2" ]; then cp "$SCN/$2" "$MOCK/usage.json"; else : > "$MOCK/usage.json"; fi
}

refresh_and_wait() {
  open -g "swiftbar://refreshallplugins" 2>/dev/null
  sleep 4
}

scene() { # $1=编号名 $2=auth $3=usage
  set_scene "$2" "$3"
  write_demo_env
  refresh_and_wait
  if [ "$MODE" = "titles" ]; then
    screencapture -x $STRIP "$OUT/$1.png"
  else
    open_menu
    screencapture -x $SHOT "$OUT/$1.png"
    close_menu
  fi
  echo "已截屏: $1 ($MODE)"
}

echo "== 开始场景演示 =="
scene "01-query-failed"   ""             ""
scene "02-not-logged-in"  "auth-no.json" ""
scene "03-usage-corrupt"  "auth-ok.json" "usage-corrupt.txt"
scene "04-no-quota-data"  "auth-ok.json" "usage-noquota.json"
scene "05-normal-green"   "auth-ok.json" "usage-green.json"
scene "06-mid-orange"     "auth-ok.json" "usage-orange.json"
scene "07-high-red-alert" "auth-ok.json" "usage-red.json"

echo "== 恢复真实环境 =="
if [ -f "$ENV_BAK" ]; then
  cp "$ENV_BAK" "$ENV_FILE" && echo "env 已恢复"
else
  echo "警告: 无备份，请重跑 install.sh 恢复 env"
fi
rm -f "$HOME/SwiftBar/.tokenplan-alert"   # 清除演示产生的告警状态，重新武装真实告警
refresh_and_wait
echo "== 完成，截图清单 =="
ls -1 "$OUT"
