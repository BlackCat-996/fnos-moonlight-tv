#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
pick-mode.py — 根据策略从当前显示输出支持的时序中挑选最佳模式

用法:
    pick-mode.py <DISPLAY> <OUTPUT> <PREFER> [MAX_RATE]

PREFER:
    auto         默认。先保证刷新率不低于 60Hz，再在这一档里取分辨率最高的；
                 同一分辨率取该上限下最高的刷新率
    2160p        固定 3840x2160，电视不支持则退回 auto
    1440p        固定 2560x1440，电视不支持则退回 auto
    1080p        固定 1920x1080，电视不支持则退回 auto
    720p         固定 1280x720，电视不支持则退回 auto
    native       跟随显示器当前（EDID 首选）分辨率与刷新率
    max-refresh  在常见 16:9 分辨率里挑刷新率最高的那个

MAX_RATE:
    刷新率上限（如 60）。0 或省略表示不限制。
    某模式在限额内一个刷新率都取不到时，视为该模式不可用，不会越过上限硬上。

输出:
    "<宽>x<高> <刷新率>"   例如  1920x1080 60.00
    失败时无输出，退出码非 0。回退原因写到 stderr。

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

    def rate_for(m):
        """该模式在刷新率上限内的最佳刷新率；一个都满足不了时返回 None。

        注意不能在这里退回「最高刷新率」：那会让一个根本满足不了上限的
        模式看起来比能满足的更好，上限就形同虚设。
        """
        if max_rate > 0:
            cand = [x for x in m["rates"] if x <= max_rate + 0.01]
            return max(cand) if cand else None
        return m["rates"][0]

    def with_rate(candidates):
        return [m for m in candidates if rate_for(m) is not None]

    def is_16_9(m):
        return abs(m["w"] / float(m["h"]) - 16.0 / 9.0) < 0.02 and m["h"] >= 720

    def pool():
        # 只在常见 16:9 分辨率里比，否则 800x600@75 会「赢过」1920x1080@60
        return [m for m in progressive if is_16_9(m)] or progressive

    def pick_auto():
        # 先保证刷新率 >= 60Hz，再在其中取分辨率最高的；
        # 同分辨率取该上限下最高的刷新率。
        cand = with_rate(pool()) or pool()
        return max(cand, key=lambda m: (1 if (rate_for(m) or 0) >= 60 else 0,
                                        m["w"] * m["h"],
                                        rate_for(m) or 0))

    def pick_fixed(size):
        for m in with_rate(progressive):
            if (m["w"], m["h"]) == size:
                return m
        return None

    chosen = None

    if prefer in ("2160p", "1440p", "1080p", "720p"):
        size = {"2160p": (3840, 2160),
                "1440p": (2560, 1440),
                "1080p": (1920, 1080),
                "720p": (1280, 720)}[prefer]
        chosen = pick_fixed(size)
        if chosen is None:
            # 明确告诉调用方降级了，不要在用户选了 4K 时悄悄给 1080p
            sys.stderr.write("%dx%d 不可用（电视不支持或超出刷新率上限），已自动改选最佳模式\n"
                             % size)
            chosen = pick_auto()

    elif prefer == "max-refresh":
        cand = with_rate(pool()) or pool()
        chosen = max(cand, key=lambda m: (rate_for(m) or 0, m["w"] * m["h"]))

    elif prefer == "native":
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
            chosen = pick_auto()

    else:  # auto，以及任何不认识的值
        chosen = pick_auto()

    rate = rate_for(chosen)
    if rate is None:
        rate = chosen["rates"][0]
    print("%dx%d %.2f" % (chosen["w"], chosen["h"], rate))
    return 0


if __name__ == "__main__":
    sys.exit(main())
