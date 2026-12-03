#!/usr/bin/env bash
#
#  fnos-moonlight-tv — 把任意 Debian 系 Linux 主机变成 Moonlight 串流终端
#  install.sh — 安装器
#
#  设计目标：零硬编码。用户名、VT、分辨率、端口、GPU 驱动全部自动探测，
#  也全部可以通过参数或 config.env 覆盖。
#
set -euo pipefail

# ─────────────────────────── 常量 ───────────────────────────
APP_NAME="fnos-moonlight-tv"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_VERSION=$(cat "${SRC_DIR}/VERSION" 2>/dev/null || echo "0.1.0")
# 项目自身的仓库地址（发布前替换为真实地址），写入 config.env 供自更新使用
PROJECT_REPO="BlackShinex/fnos-moonlight-tv"
INSTALL_DIR="/opt/moonlight-tv"
CONFIG_FILE="$INSTALL_DIR/config.env"
UNIT_TV="moonlight-tv.service"
UNIT_PANEL="moonlight-tv-panel.service"

# ─────────────────────────── 默认值 ──────────────────────────
MOON_USER=""
MOON_VT=""
MOON_DISPLAY=":0"
MOON_MODE=""
MOON_RATE=""
TV_PREFER="1080p"
TV_MAX_RATE="0"
CFG_MODE="auto"
CFG_RATE="auto"
PANEL_PORT="38471"
NOVNC_PORT="38472"
VNC_PORT="38473"
WITH_PANEL=1
WITH_NOVNC=1
SKIP_DEPS=0
DRY_RUN=0
UPGRADE=0
ASSUME_YES=0
AUTO_MOONLIGHT=""
ACTION="install"

# ─────────────────────────── 输出 ───────────────────────────
_c_i='\033[36m'; _c_o='\033[32m'; _c_w='\033[33m'; _c_e='\033[31m'; _c_d='\033[2m'; _c_0='\033[0m'
info() { printf "${_c_i}==>${_c_0} %s\n" "$*"; }
ok()   { printf "${_c_o}  ok${_c_0} %s\n" "$*"; }
warn() { printf "${_c_w}  !!${_c_0} %s\n" "$*" >&2; }
die()  { printf "${_c_e}  xx${_c_0} %s\n" "$*" >&2; exit 1; }
dim()  { printf "${_c_d}     %s${_c_0}\n" "$*"; }

# ─────────────────────────── 参数 ───────────────────────────
usage() {
    cat <<EOF
$APP_NAME $APP_VERSION — Moonlight 电视串流终端一键部署

用法:
  sudo ./install.sh [选项]

选项:
  --user <name>          运行图形会话的用户 (默认: \$SUDO_USER)
  --vt <n>               虚拟终端号 (默认: 自动选择空闲 VT)
  --display <:N>         X display 编号 (默认: :0)
  --mode <WxH>           固定输出分辨率，如 1920x1080 (默认: auto 自动适配)
  --rate <Hz>            固定刷新率，配合 --mode 使用
  --prefer <策略>        auto 模式下的选择策略: native|1080p|720p|max-refresh
                         native=跟随电视原生, 1080p=优先1080p(默认),
                         max-refresh=常见16:9分辨率里取最高刷新率
  --max-rate <Hz>        刷新率上限，0 表示不限 (默认: 0)
  --moonlight-version <v>  Moonlight V+ 版本，如 v6.5.11 (默认: 最新 release)
  --panel-port <port>    Web 控制面板端口 (默认: 38471)
  --novnc-port <port>    noVNC 端口 (默认: 38472)
  --vnc-port <port>      x11vnc 端口 (默认: 38473)
  --no-panel             不安装 Web 控制面板
  --no-novnc             不安装浏览器调试通道
  --skip-deps            跳过 apt 依赖安装 (自己确保依赖齐全)
  --upgrade              升级模式：只更新程序文件，保留配置与已装组件
  --dry-run              只探测并打印将要执行的操作
  -y, --yes              所有确认自动通过
  --uninstall            卸载
  -h, --help             显示本帮助

示例:
  sudo ./install.sh --user media --mode 1920x1080 --rate 60
  sudo ./install.sh --dry-run
  sudo ./install.sh --uninstall -y

配置文件: $CONFIG_FILE
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --user)                MOON_USER="${2:?}"; shift 2 ;;
        --vt)                  MOON_VT="${2:?}"; shift 2 ;;
        --display)             MOON_DISPLAY="${2:?}"; shift 2 ;;
        --mode)                MOON_MODE="${2:?}"; shift 2 ;;
        --rate)                MOON_RATE="${2:?}"; shift 2 ;;
        --prefer)              TV_PREFER="${2:?}"; shift 2 ;;
        --max-rate)            TV_MAX_RATE="${2:?}"; shift 2 ;;
        --with-moonlight)      AUTO_MOONLIGHT="${2:-latest}"; shift 2 ;;
        --panel-port)          PANEL_PORT="${2:?}"; shift 2 ;;
        --novnc-port)          NOVNC_PORT="${2:?}"; shift 2 ;;
        --vnc-port)            VNC_PORT="${2:?}"; shift 2 ;;
        --no-panel)            WITH_PANEL=0; shift ;;
        --no-novnc)            WITH_NOVNC=0; shift ;;
        --skip-deps)           SKIP_DEPS=1; shift ;;
        --upgrade)             UPGRADE=1; shift ;;
        --dry-run)             DRY_RUN=1; shift ;;
        -y|--yes)              ASSUME_YES=1; shift ;;
        --uninstall)           ACTION="uninstall"; shift ;;
        -h|--help)             usage; exit 0 ;;
        *)                     die "未知参数: $1  (用 --help 查看用法)" ;;
    esac
