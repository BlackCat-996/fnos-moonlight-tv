#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
pick-mode.py — 根据策略从当前显示输出支持的时序中挑选最佳模式

用法:
    pick-mode.py <DISPLAY> <OUTPUT> <PREFER> [MAX_RATE]

PREFER:
    native       跟随显示器原生分辨率（EDID 首选）
    1080p        优先 1920x1080，不支持则退回原生
    720p         优先 1280x720，不支持则退回原生
    max-refresh  在支持的分辨率里挑刷新率最高的那个

MAX_RATE:
    刷新率上限（如 60）。0 或省略表示不限制，取该模式下的最高刷新率。

输出:
    "<宽>x<高> <刷新率>"   例如  1920x1080 60.00
    失败时无输出，退出码非 0。

设计说明:
    换电视不需要改配置——每次会话启动都重新读取 EDID，
    按策略重新决策，避免把某台电视的分辨率固化进配置文件。
"""

import subprocess
import sys
import os
import re


def main():
    if len(sys.argv) < 4:
        sys.stderr.write("usage: pick-mode.py <display> <output> <prefer> [max_rate]\n")
        return 2

    display = sys.argv[1]
    output = sys.argv[2]
    prefer = sys.argv[3].strip().lower()

    max_rate = 0.0
    if len(sys.argv) > 4:
        try:
            max_rate = float(sys.argv[4])
        except ValueError:
            max_rate = 0.0

    env = dict(os.environ)
    env["DISPLAY"] = display

    try:
        r = subprocess.run(["xrandr"], env=env, capture_output=True,
                           text=True, timeout=8)
    except Exception:
        return 1
    if r.returncode != 0 or not r.stdout:
        return 1

    modes = []
    active = False
    current = None

    for line in r.stdout.splitlines():
        # 输出行："HDMI-2 connected 1920x1080+0+0 ..."
        if re.match(r'^\S+\s+(connected|disconnected)', line):
            active = line.startswith(output + " ")
            if active:
                m = re.search(r'\s(\d+)x(\d+)\+', line)
                if m:
                    current = (int(m.group(1)), int(m.group(2)))
            continue
        if not active:
            continue
        # 模式行："   1920x1080    120.00   119.88    60.00*   50.00"
        m = re.match(r'^\s+(\d+)x(\d+)(i?)\s+(.+?)\s*$', line)
        if not m:
            continue
        w, h, iflag, rest = int(m.group(1)), int(m.group(2)), m.group(3), m.group(4)
        rates = []
        star_rate = None
        for tok in rest.split():
            try:
                v = float(tok.rstrip('*+'))
            except ValueError:
                continue
            rates.append(v)
            if tok.endswith("*"):
                star_rate = v
        if rates:
            modes.append({
                "w": w, "h": h,
                "interlaced": bool(iflag),
                "rates": sorted(rates, reverse=True),
                "current_rate": star_rate,
            })

    if not modes:
        return 1

    # 隔行扫描只在别无选择时才用
    progressive = [m for m in modes if not m["interlaced"]] or modes

    def best_rate(m):
        if max_rate > 0:
            cand = [x for x in m["rates"] if x <= max_rate + 0.01]
            if cand:
                return max(cand)
        return m["rates"][0]

    chosen = None

    if prefer == "1080p":
        for m in progressive:
            if (m["w"], m["h"]) == (1920, 1080):
                chosen = m
                break
    elif prefer == "720p":
        for m in progressive:
            if (m["w"], m["h"]) == (1280, 720):
                chosen = m
                break
    elif prefer == "max-refresh":
        # 只在常见 16:9 分辨率里比刷新率，
        # 否则 800x600@60.32 会「赢过」1920x1080@60，结果毫无意义
        def is_16_9(m):
            return abs(m["w"] / float(m["h"]) - 16.0 / 9.0) < 0.02 and m["h"] >= 720
        pool = [m for m in progressive if is_16_9(m)] or progressive
        chosen = max(pool, key=lambda m: (best_rate(m), m["w"] * m["h"]))

    # native / 上面没命中 → 跟随当前（EDID 首选）分辨率
    if chosen is None:
        if current:
            for m in progressive:
                if (m["w"], m["h"]) == current:
                    # native 要连刷新率一起跟随，否则会把 60Hz 的电视
                    # 硬拉到它能支持的最高刷新率，语义就不对了
                    if m.get("current_rate"):
                        print("%dx%d %.2f" % (m["w"], m["h"], m["current_rate"]))
                        return 0
                    chosen = m
                    break
        if chosen is None:
            chosen = progressive[0]

    print("%dx%d %.2f" % (chosen["w"], chosen["h"], best_rate(chosen)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
