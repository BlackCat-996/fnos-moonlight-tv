#!/usr/bin/env bash
#
#  fnos-moonlight-tv — 一键安装引导
#
#  用法（把 BlackShinex 换成你自己的 GitHub 用户名）：
#    curl -fsSL https://raw.githubusercontent.com/BlackShinex/fnos-moonlight-tv/main/get.sh | sudo bash
#
#  透传参数给 install.sh：
#    curl -fsSL .../get.sh | sudo bash -s -- --dry-run
#    curl -fsSL .../get.sh | sudo bash -s -- --with-moonlight latest
#
#  自建镜像 / 私有部署时可用环境变量覆盖：
#    MLK_REPO=user/repo MLK_REF=v0.1.0 curl ... | sudo -E bash
#
set -uo pipefail

REPO="${MLK_REPO:-BlackShinex/fnos-moonlight-tv}"
REF="${MLK_REF:-main}"

_c_i='\033[36m'; _c_o='\033[32m'; _c_w='\033[33m'; _c_e='\033[31m'; _c_0='\033[0m'
info() { printf "${_c_i}==>${_c_0} %s\n" "$*"; }
ok()   { printf "${_c_o}  ok${_c_0} %s\n" "$*"; }
warn() { printf "${_c_w}  !!${_c_0} %s\n" "$*" >&2; }
die()  { printf "${_c_e}  xx${_c_0} %s\n" "$*" >&2; exit 1; }

# 管道执行时 stdin 不是终端，install.sh 里的 read 会立即失败。
# 把 stdin 接回真实终端，保证交互确认正常。
if [ ! -t 0 ] && [ -e /dev/tty ]; then
    # 非交互环境下 /dev/tty 可能打不开（CI、ssh 无 pty）。
    # 先在一个子进程里试开，成功才真正重定向，否则静静跳过。
    if ( : < /dev/tty ) 2>/dev/null; then
        exec < /dev/tty
    fi
fi

[ "$(id -u)" -eq 0 ] || die "需要 root 权限：请用 sudo 运行"

command -v curl >/dev/null 2>&1 || die "缺少 curl，请先安装：apt install curl"
command -v tar  >/dev/null 2>&1 || die "缺少 tar，请先安装：apt install tar"

# 国内访问 GitHub 经常不稳，准备多个镜像回退。
# MLK_URL 可指定单一地址：内网自建源、离线测试都用它。
if [ -n "${MLK_URL:-}" ]; then
    SRC_LIST=("$MLK_URL")
else
    SRC_LIST=(
        "https://codeload.github.com/${REPO}/tar.gz/refs/heads/${REF}"
        "https://ghfast.top/https://codeload.github.com/${REPO}/tar.gz/refs/heads/${REF}"
        "https://gh-proxy.com/https://codeload.github.com/${REPO}/tar.gz/refs/heads/${REF}"
        "https://ghproxy.net/https://codeload.github.com/${REPO}/tar.gz/refs/heads/${REF}"
    )
fi

TMP=$(mktemp -d)
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

info "下载 fnos-moonlight-tv (${REPO}@${REF})"

DOWNLOADED=0
for url in "${SRC_LIST[@]}"; do
    host=$(printf '%s' "$url" | sed -E 's|https://([^/]+).*|\1|')
    printf '    尝试 %s ... ' "$host"
    if curl -fsSL --connect-timeout 12 --max-time 180 -o "$TMP/src.tar.gz" "$url" 2>/dev/null \
       && tar -tzf "$TMP/src.tar.gz" >/dev/null 2>&1; then
        echo "ok"
        DOWNLOADED=1
        break
    fi
    echo "失败"
done

[ "$DOWNLOADED" -eq 1 ] || die "所有下载源均不可用。请检查网络，或手动克隆仓库后运行 sudo ./install.sh"

info "解压"
tar -xzf "$TMP/src.tar.gz" -C "$TMP" 2>/dev/null || die "解压失败"
SRC_DIR=$(find "$TMP" -maxdepth 1 -type d -name '*fnos-moonlight-tv*' | head -1)
[ -n "$SRC_DIR" ] && [ -f "$SRC_DIR/install.sh" ] || die "包结构异常，未找到 install.sh"
ok "解压到 $SRC_DIR"

chmod +x "$SRC_DIR/install.sh"

info "开始安装"
echo
"$SRC_DIR/install.sh" "$@"
rc=$?

echo
if [ "$rc" -eq 0 ]; then
    ok "环境部署完成"
else
    warn "安装器退出码 $rc"
fi
exit "$rc"
