#!/usr/bin/env python3
"""[临时验证] M3 横向对照：两端共用同一份宿主侧驱动。

只通过控制面 HTTP 接口驱动被测端；被测端内部执行的是同一份 Dart 测量代码，
因此两端口径一致。测完随临时端点一起删除。

用法:
  python3 tools/m3_compare.py --base http://127.0.0.1:8787 --out /tmp/m3/android.json
  python3 tools/m3_compare.py --base http://127.0.0.1:18787 --out /tmp/m3/ios.json --items 1,2
"""
import argparse
import json
import os
import statistics
import sys
import time
import urllib.request
import urllib.error

# 固定测量目标（两端完全相同）
PROBE_HOST = "111.45.11.5"
PROBE_PORT = 80
CANARY_HOST = "192.0.2.1"    # TEST-NET-1，不可路由：走隧道时被伪造 SYN-ACK 秒回，直连必超时
UDP_HOST = "120.25.115.20"   # ntp1.aliyun.com，UDP/123 非 53，走操控管线
UDP_PORT = 123
DOWNLOAD_URL = "http://speed.cloudflare.com/__down?bytes=20000000"
UPLOAD_URL = "http://speed.cloudflare.com/__up"

SETTLE_SEC = 4.0


def _call(base, method, path, body=None, timeout=180, retries=3):
    url = base.rstrip("/") + path
    data = None
    headers = {}
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    last = None
    for attempt in range(retries + 1):
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                raw = resp.read().decode()
                code = resp.status
            try:
                return code, json.loads(raw) if raw.strip() else {}
            except json.JSONDecodeError:
                return code, {"raw": raw}
        except urllib.error.HTTPError as e:
            raw = e.read().decode()
            try:
                return e.code, json.loads(raw) if raw.strip() else {}
            except json.JSONDecodeError:
                return e.code, {"raw": raw}
        except Exception as e:  # 连接被拒/重置（App 进程可能被杀或设备休眠）
            last = e
            if attempt < retries:
                time.sleep(2)
    raise RuntimeError("控制面无响应: %s" % last)


def health(base):
    return _call(base, "GET", "/health", timeout=8)[1]


def identify(base):
    """判别 base 指向的端：iOS 的 /apps 未实现（500），Android 返回应用清单（200/空）。"""
    code, _ = _call(base, "GET", "/apps", timeout=10)
    return "ios" if code == 500 else "android"


def wait_running(base, timeout=25):
    deadline = time.time() + timeout
    while time.time() < deadline:
        _, status = _call(base, "GET", "/status", timeout=10)
        if status.get("running") is True:
            return True
        time.sleep(1)
    return False


def probe_host(base, host, port, samples, interval_ms, timeout_ms, recv=False, path="/"):
    return _call(base, "POST", "/m3/probe", {
        "host": host, "port": port,
        "samples": samples, "intervalMs": interval_ms,
        "timeoutMs": timeout_ms, "recv": recv, "path": path,
    }, timeout=300)[1]


def ensure_tunnel(base, attempts=12):
    """用不可路由哨兵确认流量确实经隧道：成功一次即认为隧道就绪。"""
    for _ in range(attempts):
        resp = probe_host(base, CANARY_HOST, 80, 1, 0, 3000)
        if resp["points"][0].get("connectMs") is not None:
            return True
        time.sleep(1)
    return False


def set_condition(base, cond, delay_model=None, loss_model=None):
    body = {"name": "m3", "condition": cond}
    if delay_model:
        body["delayModel"] = delay_model
    if loss_model:
        body["lossModel"] = loss_model
    last = "条件下发失败"
    # Android 重启隧道存在间歇性「TUN 已建立但 App 流量未进隧道」竞态，用哨兵判定后重发
    for attempt in range(3):
        code, resp = _call(base, "POST", "/m3/condition", body, timeout=30)
        if code != 200:
            last = "设置条件失败: %s %s" % (code, resp)
            time.sleep(2)
            continue
        time.sleep(SETTLE_SEC)
        if not wait_running(base, timeout=25):
            last = "条件下发后隧道未运行: %s" % resp
            continue
        if ensure_tunnel(base, attempts=5):
            return resp
        last = "隧道未就绪（哨兵未通）"
        print("[w] 哨兵未通，重发条件下发（第 %d 次重试）" % (attempt + 1), flush=True)
    raise RuntimeError(last)


