#!/bin/bash
set -euo pipefail

echo "==> 清理早期开发版遗留 helper（如果存在）并停止 Pulse"
pkill -x Pulse >/dev/null 2>&1 || true
sleep 1
sudo -v

# Ask the running helper to restore auto before it is removed.
if [[ -S /var/run/com.sokach.pulse.helper.sock ]] && command -v nc >/dev/null 2>&1; then
    printf 'AUTO\n' | nc -U -w 2 /var/run/com.sokach.pulse.helper.sock >/dev/null 2>&1 || true
fi

if ! sudo launchctl bootout system/com.sokach.pulse.helper 2>/dev/null; then
    echo "    helper 未在运行，继续清理。"
fi

# Give the daemon a moment to exit its loop (it restores auto on SIGTERM).
sleep 2

# Remove the login item while the bundle still exists.
if [[ -x /Applications/Pulse.app/Contents/MacOS/Pulse ]]; then
    /Applications/Pulse.app/Contents/MacOS/Pulse --unregister-login >/dev/null 2>&1 || true
fi

sudo rm -f /Library/PrivilegedHelperTools/com.sokach.pulse.helper
sudo rm -f /Library/LaunchDaemons/com.sokach.pulse.helper.plist
sudo rm -f /var/run/com.sokach.pulse.helper.sock
sudo rm -f /var/log/com.sokach.pulse.helper.log
sudo rm -rf "/Library/Application Support/Pulse"
sudo rm -rf /Applications/Pulse.app

# Remove the app's UserDefaults domain for the invoking user.
if [[ "$EUID" -eq 0 && -n "${SUDO_USER:-}" ]]; then
    sudo -u "$SUDO_USER" defaults delete com.sokach.pulse >/dev/null 2>&1 || true
else
    defaults delete com.sokach.pulse >/dev/null 2>&1 || true
fi

echo "已卸载 Pulse。项目源码和构建目录没有删除。"
read -r -p "按回车关闭窗口..."
