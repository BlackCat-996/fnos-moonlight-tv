#!/usr/bin/env bash
#
# fnos-moonlight-tv — Moonlight 引擎管理器
# 负责：查询版本、安装、更新。安装器只部署运行环境，本体由这里管理。
#
# 用法:
#   moonlight-manager current          当前已安装版本
#   moonlight-manager latest           远端最新版本
#   moonlight-manager versions         可用版本列表（带 1 小时缓存）
#   moonlight-manager install <ver>    安装指定版本
#   moonlight-manager update           更新到最新
#   moonlight-manager ensure           未安装则装最新
set -uo pipefail

PKG_HOME="${PKG_HOME:-/vol1/@appcenter/moonlight-tv}"
STATE_DIR="${PKG_VAR:-/vol1/@appdata/moonlight-tv}"
INSTALL_DIR="$STATE_DIR/moonlight"
APP="$INSTALL_DIR/AppRun"
STATE="$STATE_DIR/.task-state"
CACHE="$STATE_DIR/.releases-cache"
REPO="qiin2333/moonlight-qt"
FALLBACK_VERSION="v6.5.11"

detect_arch() {
    case "$(uname -m)" in
        x86_64)        echo "x86_64" ;;
        aarch64|arm64) echo "aarch64" ;;
        *)             echo "" ;;
    esac
}

current_version() {
    if [ ! -x "$APP" ]; then
        echo "not-installed"
        return
    fi
    # 优先读安装时写入的版本文件：APP --version 需要可用的显示环境，
    # 在没有 X 的服务器上会拿不到版本号。
    if [ -r "$STATE_DIR/.moonlight-version" ]; then
        head -1 "$STATE_DIR/.moonlight-version"
        return
    fi
    # 回退：直接从 AppImage 目录里的构建信息推断
    local v
    v=$(strings "$APP" 2>/dev/null | grep -oE '^v?[0-9]+\.[0-9]+\.[0-9]+$' | head -1)
    echo "${v:-installed}"
}

# 走 302 redirect，不消耗 GitHub API 配额
latest_version() {
    local loc
    loc=$(curl -sI -m 8 --connect-timeout 8 \
          "https://github.com/${REPO}/releases/latest" 2>/dev/null \
          | grep -i '^location:' | tr -d '\r' | awk '{print $2}' | head -1)
    case "$loc" in
        */tag/*) basename "$loc" ;;
        *)       echo "$FALLBACK_VERSION" ;;
    esac
}

# 版本列表，带 1 小时本地缓存（GitHub API 匿名限流 60 次/小时）
list_versions() {
    if [ -r "$CACHE" ]; then
        local age=$(( $(date +%s) - $(stat -c %Y "$CACHE" 2>/dev/null || echo 0) ))
        if [ "$age" -lt 3600 ]; then
            cat "$CACHE"
            return
        fi
    fi

    local out
    out=$(curl -fsSL --connect-timeout 10 \
          "https://api.github.com/repos/${REPO}/releases?per_page=20" 2>/dev/null \
          | grep -oE '"tag_name"[[:space:]]*:[[:space:]]*"[^"]+"' \
          | sed -E 's/.*"([^"]+)"$/\1/' | head -20)

    # API 失败（限流/断网）时退化为只给最新版，保证功能不断
    if [ -z "$out" ]; then
        out=$(latest_version)
    fi

    printf '%s\n' "$out" > "$CACHE" 2>/dev/null || true
    printf '%s\n' "$out"
}

# ── 进度状态（供面板轮询）──
task_update() { printf '%s|%s|%s\n' "$1" "$2" "$3" > "$STATE.tmp" 2>/dev/null \
                && mv "$STATE.tmp" "$STATE"; }
task_fail()   { printf 'error|%s|%s\n' "$1" "$2" > "$STATE"; }

do_install() {
    local ver="$1"
    [ -n "$ver" ] || { task_fail 0 "缺少版本号"; return 1; }

    local a; a=$(detect_arch)
    if [ -z "$a" ]; then
        task_fail 0 "不支持的架构: $(uname -m)（仅提供 x86_64 / aarch64）"
        return 1
    fi

    local asset="Moonlight-VPlus-${ver#v}-${a}.AppImage"
    local url="https://github.com/${REPO}/releases/download/${ver}/${asset}"
    local tmp; tmp=$(mktemp -d)

    task_update 8 1 "正在下载 ${asset}"

    if ! curl -fL --retry 2 --retry-delay 2 --connect-timeout 15 \
              -o "$tmp/ml.AppImage" "$url" 2>"$tmp/curl.err"; then
        local e; e=$(tail -2 "$tmp/curl.err" 2>/dev/null | tr '\n' ' ')
        task_fail 10 "下载失败: ${e:-网络错误或版本不存在}"
        rm -rf "$tmp"
        return 1
    fi
    chmod +x "$tmp/ml.AppImage"

    task_update 65 1 "正在解包"
    if ! ( cd "$tmp" && ./ml.AppImage --appimage-extract >/dev/null 2>&1 ); then
        task_fail 65 "解包失败（较老的 AppImage runtime 需装 libfuse2）"
        rm -rf "$tmp"
        return 1
    fi

    task_update 88 1 "正在部署"
    rm -rf "$INSTALL_DIR.bak"
    if [ -d "$INSTALL_DIR" ]; then
        mv "$INSTALL_DIR" "$INSTALL_DIR.bak" || true
    fi
    if ! mv "$tmp/squashfs-root" "$INSTALL_DIR"; then
        task_fail 88 "部署失败：无法写入 $STATE_DIR"
        rm -rf "$tmp"
        return 1
    fi
    rm -rf "$tmp"

    # AppImage 以 root 解包会得到 700 权限的目录，放开读取/执行权限，
    # 否则启动时报 "AppRun: Permission denied"。
    chmod -R a+rX "$INSTALL_DIR" 2>/dev/null || true

    printf '%s\n' "$ver" > "$STATE_DIR/.moonlight-version" 2>/dev/null || true
    task_update 100 0 "已安装 ${ver}"
    return 0
}

case "${1:-}" in
    repo)         printf 'https://github.com/%s\n' "$REPO" ;;
    asset)        # 打印当前架构对应的资产名（面板显示"将要下载什么"）
        a=$(detect_arch)
        v="${2:-$(latest_version)}"
        v="${v#v}"
        if [ -z "$a" ]; then
            echo "unsupported"
        else
            printf 'Moonlight-VPlus-%s-%s.AppImage\n' "$v" "$a"
        fi
        ;;
    current)      current_version ;;
    latest)       latest_version ;;
    versions)     list_versions ;;
    install)      do_install "${2:-}" ;;
    update)       do_install "$(latest_version)" ;;
    ensure)
        if [ "$(current_version)" = "not-installed" ]; then
            do_install "$(latest_version)"
        else
            echo "already installed"
        fi
        ;;
    *)
        echo "用法: $0 {current|latest|versions|repo|asset|install <ver>|update|ensure}" >&2
        exit 1
        ;;
esac
