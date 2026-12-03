# fnos-moonlight-tv

> 飞牛OS / Debian / Ubuntu 一键把主机变成 Moonlight 电视串流终端

把一台无桌面 Linux 主机变成**开机即用的 Moonlight 串流终端**——HDMI 直连电视，核显硬解，全屏无鼠标箭头，同时还能当文件服务器用。

为 NAS / 迷你主机 / 闲置电脑设计，已在 **fnOS（飞牛OS）** 上完整验证；Debian 12 / Ubuntu 22.04+ 同样适用（脚本按 Debian 系 apt 包名编写）。

```
HDMI 电视 ←── 本机 Xorg + Moonlight 全屏
                    ↑
              核显 VA-API 硬解
                    ↑
              千兆内网
                    ↑
        游戏主机 (Windows + Sunshine)
```

## 设计原则：环境与本体分离

安装器**只部署运行环境**（X / 音频 / systemd / 控制面板），**不下载 Moonlight 本体**。
Moonlight 是独立的可替换组件，装不装、什么时候更新，都由你决定：

```
install.sh  ──→  部署环境（几秒钟，无大文件下载）
                     ↓
              打开控制面板
                     ↓
              安装最新版 / 更新到最新
```

这样拆开的好处：

- **起步快**：环境部署几秒完成，不用先等 93 MB 的客户端下载
- **升级不动环境**：Moonlight 更新只替换它自己，不碰 X、音频、systemd 配置
- **环境重装不影响组件**：重跑安装器时已装的 Moonlight 原样保留
- **离线可用**：可以先把网络环境准备好，再到面板里安装
- **需要旧版本时仍可回退**：面板只做最新版，回退走命令行（见下文）

## 特性

- **零硬编码安装器**：用户、虚拟终端、分辨率、端口、GPU 驱动全部自动探测，任意项可覆盖
- **不碰系统控制台**：自动避开被占用的 VT（getty 登录页、其他 X 会话）
- **开箱即全屏**：自带 openbox + per-app 全屏规则，解决裸 X 下 Qt 无法全屏的经典问题
- **音频自动路由**：拉起 PulseAudio 并自动选中 HDMI sink
- **Web 控制面板**：安装/更新 Moonlight、启停会话、查看状态，手机也能用
- **浏览器远程画面**：内置 x11vnc + noVNC，没有键鼠也能配对和调参
- **可完全回滚**：安装时记录新增的 apt 包，卸载时精确还原

## 支持的平台

| 发行版 | 状态 |
|---|---|
| fnOS（飞牛OS） | ✅ 已验证 |
| Debian 12 / Ubuntu 22.04+ | ✅ 理论可行，未逐一测试 |
| 其他 systemd 发行版 | ⚠️ 需自行调整 apt 包名 |

**GPU 解码**：Intel（VA-API）、AMD（VA-API）开箱即用；NVIDIA 需自行安装驱动。

## 快速开始

### 方式一：一行命令（推荐）

先把飞牛的 SSH 打开（设置 → 系统设置 → 远程访问 → 开启 SSH），然后用任意终端连上去：

```bash
ssh 你的用户名@你的飞牛IP
```

登录后粘贴这一行（把 `<you>` 换成你的 GitHub 用户名）：

```bash
curl -fsSL https://raw.githubusercontent.com/BlackShinex/fnos-moonlight-tv/main/get.sh | sudo bash
```

国内网络会自动回退到镜像源（ghfast / gh-proxy / ghproxy）。

### 方式二：手动克隆

```bash
git clone https://github.com/BlackShinex/fnos-moonlight-tv.git
cd fnos-moonlight-tv

# 先看它打算做什么（不做任何修改）
sudo ./install.sh --dry-run

# 正式安装环境
sudo ./install.sh
```

安装完成后打开控制面板：

```
http://<主机IP>:38471/
```

在「Moonlight V+ 引擎」卡片里点 **安装最新版**，几秒后即完成。

然后：