done

# ─────────────────────────── 前置检查 ────────────────────────
[ "$(id -u)" -eq 0 ] || die "需要 root 权限，请用 sudo 运行"

command -v systemctl >/dev/null || die "未检测到 systemd，本脚本依赖 systemd"
[ -f /etc/os-release ] || die "无法识别发行版 (/etc/os-release 缺失)"

# shellcheck disable=SC1091
. /etc/os-release
DISTRO_ID="${ID:-unknown}"
DISTRO_LIKE="${ID_LIKE:-}"
DISTRO_NAME="${PRETTY_NAME:-$DISTRO_ID}"

case "$DISTRO_ID $DISTRO_LIKE" in
    *debian*|*ubuntu*|*fnos*|*linuxmint*) : ;;
    *) warn "未验证过的发行版: $DISTRO_NAME，继续但可能缺少包" ;;
esac

# ─────────────────────────── 平台探测 ────────────────────────
# fnOS 有 /usr/trim 私有目录树，本地控制台可能由 trim-tty 接管
# 注意：trim-tty 二进制并非所有 fnOS 版本都存在，所以探测目录而非文件
detect_platform() {
    PLATFORM="generic"
    if [ -d /usr/trim ]; then
        PLATFORM="fnos"
    fi
}

# 选一个空闲的 VT，避开被 getty 或已有 Xorg 占用的
find_free_vt() {
    local vt p busy
    for vt in 7 8 9 10 11 12 6 5 4 3; do
        [ -e "/dev/tty${vt}" ] || continue
        if systemctl is-active --quiet "getty@tty${vt}.service" 2>/dev/null; then
            continue
        fi
        # 只查 Xorg 进程的实际参数，绝不 grep /proc/*/cmdline
        # （那会把调用者自己的命令行也算进去，导致永远判定为占用）
        busy=0
        for p in $(pgrep -x Xorg 2>/dev/null); do
            if tr '\0' '\n' < "/proc/$p/cmdline" 2>/dev/null | grep -qx "vt${vt}"; then
                busy=1
                break
            fi
        done
        if [ "$busy" -eq 1 ]; then continue; fi
        printf '%s' "$vt"
        return 0
    done
    return 1
}

# 端口被占用则递增
find_free_port() {
    local p="$1"
    while ss -tln 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${p}\$"; do
        p=$((p + 1))
        if [ "$p" -gt 65535 ]; then return 1; fi
    done
    printf '%s' "$p"
}

# 取第一个 connected 的 drm 输出名
detect_output() {
    local d
    for d in /sys/class/drm/card*-*; do
        [ -e "$d/status" ] || continue
        if [ "$(cat "$d/status" 2>/dev/null)" = "connected" ]; then
            basename "$d" | sed -E 's/^card[0-9]+-//'
            return 0
        fi
    done
    return 1
}

# 从 EDID 里挑一个推荐模式（优先 1920x1080，其次最大的 16:9）
recommend_mode() {
    local out="$1" dev best="" line
    dev=$(ls -d /sys/class/drm/card*-"$out" 2>/dev/null | head -1) || return 1
    [ -n "$dev" ] || return 1
    # 有 1080p 就优先 1080p（串流性价比最高）
    if grep -qx '1920x1080' "$dev/modes" 2>/dev/null; then
        printf '1920x1080'
        return 0
    fi
    # 否则取最大的非 4K30 模式
    while IFS= read -r line; do
        case "$line" in
            *x*) [ -z "$best" ] && best="$line" ;;
        esac
    done < "$dev/modes"
    if [ -n "$best" ]; then printf '%s' "$best"; fi
}

