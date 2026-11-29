#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Pulse 只能在 macOS 上安装。"
    exit 1
fi

if ! command -v swift >/dev/null 2>&1 || ! command -v clang >/dev/null 2>&1; then
    echo "需要 Xcode Command Line Tools。请先运行：xcode-select --install"
    read -r -p "按回车退出..."
    exit 1
fi

if [[ "$EUID" -eq 0 ]]; then
    if [[ -n "${SUDO_UID:-}" ]]; then
        USER_UID="$SUDO_UID"
        USER_GROUP="$(id -gn "$SUDO_UID" 2>/dev/null || echo wheel)"
    else
        echo "请不要直接用 root 运行；请用你的普通账号执行 bash Install.command。"
        exit 1
    fi
else
    USER_UID="$(id -u)"
    USER_GROUP="$(id -gn)"
fi

MACOS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
if [[ "$MACOS_MAJOR" -lt 14 ]]; then
    echo "Pulse 需要 macOS 14 或更高版本（当前 $(sw_vers -productVersion)）。"
    read -r -p "按回车退出..."
    exit 1
fi

echo "==> 1/2 构建 Pulse.app（只读监控版）"
bash Scripts/build-app.sh release

echo "==> 2/2 安装 Pulse.app（需要管理员密码）"
pkill -x Pulse >/dev/null 2>&1 || true
sleep 1
sudo -v

# Clean up a legacy fan helper from an earlier development build if it is still installed. The
# read-only build never installs or starts one.
sudo launchctl bootout system/com.sokach.pulse.helper 2>/dev/null || true
sudo rm -f /Library/PrivilegedHelperTools/com.sokach.pulse.helper
sudo rm -f /Library/LaunchDaemons/com.sokach.pulse.helper.plist
sudo rm -f /var/run/com.sokach.pulse.helper.sock
sudo rm -f /var/log/com.sokach.pulse.helper.log
sudo rm -rf "/Library/Application Support/Pulse"

sudo rm -rf /Applications/Pulse.app
sudo ditto build/Pulse.app /Applications/Pulse.app
sudo chown -R "$USER_UID:$USER_GROUP" /Applications/Pulse.app

echo
echo "安装完成。Pulse 是只读监控版，不安装 root helper。"
echo "正在打开 Pulse..."
open /Applications/Pulse.app
read -r -p "按回车关闭窗口..."
