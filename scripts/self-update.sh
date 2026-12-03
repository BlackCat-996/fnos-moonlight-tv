#!/usr/bin/env bash
#
# self-update.sh — 项目自身的更新（不是 Moonlight 本体的更新）
#
# 用法:
#   self-update.sh check      检查是否有新版本
#   self-update.sh apply      下载并应用更新（保留配置与已装组件）
#   self-update.sh version    显示当前版本
#
# 更新范围：
#   ✅ 程序文件（run-session.sh / CLI / pick-mode.py / manager / panel / systemd unit / uninstall.sh）
#   ❌ config.env        用户配置
#   ❌ app/              Moonlight 本体
#   ❌ .version          Moonlight 版本号
#   ❌ .installed-pkgs   回滚记录
#   ❌ .enabled          启停开关
#
set -uo pipefail

SELF_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
INSTALL_DIR="$SELF_DIR"
CONFIG="$INSTALL_DIR/config.env"
VERSION_FILE="$INSTALL_DIR/VERSION"
FALLBACK_REPO="BlackShinex/fnos-moonlight-tv"

_c_i='\033[36m'; _c_o='\033[32m'; _c_w='\033[33m'; _c_e='\033[31m'; _c_0='\033[0m'
info() { printf "${_c_i}==>${_c_0} %s\n" "$*"; }
ok()   { printf "${_c_o}  ok${_c_0} %s\n" "$*"; }
warn() { printf "${_c_w}  !!${_c_0} %s\n" "$*" >&2; }
die()  { printf "${_c_e}  xx${_c_0} %s\n" "$*" >&2; exit 1; }

current_version() {
    if [ -r "$VERSION_FILE" ]; then
        tr -d '[:space:]' < "$VERSION_FILE"
    else
        echo "unknown"
    fi
}