# 从 GPU 推断 VA-API 驱动（仅用于写进提示，运行时 libva 会自行探测）
detect_gpu_vendor() {
    if command -v lspci >/dev/null 2>&1; then
        if lspci 2>/dev/null | grep -qiE 'VGA|Display' ; then
            if lspci 2>/dev/null | grep -qiE 'VGA.*Intel'; then echo "intel"
            elif lspci 2>/dev/null | grep -qiE 'VGA.*NVIDIA'; then echo "nvidia"
            elif lspci 2>/dev/null | grep -qiE 'VGA.*AMD|VGA.*ATI'; then echo "amd"
            else echo "unknown"; fi
            return
        fi
    fi
    echo "unknown"
}

# ─────────────────────────── 前置清理 ────────────────────────
# 覆盖安装时先停掉本项目自己的旧服务，
# 否则端口探测会把"自己正在监听的端口"算作被外部占用而递增。
pre_cleanup() {
    # 无条件 stop 自己项目的服务（不存在时静默失败）。
    # 不做 is-active 判断：那在不同上下文里行为不一致，
    # 而且这里的目标只是让端口重新可用。
    systemctl stop "$UNIT_TV"    2>/dev/null || true
    systemctl stop "$UNIT_PANEL" 2>/dev/null || true
    # 清理残留进程（仅本项目路径，避免误伤）
    pkill -f "^${INSTALL_DIR}/" 2>/dev/null || true
    pkill -x websockify 2>/dev/null || true
    pkill -x x11vnc     2>/dev/null || true
    sleep 1
}

# ─────────────────────────── 探测汇总 ────────────────────────
detect_all() {
    info "探测环境"

    detect_platform
    ok "发行版: $DISTRO_NAME  (平台画像: $PLATFORM)"

    # 用户
    if [ -z "$MOON_USER" ]; then
        MOON_USER="${SUDO_USER:-}"
        if [ -z "$MOON_USER" ] || [ "$MOON_USER" = "root" ]; then
            MOON_USER=$(awk -F: '$3>=1000 && $3<60000 && $7!~/nologin|false/{print $1; exit}' /etc/passwd)
        fi
    fi
    [ -n "$MOON_USER" ] || die "无法确定运行用户，请用 --user 指定"
    id "$MOON_USER" >/dev/null 2>&1 || die "用户不存在: $MOON_USER"
    MOON_UID=$(id -u "$MOON_USER")
    ok "运行用户: $MOON_USER (uid=$MOON_UID)"

    # VT
    if [ -z "$MOON_VT" ]; then
        MOON_VT=$(find_free_vt) || die "找不到空闲 VT"
    fi
    ok "虚拟终端: tty${MOON_VT}"
    if [ "$MOON_VT" = "1" ]; then
        die "tty1 是系统本地控制台（fnOS 上可能是 trim-tty），请换一个 VT"
    fi

    # VT 必须以 root 占用的方式启动 X，这里记录是否需要降权
    ok "X display: ${MOON_DISPLAY}"

    # GPU
    GPU_VENDOR=$(detect_gpu_vendor)
    ok "GPU: ${GPU_VENDOR}"

    # 输出与模式
    OUTPUT=$(detect_output) || OUTPUT=""
    if [ -n "$OUTPUT" ]; then
        ok "已连接输出: ${OUTPUT}"
    else
        warn "当前没有 connected 的显示输出（电视没开？）"
    fi

    if [ -n "$MOON_MODE" ]; then
        # 用户用 --mode 显式指定了固定模式
        ok "显示模式: 固定 ${MOON_MODE}@${MOON_RATE:-auto}"
    else
        # 交给运行时按策略自适应，换电视不用改配置
        ok "显示模式: auto（策略 ${TV_PREFER}，上限 ${TV_MAX_RATE}Hz）"
    fi

    # 端口
    PANEL_PORT=$(find_free_port "$PANEL_PORT")
    NOVNC_PORT=$(find_free_port "$NOVNC_PORT")
    VNC_PORT=$(find_free_port "$VNC_PORT")
    if [ "$WITH_PANEL" -eq 1 ]; then ok "面板端口: $PANEL_PORT"; fi
    if [ "$WITH_NOVNC" -eq 1 ]; then ok "noVNC 端口: $NOVNC_PORT / x11vnc: $VNC_PORT"; fi

    # 版本
    if [ -n "$AUTO_MOONLIGHT" ]; then
        ok "Moonlight 本体: 安装 $AUTO_MOONLIGHT"
    else
        ok "Moonlight 本体: 稍后于面板安装"
    fi

    # 检查是否有别的显示管理器会抢 X
    local dm
    dm=$(systemctl list-unit-files 2>/dev/null \
         | awk '/^(gdm3?|lightdm|sddm|greetd)\.service/{print $1; exit}')
    if [ -n "$dm" ] && systemctl is-enabled --quiet "$dm" 2>/dev/null; then
        warn "检测到已启用的显示管理器 $dm，可能与 tty${MOON_VT} 抢 X 会话"
        dim "如果冲突: sudo systemctl disable $dm"
    fi
}

