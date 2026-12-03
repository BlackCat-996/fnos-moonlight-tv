#!/bin/sh
# 构建 .fpk。在装有 fnpack 的飞牛主机上执行：sh build.sh [输出目录]
set -eu

source_dir="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
output_dir="${1:-$PWD}"
mkdir -p "$output_dir"
output_dir="$(CDPATH='' cd -- "$output_dir" && pwd)"

staging="$(mktemp -d)"
trap 'rm -rf -- "${staging:-}"' EXIT

# 只把运行期需要的文件打进包
cp -R "$source_dir/app" "$source_dir/cmd" "$source_dir/config" \
      "$source_dir/manifest" "$source_dir/ICON.PNG" "$source_dir/ICON_256.PNG" \
      "$staging/"

cd "$staging"

# 脚本统一可执行 + 语法自检
chmod 755 cmd/main
sh -n cmd/main
for f in hdmi session novnc; do
    chmod 755 "app/bin/$f"
    sh -n "app/bin/$f"
done
chmod 755 app/bin/moonlight-manager.sh app/bin/bridge.py app/bin/pick-mode.py
bash -n app/bin/moonlight-manager.sh
/usr/bin/python3 -c "import ast;ast.parse(open('app/bin/bridge.py').read())"
/usr/bin/python3 -c "import ast;ast.parse(open('app/bin/pick-mode.py').read())"

# 飞牛框架会以这些名字调用 cmd/<hook>，统一转给 cmd/main
for hook in install_init install_callback upgrade_init upgrade_callback \
            uninstall_init uninstall_callback config_init config_callback; do
    printf '#!/bin/sh\nexec "$(dirname "$0")/main" %s "$@"\n' "$hook" >"cmd/$hook"
    chmod 755 "cmd/$hook"
done

fnpack build

# 去掉可能混进来的 \r：在 Windows 上编辑过 manifest 会变成 CRLF，
# 那样版本号会带一个回车，产物名就成了 "moonlight-tv-1.1.1\r-x86.fpk"
version="$(awk -F '[[:space:]]*=[[:space:]]*' '$1 == "version" { print $2 }' manifest | tr -d '\r\n')"
artifact="moonlight-tv-${version}-x86.fpk"
mv moonlight-tv.fpk "$output_dir/$artifact"

cd "$output_dir"
sha256sum "$artifact" >"$artifact.sha256"
echo
echo "构建完成: $output_dir/$artifact"
ls -lh "$artifact"
cat "$artifact.sha256"
