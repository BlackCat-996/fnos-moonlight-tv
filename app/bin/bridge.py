#!/usr/bin/python3
# -*- coding: utf-8 -*-
"""Moonlight TV 面板后端。

只做三件事：
  1. 读状态（会话、客户端、依赖）
  2. 转发动作为 bin/ 下的脚本
  3. 提供静态页面

业务逻辑全在 bin/ 的 shell 脚本里，这里不重复实现。

路径来源：
  PKG_HOME  程序目录（@appcenter/<app>，只读，随包升级整体替换）
  PKG_VAR   数据目录（@appdata/<app>，可写，卸载才清）
  Moonlight 本体装在 PKG_VAR/moonlight，不进程序目录，避免升级被覆盖。
"""
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

APPNAME = "moonlight-tv"
BASE = Path(os.environ.get("PKG_HOME") or f"/vol1/@appcenter/{APPNAME}")
VAR = Path(os.environ.get("PKG_VAR") or f"/vol1/@appdata/{APPNAME}")
WEB = BASE / "web"
BIN = BASE / "bin"
PORT = int(os.environ.get("PKG_PORT") or 38471)
APP_VERSION = "1.1.2"

APP_UNIT = "moonlight-tv-app.service"
SESSION_UNIT = "moonlight-tv-session.service"
MOONLIGHT_DIR = VAR / "moonlight"
CONFIG_ENV = VAR / "config.env"
LOCK = threading.Lock()

ACTIONS = {
    "start", "stop", "install", "update", "check",
    "autostart-on", "autostart-off", "novnc", "install-deps",
    "set-display",
}
HOST_PATH = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# 面板只暴露 自动/4K/2K/1080p/720p；native / max-refresh 保留下来兼容手改过 config.env 的旧配置
PREFERS = ("auto", "2160p", "1440p", "1080p", "720p", "native", "max-refresh")
DEFAULT_PREFER = "auto"

# ── 依赖分级 ──────────────────────────────────────────────
# 必需：缺任何一个都无法启动串流会话
# xinput 是 xserver-xorg-input-libinput 的同伴：X 只带 inputtest_drv.so，
# 没有这两个包时 Xorg 会对所有输入设备打印 "No input driver specified"，
# 结果就是鼠标键盘完全没反应——界面上连指针都不会出现。
DEPS_REQUIRED = (
    "Xorg", "xinit", "xdpyinfo", "xrandr", "xset",
    "xinput", "openbox", "pulseaudio", "pactl",
)
# 可选：只影响「远程画面」，缺了也能正常串流
DEPS_OPTIONAL = ("x11vnc", "websockify")

# 装什么包。不装 xserver-xorg-video-{intel,amdgpu}：
# Debian 12 的 modesetting 驱动已覆盖 Intel/AMD，专有 DDX 反而可能引入问题，
# 也避免某个包在个别镜像源缺失导致整条 apt 命令失败。
DEPS_PKGS = (
    "xserver-xorg-core xinit x11-xserver-utils x11-utils",
    "xserver-xorg-input-libinput xinput",
    "openbox wmctrl",
    "pulseaudio pulseaudio-utils",
    "libva2 vainfo",
    "novnc websockify x11vnc",
)


def run(args, timeout=25):
    """执行命令，返回 CompletedProcess；异常统一吞成失败结果。"""
    try:
        return subprocess.run(
            args, capture_output=True, text=True, timeout=timeout,
            env={**os.environ, "PATH": HOST_PATH, "LANG": "C"},
        )
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(args, 124, "", "timeout")
    except OSError as exc:
        return subprocess.CompletedProcess(args, 127, "", str(exc))


def ok(p):
    return p.returncode == 0


# ─────────────────────── 状态读取 ───────────────────────
def session_running():
    return ok(run(["/usr/bin/systemctl", "is-active", "--quiet", SESSION_UNIT], 5))


def current_mode():
    """从 xrandr 里取当前生效的模式，失败返回空串。"""
    p = run(["/usr/bin/env", "DISPLAY=:0", "xrandr"], 6)
    if not ok(p):
        return ""
    for line in p.stdout.splitlines():
        m = re.match(r"^\s+(\d+x\d+)\s+.*?(\d+\.\d+)\*", line)
        if m:
            return f"{m.group(1)} @ {round(float(m.group(2)))}Hz"
    return ""