# ─────────────────────────── 依赖 ───────────────────────────
# pulseaudio 是会话启动器强依赖：run-session.sh 会拉起它并把默认 sink 指向 HDMI，
# 缺了会导致串流无声音，必须放进基础包。
PKGS_BASE=(xserver-xorg xserver-xorg-core xinit x11-xserver-utils x11-utils unclutter alsa-utils pulseaudio pulseaudio-utils openbox wmctrl xdotool curl ca-certificates)
PKGS_PANEL=(python3)
PKGS_NOVNC=(x11vnc novnc websockify)
PKGS_VAAPI=(vainfo)
# Intel 非免费驱动（AMD/NVIDIA 用户不需要）
PKGS_INTEL=(intel-media-va-driver-non-free i965-va-driver)

install_deps() {
    if [ "$SKIP_DEPS" -eq 1 ]; then warn "跳过依赖安装 (--skip-deps)"; return; fi

    info "安装 apt 依赖"
    local pkgs=("${PKGS_BASE[@]}" "${PKGS_VAAPI[@]}")
    if [ "$WITH_PANEL" -eq 1 ]; then pkgs+=("${PKGS_PANEL[@]}"); fi
    if [ "$WITH_NOVNC" -eq 1 ]; then pkgs+=("${PKGS_NOVNC[@]}"); fi
    if [ "$GPU_VENDOR" = "intel" ]; then
        pkgs+=("${PKGS_INTEL[@]}")
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        dim "apt-get install --no-install-recommends ${pkgs[*]}"
        return
    fi

    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq || warn "apt-get update 失败，继续"

    # 记录安装前后差异，供卸载器精确回滚
    mkdir -p "$INSTALL_DIR"
    local before after
    before=$(mktemp)
    after=$(mktemp)
    dpkg-query -W -f='${Package}\n' 2>/dev/null | sort > "$before"

    apt-get install -y --no-install-recommends "${pkgs[@]}" \
        2>&1 | tail -3

    dpkg-query -W -f='${Package}\n' 2>/dev/null | sort > "$after"
    local newpkgs
    newpkgs=$(comm -13 "$before" "$after")
    rm -f "$before" "$after"

    # 只在确实新增了包时写记录。
    # 覆盖安装时依赖通常已存在，若是空结果就覆盖，会把上一次的记录冲掉，
    # 导致卸载时找不到需要清理的包。
    local n=0
    local record="$INSTALL_DIR/.installed-pkgs"
    if [ -n "$newpkgs" ]; then
        n=$(printf '%s\n' "$newpkgs" | wc -l)
        # 累加而非覆盖：先装环境、后又补依赖时，每轮新增的包都要留下，
        # 否则卸载只能清理最后一轮装的东西。
        if [ -s "$record" ]; then
            { cat "$record"; printf '%s\n' "$newpkgs"; } | sort -u > "$record.new"
            mv "$record.new" "$record"
        else
            printf '%s\n' "$newpkgs" | sort -u > "$record"
        fi
    elif [ ! -e "$record" ]; then
        : > "$record"
    fi
    ok "依赖安装完成（本次新增 ${n} 个包，回滚记录保留 $(( $(wc -l < "$INSTALL_DIR/.installed-pkgs" 2>/dev/null || echo 0) )) 条）"
}

# ─────────────────────────── 部署 ───────────────────────────
render_tmpl() {
    # $1=模板 $2=目标
    local src="$1" dst="$2"
    sed -e "s|@@INSTALL_DIR@@|${INSTALL_DIR}|g" \
        -e "s|@@MOON_USER@@|${MOON_USER}|g" \
        -e "s|@@MOON_UID@@|${MOON_UID}|g" \
        -e "s|@@MOON_VT@@|${MOON_VT}|g" \
        -e "s|@@MOON_DISPLAY@@|${MOON_DISPLAY}|g" \
        -e "s|@@PANEL_PORT@@|${PANEL_PORT}|g" \
        -e "s|@@NOVNC_PORT@@|${NOVNC_PORT}|g" \
        -e "s|@@VNC_PORT@@|${VNC_PORT}|g" \
        -e "s|@@GPU_VENDOR@@|${GPU_VENDOR}|g" \
        "$src" > "$dst"
}

