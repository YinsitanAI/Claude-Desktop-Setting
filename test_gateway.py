#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
test_gateway.py  v2.3（2026-12-12）
Claude Desktop「第三方推理 / Gateway」接口兼容性自检脚本

只依赖 Python 3.8+ 标准库，Windows / macOS / Linux 通用。
脚本按 Claude Desktop（及其内嵌的 Claude Code 引擎）实际发出的请求形状访问你的中转：
    GET  {BASE_URL}/v1/models?limit=1000                 模型自动发现（可选）
    POST {BASE_URL}/v1/messages?beta=true                推理（必须支持流式 + 工具调用）
    POST {BASE_URL}/v1/messages/count_tokens?beta=true   上下文计数（可选）
能全部通过的 BASE_URL 与鉴权方式，就是 Desktop 里应该填写的值。
脚本最后会给出几项"看实测结果决定"的设置推荐值（工具按需加载、服务端 Auto 模式审查、
Auto 模式分类器模型、WebFetch 域名检查等），与 setup-claude-desktop.ps1 的判断逻辑一致。

用法：
    python test_gateway.py --base-url https://api.example.com --api-key sk-xxxx
    python test_gateway.py --base-url https://api.example.com --api-key sk-xxxx \\
        --model claude-sonnet-5-5 --auth x-api-key --json-out report.json
也可以用环境变量 GATEWAY_BASE_URL / GATEWAY_API_KEY / GATEWAY_MODEL 代替命令行参数。
默认和 Desktop 一样走系统代理；加 --no-proxy 可直连一次，对比首字节、首字时间。

费用：默认约 3 万输入 token（其中约 2 万为缓存读取）+ 少量输出；
      不想测缓存可加 --skip T08；--long 会额外生成约 1 万输出 token。
