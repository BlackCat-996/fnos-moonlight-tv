#!/usr/bin/env bash
#
# fnos-moonlight-tv — 卸载器
# 由 install.sh 安装到 /opt/moonlight-tv/uninstall.sh
#
set -u

INSTALL_DIR="/opt/moonlight-tv"
CONFIG="$INSTALL_DIR/config.env"
PKGLIST="$INSTALL_DIR/.installed-pkgs"
UNIT="moonlight-tv.service"
PANEL_UNIT="moonlight-tv-panel.service"
YES=0
KEEP_PKGS=0

for a in "$@"; do
    case "$a" in
        --yes|-y)    YES=1 ;;
        --keep-pkgs) KEEP_PKGS=1 ;;
    esac
done

_c_i='\033[36m'; _c_o='\033[32m'; _c_w='\033[33m'; _c_0='\033[0m'
info() { printf "${_c_i}==>${_c_0} %s\n" "$*"; }
ok()   { printf "${_c_o}  ok${_c_0} %s\n" "$*"; }
warn() { printf "${_c_w}  !!${_c_0} %s\n" "$*" >&2; }

[ "$(id -u)" -eq 0 ] || { echo "需要 root: sudo $0"; exit 1; }

# ── 先读取所有需要的信息（后面会删目录）──
MOON_USER=""
MOON_VT=""
TV_MODE=""
TV_RATE=""
if [ -r "$CONFIG" ]; then
    # shellcheck disable=SC1090
    . "$CONFIG"
fi
if [ -z "$MOON_USER" ] && [ -r "/etc/systemd/system/$UNIT" ]; then
    MOON_USER=$(grep -oP 'runuser[^"]*' "/etc/systemd/system/$UNIT" 2>/dev/null | head -1)
fi
[ -z "$MOON_USER" ] && MOON_USER="${SUDO_USER:-}"

INSTALLED_PKGS=""
if [ -r "$PKGLIST" ]; then
    INSTALLED_PKGS=$(tr '\n' ' ' < "$PKGLIST")
fi

echo
echo "══════════════════════════════════════════════"
echo "  卸载 fnos-moonlight-tv"
echo "══════════════════════════════════════════════"
echo "  安装目录 : $INSTALL_DIR"
echo "  运行用户 : ${MOON_USER:-（未识别）}"
echo "  虚拟终端 : tty${MOON_VT:-?}"
echo "  输出模式 : ${TV_MODE:-?}@${TV_RATE:-?}"
echo
echo "  将执行:"
echo "    1. 停止并删除 systemd 服务 ($UNIT, $PANEL_UNIT)"
echo "    2. 删除 $INSTALL_DIR 与 /usr/local/bin/moonlight-tv"
echo "    3. 把用户移出 video/render/audio 组"
[ "$KEEP_PKGS" -eq 0 ] && echo "    4. 卸载安装记录中的 apt 包"
echo "    5. 清理日志、锁文件、openbox 全屏规则"
echo
echo "  不会触碰:"
echo "    - 系统本地控制台（fnOS 的 getty@tty1 / trim-tty）"
echo "    - 系统原有的 xserver-common / mesa / libva / GPU 驱动"
echo "    - 用户数据与其它服务"
echo

if [ "$YES" -ne 1 ]; then
    read -r -p "确认卸载? (yes/N) " ans
    [ "$ans" = "yes" ] || { echo "已取消"; exit 0; }
fi

# ── 1. 服务 ──
info "停止并移除服务"
systemctl stop "$UNIT" 2>/dev/null
systemctl disable "$UNIT" 2>/dev/null
systemctl stop "$PANEL_UNIT" 2>/dev/null
systemctl disable "$PANEL_UNIT" 2>/dev/null
rm -f "/etc/systemd/system/$UNIT" "/etc/systemd/system/$PANEL_UNIT"
systemctl daemon-reload
ok "服务已移除"

# ── 2. 进程与文件 ──
info "终止进程并删除程序文件"
pkill -x websockify 2>/dev/null
pkill -x x11vnc 2>/dev/null
pkill -x moonlight 2>/dev/null
pkill -x openbox 2>/dev/null
[ -n "$MOON_USER" ] && pkill -u "$MOON_USER" -x pulseaudio 2>/dev/null
rm -f /usr/local/bin/moonlight-tv
rm -rf "$INSTALL_DIR"
ok "已删除 $INSTALL_DIR"

# ── 3. 用户组 ──
if [ -n "$MOON_USER" ] && id "$MOON_USER" >/dev/null 2>&1; then
    info "移除组权限"
    for g in video render audio; do
        if getent group "$g" >/dev/null 2>&1; then
            if id -nG "$MOON_USER" 2>/dev/null | tr ' ' '\n' | grep -qx "$g"; then
                gpasswd -d "$MOON_USER" "$g" >/dev/null 2>&1 && ok "已移出 $g"
            fi
        fi
    done
fi

# ── 4. apt 包 ──
if [ "$KEEP_PKGS" -eq 0 ]; then
    info "清理 apt 包"
    if [ -n "$INSTALLED_PKGS" ]; then
        # shellcheck disable=SC2086
        DEBIAN_FRONTEND=noninteractive apt-get purge -y $INSTALLED_PKGS 2>&1 | tail -3
        DEBIAN_FRONTEND=noninteractive apt-get autoremove -y 2>&1 | tail -2
        ok "已按安装记录卸载"
    else
        warn "未找到安装记录 .installed-pkgs，跳过包卸载"
        echo "  手动清理参考:"
        echo "    sudo apt purge xserver-xorg xinit x11vnc novnc websockify openbox wmctrl xdotool python3"
    fi
else
    warn "按要求保留 apt 包 (--keep-pkgs)"
fi

# ── 5. 杂项 ──
info "清理残留"
rm -f /var/log/moonlight-tv-xorg.log /tmp/x11vnc.log /tmp/websockify.log 2>/dev/null
rm -f /tmp/.X0-lock /tmp/.X11-unix/X0 2>/dev/null
if [ -n "$MOON_USER" ] && [ -d "/home/$MOON_USER" ]; then
    if [ -f "/home/$MOON_USER/.config/openbox/rc.xml.orig" ]; then
        mv "/home/$MOON_USER/.config/openbox/rc.xml.orig" \
           "/home/$MOON_USER/.config/openbox/rc.xml" 2>/dev/null
        ok "已还原 openbox 配置"
    else
        rm -f "/home/$MOON_USER/.config/openbox/rc.xml" 2>/dev/null
    fi
fi

echo
echo "══════════════════════════════════════════════"
echo "  卸载完成"
echo "  重新登录（或重启）后组变更生效。"
echo "══════════════════════════════════════════════"