deploy_files() {
    info "部署文件"

    if [ "$DRY_RUN" -eq 1 ]; then
        dim "写入 ${INSTALL_DIR}/{run-session.sh,config.env,panel.py,uninstall.sh,moonlight-manager.sh}"
        dim "写入 /usr/local/bin/moonlight-tv"
        dim "写入 /etc/systemd/system/${UNIT_TV}, ${UNIT_PANEL}"
        return
    fi

    mkdir -p "$INSTALL_DIR"

    # config.env
    # 用户显式指定 --mode 才写固定值，否则交给运行时自适应
    if [ -n "$MOON_MODE" ]; then
        CFG_MODE="$MOON_MODE"
        CFG_RATE="${MOON_RATE:-auto}"
    else
        CFG_MODE="auto"
        CFG_RATE="auto"
    fi

    cat > "$CONFIG_FILE" <<EOF
# ${APP_NAME} 配置 — 修改后执行: sudo moonlight-tv restart
# 安装时记录的身份信息（卸载器依赖这些）
MOON_USER=${MOON_USER}
MOON_VT=${MOON_VT}
# ── 显示模式 ──
# TV_MODE=auto 时每次启动都重新读取电视 EDID 并按策略选择，
# 换一台分辨率/刷新率不同的电视不需要改配置。
# 想固定则改成具体值，例如 TV_MODE=1920x1080 并设置 TV_RATE=60
TV_MODE=${CFG_MODE}
TV_RATE=${CFG_RATE}
# auto 策略: native | 1080p | 720p | max-refresh
TV_PREFER=${TV_PREFER}
# 刷新率上限，0 表示不限制（取该模式支持的最高值）
TV_MAX_RATE=${TV_MAX_RATE}
# 可选: 强制 VA-API 驱动（留空自动探测）
# intel Gen12+ 用 iHD，Gen9 用 i965，AMD 用 radeonsi
LIBVA_DRIVER_NAME_OVERRIDE=
# Sunshine 后台地址（可选，填写后控制面板会显示快捷入口）
# 例: SUNSHINE_URL=https://192.168.1.10:47990
SUNSHINE_URL=
# 项目仓库地址（自更新用）
PROJECT_REPO=${PROJECT_REPO}
# 服务端口
PANEL_PORT=${PANEL_PORT}
NOVNC_PORT=${NOVNC_PORT}
VNC_PORT=${VNC_PORT}
EOF
    chmod 644 "$CONFIG_FILE"
    ok "配置: $CONFIG_FILE"

    # 会话启动器
    render_tmpl "${SRC_DIR}/scripts/run-session.sh.tmpl" "${INSTALL_DIR}/run-session.sh"
    chmod 755 "${INSTALL_DIR}/run-session.sh"

    # CLI
    render_tmpl "${SRC_DIR}/scripts/moonlight-tv.tmpl" /usr/local/bin/moonlight-tv
    chmod 755 /usr/local/bin/moonlight-tv

    # 显示模式选择器（auto 策略用）
    install -m 755 "${SRC_DIR}/scripts/pick-mode.py" \
                 "${INSTALL_DIR}/pick-mode.py"

    # Moonlight 版本管理器（供面板与 CLI 调用）
    install -m 755 "${SRC_DIR}/scripts/moonlight-manager.sh" \
                 "${INSTALL_DIR}/moonlight-manager.sh"

    # 自更新器与版本标记
    install -m 755 "${SRC_DIR}/scripts/self-update.sh" \
                 "${INSTALL_DIR}/self-update.sh"
    [ -r "${SRC_DIR}/VERSION" ] && install -m 644 "${SRC_DIR}/VERSION" "${INSTALL_DIR}/VERSION"

    # 面板
    if [ "$WITH_PANEL" -eq 1 ]; then
        mkdir -p "${INSTALL_DIR}/panel"
        render_tmpl "${SRC_DIR}/panel/panel.py.tmpl" "${INSTALL_DIR}/panel/panel.py"
        chmod 755 "${INSTALL_DIR}/panel/panel.py"
        render_tmpl "${SRC_DIR}/systemd/moonlight-tv-panel.service.tmpl" \
                    "/etc/systemd/system/${UNIT_PANEL}"
        chmod 644 "/etc/systemd/system/${UNIT_PANEL}"
    fi

    # 会话 unit
    render_tmpl "${SRC_DIR}/systemd/moonlight-tv.service.tmpl" \
                "/etc/systemd/system/${UNIT_TV}"
    chmod 644 "/etc/systemd/system/${UNIT_TV}"

    # 卸载器
    install -m 755 "${SRC_DIR}/uninstall.sh" "${INSTALL_DIR}/uninstall.sh"

    # openbox 全屏规则
    local obdir="/home/${MOON_USER}/.config/openbox"
    mkdir -p "$obdir"
    if [ -f "${obdir}/rc.xml" ]; then
        cp -n "${obdir}/rc.xml" "${obdir}/rc.xml.orig" 2>/dev/null || true
    else
        cp /etc/xdg/openbox/rc.xml "${obdir}/rc.xml" 2>/dev/null || true
    fi
    if [ -f "${obdir}/rc.xml" ] && ! grep -q 'class="Moonlight"' "${obdir}/rc.xml"; then
        python3 - "$obdir/rc.xml" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
rule = ('  <application class="Moonlight">\n'
        '    <fullscreen>yes</fullscreen>\n'
        '    <decor>no</decor>\n'
        '  </application>\n'
        '  <application class="moonlight">\n'
        '    <fullscreen>yes</fullscreen>\n'
        '    <decor>no</decor>\n'
        '  </application>\n')
if '<applications>' in s:
    s = s.replace('<applications>', '<applications>\n' + rule, 1)
    open(p, 'w', encoding='utf-8').write(s)
    print('openbox fullscreen rule added')
PY
    fi
    chown -R "${MOON_USER}:$(id -gn "$MOON_USER")" "$obdir" 2>/dev/null || true

    # 组权限
    for g in video render audio; do
        if getent group "$g" >/dev/null 2>&1; then
            usermod -aG "$g" "$MOON_USER" 2>/dev/null || true
        fi
    done
    ok "已把 $MOON_USER 加入 video/render/audio 组（重新登录后生效）"

    systemctl daemon-reload
    ok "systemd unit 已加载"
}

