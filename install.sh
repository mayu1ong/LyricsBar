#!/bin/bash
# LyricsBar 一键安装：
#   curl -fsSL https://raw.githubusercontent.com/mayu1ong/LyricsBar/main/install.sh | bash
#
# 用 curl 下载的文件不带 com.apple.quarantine 标记，所以未经苹果公证的 app 也不会被 Gatekeeper 拦下。
# 装到 /Applications：放在别处时，macOS 27 下 Hidden Bar 等菜单栏管理工具无法让它保持显示。
#
# 可用环境变量覆盖：
#   LYRICSBAR_ZIP_URL   安装包地址（默认取 GitHub 最新 Release 的 LyricsBar.zip）
#   LYRICSBAR_DIR       安装目录（默认 /Applications）
set -euo pipefail

REPO="mayu1ong/LyricsBar"
ZIP_URL="${LYRICSBAR_ZIP_URL:-https://github.com/$REPO/releases/latest/download/LyricsBar.zip}"
DEST_DIR="${LYRICSBAR_DIR:-/Applications}"
APP="$DEST_DIR/LyricsBar.app"

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[31m错误：\033[0m%s\n' "$*" >&2; exit 1; }

# ---- 环境检查 ----
[ "$(uname -s)" = "Darwin" ] || fail "LyricsBar 只支持 macOS。"
[ "$(uname -m)" = "arm64" ]  || fail "目前只提供 Apple 芯片（arm64）版本；Intel Mac 请从源码构建，见 README。"
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "需要 macOS 14 或更新版本，当前是 $(sw_vers -productVersion)。"
[ -w "$DEST_DIR" ] || fail "没有 $DEST_DIR 的写权限。请用管理员账户运行，或设置 LYRICSBAR_DIR 换个目录。"

# ---- 下载并解压到临时目录 ----
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

say "下载 $ZIP_URL"
curl -fL --progress-bar -o "$tmp/LyricsBar.zip" "$ZIP_URL" || fail "下载失败，请检查网络或稍后再试。"

ditto -x -k "$tmp/LyricsBar.zip" "$tmp/unpacked" || fail "安装包解压失败。"
src="$tmp/unpacked/LyricsBar.app"
[ -x "$src/Contents/MacOS/LyricsBar" ] || fail "安装包内容不对：找不到 LyricsBar.app。"

# ---- 退出正在运行的旧版本 ----
if pgrep -x LyricsBar >/dev/null; then
    say "退出正在运行的 LyricsBar"
    osascript -e 'quit app id "local.lyricsbar"' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5; do pgrep -x LyricsBar >/dev/null || break; sleep 1; done
    pkill -x LyricsBar 2>/dev/null || true
fi

# ---- 安装 ----
say "安装到 $APP"
rm -rf "$APP"
ditto "$src" "$APP"
# 保险起见：万一安装包本身带了隔离标记（例如先用浏览器下载再上传），一并清掉
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

say "启动 LyricsBar"
open "$APP"
say "完成。首次播放音乐时，macOS 会询问是否允许 LyricsBar 控制 Music / Spotify，请选择允许。"