def moonlight_info():
    info = {"installed": False, "version": "", "latest": ""}
    try:
        info["version"] = (VAR / ".moonlight-version").read_text().strip()
    except OSError:
        info["version"] = ""
    info["installed"] = bool(info["version"]) and (MOONLIGHT_DIR / "AppRun").exists()

    cache = VAR / ".latest-cache"
    fail = VAR / ".latest-fail"
    try:
        if cache.exists() and time.time() - cache.stat().st_mtime < 3600:
            info["latest"] = cache.read_text().strip()
    except OSError:
        pass

    # 面板每 5 秒轮询一次 /api/status。拉不到远端版本时不能每次都去问 GitHub：
    # 断网时每次都要等超时，请求会越堆越多。失败后冷却 10 分钟。
    cooling = False
    try:
        cooling = fail.exists() and time.time() - fail.stat().st_mtime < 600
    except OSError:
        pass

    if not info["latest"] and not cooling:
        p = run([str(BIN / "moonlight-manager.sh"), "latest"], 8)
        got = p.stdout.strip() if ok(p) else ""
        if got:
            info["latest"] = got
            try:
                cache.write_text(got)
                fail.unlink(missing_ok=True)
            except OSError:
                pass
        else:
            try:
                fail.write_text(str(int(time.time())))
            except OSError:
                pass
    return info


def autostart_on():
    # 单一事实来源：systemd 的 enable 状态
    return ok(run(["/usr/bin/systemctl", "is-enabled", "--quiet", SESSION_UNIT], 5))


def missing_deps():
    req = [c for c in DEPS_REQUIRED if not shutil.which(c, path=HOST_PATH)]
    opt = [c for c in DEPS_OPTIONAL if not shutil.which(c, path=HOST_PATH)]
    return req, opt


def read_config():
    """读 var/config.env，返回 KEY -> VALUE。注释与无法解析的行忽略。"""
    data = {}
    try:
        for line in CONFIG_ENV.read_text().splitlines():
            s = line.strip()
            if not s or s.startswith("#") or "=" not in s:
                continue
            k, v = s.split("=", 1)
            data[k.strip()] = v.strip().strip('"').strip("'")
    except OSError:
        pass
    return data


def write_config(updates):
    """就地更新 config.env 里的若干键，保留注释和其他未知行。"""
    lines = []
    try:
        lines = CONFIG_ENV.read_text().splitlines()
    except OSError:
        pass

    seen = set()
    out = []
    for line in lines:
        s = line.strip()
        if s and not s.startswith("#") and "=" in s:
            k = s.split("=", 1)[0].strip()
            if k in updates:
                out.append(f"{k}={updates[k]}")
                seen.add(k)
                continue
        out.append(line)
    for k, v in updates.items():
        if k not in seen:
            out.append(f"{k}={v}")

    VAR.mkdir(parents=True, exist_ok=True)
    tmp = CONFIG_ENV.with_name("config.env.tmp")
    tmp.write_text("\n".join(out).rstrip("\n") + "\n", encoding="utf-8")
    tmp.replace(CONFIG_ENV)


def normalize_prefer(value):
    v = (value or "").strip().lower()
    return v if v in PREFERS else DEFAULT_PREFER


def normalize_rate(value):
    try:
        n = int(str(value).strip())
    except (TypeError, ValueError):
        return 0
    return n if 0 < n <= 240 else 0


def display_state():
    cfg = read_config()
    return {
        "prefer": normalize_prefer(cfg.get("TV_PREFER")),
        "maxRate": normalize_rate(cfg.get("TV_MAX_RATE")),
    }


def sunshine_url():
    return read_config().get("SUNSHINE_URL", "").strip()


def _deps_payload():
    req, opt = missing_deps()
    return {"missing": req, "optional_missing": opt}


def snapshot():
    return {
        "ok": True,
        "running": session_running(),
        "mode": current_mode(),
        "moonlight": moonlight_info(),
        "autostart": autostart_on(),
        "deps": _deps_payload(),
        "sunshine": sunshine_url(),
        "display": display_state(),
        "appVersion": APP_VERSION,
    }