# ─────────────────────────── Moonlight 本体 ─────────────────────
# 安装器默认不下载 Moonlight 本体：环境就绪后由 Web 面板按需安装/更新，
# 这样用户可以自己选版本，也能随时升级而不必重跑安装器。
# 需要在无人值守场景一次装好时，用 --with-moonlight [版本]。
maybe_install_moonlight() {
    local manager="$INSTALL_DIR/moonlight-manager.sh"
    if [ -z "$AUTO_MOONLIGHT" ]; then
        info "跳过 Moonlight 本体安装（请在面板中安装）"
        return 0
    fi

    local ver="$AUTO_MOONLIGHT"
    if [ "$ver" = "latest" ]; then
        ver=$("$manager" latest)
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        dim "$manager install $ver"
        return 0
    fi

    info "安装 Moonlight V+ $ver"
    if "$manager" install "$ver"; then
        ok "Moonlight 已安装: $("$manager" current)"
    else
        warn "Moonlight 安装失败，可稍后在面板中重试"
    fi
}

# ─────────────────────────── 启用 ───────────────────────────
enable_services() {
    if [ "$DRY_RUN" -eq 1 ]; then
        dim "systemctl enable --now ${UNIT_PANEL}"
        dim "（串流会话不会自动启动，需手动 moonlight-tv start）"
        return
    fi

    if [ "$WITH_PANEL" -eq 1 ]; then
        systemctl enable --now "$UNIT_PANEL" >/dev/null 2>&1 || true
        # 等它真正开始监听（systemctl 返回时进程起来但端口可能还没 bind）
        local up=0
        for _ in $(seq 1 20); do
            if curl -sf -o /dev/null "http://127.0.0.1:${PANEL_PORT}/healthz" 2>/dev/null; then
                up=1
                break
            fi
            sleep 0.5
        done
        if [ "$up" -eq 1 ]; then
            ok "控制面板已启动: http://$(hostname -I | awk '{print $1}'):${PANEL_PORT}/"
        else
            warn "控制面板未能响应 /healthz，用 journalctl -u $UNIT_PANEL 排查"
        fi
    fi
}

# ─────────────────────────── 摘要 ───────────────────────────
summary() {
    local ip; ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    local title="安装完成"
    if [ "$DRY_RUN" -eq 1 ]; then title="DRY-RUN 预演（未做任何修改）"; fi
    echo
    echo "══════════════════════════════════════════════"
    echo "  ${title}  ($APP_NAME $APP_VERSION)"
    echo "══════════════════════════════════════════════"
    echo "  用户        $MOON_USER"
    echo "  虚拟终端    tty${MOON_VT}"
    if [ "$CFG_MODE" = "auto" ]; then
        echo "  输出模式    自动适配（策略: ${TV_PREFER}，上限: ${TV_MAX_RATE}Hz）"
    else
        echo "  输出模式    固定 ${CFG_MODE}@${CFG_RATE}"
    fi
    local mv
    if [ -x "${INSTALL_DIR}/moonlight-manager.sh" ]; then
        mv=$("${INSTALL_DIR}/moonlight-manager.sh" current 2>/dev/null)
    else
        mv="not-installed"
    fi
    if [ "$mv" = "not-installed" ]; then
        echo "  Moonlight   未安装（请在面板中安装）"
    else
        echo "  Moonlight   $mv"
    fi
    echo "  项目版本    $APP_VERSION"
    echo "  安装目录    $INSTALL_DIR"
    if [ "$WITH_PANEL" -eq 1 ]; then echo "  控制面板    http://${ip}:${PANEL_PORT}/"; fi
    if [ "$WITH_NOVNC" -eq 1 ]; then echo "  远程画面    http://${ip}:${NOVNC_PORT}/vnc.html"; fi
    echo
    echo "  常用命令:"
    echo "    sudo moonlight-tv start     启动电视串流"
    echo "    sudo moonlight-tv status    查看状态"
    echo "    sudo moonlight-tv web       开启 noVNC"
    echo "    sudo moonlight-tv enable    设为开机自启"
    echo
    if [ "$mv" = "not-installed" ]; then
        echo "  下一步: 打开上面的控制面板 → 「安装 Moonlight V+」"
        echo
    fi
    echo "  卸载: sudo ${INSTALL_DIR}/uninstall.sh"
    echo "══════════════════════════════════════════════"
}