# 仓库地址：优先读 config.env 里的 PROJECT_REPO，便于自建/私有部署
project_repo() {
    if [ -r "$CONFIG" ]; then
        local r
        r=$(grep -E '^PROJECT_REPO=' "$CONFIG" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"')
        [ -n "${r:-}" ] && { printf '%s' "$r"; return; }
    fi
    printf '%s' "$FALLBACK_REPO"
}

# 远端版本：走 raw.githubusercontent.com 取 VERSION 文件，
# 不消耗 GitHub API 配额，也不会被限流
# 解析出实际可用的仓库地址：
# config.env 里存的是安装时的地址，项目迁移后可能失效，
# 这里探测一次并回退到编译进脚本的当前地址。
resolve_repo() {
    local repo r
    repo=$(project_repo)
    if [ "$repo" = "$FALLBACK_REPO" ]; then
        printf '%s' "$repo"
        return
    fi
    r=$(curl -fsSL --connect-timeout 6 --max-time 15 \
        "https://raw.githubusercontent.com/${repo}/main/VERSION" 2>/dev/null \
        | tr -d '[:space:]')
    if [ -n "$r" ]; then
        printf '%s' "$repo"
    else
        printf '配置的仓库地址已失效，回退到 %s\n' "$FALLBACK_REPO" >&2
        printf '%s' "$FALLBACK_REPO"
    fi
}

remote_version() {
    local repo ver
    repo=$(resolve_repo)

    # 优先读 releases/latest 的 302 跳转。
    # raw.githubusercontent.com 有 CDN 缓存，刚发布的版本号可能几分钟内读不到旧值，
    # 而 release 的 latest 跳转是实时的。
    ver=$(curl -sI --connect-timeout 8 --max-time 15 \
        "https://github.com/${repo}/releases/latest" 2>/dev/null \
        | grep -i '^location:' | tr -d '\r' | awk -F/ '{print $NF}')
    ver="${ver#v}"

    # 还没有任何 release 时回退到仓库里的 VERSION 文件
    if [ -z "$ver" ]; then
        ver=$(curl -fsSL --connect-timeout 8 --max-time 20 \
            "https://raw.githubusercontent.com/${repo}/main/VERSION" 2>/dev/null \
            | tr -d '[:space:]')
    fi

    printf '%s' "$ver"
}

# 语义化版本比较：$1 > $2 返回 0
version_gt() {
    [ "$1" = "$2" ] && return 1
    local IFS='.'
    # shellcheck disable=SC2206
    local a=($1) b=($2)
    local i x y
    for i in 0 1 2; do
        x="${a[$i]:-0}"; y="${b[$i]:-0}"
        [ "$x" -gt "$y" ] 2>/dev/null && return 0
        [ "$x" -lt "$y" ] 2>/dev/null && return 1
    done
    return 1
}

do_check() {
    local cur rem
    cur=$(current_version)
    info "当前版本: $cur"
    rem=$(remote_version)
    if [ -z "$rem" ]; then
        warn "无法获取远端版本（网络或仓库地址问题）"
        warn "仓库: $(project_repo)"
        return 2
    fi
    info "远端版本: $rem"

    if [ "$cur" = "$rem" ]; then
        ok "已是最新版本"
        return 1
    fi
    if version_gt "$rem" "$cur"; then
        ok "发现新版本: $cur -> $rem"
        return 0
    fi
    warn "本地版本 ($cur) 比远端 ($rem) 新，可能是开发版"
    return 1
}

do_apply() {
    [ "$(id -u)" -eq 0 ] || die "需要 root 权限：请用 sudo 运行"

    local cur rem
    cur=$(current_version)
    rem=$(remote_version)
    [ -n "$rem" ] || die "无法获取远端版本，检查网络后重试"

    if [ "$cur" = "$rem" ] && [ "${1:-}" != "--force" ]; then
        ok "已是最新版本 ($cur)，无需更新"
        return 1
    fi

    info "从 $cur 更新到 $rem"
    local repo; repo=$(resolve_repo)

    local tmp
    tmp=$(mktemp -d)
    # trap 在脚本退出时执行，那时 local 变量已出作用域，
    # set -u 下会报 "tmp: unbound variable"，用 ${tmp:-} 兜底
    trap 'rm -rf "${tmp:-}"' EXIT

    # 多源回退下载
    local urls=(
        "https://codeload.github.com/${repo}/tar.gz/refs/heads/main"
        "https://ghfast.top/https://codeload.github.com/${repo}/tar.gz/refs/heads/main"
        "https://gh-proxy.com/https://codeload.github.com/${repo}/tar.gz/refs/heads/main"
    )
    local got=0 u
    for u in "${urls[@]}"; do
        printf '    尝试 %s ... ' "$(printf '%s' "$u" | sed -E 's|https://([^/]+).*|\1|')"
        if curl -fsSL --connect-timeout 12 --max-time 180 -o "$tmp/src.tar.gz" "$u" 2>/dev/null \
           && tar -tzf "$tmp/src.tar.gz" >/dev/null 2>&1; then
            echo ok
            got=1
            break
        fi
        echo 失败
    done
    [ "$got" -eq 1 ] || die "所有下载源均不可用"

    tar -xzf "$tmp/src.tar.gz" -C "$tmp" 2>/dev/null || die "解压失败"
    local src
    src=$(find "$tmp" -maxdepth 1 -type d -name '*fnos-moonlight-tv*' | head -1)
    [ -n "$src" ] && [ -f "$src/install.sh" ] || die "包结构异常，未找到 install.sh"

    # GitHub 归档里的执行位取决于仓库记录的 file mode。
    # 即便仓库里补过 mode，也在这里兜底一次，避免因权限缺失而中断更新。
    chmod +x "$src/install.sh" 2>/dev/null || true

    # 校验下载到的版本与预期一致，避免更新到意外的内容
    local got_ver
    got_ver=$(tr -d '[:space:]' < "$src/VERSION" 2>/dev/null || echo "")
    if [ -n "$got_ver" ] && [ "$got_ver" != "$rem" ]; then
        warn "下载到的版本 ($got_ver) 与远端声明 ($rem) 不一致"
        warn "可能遇到 CDN 缓存，请稍后重试"
        return 1
    fi

    info "执行升级"
    "$src/install.sh" --upgrade
}

case "${1:-}" in
    check)    do_check ;;
    apply)    do_apply "${2:-}" ;;
    version)  current_version ;;
    "")
        info "检查更新"
        if do_check; then
            echo
            info "执行 sudo $0 apply 进行更新"
        fi
        ;;
    *)
        echo "用法: $0 {check|apply|version}" >&2
        exit 1
        ;;
esac
