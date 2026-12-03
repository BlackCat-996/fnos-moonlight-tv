# Moonlight TV for fnOS

把飞牛 NAS 变成一台 Moonlight 电视串流终端：NAS 用 HDMI 接电视，电视上直接玩 PC 上的游戏，**不需要在 NAS 上装桌面环境**。

飞牛应用（FPK），装进应用中心；面板里安装和更新 Moonlight，一键启停串流。

![面板](docs/panel.webp)

## 原理

```
飞牛面板 ──► systemd 会话单元
                 │
                 ├─ Xorg        独占一个空闲虚拟终端（tty7–tty12），不碰 tty1
                 ├─ 分辨决策     读电视 EDID，按策略挑模式
                 ├─ pulseaudio  默认输出切到 HDMI
                 ├─ openbox     提供全屏窗口状态
                 └─ Moonlight V+ 全屏输出到 HDMI，音频走电视
```

用独占虚拟终端而不是常驻桌面：开机后 NAS 的本地控制台、SSH、存储服务都不受影响，串流只在需要时占用一块虚拟屏幕。

## 安装

1. 下载 `moonlight-tv-1.1.2-x86.fpk`，飞牛应用中心 → 手动安装
2. 打开面板，若出现「缺少运行组件」，点一次安装（apt 装 12 个包，约 10 秒）
3. 点「安装 Moonlight」，从 GitHub 拉 Moonlight V+（约 273 MB）
4. 点「启动串流」

卸载在应用中心完成：程序目录与 systemd 单元会被清掉，`/vol1/@appdata/moonlight-tv` 里的 Moonlight 本体保留，重装不用重新下载。

## 分辨率

先说清楚一件事：**这里调的是 NAS 输出到电视的画面分辨率，不是串流分辨率。** 串流分辨率由电视上的 Moonlight 客户端在连接时自己决定，NAS 这块虚拟屏幕只是它的上限。想串 4K，先让这块屏幕至少是 4K。

默认策略是 `auto`：每次启动都重新读电视 EDID 现算 —— 先保证刷新率不低于 60Hz，在这一档里取分辨率最高的，同一分辨率再取最高刷新率。

所以换电视不用改任何配置：

| 电视能力 | `auto` 的结果 |
| --- | --- |
| 4K 只有 30Hz，1080p 有 120Hz | 1920×1080 @ 120Hz |
| 4K 有 60Hz | 3840×2160 @ 60Hz |
| 只有 1080p | 1920×1080 @ 最高刷新率 |
| 只有 4K 30Hz | 3840×2160 @ 30Hz |

不想用 `auto` 时，在面板「电视分辨率」里直接选 `4K` / `2K` / `1080p` / `720p`，右侧「刷新率上限」可选 `不限` / `30` / `60` / `120` / `144`。选了电视不支持的那一档会自动降级到最佳模式，并在诊断日志里写明降级原因。

改动写在 `/vol1/@appdata/moonlight-tv/config.env`，也可以用文本编辑器直接改：

```sh
TV_PREFER=auto     # auto | 2160p | 1440p | 1080p | 720p（另兼容 native / max-refresh）
TV_MAX_RATE=0      # 刷新率上限，0 为不限
```

正在串流时改分辨率不会立即生效 —— 中途切模式会直接断流，需要重新启动串流。

实测（1080p 电视，EDID 里 4K 只给 24/25/30Hz）：

| 策略 | 结果 |
| --- | --- |
| `auto` + 不限 | 1920×1080 @ 120Hz |
| `auto` + 上限 60 | 1920×1080 @ 60Hz |
| `2160p` + 不限 | 3840×2160 @ 30Hz |
| `720p` + 不限 | 1280×720 @ 60Hz |

## 面板

- **启动 / 停止串流**：起一个 X 会话跑 Moonlight，停止时切回原来的虚拟终端
- **电视分辨率**：`自动` / `4K` / `2K` / `1080p` / `720p`，可配刷新率上限（改的是输出到电视的画面）
- **Moonlight V+**：安装、更新、检查更新（版本号来自 GitHub releases）
- **开机自启**：串流会话随系统启动
- **远程画面**：x11vnc + noVNC，没有键鼠的电视也能完成配对

## 目录

| 路径 | 内容 |
| --- | --- |
| `/vol1/@appcenter/moonlight-tv` | 程序文件（随包替换） |
| `/vol1/@appdata/moonlight-tv` | Moonlight 本体、日志、`config.env` |
| `http://<NAS>:38471` | 面板 |

## 前提

- 飞牛 OS 1.1.3100+，x86
- 电视或显示器接在 NAS 的 HDMI / DP 上
- 局域网里有 Sunshine 服务端

## 已知限制

- Moonlight V+ 上游只提供 AppImage，首次安装要下 273 MB
- 面板监听 `0.0.0.0:38471`，局域网内可直接访问，没有额外鉴权
- 要在电视前用鼠标键盘操作 Moonlight，得把 USB 鼠标键盘（或 2.4G 接收器）插到 NAS 上；没有键鼠时可以用手柄导航，或用面板的「远程画面」
- 卸载不清理 apt 装进去的运行组件（`xinit`、`openbox` 等），它们是系统级软件包

## 自行构建

需要一台装有 `fnpack` 的飞牛主机：

```sh
sh build.sh            # 产物在 ./moonlight-tv-<version>-x86.fpk
sh build.sh /tmp/out   # 或指定输出目录
```

构建前会跑 `sh -n` 与 Python 语法检查，并把 `cmd/install_init` 等 8 个钩子脚本生成出来。

## 致谢

- [qiin2333/moonlight-qt](https://github.com/qiin2333/moonlight-qt) — Moonlight V+
- [AlkaidLab/foundation-sunshine](https://github.com/AlkaidLab/foundation-sunshine) — Sunshine 基地版

## 许可

MIT