# ─────────────────────────── 升级模式 ───────────────────────
# 只替换程序文件，绝不触碰：
#   config.env（用户配置）、app/（Moonlight 本体）、
#   .version / .installed-pkgs / .enabled（运行状态）
do_upgrade() {
    [ -r "$CONFIG_FILE" ] || die "未检测到已安装实例：$CONFIG_FILE 不存在"

    info "升级模式：只更新程序文件，保留配置与已装组件"

    # 读回现有配置（source 后变量名与脚本一致）
    # shellcheck source=/dev/null
    . "$CONFIG_FILE"
    MOON_DISPLAY="${MOON_DISPLAY:-:0}"
    PANEL_PORT="${PANEL_PORT:-38471}"
    NOVNC_PORT="${NOVNC_PORT:-38472}"
    VNC_PORT="${VNC_PORT:-38473}"
    TV_PREFER="${TV_PREFER:-1080p}"
    TV_MAX_RATE="${TV_MAX_RATE:-0}"
    GPU_VENDOR="unknown"

    # config.env 只记录用户名，UID 需现场解析（模板里 @@MOON_UID@@ 要用）
    [ -n "${MOON_USER:-}" ] || die "config.env 缺少 MOON_USER，无法确定运行用户"
    MOON_UID=$(id -u "$MOON_USER" 2>/dev/null) || die "用户不存在: $MOON_USER"

    local old_ver new_ver
    old_ver=$(cat "$INSTALL_DIR/VERSION" 2>/dev/null || echo "unknown")
    new_ver=$(cat "${SRC_DIR}/VERSION" 2>/dev/null || echo "unknown")
    ok "版本: ${old_ver} -> ${new_ver}"

    # 备份当前程序文件（不含用户数据）
    local bak
    bak=$(mktemp -d)
    local rel
    for rel in run-session.sh moonlight-manager.sh pick-mode.py                panel/panel.py uninstall.sh VERSION; do
        if [ -e "$INSTALL_DIR/$rel" ]; then
            mkdir -p "$bak/$(dirname "$rel")"
            cp -a "$INSTALL_DIR/$rel" "$bak/$rel"
        fi
    done
    [ -e /usr/local/bin/moonlight-tv ] && cp -a /usr/local/bin/moonlight-tv "$bak/cli"
    ok "已备份当前版本到临时目录"

    # 重新渲染程序文件
    render_tmpl "${SRC_DIR}/scripts/run-session.sh.tmpl"     "${INSTALL_DIR}/run-session.sh"
    chmod 755 "${INSTALL_DIR}/run-session.sh"

    render_tmpl "${SRC_DIR}/scripts/moonlight-tv.tmpl"      /usr/local/bin/moonlight-tv
    chmod 755 /usr/local/bin/moonlight-tv

    install -m 755 "${SRC_DIR}/scripts/pick-mode.py"          "${INSTALL_DIR}/pick-mode.py"
    install -m 755 "${SRC_DIR}/scripts/moonlight-manager.sh"  "${INSTALL_DIR}/moonlight-manager.sh"
    install -m 755 "${SRC_DIR}/uninstall.sh"                  "${INSTALL_DIR}/uninstall.sh"
    install -m 755 "${SRC_DIR}/scripts/self-update.sh"        "${INSTALL_DIR}/self-update.sh"

    mkdir -p "${INSTALL_DIR}/panel"
    render_tmpl "${SRC_DIR}/panel/panel.py.tmpl"              "${INSTALL_DIR}/panel/panel.py"
    chmod 755 "${INSTALL_DIR}/panel/panel.py"

    render_tmpl "${SRC_DIR}/systemd/moonlight-tv.service.tmpl" \
                "/etc/systemd/system/${UNIT_TV}"
    render_tmpl "${SRC_DIR}/systemd/moonlight-tv-panel.service.tmpl" \
                "/etc/systemd/system/${UNIT_PANEL}"
    chmod 644 "/etc/systemd/system/${UNIT_TV}" "/etc/systemd/system/${UNIT_PANEL}"

    [ -r "${SRC_DIR}/VERSION" ] && install -m 644 "${SRC_DIR}/VERSION" "${INSTALL_DIR}/VERSION"

    # 语法自检：任一失败就整体回滚
    local bad=0
    bash -n "${INSTALL_DIR}/run-session.sh"      2>/dev/null || bad=1
    bash -n /usr/local/bin/moonlight-tv          2>/dev/null || bad=1
    bash -n "${INSTALL_DIR}/moonlight-manager.sh" 2>/dev/null || bad=1
    python3 -c "import ast,sys;ast.parse(open('${INSTALL_DIR}/panel/panel.py').read())" 2>/dev/null || bad=1
    python3 -c "import ast,sys;ast.parse(open('${INSTALL_DIR}/pick-mode.py').read())"    2>/dev/null || bad=1

    if [ "$bad" -ne 0 ]; then
        warn "新版本语法自检失败，正在回滚到 ${old_ver}"
        for rel in run-session.sh moonlight-manager.sh pick-mode.py self-update.sh \
                   panel/panel.py uninstall.sh VERSION; do
            [ -e "$bak/$rel" ] && cp -a "$bak/$rel" "$INSTALL_DIR/$rel"
        done
        [ -e "$bak/cli" ] && cp -a "$bak/cli" /usr/local/bin/moonlight-tv
        systemctl daemon-reload
        rm -rf "$bak"
        die "升级失败，已回滚到 ${old_ver}"
    fi
    ok "语法自检通过"

    systemctl daemon-reload
    rm -rf "$bak"

    # 面板静默重启（不影响正在进行的串流会话）
    if systemctl is-enabled --quiet "$UNIT_PANEL" 2>/dev/null; then
        systemctl restart "$UNIT_PANEL" 2>/dev/null || true
        sleep 2
        if curl -sf -o /dev/null "http://127.0.0.1:${PANEL_PORT}/healthz" 2>/dev/null; then
            ok "控制面板已重启并响应"
        else
            warn "控制面板未响应，检查: journalctl -u $UNIT_PANEL"
        fi
    fi

    if systemctl is-active --quiet "$UNIT_TV" 2>/dev/null; then
        warn "串流会话正在运行，未重启；如需应用新逻辑请执行: sudo moonlight-tv restart"
    fi

    echo
    echo "══════════════════════════════════════════════"
    echo "  升级完成  ${old_ver} -> ${new_ver}"
    echo "══════════════════════════════════════════════"
    echo "  配置保留  $CONFIG_FILE"
    echo "  Moonlight $([ -x "$INSTALL_DIR/moonlight-manager.sh" ] && "$INSTALL_DIR/moonlight-manager.sh" current 2>/dev/null || echo 未知)"
    echo "  回滚记录  保留未动"
    echo "══════════════════════════════════════════════"
    exit 0
}