def probe(base, samples, interval_ms, timeout_ms, recv=False, path="/"):
    return probe_host(base, PROBE_HOST, PROBE_PORT, samples, interval_ms,
                      timeout_ms, recv, path)


def udp(base, count, interval_ms, grace_ms=1500):
    return _call(base, "POST", "/m3/udp", {
        "host": UDP_HOST, "port": UDP_PORT,
        "count": count, "intervalMs": interval_ms, "graceMs": grace_ms,
    }, timeout=300)[1]


def download(base, max_ms=8000, url=DOWNLOAD_URL):
    return _call(base, "POST", "/m3/download", {
        "url": url, "bytes": 20000000, "maxMs": max_ms,
    }, timeout=300)[1]


def upload(base, bytes_=524288, max_ms=45000, url=UPLOAD_URL):
    return _call(base, "POST", "/m3/upload", {
        "url": url, "bytes": bytes_, "maxMs": max_ms,
    }, timeout=300)[1]


def connect_stats(resp):
    vals = [p["connectMs"] for p in resp["points"] if p.get("connectMs") is not None]
    fails = sum(1 for p in resp["points"] if p.get("connectMs") is None)
    if not vals:
        return {"n": 0, "fails": fails}
    return {
        "n": len(vals), "fails": fails,
        "min": min(vals), "max": max(vals),
        "mean": round(statistics.mean(vals), 1),
        "median": round(statistics.median(vals), 1),
        "stdev": round(statistics.pstdev(vals), 1) if len(vals) > 1 else 0.0,
    }


def udp_stats(resp):
    pts = resp["points"]
    sent = len(pts)
    recv = sum(1 for p in pts if p["replied"])
    runs, cur = [], 0
    for p in pts:
        if p["replied"]:
            if cur:
                runs.append(cur)
            cur = 0
        else:
            cur += 1
    if cur:
        runs.append(cur)
    return {
        "sent": sent, "received": recv,
        "lossPct": round(100.0 * (sent - recv) / sent, 2) if sent else None,
        "longestRun": max(runs) if runs else 0,
        "runCount": len(runs),
        "runs": runs,
    }


def udp_order_stats(resp):
    """以「应答到达时刻」相对「发送序号」的逆序程度度量乱序概率。

    重排操控器按 5 元组配对相邻包并以 swapChance 交换，UDP 无重传，
    应答到达顺序可直接反映管线交换。inversionRate 为全对逆序率，
    adjRate 为相邻逆序率。
    """
    pts = [p for p in resp["points"] if p["replied"] and p.get("replyMs") is not None]
    inv = tot = 0
    for a in range(len(pts)):
        for b in range(a + 1, len(pts)):
            tot += 1
            if pts[a]["replyMs"] > pts[b]["replyMs"]:
                inv += 1
    adj = sum(1 for i in range(len(pts) - 1) if pts[i]["replyMs"] > pts[i + 1]["replyMs"])
    return {
        "sent": len(resp["points"]), "replied": len(pts),
        "inversions": inv, "pairs": tot,
        "invRate": round(inv / tot, 4) if tot else None,
        "adjInversions": adj,
        "adjRate": round(adj / (len(pts) - 1), 4) if len(pts) > 1 else None,
    }


def disconnect_stats(resp, interval_ms):
    pts = resp["points"]
    windows, start = [], None
    for p in pts:
        failed = p.get("connectMs") is None
        if failed and start is None:
            start = p["atMs"]
        elif not failed and start is not None:
            windows.append({"startMs": start, "endMs": p["atMs"]})
            start = None
    if start is not None:
        windows.append({"startMs": start, "endMs": pts[-1]["atMs"] + interval_ms})
    for w in windows:
        w["durMs"] = w["endMs"] - w["startMs"]
    starts = [w["startMs"] for w in windows]
    periods = [starts[i + 1] - starts[i] for i in range(len(starts) - 1)]
    return {
        "samples": len(pts), "sampleIntervalMs": interval_ms,
        "fails": sum(1 for p in pts if p.get("connectMs") is None),
        "windows": windows,
        "avgDurMs": round(statistics.mean([w["durMs"] for w in windows]), 1) if windows else None,
        "avgPeriodMs": round(statistics.mean(periods), 1) if periods else None,
    }