```bash
sudo moonlight-tv start     # 启动电视串流（需显示设备已接入）
sudo moonlight-tv enable    # 设为开机自启
```

需要在无人值守场景一次装好，可以跳过面板：

```bash
sudo ./install.sh --with-moonlight latest
```

## 端口

默认使用 5 位不常用端口，避免与 NAS 上其他服务冲突（冲突时会自动递增）：

| 端口 | 用途 | 暴露范围 |
|---|---|---|
| **38471** | Web 控制面板 | 0.0.0.0 |
| **38472** | noVNC（websockify） | 0.0.0.0 |
| **38473** | x11vnc | 127.0.0.1（仅本地） |

> ⚠️ 控制面板和 noVNC **默认无认证**，仅适合家庭内网。需要加密时把它们绑到 `127.0.0.1`，再走 SSH 隧道：
> ```bash
> ssh -L 38471:127.0.0.1:38471 -L 38472:127.0.0.1:38472 user@host
> ```

## Moonlight V+ 管理

面板只提供两个动作：**安装最新版**、**更新到最新**。不做版本选择——普通用户用不上，
而且「最新版」通过 GitHub Release 的 302 redirect 判定，**完全不消耗 API 配额**，不会触发限流。

```
未安装  →  [安装最新版 v6.5.11]
有新版  →  [更新到 v6.5.12]
已最新  →  [已是最新版本]   （按钮禁用）
```

面板上同时显示：

| 字段 | 说明 |
|---|---|
| 已装版本 | 当前运行的版本 |
| 远端最新 | GitHub 上的最新 tag |
| 下载来源 | `qiin2333/moonlight-qt`（可点击跳转） |
| 资产文件 | 按当前架构匹配出的具体文件，如 `Moonlight-VPlus-6.5.11-x86_64.AppImage` |

命令行保留完整能力，给需要**回退到旧版本**的高级用户：

```bash
sudo /opt/moonlight-tv/moonlight-manager.sh current            # 当前版本
sudo /opt/moonlight-tv/moonlight-manager.sh latest             # 远端最新
sudo /opt/moonlight-tv/moonlight-manager.sh versions           # 全部可用版本
sudo /opt/moonlight-tv/moonlight-manager.sh install v6.5.10    # 装指定版本（回退）
sudo /opt/moonlight-tv/moonlight-manager.sh update             # 更新到最新
```

## 常用命令

```bash
sudo moonlight-tv start         # 启动会话
sudo moonlight-tv stop          # 停止会话（回到本地控制台）
sudo moonlight-tv quit          # 退出串流回主界面（Ctrl+Alt+Shift+Q）
sudo moonlight-tv quit --kill   # 卡死时强制结束
sudo moonlight-tv web           # 开启 noVNC 浏览器调试通道
sudo moonlight-tv web stop      # 关闭
sudo moonlight-tv log           # 查看服务与 Xorg 日志
sudo moonlight-tv hosts         # 扫描局域网 Sunshine 主机
```

### 串流中如何退出

| 输入设备 | 操作 |
|---|---|
| 手柄 | `Start + Select + LB + RB`（可在设置里改） |
| 键盘 | `Ctrl+Alt+Shift+Q` |
| 无输入设备 | 浏览器打开控制面板点「退出串流」 |
| SSH | `sudo moonlight-tv quit` |

## 配置

所有可调项集中在 `/opt/moonlight-tv/config.env`：

```bash
TV_MODE=auto             # auto=每次启动自适应，或写死 1920x1080
TV_RATE=auto             # 配合固定 TV_MODE 使用
TV_PREFER=1080p          # auto 策略: native / 1080p / 720p / max-refresh
TV_MAX_RATE=0            # 刷新率上限，0 表示不限
LIBVA_DRIVER_NAME_OVERRIDE=   # 留空自动探测；Intel Gen12+ 填 iHD，Gen9 填 i965
SUNSHINE_URL=https://192.168.1.10:47990   # 面板上的 Sunshine 快捷入口（可选）
```

改完 `sudo moonlight-tv restart` 生效。