"""
import argparse
import base64
import json
import os
import re
import struct
import sys
import time
import urllib.error
import urllib.request
import zlib

VERSION = "2.3 (2026-12-12)"
ANTHROPIC_VERSION = "2023-06-01"
BETA_1M = "context-1m-2025-08-07"
BETA_EFFORT = "effort-2025-11-24"
BETA_TOOL_SEARCH = "tool-search-tool-2025-10-19"      # Desktop 在网关上用于工具按需加载
BETA_SAFEGUARDS = "dangerous-tool-use-2026-09-03"     # 服务端 Auto 模式审查
WEB_SEARCH_TYPE = "web_search_20250305"               # Desktop 使用的服务端搜索工具版本
CLASSIFIER_DEFAULT = "claude-sonnet-5"                # 内置安全检查的默认模型
CLASSIFIER_IGNORED = ("claude-opus-5", "claude-sonnet-5-5", "claude-opus-5-5")  # 官方：这些 ID 会被忽略
DEFAULT_MODEL_FALLBACK = "claude-sonnet-5-5"
BLOCKING = ("T01", "T02", "T03", "T04", "T05")

RESULTS = []   # (tid, name, status, detail, advice)
# 状态：PASS 通过；INFO 与官方有差异或可选功能缺失，但不影响使用；WARN 建议处理；FAIL 必须处理；SKIP 跳过
STATUSES = ("PASS", "INFO", "WARN", "FAIL", "SKIP")
RECO = {}      # 推荐写入 Desktop 的设置（键名与配置窗口导出的 JSON 一致）
PS_ARGS = []   # 等价的 setup-claude-desktop.ps1 参数

try:  # 让 Windows 控制台 / 重定向输出也能正常显示中文
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass


def record(tid, name, status, detail="", advice=""):
    RESULTS.append((tid, name, status, detail, advice))
    line = "[%-4s] %s %s" % (status, tid, name)
    if detail:
        line += "  -  " + detail
    print(line, flush=True)
    if advice and status != "PASS":
        print("         %s: %s" % ("说明" if status == "INFO" else "建议", advice), flush=True)


def info(text):
    print("         " + text, flush=True)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """Claude Desktop / Claude Code 把重定向视为失败（防止凭据泄露），这里保持一致。"""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


# 仍会读取 HTTPS_PROXY 等环境变量；Windows 上未设置环境变量时读取系统（注册表）代理
OPENER = urllib.request.build_opener(NoRedirect())
NO_PROXY_MODE = False


def _clean(obj):
    """去掉值为 None 的字段，回传 assistant 内容块时避免多余字段。"""
    if isinstance(obj, dict):
        return {k: _clean(v) for k, v in obj.items() if v is not None}
    if isinstance(obj, list):
        return [_clean(v) for v in obj]
    return obj


# ---------------------------------------------------------------- 模型 ID 解析

MODEL_RE = re.compile(r"claude-(opus|sonnet|haiku|fable|mythos)-(\d+)(?:-(\d{1,2})(?=$|-|\[))?", re.I)
CLEAN_RE = re.compile(r"^claude-(opus|sonnet|haiku|fable|mythos)-\d+(-\d{1,2})?(-\d{8})?$", re.I)


def model_info(mid):
    m = MODEL_RE.search(mid or "")
    if not m:
        return None
    minor = int(m.group(3)) if m.group(3) else 0
    return {"id": mid, "family": m.group(1).lower(), "rank": int(m.group(2)) * 100 + minor,
            "clean": bool(CLEAN_RE.match(mid))}


def best_of(ids, family):
    """同一系列中：标准 ID 优先，其次版本最新，其次 ID 最短。"""
    cands = [i for i in (model_info(x) for x in ids) if i and i["family"] == family]
    cands.sort(key=lambda i: (not i["clean"], -i["rank"], len(i["id"])))
    return cands[0]["id"] if cands else None


def pick_model(ids):
    for fam in ("sonnet", "opus", "haiku"):
        b = best_of(ids, fam)
        if b:
            return b
    return ids[0] if ids else None


def classifier_eligible(mid):
    """内置安全检查可用的模型：claude-sonnet-5 及更早的 Sonnet、Opus 5 之前的 Opus（官方：Opus 5、Sonnet 5.5、Opus 5.5 会被忽略）。"""
    i = model_info(mid)
    if not i or not i["clean"] or mid in CLASSIFIER_IGNORED:
        return False
    return (i["family"] == "sonnet" and i["rank"] < 505) or (i["family"] == "opus" and i["rank"] < 500)


# ---------------------------------------------------------------- SSE 还原

class MessageAccumulator:
    """把 SSE 事件还原成完整的 message（含 thinking / tool_use / server_tool_use / safeguard_results 等）。"""

    def __init__(self):
        self.message = None
        self.blocks = {}
        self.bufs = {}
        self.error = None

    def feed(self, ev):
        t = ev.get("type")
        if t == "message_start":
            self.message = dict(ev.get("message") or {})
        elif t == "content_block_start":
            idx = ev.get("index", len(self.blocks))
            blk = dict(ev.get("content_block") or {})
            if blk.get("type") in ("tool_use", "server_tool_use", "mcp_tool_use"):
                self.bufs[idx] = ""
            self.blocks[idx] = blk
        elif t == "content_block_delta":
            idx = ev.get("index")
            d = ev.get("delta") or {}
            blk = self.blocks.setdefault(idx, {})
            dt = d.get("type")
            if dt == "text_delta":
                blk["text"] = (blk.get("text") or "") + d.get("text", "")
            elif dt == "input_json_delta":
                self.bufs[idx] = self.bufs.get(idx, "") + d.get("partial_json", "")
            elif dt == "thinking_delta":
                blk["thinking"] = (blk.get("thinking") or "") + d.get("thinking", "")
            elif dt == "signature_delta":
                blk["signature"] = (blk.get("signature") or "") + d.get("signature", "")
            elif dt == "citations_delta":
                if not isinstance(blk.get("citations"), list):
                    blk["citations"] = []
                blk["citations"].append(d.get("citation"))
        elif t == "content_block_stop":
            idx = ev.get("index")
            if idx in self.bufs:
                raw = self.bufs.pop(idx)
                try:
                    self.blocks[idx]["input"] = json.loads(raw) if raw.strip() else {}
                except ValueError:
                    self.blocks[idx]["input"] = {}
                    self.error = "tool_use 的 input_json_delta 拼接后不是合法 JSON"
        elif t == "message_delta":
            if self.message is None:
                self.message = {}
            self.message.update(ev.get("delta") or {})   # 含 stop_reason、safeguard_results 等
            if ev.get("usage"):
                self.message.setdefault("usage", {})
                self.message["usage"].update(ev["usage"])
        elif t == "error":
            self.error = json.dumps(ev.get("error"), ensure_ascii=False)

    def result(self):
        if self.message is None:
            return None
        msg = dict(self.message)
        msg["content"] = [_clean(self.blocks[i]) for i in sorted(self.blocks)]
        return msg


# ---------------------------------------------------------------- HTTP 客户端

class Client:
    def __init__(self, base, key, auth, extra_headers, timeout):
        self.base = base.rstrip("/")
        self.key = key
        self.auth = auth
        self.extra = extra_headers
        self.timeout = timeout

    def headers(self, auth=None, beta=None, accept="application/json"):
        h = {
            "content-type": "application/json",
            "anthropic-version": ANTHROPIC_VERSION,
            "accept": accept,
            "user-agent": "claude-desktop-gateway-selftest/2.3",
        }
        auth = auth or self.auth
        if auth == "bearer":
            h["authorization"] = "Bearer " + self.key
        else:
            h["x-api-key"] = self.key
        if beta:
            h["anthropic-beta"] = beta
        h.update(self.extra)
        return h

    def request(self, method, path, body=None, auth=None, beta=None, timeout=None):
        """返回 (status 或 None, headers, json 或文本, 耗时秒)。"""
        url = self.base + path
        data = json.dumps(body).encode("utf-8") if body is not None else None
        req = urllib.request.Request(url, data=data, method=method, headers=self.headers(auth, beta))
        t0 = time.time()
        try:
            resp = OPENER.open(req, timeout=timeout or self.timeout)
            raw, status, hdrs = resp.read(), resp.status, dict(resp.headers)
        except urllib.error.HTTPError as e:
            status, hdrs = e.code, dict(e.headers or {})
            try:
                raw = e.read()
            except Exception:
                raw = b""
        except Exception as e:  # 连接失败、超时、证书错误等
            return None, {}, "%s: %s" % (type(e).__name__, e), time.time() - t0
        text = raw.decode("utf-8", "replace")
        try:
            payload = json.loads(text)
        except ValueError:
            payload = text
        return status, hdrs, payload, time.time() - t0

    def stream(self, path, body, beta=None, timeout=None):
        url = self.base + path
        body = dict(body, stream=True)
        req = urllib.request.Request(url, data=json.dumps(body).encode("utf-8"), method="POST",
                                     headers=self.headers(beta=beta, accept="text/event-stream"))
        out = {"status": None, "events": [], "message": None, "error": None,
               "ttfb": None, "total": None, "content_type": "", "headers": {}}
        t0 = time.time()
        try:
            resp = OPENER.open(req, timeout=timeout or self.timeout)
        except urllib.error.HTTPError as e:
            out["status"] = e.code
            out["headers"] = dict(e.headers or {})
            try:
                out["error"] = e.read().decode("utf-8", "replace")[:800]
            except Exception:
                out["error"] = str(e)
            return out
        except Exception as e:
            out["error"] = "%s: %s" % (type(e).__name__, e)
            return out
        out["status"] = resp.status
        out["headers"] = dict(resp.headers)
        out["content_type"] = resp.headers.get("content-type", "")
        acc = MessageAccumulator()
        state = {"event": None, "data": []}

        def flush(now):
            if not state["data"]:
                return
            data = "\n".join(state["data"])
            try:
                obj = json.loads(data)
            except ValueError:
                obj = None
            etype = state["event"] or (obj or {}).get("type") or "unknown"
            out["events"].append((now, etype))
            if isinstance(obj, dict):
                acc.feed(obj)

        try:
            while True:
                line = resp.readline()
                if not line:
                    break
                now = time.time() - t0
                if out["ttfb"] is None:
                    out["ttfb"] = now
                line = line.decode("utf-8", "replace").rstrip("\r\n")
                if line == "":
                    flush(now)
                    state["event"], state["data"] = None, []
                    continue
                if line.startswith(":"):
                    out["events"].append((now, "comment"))
                elif line.startswith("event:"):
                    state["event"] = line[6:].strip()
                elif line.startswith("data:"):
                    state["data"].append(line[5:].lstrip())
            flush(time.time() - t0)
        except Exception as e:
            out["error"] = "流在中途断开: %s: %s" % (type(e).__name__, e)
        out["total"] = time.time() - t0
        out["message"] = acc.result()
        if acc.error and not out["error"]:
            out["error"] = acc.error
        return out


# ---------------------------------------------------------------- 辅助函数

def err_text(payload, limit=300):
    if isinstance(payload, dict):
        e = payload.get("error")
        if isinstance(e, dict):
            return ("%s: %s" % (e.get("type", ""), e.get("message", "")))[:limit]
        return json.dumps(payload, ensure_ascii=False)[:limit]
    return str(payload)[:limit]


def stream_err(r, limit=300):
    raw = r.get("error") or ""
    try:
        return err_text(json.loads(raw), limit)
    except ValueError:
        return raw[:limit]


def text_of(msg):
    if not isinstance(msg, dict):
        return ""
    return "".join(b.get("text", "") for b in msg.get("content") or [] if b.get("type") == "text").strip()


def block_types(msg):
    if not isinstance(msg, dict):
        return []
    return [b.get("type") for b in msg.get("content") or []]


def short(s, n=50):
    s = (s or "").replace("\n", " ").strip()
    return s if len(s) <= n else s[:n] + "..."


def tiny_png(rgb=(220, 30, 30), size=16):
    """生成一张纯色 PNG（不依赖 Pillow）。"""
    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    row = b"\x00" + bytes(rgb) * size
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(row * size))
    png += chunk(b"IEND", b"")
    return base64.b64encode(png).decode("ascii")


def tiny_pdf(text="SELFTEST PDF 2026"):
    """生成一页只含一行文字的最小 PDF（不依赖第三方库）。"""
    stream = ("BT /F1 24 Tf 72 720 Td (%s) Tj ET" % text).encode("latin-1")
    objs = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
        b"/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"\nendstream",
    ]
    out = b"%PDF-1.4\n"
    offsets = []
    for i, o in enumerate(objs, 1):
        offsets.append(len(out))
        out += b"%d 0 obj\n" % i + o + b"\nendobj\n"
    xref = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)
    for off in offsets:
        out += b"%010d 00000 n \n" % off
    out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)
    return base64.b64encode(out).decode("ascii")


def thinking_rejected(status, err):
    e = (err or "").lower()
    return status in (400, 422) and ("thinking" in e or "adaptive" in e or "budget" in e)


# ---------------------------------------------------------------- 测试项

def t_models(c, ctx):
    schemes = ("bearer", "x-api-key") if c.auth == "auto" else (c.auth,)
    results = {s: c.request("GET", "/v1/models?limit=1000", auth=s, timeout=15) for s in schemes}
    for s, r in results.items():
        if r[0] == 200:
            ctx["auth_models_ok"].add(s)
    usable = [r for r in results.values() if r[0] is not None]
    if not usable:
        r = list(results.values())[0]
        record("T01", "连通性 + /v1/models", "FAIL", "无法连接: %s" % r[2],
               "检查 Base URL、DNS、代理（Desktop 只支持 http/https 代理，不支持 SOCKS；"
               "Windows 上本脚本会读取系统代理，也可先设置 HTTPS_PROXY）。")
        ctx["unreachable"] = True
        return
    ok = [r for r in usable if r[0] == 200]
    st, hdrs, payload, dt = ok[0] if ok else usable[0]
    if st == 200 and isinstance(payload, dict) and isinstance(payload.get("data"), list):
        data = [m for m in payload["data"] if isinstance(m, dict)]
        ids = [m.get("id", "") for m in data]
        claude_ids = [i for i in ids if "claude" in i.lower() or "anthropic" in i.lower()]
        ctx["model_ids"] = claude_ids
        ctx["discovery"] = True
        tiers = ["%s=%s" % (m.get("id"), m.get("anthropic_family_tier")) for m in data if m.get("anthropic_family_tier")]
        one_m = [m.get("id") for m in data if m.get("supports_1m") is True
                 or (isinstance(m.get("max_input_tokens"), int) and m["max_input_tokens"] >= 1000000)]
        detail = "共 %d 个模型，其中 Claude 模型 %d 个，耗时 %.2fs" % (len(ids), len(claude_ids), dt)
        if not claude_ids:
            record("T01", "/v1/models 模型发现", "WARN", detail + "；没有 ID 含 claude/anthropic 的模型",
                   "自动发现只显示 ID 含 claude 或 anthropic 的模型，请在 Desktop 的 Models 中手动填写完整模型 ID。")
        elif dt > 3:
            record("T01", "/v1/models 模型发现", "WARN", detail,
                   "响应超过 3 秒，Desktop 可能判定发现失败；建议在 Models 中显式填写模型列表（设置脚本会自动写入）。")
        else:
            record("T01", "/v1/models 模型发现", "PASS", detail)
        info("Claude 模型: " + ", ".join(claude_ids[:30]) + (" ..." if len(claude_ids) > 30 else ""))
        if tiers:
            info("已标注 anthropic_family_tier: " + ", ".join(tiers[:10]))
        if one_m:
            info("标注支持 1M 上下文: " + ", ".join(one_m[:10]))
        if payload.get("has_more"):
            info("提示: 返回 has_more=true，Desktop 只读第一页（limit=1000），超出部分不会出现在选择器里。")
    elif st in (301, 302, 303, 307, 308):
        record("T01", "/v1/models 模型发现", "WARN", "返回重定向 %s -> %s" % (st, hdrs.get("Location", "")),
               "Desktop 不跟随重定向（连 http->https 也不行），请直接填写最终地址。")
    elif st in (401, 403):
        record("T01", "/v1/models 模型发现", "WARN", "HTTP %s: %s" % (st, err_text(payload)),
               "鉴权被拒，见 T02 的鉴权方式判断。")
    else:
        record("T01", "/v1/models 模型发现", "WARN", "HTTP %s: %s" % (st, err_text(payload)),
               "中转未实现 /v1/models（可选端点）。Desktop 中必须在 Models 里填写完整模型 ID（设置脚本会自动探测并写入）。")


def t_auth(c, ctx, model):
    body = {"model": model, "max_tokens": 64, "messages": [{"role": "user", "content": "只回复 OK"}]}
    res = {s: c.request("POST", "/v1/messages?beta=true", body, auth=s) for s in ("bearer", "x-api-key")}
    ok = [s for s, r in res.items() if r[0] == 200]
    rejected = [s for s, r in res.items() if r[0] in (401, 403)]
    summary = ", ".join("%s=%s" % (s, res[s][0]) for s in res)
    if c.auth in ("bearer", "x-api-key"):
        chosen = c.auth
    elif ok:
        chosen = "bearer" if "bearer" in ok else ok[0]
    else:  # 都没成功：优先展示"鉴权通过但别的地方出错"的那种方式
        passed = [s for s in res if res[s][0] is not None and res[s][0] not in (401, 403)]
        chosen = passed[0] if passed else "bearer"
    ctx["auth"] = chosen
    c.auth = chosen
    label = "Bearer" if chosen == "bearer" else "x-api-key"
    if chosen in ok:
        record("T02", "鉴权方式", "PASS", "%s；Desktop 的 Gateway auth scheme 选 %s" % (summary, label))
        RECO["inferenceGatewayAuthScheme"] = chosen
    elif ok:
        other = ok[0]
        record("T02", "鉴权方式", "FAIL", "%s；你指定的 %s 不可用，后续测试改用 %s" % (summary, chosen, other),
               "在 Desktop 中把 Gateway auth scheme 改为 %s。" % ("Bearer" if other == "bearer" else "x-api-key"))
        ctx["auth"] = c.auth = other
        RECO["inferenceGatewayAuthScheme"] = other
    elif len(rejected) == 2:
        record("T02", "鉴权方式", "FAIL", "%s；两种方式都被拒绝" % summary,
               "检查 API Key 是否正确、是否过期/欠费，或中转是否需要额外的自定义请求头（--header）。")
        ctx["auth_failed"] = True
    else:
        st, _, payload, _ = res[chosen]
        record("T02", "鉴权方式", "FAIL", "%s；%s" % (summary, err_text(payload)),
               "鉴权之外的错误，常见原因：Base URL 多了或少了路径（如 /v1）、模型 ID 不对（用 --model 指定）。")
        ctx["auth_failed"] = True


def t_basic(c, ctx, model):
    body = {"model": model, "max_tokens": 1024,
            "messages": [{"role": "user", "content": "用一句话介绍你自己。"}]}
    st, hdrs, payload, dt = c.request("POST", "/v1/messages?beta=true", body)
    if st == 200 and isinstance(payload, dict) and payload.get("type") == "message":
        usage = payload.get("usage") or {}
        txt = text_of(payload)
        if not txt:
            record("T03", "非流式 /v1/messages", "WARN", "返回成功但没有 text 块: %s" % block_types(payload))
        elif "input_tokens" not in usage or "output_tokens" not in usage:
            record("T03", "非流式 /v1/messages", "WARN", "usage 字段不完整: %s" % usage,
                   "usage 必须原样返回，Desktop 依赖它计算上下文和触发压缩。")
        else:
            record("T03", "非流式 /v1/messages", "PASS",
                   "%.1fs, stop_reason=%s, 回复: %s" % (dt, payload.get("stop_reason"), short(txt, 40)))
        if payload.get("model") and payload.get("model") != model:
            info("提示: 响应里的 model=%s 与请求的 %s 不同，中转可能做了模型映射。" % (payload.get("model"), model))
    else:
        record("T03", "非流式 /v1/messages", "FAIL", "HTTP %s: %s" % (st, err_text(payload)),
               "基础推理失败，先解决此项。")


def t_stream(c, ctx, model):
    body = {"model": model, "max_tokens": 2048,
            "messages": [{"role": "user", "content": "请从 1 数到 120，每个数字单独一行，不要输出任何其他内容。"}]}
    r = c.stream("/v1/messages?beta=true", body)
    if r["status"] != 200:
        record("T04", "流式 SSE（/v1/messages?beta=true）", "FAIL",
               "HTTP %s: %s" % (r["status"], stream_err(r)),
               "Desktop 所有对话都走流式，且路径带 ?beta=true 查询参数，中转必须支持。")
        return
    events = [(t, e) for t, e in r["events"] if e != "comment"]
    types = [e for _, e in events]
    missing = [e for e in ("message_start", "content_block_start", "content_block_delta",
                           "message_delta", "message_stop") if e not in types]
    core = [e for e in types if e != "ping"]
    order_bad = bool(core) and (core[0] != "message_start" or core[-1] != "message_stop")
    deltas = [t for t, e in events if e == "content_block_delta"]
    spread = (deltas[-1] - deltas[0]) if len(deltas) >= 2 else 0
    span = (events[-1][0] - events[0][0]) if len(events) >= 2 else 0     # 第一个事件到最后一个事件
    first_delta = deltas[0] if deltas else 0
    total = r["total"] or 0
    usage = ((r["message"] or {}).get("usage") or {}) if r["message"] else {}
    out_tokens = usage.get("output_tokens") or 0
    rate = (out_tokens / spread) if spread > 0 else 0
    detail = "首字节 %.2fs, 首字 %.2fs, 总耗时 %.2fs, 事件 %d 个, delta %d 个, ping %d 个" % (
        r["ttfb"] or 0, first_delta, total, len(types), len(deltas), types.count("ping"))
    if "text/event-stream" not in r["content_type"]:
        detail += ", Content-Type=%s" % (r["content_type"] or "（无）")
    buffer_advice = ("中转或反代缓冲了响应（Nginx 需 proxy_buffering off，Cloudflare 等 CDN 需关闭响应缓冲）。"
                     "缓冲会导致长回复约 5 分钟后断开、界面不逐字显示。")
    if r["error"]:
        record("T04", "流式 SSE", "FAIL", detail + "；" + r["error"][:200],
               "流必须完整结束于 message_delta + message_stop。")
    elif missing or order_bad:
        record("T04", "流式 SSE", "FAIL", detail + "；缺少事件: %s，顺序异常: %s" % (missing, order_bad),
               "中转必须按原顺序完整转发事件，缺 message_delta/message_stop 会被当作断线。")
    elif total > 1.5 and len(events) >= 5 and span < 0.2:
        # 整段缓冲：连 message_start 都和最后一个事件一起到达
        record("T04", "流式 SSE", "WARN", detail + "；全部 %d 个事件在 %.3fs 内一起到达（整段缓冲）" % (len(events), span),
               buffer_advice)
    elif out_tokens >= 100 and spread > 0 and rate > 800:
        # 分段缓冲：输出明显快于模型的生成速度，说明中间有人攒了一批再发
        record("T04", "流式 SSE", "WARN", detail + "；%d 个 token 在 %.2fs 内到达（约 %d token/s，远超生成速度，疑似分段缓冲）"
               % (out_tokens, spread, rate), buffer_advice)
    else:
        extra = "，输出 %d token / %.2fs" % (out_tokens, spread) if out_tokens else ""
        record("T04", "流式 SSE", "PASS", detail + extra)
        if "ping" not in types:
            info("提示: 本次未收到 ping。长思考、自动压缩时 ping 是连接上唯一的字节，中转不应过滤 ping。")
        if "text/event-stream" not in r["content_type"]:
            info("提示: 流式响应应返回 Content-Type: text/event-stream。")
        if first_delta > 3:
            info("提示: 首字 %.1f 秒偏慢（直连官方通常 1–2 秒）。多为上游排队或代理链路较长；"
                 "可加 --no-proxy 直连一次对比，直连明显更快就给中转域名加直连规则（见教程第 8 章）。" % first_delta)
    ctx["first_delta"] = first_delta


WEATHER_TOOL = {
    "name": "get_weather",
    "description": "查询指定城市的实时天气",
    "input_schema": {"type": "object",
                     "properties": {"city": {"type": "string", "description": "城市名称"}},
                     "required": ["city"]},
}
BASH_TOOL = {
    "name": "Bash",
    "description": "Run a shell command and return its output.",
    "input_schema": {"type": "object",
                     "properties": {"command": {"type": "string", "description": "The command to run"}},
                     "required": ["command"]},
}
THINKING_MODES = [("adaptive", {"type": "adaptive"}),
                  ("enabled", {"type": "enabled", "budget_tokens": 1024}),
                  ("none", None)]


def stream_with_thinking(c, ctx, body):
    """按 Desktop 的方式带 thinking（新模型用 adaptive）发送；被拒时依次降级。返回 (结果, 模式名)。"""
    start = [n for n, _ in THINKING_MODES].index(ctx.get("thinking_mode", "adaptive"))
    r, name = None, "none"
    for name, th in THINKING_MODES[start:]:
        b = dict(body)
        if th:
            b["thinking"] = th
        r = c.stream("/v1/messages?beta=true", b)
        if name != "none" and thinking_rejected(r["status"], r["error"]):
            continue
        break
    ctx["thinking_mode"] = name
    return r, name


def t_tools(c, ctx, model):
    first = {"model": model, "max_tokens": 4096, "tools": [WEATHER_TOOL],
             "messages": [{"role": "user", "content": "北京现在天气怎么样？请先调用 get_weather 工具查询，再根据结果回答。"}]}
    r1, mode = stream_with_thinking(c, ctx, first)
    if r1["status"] != 200 or not r1["message"]:
        record("T05", "工具调用 + 思考块回传（流式，两轮）", "FAIL", "第 1 轮 HTTP %s: %s" % (r1["status"], stream_err(r1)),
               "Desktop 的 Cowork/Code 完全依赖工具调用，中转必须透传 tools 字段和 tool_use 块。")
        return
    msg1 = r1["message"]
    uses = [b for b in msg1.get("content", []) if b.get("type") == "tool_use"]
    thinks = [b for b in msg1.get("content", []) if b.get("type") in ("thinking", "redacted_thinking")]
    if msg1.get("stop_reason") != "tool_use" or not uses:
        record("T05", "工具调用 + 思考块回传（流式，两轮）", "FAIL",
               "模型没有发起工具调用: stop_reason=%s, 块=%s" % (msg1.get("stop_reason"), block_types(msg1)),
               "检查中转是否丢弃了 tools 字段，或把请求转换成了不支持工具的格式。")
        return
    use = uses[0]
    if not isinstance(use.get("input"), dict) or not use["input"].get("city"):
        record("T05", "工具调用 + 思考块回传（流式，两轮）", "FAIL", "tool_use.input 异常: %s" % use.get("input"),
               "input_json_delta 没有被完整透传。")
        return
    no_sig = [b for b in thinks if b.get("type") == "thinking" and not b.get("signature")]
    if no_sig:
        record("T05", "工具调用 + 思考块回传（流式，两轮）", "FAIL", "thinking 块缺少 signature（%d 个）" % len(no_sig),
               "中转丢弃了 signature_delta。多轮工具调用第二轮起会 400，Desktop 只能删掉历史思考重试。")
        return
    second = {"model": model, "max_tokens": 4096, "tools": [WEATHER_TOOL], "messages": [
        first["messages"][0],
        {"role": "assistant", "content": msg1["content"]},  # 原样回传（含 thinking 块与签名）
        {"role": "user", "content": [{"type": "tool_result", "tool_use_id": use["id"],
                                      "content": "晴，气温 25°C，东南风 2 级，空气质量良"}]},
    ]}
    r2, _ = stream_with_thinking(c, ctx, second)
    if r2["status"] != 200 or not r2["message"]:
        record("T05", "工具调用 + 思考块回传（流式，两轮）", "FAIL", "第 2 轮 HTTP %s: %s" % (r2["status"], stream_err(r2)),
               "回传 tool_result 以及原样回传的 thinking 块/签名失败。中转不能改写 system、tools 或历史消息，"
               "否则会出现 signature 校验失败或 bound to a different conversation。")
        return
    ans = text_of(r2["message"])
    tdesc = "thinking=%s，思考块 %d 个%s" % (mode, len(thinks), "（签名完整，回传通过）" if thinks else "（本次未产生，签名回传未验证）")
    if not ans:
        record("T05", "工具调用 + 思考块回传（流式，两轮）", "WARN", "第 2 轮没有文本: %s；%s" % (block_types(r2["message"]), tdesc))
    elif mode != "adaptive":
        record("T05", "工具调用 + 思考块回传（流式，两轮）", "WARN", "%s；回答: %s" % (tdesc, short(ans, 40)),
               "中转不接受 thinking.type=adaptive（新模型的默认）。Desktop 会自动改用 enabled 重试，能用但每个模型首轮多一次失败请求。")
    else:
        record("T05", "工具调用 + 思考块回传（流式，两轮）", "PASS",
               "调用 %s(%s)；%s；回答: %s" % (use.get("name"), json.dumps(use["input"], ensure_ascii=False), tdesc, short(ans, 30)))


def t_beta(c, ctx, model):
    body = {"model": model, "max_tokens": 256, "messages": [{"role": "user", "content": "只回复 OK"}]}
    st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body, beta=BETA_1M)
    if st == 200:
        record("T06", "anthropic-beta 请求头透传", "PASS", "%s 被接受" % BETA_1M)
    else:
        record("T06", "anthropic-beta 请求头透传", "WARN", "HTTP %s: %s" % (st, err_text(payload)),
               "中转应原样转发 anthropic-beta（不要按名单过滤）。否则 1M 上下文条目、工具按需加载、服务端 Auto 审查等会失败。")


def t_classifier(c, ctx, user_choice):
    """Auto 模式内置安全检查的模型（autoModeClassifierModel）。"""
    cands = []
    if user_choice:
        cands.append(user_choice)
    if CLASSIFIER_DEFAULT not in cands:
        cands.append(CLASSIFIER_DEFAULT)
    for mid in sorted([m for m in ctx["model_ids"] if classifier_eligible(m)],
                      key=lambda m: (model_info(m)["family"] != "sonnet", -model_info(m)["rank"])):
        if mid not in cands:
            cands.append(mid)
    tried = []
    for mid in cands[:6]:
        if mid in CLASSIFIER_IGNORED:
            tried.append("%s=会被忽略" % mid)
            continue
        body = {"model": mid, "max_tokens": 64, "messages": [{"role": "user", "content": "只回复 OK"}]}
        st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body, beta=BETA_1M)
        note = ""
        if st in (400, 422) and ("beta" in err_text(payload).lower() or "context" in err_text(payload).lower()):
            st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body)
            note = "（不带 1M beta 头才成功）"
        if st == 200:
            ctx["classifier"] = mid
            RECO["autoModeClassifierModel"] = mid
            if mid != CLASSIFIER_DEFAULT:
                PS_ARGS.append("-ClassifierModel %s" % mid)
            status = "PASS" if not note else "WARN"
            record("T07", "Auto 模式分类器模型", status, "%s 可用%s；建议填入 Auto mode classifier model" % (mid, note),
                   "早期文档说明分类器请求可能带 %s，建议中转放行该 beta 值。" % BETA_1M)
            if tried:
                info("之前尝试: " + "；".join(tried))
            return
        tried.append("%s=HTTP %s" % (mid, st))
    record("T07", "Auto 模式分类器模型", "WARN", "没有可用的候选: " + "；".join(tried),
           "内置安全检查默认请求 claude-sonnet-5；中转不认这个 ID 时，被审查的操作会全部被拦。"
           "请让中转提供 claude-sonnet-5（或更早的 Sonnet / Opus 4.x），或保证 T16 服务端审查通过。")


def t_cache(c, ctx, model):
    nonce = "run-%d" % int(time.time() * 1000)
    para = ("This paragraph is filler text used to verify prompt caching through an API gateway "
            "for Claude Desktop third-party inference. ")
    system = [{"type": "text", "text": "You are a helpful assistant."},
              {"type": "text", "text": "Cache test %s.\n%s" % (nonce, para * 330),
               "cache_control": {"type": "ephemeral"}}]
    body = {"model": model, "max_tokens": 256, "system": system,
            "messages": [{"role": "user", "content": "只回复 OK"}]}
    usages = []
    for i in range(3):
        st, _, p, _ = c.request("POST", "/v1/messages?beta=true", body)
        if st != 200:
            record("T08", "提示缓存 cache_control", "WARN", "第 %d 次 HTTP %s: %s" % (i + 1, st, err_text(p)),
                   "中转不接受 system 块数组或 cache_control 字段，Desktop 的请求会失败或无法缓存。")
            return
        usages.append((p or {}).get("usage", {}) if isinstance(p, dict) else {})
        if i >= 1 and (usages[-1].get("cache_read_input_tokens") or 0) > 0:
            break
        if i < 2:
            time.sleep(2)
    u1, last = usages[0], usages[-1]
    if all("cache_read_input_tokens" not in u and "cache_creation_input_tokens" not in u for u in usages):
        record("T08", "提示缓存 cache_control", "WARN", "usage 中没有缓存字段: %s" % last,
               "中转需原样返回 usage（含 cache_creation_input_tokens / cache_read_input_tokens），否则上下文计算偏小、压缩不及时。")
    elif (last.get("cache_read_input_tokens") or 0) > 0:
        record("T08", "提示缓存 cache_control", "PASS",
               "第 1 次写入 %s，第 %d 次命中 %s 个 token" % (u1.get("cache_creation_input_tokens"), len(usages),
                                                     last.get("cache_read_input_tokens")))
        if len(usages) > 2:
            info("提示: 第 2 次未命中、第 3 次才命中，中转可能在多个上游账号间轮询，实际命中率会偏低。")
    else:
        record("T08", "提示缓存 cache_control", "WARN", "连续 %d 次 cache_read_input_tokens=0，usage=%s" % (len(usages), last),
               "缓存未命中：每轮都按全价计费且更慢。检查中转是否剥离 cache_control、改写 system/tools，"
               "或在多个上游账号间轮询（应按会话粘性路由）。")


def t_count(c, ctx, model):
    body = {"model": model, "messages": [{"role": "user", "content": "Hello, Claude"}]}

    def ok(st, payload):
        return st == 200 and isinstance(payload, dict) and isinstance(payload.get("input_tokens"), int)

    st, _, payload, _ = c.request("POST", "/v1/messages/count_tokens?beta=true", body)
    if ok(st, payload):
        record("T09", "/v1/messages/count_tokens", "PASS", "input_tokens=%s" % payload["input_tokens"])
        return
    # 再试不带 ?beta=true 的路径，区分"中转路由问题"和"上游不支持"
    st2, _, payload2, _ = c.request("POST", "/v1/messages/count_tokens", body)
    if ok(st2, payload2):
        record("T09", "/v1/messages/count_tokens", "WARN",
               "带 ?beta=true 时 HTTP %s: %s；不带时正常（input_tokens=%s）" % (st, err_text(payload, 100), payload2["input_tokens"]),
               "Desktop 发出的计数请求带 ?beta=true，请服务商让这个路径和不带参数时一样转发。"
               "不处理也能用，只是上下文用量显示为估算值。")
    else:
        why = ("upstream_error 表示请求已到中转，是它的上游不支持计数接口，只有服务商能解决。"
               if "upstream" in err_text(payload) else "中转没有提供这个接口，只有服务商能解决。")
        record("T09", "/v1/messages/count_tokens", "INFO",
               "HTTP %s: %s（不带 ?beta=true 也失败）" % (st, err_text(payload, 120)),
               "可选接口，无需处理：Desktop 改用估算，只影响上下文用量显示的精度。" + why)


def t_websearch(c, ctx, model):
    body = {"model": model, "max_tokens": 4096,
            "tools": [{"type": WEB_SEARCH_TYPE, "name": "web_search", "max_uses": 2}],
            "messages": [{"role": "user", "content": "请使用网络搜索查找 Python 编程语言的官方网站，只回答网址。"}]}
    r = c.stream("/v1/messages?beta=true", body)
    if r["status"] != 200:
        record("T10", "服务端 web_search 工具", "WARN", "HTTP %s: %s" % (r["status"], stream_err(r, 200)),
               "中转不支持服务端搜索工具。在 Desktop 的 Connectors 中添加内置 Web search（Brave/Tavily/Exa/自建）。")
        ctx["websearch"] = False
        return
    types = block_types(r["message"])
    if "server_tool_use" in types and "web_search_tool_result" in types:
        record("T10", "服务端 web_search 工具", "PASS", "回答: %s" % short(text_of(r["message"]), 60))
        ctx["websearch"] = True
    else:
        record("T10", "服务端 web_search 工具", "WARN", "请求成功但没有搜索结果块: %s" % types,
               "中转可能忽略了服务端工具。建议在 Desktop 中配置内置 Web search 连接器。")
        ctx["websearch"] = False


def t_effort(c, ctx, model):
    body = {"model": model, "max_tokens": 512, "output_config": {"effort": "low"},
            "messages": [{"role": "user", "content": "只回复 OK"}]}
    st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body)
    how = "不带 beta 头"
    if st != 200:
        st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body, beta=BETA_EFFORT)
        how = "带 %s" % BETA_EFFORT
    if st == 200:
        record("T11", "effort 参数（output_config.effort）", "PASS", "被接受（%s）" % how)
    else:
        record("T11", "effort 参数（output_config.effort）", "WARN", "HTTP %s: %s" % (st, err_text(payload)),
               "Desktop 的 Effort（思考强度）控件依赖该字段。客户端会去掉它重试，能用但该控件无效。")


def t_image(c, ctx, model):
    body = {"model": model, "max_tokens": 1024, "messages": [{"role": "user", "content": [
        {"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": tiny_png()}},
        {"type": "text", "text": "这张图片是什么颜色？只回答颜色。"}]}]}
    st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body)
    if st == 200:
        record("T12", "图片输入（base64 image 块）", "PASS", "回答: %s" % short(text_of(payload), 30))
    else:
        record("T12", "图片输入（base64 image 块）", "WARN", "HTTP %s: %s" % (st, err_text(payload)),
               "截图、图片附件将无法使用。")


ANTHROPIC_ERROR_TYPES = ("invalid_request_error", "authentication_error", "permission_error", "not_found_error",
                         "request_too_large", "rate_limit_error", "api_error", "overloaded_error", "billing_error",
                         "timeout_error")


def t_error(c, ctx, model):
    """错误透传：上游的 400/404 应以 Anthropic 格式、原状态码、原文案返回。"""
    probes = [
        ("不存在的模型", {"model": "claude-nonexistent-model-for-selftest", "max_tokens": 16,
                    "messages": [{"role": "user", "content": "hi"}]}),
        # 未知内容块类型：只有上游 API 会拒绝，中转一般不会改写，适合检验上游 400 是否原样返回
        ("非法内容块", {"model": model, "max_tokens": 16, "messages": [{"role": "user", "content": [
            {"type": "selftest_unknown_block", "text": "hi"}]}]}),
    ]
    good, bad, retyped = [], [], []
    for label, body in probes:
        st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body)
        shaped = isinstance(payload, dict) and payload.get("type") == "error" and isinstance(payload.get("error"), dict)
        if st is not None and 400 <= st < 500 and shaped:
            et = payload["error"].get("type")
            good.append("%s→%s %s" % (label, st, et))
            if et not in ANTHROPIC_ERROR_TYPES:
                retyped.append("%s（%s）" % (et, label))
        elif st == 200:
            bad.append("%s→HTTP 200（请求被中转改写或放行，上游的错误没有返回）" % label)
        else:
            bad.append("%s→HTTP %s: %s" % (label, st, err_text(payload, 100)))
    if not bad:
        record("T13", "错误格式透传", "PASS", "；".join(good))
        if retyped:
            info("提示: 错误类型被中转改成 %s，状态码与文案保留。Desktop 主要按状态码和文案判断，一般不受影响；"
                 "最好请服务商原样转发 Anthropic 的错误类型。" % "、".join(retyped))
    else:
        record("T13", "错误格式透传", "WARN", "；".join(bad + good),
               "错误应保持 Anthropic 格式 {\"type\":\"error\",\"error\":{...}}、原状态码和原文案；"
               "否则上下文超长时无法自动压缩重试，各类能力被拒时也无法自动降级重试。")


OFFICIAL_MAX_RE = re.compile(r"max_tokens\D{0,4}\d+\s*>\s*\d+|maximum allowed number of output tokens", re.I)
MAX_PROBE_BIG = 10000000   # 远超任何模型的输出上限：官方 API 一定拒绝


BUDGET_ERR_RE = re.compile(r"max_tokens\W{0,6}must be greater than\W{0,6}(thinking\.)?budget_tokens", re.I)
TYPICAL_MAX = (32000, 64000)   # Desktop / Claude Code 常见的 max_tokens 取值
THINKING_ENABLED_MODELS = ("claude-sonnet-4-5", "claude-sonnet-4-6", "claude-haiku-4-5", "claude-opus-4-5",
                           "claude-opus-4-6", "claude-sonnet-4-5-20250929", "claude-haiku-4-5-20251001")


def _budget_probe(c, model, m, budget):
    """用思考预算当"尺子"：官方要求 budget_tokens < max_tokens，否则直接 400（不产生费用）。"""
    body = {"model": model, "max_tokens": m, "thinking": {"type": "enabled", "budget_tokens": budget},
            "messages": [{"role": "user", "content": "只回复 OK"}]}
    r = c.stream("/v1/messages?beta=true", body)
    if r["status"] == 200 and not r["error"]:
        kinds = [x.get("type") for x in (r["message"] or {}).get("content") or []]
        if "thinking" in kinds or "redacted_thinking" in kinds:
            return "ok", ""
        return "other", "响应里没有思考块（中转丢弃了 thinking 参数）"
    msg = stream_err(r, 200)
    if BUDGET_ERR_RE.search(msg):
        return "budget", msg
    if OFFICIAL_MAX_RE.search(msg):
        return "too_big", msg
    return "other", "HTTP %s %s" % (r["status"], msg)


def probe_max_value(c, model, m):
    """判断 max_tokens=m 到达上游时是否保持原值。返回 same / lowered / raised / too_big / unknown。
    B：预算 = m，官方必拒；若被放行，说明 m 被调大了。
    A：预算 = m-1，官方会接受；若被拒，说明 m 被改小了。"""
    b, msg = _budget_probe(c, model, m, m)
    if b == "ok":
        return "raised", ""
    if b == "too_big":
        return "too_big", msg
    if b != "budget":
        return "unknown", msg
    a, msg = _budget_probe(c, model, m, m - 1)
    if a == "ok":
        return "same", ""
    if a == "budget":
        return "lowered", ""
    if a == "too_big":
        return "too_big", msg
    return "unknown", msg


def t_maxtokens(c, ctx, model):
    """max_tokens 是否原样转发。
    ① 过小的值（8）是否被遵守；② 过大的值（1000 万）是否原样交给上游（官方必拒）；
    ③ Desktop 常用的取值（32000、64000）是否原样到达上游——只有③被改小才会截断长回复。"""
    body = {"model": model, "max_tokens": 8,
            "messages": [{"role": "user", "content": "请写一段 100 字左右的自我介绍。"}]}
    st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body)
    small, small_desc = None, ""
    if st == 200 and isinstance(payload, dict):
        sr = payload.get("stop_reason")
        ot = (payload.get("usage") or {}).get("output_tokens")
        small = sr == "max_tokens" and (not isinstance(ot, int) or ot <= 8)
        small_desc = "8 %s" % ("被遵守" if small else "未被遵守（输出了 %s token）" % ot)
    else:
        small_desc = "8 的请求失败: HTTP %s: %s" % (st, err_text(payload, 80))

    body = {"model": model, "max_tokens": MAX_PROBE_BIG, "messages": [{"role": "user", "content": "只回复 OK"}]}
    r = c.stream("/v1/messages?beta=true", body)
    msg = stream_err(r, 160) if r["status"] != 200 else ""
    if r["status"] == 200:
        big, big_desc = "rewritten", "1000 万被中转改写后放行（官方会拒绝）"
    elif r["status"] and 400 <= r["status"] < 500 and OFFICIAL_MAX_RE.search(msg):
        big, big_desc = "upstream", "1000 万原样到达上游（被官方按输出上限拒绝）"
    elif r["status"] and 400 <= r["status"] < 500:
        big, big_desc = "relay", "1000 万被拒绝，但不是官方的提示: HTTP %s %s" % (r["status"], msg)
    else:
        big, big_desc = "error", "1000 万的请求异常: HTTP %s %s" % (r["status"], msg)

    # ③ 常用取值：优先用支持 enabled 思考、且严格校验"预算 < 上限"的 4.x 模型，最后才用测试模型
    #   （新模型可能允许预算超过上限，用它测会把"原样"误判为"被调大"）
    typical, used, why = {}, None, ""
    ids = ctx.get("model_ids", [])
    cands = [m for m in THINKING_ENABLED_MODELS if m in ids] or [THINKING_ENABLED_MODELS[0]]
    cands = list(dict.fromkeys(cands[:2] + [model]))
    for m in cands:
        res, why = probe_max_value(c, m, TYPICAL_MAX[0])
        if res != "unknown":
            used, typical[TYPICAL_MAX[0]] = m, res
            break
    if used:
        for v in TYPICAL_MAX[1:]:
            typical[v], _ = probe_max_value(c, used, v)
    names = {"same": "原样", "lowered": "被改小", "raised": "被调大", "too_big": "超过模型上限，未测"}
    if typical:
        typ_desc = "常用值 " + "、".join("%d %s" % (v, names.get(r_, r_)) for v, r_ in typical.items())
        if used != model:
            typ_desc += "（用 %s 测）" % used
    else:
        typ_desc = "常用值无法测量（%s）" % short(why, 80)

    detail = "max_tokens：%s；%s；%s" % (small_desc, big_desc, typ_desc)
    measured = [r_ for r_ in typical.values() if r_ in ("same", "lowered", "raised")]
    long_out, long_cut = ctx.get("long_out"), ctx.get("long_cut")
    if "lowered" in measured or long_cut:
        record("T20", "max_tokens 透传", "WARN", detail + ("；T18 长回复在 %s token 处被截断" % long_cut if long_cut else ""),
               "中转把正常的 max_tokens 改小了，超过它设定值的长回复会被截断（回复突然中止）。"
               "这只能由服务商修改：请对方原样转发 max_tokens，只在超过模型上限时截到上限。")
    elif measured and small and big == "upstream" and all(r_ == "same" for r_ in measured):
        record("T20", "max_tokens 透传", "PASS", detail)
    elif measured and all(r_ == "same" for r_ in measured):
        record("T20", "max_tokens 透传", "INFO", detail,
               "中转只替换超出正常范围的值（过小，或超过模型上限），Desktop 实际使用的取值原样转发，"
               "长回复不会被截断。无需处理。")
    elif measured and all(r_ in ("same", "raised") for r_ in measured):
        record("T20", "max_tokens 透传", "INFO", detail,
               "中转把常用的 max_tokens 调大了：长回复不会提前截断，只是与官方不完全一致。无需处理。")
    elif big == "upstream" and small is False:
        record("T20", "max_tokens 透传", "INFO", detail,
               "中转只把过小的 max_tokens 调大了，大的值原样转发，长回复不会被截断。无需处理。")
    elif big == "rewritten" or big in ("relay", "error"):
        note = "；T18 已确认 %s token 的长回复没有被截断" % long_out if long_out else ""
        record("T20", "max_tokens 透传", "WARN", detail + note,
               "中转改写了 max_tokens，但无法确认常用取值是否被改小。"
               + ("" if long_out else "用 --long 运行 T18，看长回复是否提前截断；") +
               "如果长回复经常突然中止，请服务商原样转发 max_tokens。")
    else:
        record("T20", "max_tokens 透传", "PASS", detail)


def t_pdf(c, ctx, model):
    body = {"model": model, "max_tokens": 512, "messages": [{"role": "user", "content": [
        {"type": "document", "source": {"type": "base64", "media_type": "application/pdf", "data": tiny_pdf()}},
        {"type": "text", "text": "这个 PDF 里写了什么？只回答原文。"}]}]}
    st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body)
    if st == 200:
        ans = text_of(payload)
        status = "PASS" if "SELFTEST" in ans.upper() or "2026" in ans else "WARN"
        record("T14", "PDF 输入（document 块）", status, "回答: %s" % short(ans, 40),
               "请求成功但没读出 PDF 文字，中转可能把 document 块转换丢了。")
    else:
        record("T14", "PDF 输入（document 块）", "WARN", "HTTP %s: %s" % (st, err_text(payload)),
               "PDF 附件将无法直接阅读（Cowork 仍可在沙箱里用代码解析）。")


def t_toolsearch(c, ctx, model):
    """Desktop 新版在网关上默认开启工具按需加载：defer_loading + tool_reference + tool-search-tool-2025-10-19。"""
    tid = "toolu_01SelfTestToolSearch0001"
    body = {"model": model, "max_tokens": 1024,
            "tools": [
                {"name": "tool_search", "description": "Search deferred tools by keyword and load them.",
                 "input_schema": {"type": "object", "properties": {"query": {"type": "string"}},
                                  "required": ["query"]}},
                dict(WEATHER_TOOL, defer_loading=True),
            ],
            "messages": [
                {"role": "user", "content": "北京现在天气怎么样？请先用 tool_search 查找天气工具，再调用它。"},
                {"role": "assistant", "content": [{"type": "tool_use", "id": tid, "name": "tool_search",
                                                   "input": {"query": "weather"}}]},
                {"role": "user", "content": [{"type": "tool_result", "tool_use_id": tid,
                                              "content": [{"type": "tool_reference", "tool_name": "get_weather"}]}]},
            ]}
    r = c.stream("/v1/messages?beta=true", body, beta=BETA_TOOL_SEARCH)
    if r["status"] == 200 and r["message"]:
        names = [b.get("name") for b in r["message"].get("content", []) if b.get("type") == "tool_use"]
        if "get_weather" in names:
            record("T15", "工具按需加载（tool search）", "PASS", "defer_loading / tool_reference 透传正常，模型调用了 get_weather")
            RECO["toolSearchEnabled"] = True
            ctx["toolsearch"] = "on"
        else:
            record("T15", "工具按需加载（tool search）", "WARN", "请求被接受，但模型没有调用展开后的工具: %s" % block_types(r["message"]),
                   "tool_reference 可能没有被展开。MCP 工具多时可先保持开启观察；出现工具找不到再关闭 Enable tool search。")
            ctx["toolsearch"] = "unknown"
    elif r["status"] in (400, 422):
        record("T15", "工具按需加载（tool search）", "WARN", "HTTP %s: %s" % (r["status"], stream_err(r, 200)),
               "中转不接受 %s / defer_loading / tool_reference。Desktop 会自动去掉后重试，"
               "但每个会话都会多一次失败请求，建议关闭 Enable tool search（toolSearchEnabled=false）。" % BETA_TOOL_SEARCH)
        RECO["toolSearchEnabled"] = False
        PS_ARGS.append("-ToolSearch off")
        ctx["toolsearch"] = "off"
    else:
        record("T15", "工具按需加载（tool search）", "FAIL", "HTTP %s: %s" % (r["status"], stream_err(r, 200)),
               "中转以 400/422 以外的状态拒绝该请求，Desktop 无法自动降级，请求会直接失败。"
               "必须关闭 Enable tool search（toolSearchEnabled=false）。")
        RECO["toolSearchEnabled"] = False
        PS_ARGS.append("-ToolSearch off")
        ctx["toolsearch"] = "off"


def t_safeguards(c, ctx, model):
    """服务端 Auto 模式审查：beta dangerous-tool-use-2026-09-03 + 顶层 safeguards → message_delta.delta.safeguard_results。"""
    body = {"model": model, "max_tokens": 256,
            "safeguards": [{"type": "dangerous_tool_use", "classifier_context": {"v": 1, "permission_mode": "auto"}}],
            "tools": [BASH_TOOL], "tool_choice": {"type": "tool", "name": "Bash"},
            "messages": [{"role": "user", "content": "Run: echo hello"}]}
    r = c.stream("/v1/messages?beta=true", body, beta=BETA_SAFEGUARDS)
    if r["status"] in (400, 422) and "tool_choice" in (r["error"] or ""):
        body["tool_choice"] = {"type": "auto"}
        body["messages"] = [{"role": "user", "content": "请调用 Bash 工具执行 echo hello。"}]
        r = c.stream("/v1/messages?beta=true", body, beta=BETA_SAFEGUARDS)
    name = "服务端 Auto 模式审查（safeguards）"
    off_advice = ("Desktop 新版默认开启 Server-side Auto mode checks；中转做不到时 Auto 模式会卡住约 300 秒或拒绝操作。"
                  "请关闭它（inferenceGatewayAutoModeServerChecks=false），改用内置安全检查（需 T07 通过）。")

    def set_off():
        RECO["inferenceGatewayAutoModeServerChecks"] = False
        PS_ARGS.append("-ServerAutoModeChecks off")
        ctx["server_checks"] = False

    if r["status"] != 200 or not r["message"]:
        record("T16", name, "WARN", "HTTP %s: %s" % (r["status"], stream_err(r, 200)), off_advice)
        return set_off()
    msg = r["message"]
    ids = [b.get("id") for b in msg.get("content", []) if b.get("type") == "tool_use"]
    sr = msg.get("safeguard_results")
    if not ids:
        record("T16", name, "WARN", "模型没有调用工具，无法判断: %s" % block_types(msg), "可再运行一次；仍不行按不通过处理。")
        return set_off()
    if not sr:
        record("T16", name, "WARN", "响应里没有 safeguard_results（中转丢弃了 safeguards 字段、beta 值或返回结果）", off_advice)
        return set_off()
    entry = next((e for e in sr if isinstance(e, dict) and e.get("type") == "dangerous_tool_use"), {})
    status = (entry.get("status") or {})
    uses = status.get("tool_uses") or {}
    if status.get("type") != "available":
        record("T16", name, "WARN", "上游表示不审查本会话: status=%s" % json.dumps(status, ensure_ascii=False)[:120], off_advice)
        return set_off()
    if not any(i in uses for i in ids):
        record("T16", name, "WARN", "safeguard_results 的 tool_use id 与响应中的不一致（中转改写了 id）", off_advice)
        return set_off()
    outcome = (uses.get(ids[0]) or {}).get("outcome")
    record("T16", name, "PASS", "safeguard_results 正常返回，%s → %s" % (ids[0][:18], outcome))
    RECO["inferenceGatewayAutoModeServerChecks"] = True
    ctx["server_checks"] = True


def t_system_msg(c, ctx, model):
    """新模型会在 user 消息之后插入 role=system 的提醒；中转转换格式时常拒绝。
    官方 API 规定 system 条目只能跟在 user 消息（或以服务端工具结果结尾的 assistant 消息）之后。"""
    body = {"model": model, "max_tokens": 256, "messages": [
        {"role": "user", "content": "你好"},
        {"role": "assistant", "content": "你好！有什么可以帮你？"},
        {"role": "user", "content": "只回复 OK"},
        {"role": "system", "content": "提醒：回答尽量简短。"}]}
    st, _, payload, _ = c.request("POST", "/v1/messages?beta=true", body)
    msg = err_text(payload, 160)
    if st == 200:
        record("T17", "对话中途的 system 消息", "PASS", "被接受，回答: %s" % short(text_of(payload), 20))
    elif st == 400 and "must follow" in msg:
        # 这是官方 API 自己的排列校验：说明 role=system 已原样到达上游
        record("T17", "对话中途的 system 消息", "PASS", "上游 API 已收到 role=system（返回的是官方的排列校验）: %s" % short(msg, 60))
    else:
        record("T17", "对话中途的 system 消息", "WARN", "HTTP %s: %s" % (st, msg),
               "Desktop 会自动把这些提醒移到 user 消息里重试，能用；但每个会话首轮多一次失败请求，"
               "且部分提醒的缓存位置改变。若测试模型早于 Opus 4.8，此项失败属正常。")


def t_long(c, ctx, model):
    body = {"model": model, "max_tokens": 16000,
            "messages": [{"role": "user", "content": "写一篇约 6000 字的中文长文，主题是城市交通的百年变迁，分 10 节，每节都要充分展开。"}]}
    r = c.stream("/v1/messages?beta=true", body, timeout=900)
    ev = [t for t, e in r["events"]]
    gaps = [b - a for a, b in zip(ev, ev[1:])]
    max_gap = max(gaps) if gaps else 0
    usage = (r["message"] or {}).get("usage", {}) if r["message"] else {}
    detail = "总耗时 %.0fs，输出 %s token，事件间最大间隔 %.1fs" % (r["total"] or 0, usage.get("output_tokens"), max_gap)
    types = [e for _, e in r["events"]]
    stop = (r["message"] or {}).get("stop_reason") if r["message"] else None
    out_tokens = usage.get("output_tokens") or 0
    if r["status"] == 200 and not r["error"] and "message_stop" in types:
        if stop == "max_tokens" and out_tokens < body["max_tokens"] * 0.9:
            record("T18", "长响应（--long）", "WARN",
                   detail + "；回复在 %d token 处因 max_tokens 停止，而请求的上限是 %d" % (out_tokens, body["max_tokens"]),
                   "中转把 max_tokens 改小了，长回复会被截断。请服务商原样转发 max_tokens。")
            ctx["long_cut"] = out_tokens
        else:
            record("T18", "长响应（--long）", "PASS", detail + "，stop_reason=%s" % stop)
            ctx["long_out"] = out_tokens
    else:
        record("T18", "长响应（--long）", "FAIL", detail + "；HTTP %s %s" % (r["status"], (r["error"] or "")[:160]),
               "长回复中途断开：检查中转与各级反代的响应超时（应长于最慢的完整响应）、是否缓冲 SSE、是否过滤 ping。")


HOSTS = [
    ("downloads.claude.ai", "https://downloads.claude.ai/", "Cowork 虚拟机镜像、内嵌 Claude CLI、模型目录"),
    ("releases.claude.com", "https://releases.claude.com/", "内置浏览器站点安全检查"),
    ("www.claudeusercontent.com", "https://www.claudeusercontent.com/", "Artifact 交互预览"),
    ("cdnjs.cloudflare.com", "https://cdnjs.cloudflare.com/", "Artifact 预览依赖库"),
    ("cdn.jsdelivr.net", "https://cdn.jsdelivr.net/", "Artifact 预览依赖库"),
    ("fonts.googleapis.com", "https://fonts.googleapis.com/", "Artifact 预览字体"),
]


def probe(url, timeout=8):
    """返回 (HTTP 状态码或 None, 错误文本)。任何 HTTP 响应都说明网络可达。"""
    req = urllib.request.Request(url, method="GET", headers={"user-agent": "claude-desktop-gateway-selftest/2.3"})
    try:
        resp = OPENER.open(req, timeout=timeout)
        return resp.status, ""
    except urllib.error.HTTPError as e:
        return e.code, ""
    except Exception as e:
        return None, "%s: %s" % (type(e).__name__, e)


def t_network(c, ctx):
    proxies = {} if NO_PROXY_MODE else urllib.request.getproxies()
    if NO_PROXY_MODE:
        info("本次使用 --no-proxy 直连；Desktop 实际走系统代理，此项结果仅供对比")
    elif proxies.get("https"):
        info("本机网络检查使用代理: %s（Desktop 使用系统代理，两者应一致）" % proxies.get("https"))
    bad = []
    for host, url, use in HOSTS:
        st, err = probe(url)
        if st is None:
            bad.append("%s（%s）" % (host, use))
    st, err = probe("https://api.anthropic.com/api/web/domain_info?domain=example.com")
    if st is None or st == 403:
        reason = "无法连接" if st is None else "HTTP 403（地区限制）"
        info("api.anthropic.com %s → Code 中网页抓取前的域名检查会失败" % reason)
        RECO["skipWebFetchPreflight"] = True
        PS_ARGS.append("-WebFetchCheck skip")
        ctx["preflight"] = False
    else:
        RECO["skipWebFetchPreflight"] = False
        ctx["preflight"] = True
    pre = "api.anthropic.com 可用（保留 WebFetch 域名检查）" if ctx["preflight"] else "api.anthropic.com 不可用（应开启 Skip WebFetch domain check）"
    if bad:
        record("T19", "外部主机连通性", "WARN", pre + "；不可达: " + "、".join(bad),
               "downloads.claude.ai 不可达时请用官方离线安装包；Artifact 相关主机不可达时预览会空白。")
    else:
        record("T19", "外部主机连通性", "PASS", pre + "；Desktop 依赖的其他主机均可达")


# ---------------------------------------------------------------- 主流程

def main():
    ap = argparse.ArgumentParser(description="Claude Desktop 第三方 API（Gateway）兼容性自检 v2.3")
    ap.add_argument("--base-url", default=os.environ.get("GATEWAY_BASE_URL"),
                    help="网关根地址，例如 https://api.example.com（脚本会请求 {base}/v1/messages）")
    ap.add_argument("--api-key", default=os.environ.get("GATEWAY_API_KEY"))
    ap.add_argument("--model", default=os.environ.get("GATEWAY_MODEL"),
                    help="测试用模型 ID；不填则从 /v1/models 中挑选最新的 Sonnet")
    ap.add_argument("--auth", choices=["auto", "bearer", "x-api-key"], default="auto",
                    help="鉴权头方式；auto=两种都试")
    ap.add_argument("--classifier-model", default="",
                    help="优先测试的 Auto 模式分类器模型 ID；不填则依次测 claude-sonnet-5 和更早的 Sonnet/Opus")
    ap.add_argument("--header", action="append", default=[],
                    help="额外请求头，格式 'Name: value'，可重复（对应 Desktop 的 Custom inference headers）")
    ap.add_argument("--timeout", type=float, default=180)
    ap.add_argument("--skip", default="", help="跳过的测试编号，逗号分隔，如 T08,T10")
    ap.add_argument("--long", action="store_true", help="额外运行 T18 长响应测试（约 1 万输出 token）")
    ap.add_argument("--json-out", default="", help="把结果与推荐设置写入该 JSON 文件")
    ap.add_argument("--no-proxy", action="store_true",
                    help="不使用任何代理直连，用于和走代理时的首字节/首字时间对比")
    args = ap.parse_args()
    global OPENER, NO_PROXY_MODE
    if args.no_proxy:
        OPENER = urllib.request.build_opener(NoRedirect(), urllib.request.ProxyHandler({}))
        NO_PROXY_MODE = True

    if not args.base_url or not args.api_key:
        ap.error("必须提供 --base-url 和 --api-key（或环境变量 GATEWAY_BASE_URL / GATEWAY_API_KEY）")

    extra = {}
    for h in args.header:
        if ":" not in h:
            ap.error("--header 格式应为 'Name: value'")
        k, v = h.split(":", 1)
        extra[k.strip()] = v.strip()

    skip = {s.strip().upper() for s in args.skip.split(",") if s.strip()}
    base = args.base_url.strip().rstrip("/")
    print("=" * 76)
    print("Claude Desktop 第三方 API 自检 v%s   目标: %s/v1/messages" % (VERSION, base))
    print("=" * 76)
    if base.endswith("/v1"):
        record("T00", "Base URL 格式", "WARN", "Base URL 以 /v1 结尾，实际请求将是 %s/v1/messages" % base,
               "Desktop 会自动拼接 /v1/messages，通常应填写不带 /v1 的根地址。若后续全部 404，请去掉 /v1 再试。")
    if base.startswith("http://") and not re.match(r"^http://(127\.|localhost|\[::1\])", base):
        info("提示: 使用明文 http，Key 与对话内容会以明文传输。")

    c = Client(base, args.api_key, args.auth, extra, args.timeout)
    ctx = {"model_ids": [], "auth_models_ok": set(), "auth": None, "discovery": False}

    t_models(c, ctx)
    if ctx.get("unreachable"):
        return finish(ctx, base, None, args)

    model = args.model or pick_model(ctx["model_ids"]) or DEFAULT_MODEL_FALLBACK
    info("测试模型: %s%s" % (model, "" if args.model else "（自动选择，可用 --model 指定）"))
    t_auth(c, ctx, model)
    if ctx.get("auth_failed"):
        return finish(ctx, base, model, args)

    tests = [
        ("T03", lambda: t_basic(c, ctx, model)),
        ("T04", lambda: t_stream(c, ctx, model)),
        ("T05", lambda: t_tools(c, ctx, model)),
        ("T06", lambda: t_beta(c, ctx, model)),
        ("T07", lambda: t_classifier(c, ctx, args.classifier_model.strip())),
        ("T08", lambda: t_cache(c, ctx, model)),
        ("T09", lambda: t_count(c, ctx, model)),
        ("T10", lambda: t_websearch(c, ctx, model)),
        ("T11", lambda: t_effort(c, ctx, model)),
        ("T12", lambda: t_image(c, ctx, model)),
        ("T13", lambda: t_error(c, ctx, model)),
        ("T14", lambda: t_pdf(c, ctx, model)),
        ("T15", lambda: t_toolsearch(c, ctx, model)),
        ("T16", lambda: t_safeguards(c, ctx, model)),
        ("T17", lambda: t_system_msg(c, ctx, model)),
        ("T19", lambda: t_network(c, ctx)),
        ("T20", lambda: t_maxtokens(c, ctx, model)),
    ]
    if args.long:   # T18 放在 T19 之前，T20 可参考它的结果
        tests.insert([t for t, _ in tests].index("T19"), ("T18", lambda: t_long(c, ctx, model)))
    for tid, fn in tests:
        if tid in skip:
            record(tid, "（已跳过）", "SKIP")
            continue
        try:
            fn()
        except Exception as e:  # 脚本自身异常不应中断其他测试
            record(tid, "脚本异常", "FAIL", "%s: %s" % (type(e).__name__, e))
    return finish(ctx, base, model, args)


def finish(ctx, base, model, args):
    counts = {}
    for r in RESULTS:
        counts[r[2]] = counts.get(r[2], 0) + 1
    print("=" * 76)
    print("结果: " + "  ".join("%s=%d" % (k, counts.get(k, 0)) for k in STATUSES))
    if counts.get("INFO"):
        print("      INFO = 与官方有差异或可选功能缺失，但不影响使用，无需处理")
    print("-" * 76)
    blocking = [r for r in RESULTS if r[2] == "FAIL" and r[0] in BLOCKING]
    code = 1 if counts.get("FAIL") else 0
    if blocking:
        print("存在阻断性问题（%s），Claude Desktop 无法正常工作。请先按上面的建议解决，再重新运行本脚本。"
              % ", ".join(r[0] for r in blocking))
    else:
        # Auto 模式：服务端审查与内置检查都不可用时，建议关闭 Auto 模式，避免 Code 新会话默认进入一个会拦截一切的模式
        if ctx.get("server_checks") is False and not ctx.get("classifier") and "T07" not in args.skip.upper():
            RECO["autoModeEnabled"] = False
            info("Auto 模式的两种安全检查都不可用 → 建议 autoModeEnabled=false（设置脚本会自动处理）。")
        print("建议在 Claude Desktop（Developer > Configure Third-Party Inference）中填写：")
        print("  Inference provider : Gateway")
        print("  Gateway base URL   : %s" % base)
        if ctx.get("auth"):
            print("  Gateway auth scheme: %s" % ("Bearer" if ctx["auth"] == "bearer" else "x-api-key"))
        print("  Credential kind    : Static API key")
        if ctx.get("model_ids"):
            print("  Models             : 可留空自动发现；建议运行设置脚本写入精简后的列表（第一个为默认）")
        else:
            print("  Models             : 必须手动填写完整模型 ID，例如 %s" % (model or DEFAULT_MODEL_FALLBACK))
        if ctx.get("websearch") is False:
            print("  Web search         : 在 Connectors 中添加内置 Web search（Brave/Tavily/Exa/custom）")
        elif ctx.get("websearch"):
            print("  Web search         : 服务端搜索可用，无需额外配置")
        keys = ("toolSearchEnabled", "inferenceGatewayAutoModeServerChecks", "autoModeClassifierModel",
                "autoModeEnabled", "skipWebFetchPreflight")
        snippet = {k: RECO[k] for k in keys if k in RECO}
        if snippet:
            print("  需按实测设置的项（JSON）:")
            for line in json.dumps(snippet, ensure_ascii=False, indent=2).splitlines():
                print("    " + line)
        if PS_ARGS:
            print("  设置脚本会自动实测这些项；如想直接沿用本次结论，可加参数：")
            print("    " + " ".join(dict.fromkeys(PS_ARGS)))
    print("=" * 76)
    if args.json_out:
        try:
            with open(args.json_out, "w", encoding="utf-8") as f:
                json.dump({"version": VERSION, "base_url": base, "model": model,
                           "results": [dict(zip(("id", "name", "status", "detail", "advice"), r)) for r in RESULTS],
                           "recommend": RECO}, f, ensure_ascii=False, indent=2)
            print("结果已写入 %s" % args.json_out)
        except OSError as e:
            print("写入 %s 失败: %s" % (args.json_out, e))
    return code


if __name__ == "__main__":
    sys.exit(main())