def run_item(base, item):
    # 条件尽量对齐阶梯档位；两端下发完全相同的条件，保证同口径
    if item == 1:
        out = {}
        for code, cond in (("C0_基线", {}),
                           ("C1_100_50", {"delayMs": 100, "jitterMs": 50}),
                           ("C4_800_300", {"delayMs": 800, "jitterMs": 300})):
            set_condition(base, cond)
            out[code] = connect_stats(probe(base, 20, 250, 3000))
        return out
    if item == 2:
        out = {}
        for model in ("UNIFORM", "GAUSSIAN", "LONG_TAIL"):
            set_condition(base, {"delayMs": 800, "jitterMs": 300}, delay_model=model)
            out["jitter_" + model] = connect_stats(probe(base, 25, 300, 3000))
        return out
    if item == 3:
        out = {}
        for code, cond in (("A0_基线", {}),
                           ("A3_丢包20", {"delayMs": 100, "jitterMs": 30, "packetLossPercent": 20})):
            set_condition(base, cond)
            out[code + "_udp"] = udp_stats(udp(base, 100, 100))
            out[code + "_upload"] = upload(base, bytes_=65536, max_ms=60000)
        return out
    if item == 4:
        out = {}
        for code, model in (("A3_15_RANDOM", "RANDOM"), ("B2_15_BURST", "BURST")):
            set_condition(base, {"delayMs": 100, "jitterMs": 30, "packetLossPercent": 15},
                          loss_model=model)
            out[code] = udp_stats(udp(base, 150, 60, grace_ms=2000))
        return out
    if item == 5:
        out = {}
        set_condition(base, {})
        out["D0_基线_下行"] = download(base, max_ms=8000)
        set_condition(base, {"delayMs": 100, "jitterMs": 30, "downloadSpeedKbps": 1000})
        out["D3_下行1000"] = download(base, max_ms=8000)
        set_condition(base, {})
        out["E0_基线_上行"] = upload(base, bytes_=524288, max_ms=45000)
        set_condition(base, {"delayMs": 100, "jitterMs": 30, "uploadSpeedKbps": 500})
        out["E2_上行500"] = upload(base, bytes_=524288, max_ms=45000)
        return out
    if item == 6:
        set_condition(base, {
            "delayMs": 100, "jitterMs": 30,
            "disconnectEnabled": True,
            "disconnectIntervalMs": 30000, "disconnectDurationMs": 5000,
        })
        return disconnect_stats(probe(base, 80, 1000, 800), 1000)
    if item == 7:
        out = {}
        for code, r in (("reorder0_基线", 0), ("reorder4_乱序", 4)):
            set_condition(base, {"reorderBufferSize": r})
            out[code] = udp_order_stats(udp(base, 120, 60, grace_ms=1500))
        return out
    if item == 8:
        out = {}
        set_condition(base, {"delayMs": 300, "jitterMs": 150,
                             "packetLossPercent": 20, "downloadSpeedKbps": 500},
                      loss_model="BURST")
        out["G1_probe"] = connect_stats(probe(base, 20, 400, 4000))
        out["G1_udp"] = udp_stats(udp(base, 100, 100, grace_ms=2000))
        out["G1_download"] = download(base, max_ms=10000)
        return out
    raise ValueError("未知项: %s" % item)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--items", default="1,2,3,4,5,6,7,8")
    args = ap.parse_args()

    items = [int(x) for x in args.items.split(",") if x.strip()]
    health(args.base)  # 预检：控制面必须在线
    end = identify(args.base)
    print("[i] base=%s 识别为 %s" % (args.base, end), flush=True)

    result = {"base": args.base, "end": end, "items": {}}
    # 支持补跑：同一端已有结果时按项合并
    if os.path.exists(args.out):
        try:
            with open(args.out) as f:
                prev = json.load(f)
            if prev.get("end") == end:
                result["items"] = prev.get("items", {})
        except (json.JSONDecodeError, OSError):
            pass
    for it in items:
        print("[i] 开始项 %d ..." % it, flush=True)
        t0 = time.time()
        try:
            result["items"][str(it)] = run_item(args.base, it)
            print("[i] 项 %d 完成，用时 %.1fs" % (it, time.time() - t0), flush=True)
        except Exception as e:  # 单项失败不拖垮整轮
            result["items"][str(it)] = {"error": str(e)}
            print("[!] 项 %d 失败: %s" % (it, e), flush=True)
        with open(args.out, "w") as f:
            json.dump(result, f, ensure_ascii=False, indent=2)
    print("[i] 结果写入 %s" % args.out, flush=True)


if __name__ == "__main__":
    sys.exit(main())