# ─────────────────────── 动作执行 ───────────────────────
def do_action(action, payload=None):
    payload = payload or {}

    if action in ("start", "stop"):
        p = run([str(BIN / "hdmi"), action], 60)
        if not ok(p):
            msg = (p.stderr or p.stdout).strip() or f"{action} 失败"
            return False, msg.splitlines()[-1][:200]

    elif action in ("install", "update"):
        ver = run([str(BIN / "moonlight-manager.sh"), "latest"], 30).stdout.strip()
        if not ver:
            return False, "无法获取最新版本号，请检查网络"
        p = run([str(BIN / "moonlight-manager.sh"), "install", ver], 600)
        if not ok(p):
            return False, (p.stderr or p.stdout).strip().splitlines()[-1][:200]

    elif action == "check":
        # 清掉版本缓存，随后前端刷新会重新拉一次远端最新版
        try:
            (VAR / ".latest-cache").unlink(missing_ok=True)
        except OSError:
            pass

    elif action in ("autostart-on", "autostart-off"):
        on = action.endswith("on")
        p = run(["/usr/bin/systemctl", "enable" if on else "disable", SESSION_UNIT], 15)
        if not ok(p):
            return False, (p.stderr or p.stdout).strip()[:150] or "设置开机自启失败"
        if autostart_on() != on:
            return False, "开机自启状态未生效"

    elif action == "novnc":
        p = run([str(BIN / "novnc"), "start"], 40)
        if not ok(p):
            return False, (p.stderr or p.stdout).strip()[:200]
        port = ""
        for line in p.stdout.splitlines():
            m = re.search(r"^(\d{4,5})$", line.strip())
            if m:
                port = m.group(1)
        return True, {"port": port}

    elif action == "install-deps":
        env = {**os.environ, "PATH": HOST_PATH, "DEBIAN_FRONTEND": "noninteractive"}
        p = subprocess.run(
            "/usr/bin/apt-get install -y --no-install-recommends " + " ".join(DEPS_PKGS),
            shell=True, capture_output=True, text=True, timeout=900, env=env,
        )
        if not ok(p):
            tail = (p.stderr or p.stdout or "").strip().splitlines()
            return False, (tail[-1] if tail else "组件安装失败，请检查网络或 apt 源")[:180]
        run(["/usr/bin/systemctl", "daemon-reload"], 15)
        req, _opt = missing_deps()
        if req:
            return False, "仍缺少：" + "、".join(req) + "（可能源里没有对应包）"

    elif action == "set-display":
        # 只写配置，不重启动正在跑的会话：中途切分辨率会直接断流。
        prefer = normalize_prefer(payload.get("prefer"))
        max_rate = normalize_rate(payload.get("maxRate"))
        write_config({"TV_PREFER": prefer, "TV_MAX_RATE": str(max_rate)})
        return True, {"restartNeeded": session_running()}

    return True, None


# ─────────────────────── HTTP ───────────────────────
class Panel(BaseHTTPRequestHandler):
    server_version = "MoonlightTV/" + APP_VERSION

    def log_message(self, *args):
        pass

    def _send(self, code, body, ctype="application/json; charset=utf-8"):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        try:
            self.wfile.write(body)
        except OSError:
            pass

    def _json(self, code, data):
        self._send(code, json.dumps(data, ensure_ascii=False))

    def do_GET(self):
        path = urlsplit(self.path).path
        if path in ("/", "/index.html"):
            page = WEB / "index.html"
            if not page.exists():
                return self._send(500, "界面文件缺失", "text/plain; charset=utf-8")
            return self._send(200, page.read_bytes(), "text/html; charset=utf-8")
        if path == "/api/status":
            return self._json(200, snapshot())
        if path == "/log":
            p = run(["/usr/bin/journalctl", "-u", SESSION_UNIT, "-u", APP_UNIT,
                     "-n", "200", "--no-pager", "--output", "short-iso"], 10)
            text = p.stdout if ok(p) else (p.stderr or "无法读取日志")
            html = (
                "<!doctype html><meta charset=utf-8>"
                "<title>诊断日志</title>"
                "<style>body{background:#000;color:#ddd;font:13px/1.55 ui-monospace,"
                "Consolas,monospace;padding:20px;white-space:pre-wrap;word-break:break-all}"
                "a{color:#0a84ff;text-decoration:none;display:inline-block;margin-bottom:14px}"
                "</style><a href=/>← 返回</a>\n"
                + text.replace("&", "&amp;").replace("<", "&lt;")
            )
            return self._send(200, html, "text/html; charset=utf-8")
        self._json(404, {"ok": False, "error": "此页面不存在"})

    def do_POST(self):
        if urlsplit(self.path).path != "/api/control":
            return self._json(404, {"ok": False, "error": "此页面不存在"})
        try:
            n = int(self.headers.get("Content-Length") or 0)
            if not 0 < n <= 256:
                raise ValueError
            payload = json.loads(self.rfile.read(n))
            if not isinstance(payload, dict):
                raise ValueError
            action = payload.get("action")
            if action not in ACTIONS:
                raise ValueError
        except (ValueError, TypeError, OSError):
            return self._json(400, {"ok": False, "error": "无效的操作"})

        if not LOCK.acquire(timeout=0.5):
            return self._json(409, {"ok": False, "error": "另一项操作正在执行"})
        try:
            good, detail = do_action(action, payload)
        except Exception as exc:  # 兜底，避免面板 500
            good, detail = False, str(exc)[:200]
        finally:
            LOCK.release()

        if not good:
            return self._json(503, {"ok": False, "error": detail or "操作失败"})
        return self._json(200, {"ok": True, **(detail if isinstance(detail, dict) else {})})


def main():
    VAR.mkdir(parents=True, exist_ok=True)
    # 监听所有网卡：飞牛桌面以 type=url + port 方式内嵌面板，
    # 请求由浏览器直连本机端口发起，绑定回环会打不开。
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Panel)
    server.daemon_threads = True
    print(f"panel listening 0.0.0.0:{PORT}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    sys.exit(main())