## 项目自身更新

面板上有「项目自身」卡片，显示当前版本并可检查更新。命令行等价操作：

```bash
sudo /opt/moonlight-tv/self-update.sh check     # 检查是否有新版本
sudo /opt/moonlight-tv/self-update.sh apply     # 下载并应用更新
sudo /opt/moonlight-tv/self-update.sh version   # 当前版本
```

**更新只替换程序文件**，以下内容一律不动：

| 保留项 | 说明 |
|---|---|
| `config.env` | 你的全部配置 |
| `app/` | 已安装的 Moonlight V+ 本体（273 MB，不会重下） |
| `.version` | Moonlight 版本号 |
| `.installed-pkgs` | apt 回滚记录 |
| `.enabled` | 会话启停开关 |

更新流程：

```
下载新版本 tarball（多镜像回退）
  → 备份当前程序文件到临时目录
  → 重新渲染模板
  → 语法自检（bash -n / Python ast）
  → 失败则整体回滚到旧版本
  → daemon-reload + 重启面板
```

串流会话正在运行时**不会被重启打断**，新逻辑在下次 `moonlight-tv restart` 时生效。

版本号判定走 `raw.githubusercontent.com` 读取仓库根目录的 `VERSION` 文件，不消耗 GitHub API 配额。

默认 `TV_MODE=auto`。**每次会话启动都会重新读取电视的 EDID**，按策略重新决策，
所以你换一台分辨率或刷新率不同的电视，拔插后直接 `restart` 就行，不需要改任何配置。

四种策略：

| 策略 | 行为 | 适合 |
|---|---|---|
| `native` | 跟随电视原生分辨率 + 原生刷新率 | 想让画面完全交给电视决定 |
| `1080p`（默认） | 优先 1920×1080，取该分辨率下最高刷新率 | 串流场景性价比最高 |
| `720p` | 优先 1280×720 | 老电视、低带宽 |
| `max-refresh` | 在常见 16:9 分辨率里取刷新率最高的 | 追求高帧率 |

`TV_MAX_RATE` 用来给刷新率封顶。例如电视支持 120Hz 但你想稳一点：

```bash
TV_PREFER=1080p
TV_MAX_RATE=60      # 结果 1920x1080@60
```

不设上限（`0`）则是 1920×1080@120。

**选不出来也没关系**：如果策略指定的分辨率电视不支持（比如配了 1080p 但电视只到 720p），
会自动退回该电视的原生分辨率；如果连模式设置都失败，则沿用 EDID 默认模式——不会黑屏。

实际生效的值会写进启动日志，方便排查：

```
auto 策略 1080p（上限 0Hz）-> 1920x1080@120.00Hz
output HDMI-2 -> 1920x1080@120.00Hz
实际生效: 1920x1080@120Hz
```

### 关于分辨率与刷新率

串流场景下**帧率比分辨率重要**。以常见的 HDMI 1.4 平台为例：

| 输出 | 可用刷新率 | 串流体验 |
|---|---|---|
| 3840×2160 | 仅 24–30 Hz | 明显卡顿 |
| 1920×1080 | 60 / 120 Hz | 流畅 |

很多 4K 电视的 HDMI 口默认是 1.4 兼容模式，需要在电视设置里开启「HDMI 增强 / UHD Color」才能协商到 4K60。用 `xrandr` 可以验证实际能力：

```bash
DISPLAY=:0 xrandr | grep -A20 ' connected'
```

## 工作原理

安装器会：

1. 探测用户名（`$SUDO_USER`）、空闲 VT、已连接的显示输出、GPU 厂商
2. 从 EDID 推荐分辨率（优先 1080p，串流性价比最高）
3. 安装 Xorg 最小集 + openbox + PulseAudio + 可选组件
4. 生成会话 unit、CLI、Web 面板、Moonlight 版本管理器
5. 把用户加入 `video` / `render` / `audio` 组

运行时 `run-session.sh` 的顺序：