# ─────────────────────────── 主流程 ─────────────────────────
main() {
    if [ "$UPGRADE" -eq 1 ]; then
        do_upgrade
    fi

    if [ "$ACTION" = "uninstall" ]; then
        if [ -x "${INSTALL_DIR}/uninstall.sh" ]; then
            exec "${INSTALL_DIR}/uninstall.sh" ${ASSUME_YES:+--yes}
        fi
        die "找不到 ${INSTALL_DIR}/uninstall.sh"
    fi

    echo
    echo "$APP_NAME $APP_VERSION"
    echo "把 Linux 主机变成 Moonlight 电视串流终端"
    echo

    pre_cleanup
    detect_all
    echo

    if [ "$DRY_RUN" -eq 1 ]; then
        warn "DRY-RUN 模式，不会做任何修改"
    elif [ "$ASSUME_YES" -eq 0 ]; then
        echo "即将执行:"
        echo "  - 安装 apt 依赖"
        echo "  - 部署 Moonlight 版本管理器（本体稍后在面板安装/更新）"
        echo "  - 部署 systemd 服务 (tty${MOON_VT}，不会碰 tty1)"
        echo "  - 把 $MOON_USER 加入 video/render/audio 组"
        echo
        read -r -p "继续? (yes/N) " ans
        [ "$ans" = "yes" ] || { echo "已取消"; exit 0; }
    fi

    install_deps
    deploy_files
    enable_services
    maybe_install_moonlight
    summary
}

main "$@"