```
检查 Moonlight 已安装
  → 检查显示输出 connected
  → Xorg :0 vt<N>（root 持有 DRM master，-ac 允许降权客户端连接）
  → xrandr 设置分辨率/刷新率
  → xset 关屏保/DPMS
  → pulseaudio + 默认 sink = HDMI
  → openbox 窗口管理器
  → unclutter 隐藏光标
  → Moonlight 全屏
```

## 卸载

```bash
sudo /opt/moonlight-tv/uninstall.sh
# 或保留 apt 包
sudo /opt/moonlight-tv/uninstall.sh --keep-pkgs
```

卸载器会停服务、删文件、还原组权限、按安装记录精确 purge 新增的包。

## 故障排查

**启动会话后日志提示「Moonlight V+ 尚未安装」**
环境装好了但本体还没装。打开控制面板安装，或：
```bash
sudo /opt/moonlight-tv/moonlight-manager.sh install latest
```

**启动后电视黑屏**
```bash
sudo moonlight-tv log
sudo tail -30 /var/log/moonlight-tv-xorg.log
```
最常见原因是服务启动时显示设备还没有 `connected`——先开电视，再 `start`。

**能显示但没声音**
```bash
sudo -u <user> XDG_RUNTIME_DIR=/run/user/$(id -u <user>) pactl list short sinks
```
确认存在 `hdmi-stereo` 类 sink 并设为默认。

**不是全屏 / 有窗口边框**
缺少窗口管理器。确认 `openbox` 已安装，且 `~/.config/openbox/rc.xml` 里有 `class="Moonlight"` 的 `fullscreen` 规则。

**花屏 / 绿块 / 卡顿**
硬解没生效，退回软解了。检查：
```bash
vainfo | grep -E 'HEVC|AV1'
```
没有 `VAEntrypointVLD` 说明驱动不对。

**「检查更新」提示无法获取远端版本**

先确认目标机器能访问 `github.com`：

```bash
curl -sI https://github.com/BlackShinex/fnos-moonlight-tv/releases/latest | head -1
```

返回 302 即为正常；不通就是网络问题。另外确认 `config.env` 里的 `PROJECT_REPO`
与仓库地址一致（项目迁移过仓库时可能残留旧地址，程序会自动回退，但值得核对一次）。

## 已知限制

- 只支持 x86_64 / aarch64（跟随 Moonlight V+ 的预编译产物）
- NVIDIA 需要自行安装专有驱动
- HDR 在 X11 会话下不可用（需要 Wayland + 支持 HDR 的合成器）
- 服务退出后不会自动重启（`Restart=no`），避免在驱动异常时反复拉起
- 面板无认证，仅适合可信内网

## 许可

MIT

## 致谢

- [moonlight-qt](https://github.com/moonlight-stream/moonlight-qt) — 上游客户端
- [qiin2333/moonlight-qt](https://github.com/qiin2333/moonlight-qt) — Moonlight V+ 分支，本项目的默认客户端
- [Sunshine](https://github.com/LizardByte/Sunshine) — 主机端串流服务
- [foundation-sunshine](https://github.com/AlkaidLab/foundation-sunshine) — Sunshine 基地版：HDR10 / HDR Vivid、虚拟显示器、优化编码器、现代控制面板
- [noVNC](https://github.com/novnc/noVNC) / [x11vnc](https://github.com/LibVNC/x11vnc) — 浏览器远程画面

---

## 仓库设置建议（给维护者）

**Description**

```
飞牛OS/Debian 一键把主机变成 Moonlight 电视串流终端 | One-command Moonlight TV kiosk for headless Linux
```

**Topics**（决定别人能不能搜到你，比名字更重要）

```
fnos  feiniu  飞牛  nas  moonlight  sunshine  game-streaming  kiosk  tv  debian  homelab  self-hosted
```

**为什么名字里有 fnos**

目标是让「飞牛 串流」「fnos moonlight」这类中文搜索能命中。项目本身不依赖 fnOS 专有组件，
Debian / Ubuntu 同样可用，README 第一行已注明。
