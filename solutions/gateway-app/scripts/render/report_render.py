#!/usr/bin/env python3
"""report-render —— host 模式测试报告 HTML 渲染（inline CSS；六列状态表；原子替换由调用方负责）。

输入=元数据 dict（health-probe 组装——schema 对齐 net network-report.yaml）；
输出=HTML 字符串（render_html(meta)）。零凭据内容（探测=可达性/状态码断言）。
"""
import html


def esc(s):
    return html.escape(str(s if s is not None else ""), quote=True)


def render_html(meta):
    rows = meta.get("services") or []
    excluded = meta.get("excluded") or []
    access = meta.get("access") or {}
    tr = "".join(
        "<tr><td>%s</td><td class='%s'>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>"
        % (esc(r.get("service")), "ok" if r.get("status") == "ready" else "bad",
           esc(r.get("status")), esc(r.get("url")) if r.get("status") == "ready" else esc(r.get("url")),
           esc(r.get("probed_at")), esc(r.get("last_ok")) or "—", esc(r.get("fail_reason")) or "—")
        for r in rows
    )
    xr = "".join(
        "<tr><td>%s</td><td>%s</td></tr>" % (esc(x.get("item")), esc(x.get("reason")))
        for x in excluded
    )
    acc = "".join("<li><b>%s</b> = %s</li>" % (esc(k), esc(v)) for k, v in access.items())
    eps = " · ".join(esc(e) for e in (meta.get("endpoints") or {}).get("proxies", []))
    ready_n = sum(1 for r in rows if r.get("status") == "ready")
    return f"""<!doctype html><html lang="zh"><head><meta charset="utf-8">
<title>gateway-app 测试报告 · {esc(meta.get('instance'))}</title><style>
body{{font-family:system-ui,sans-serif;margin:24px;background:#0f172a;color:#e2e8f0}}
h1{{font-size:20px}} h2{{font-size:16px;margin-top:24px}}
table{{border-collapse:collapse;width:100%}} td,th{{border:1px solid #334155;padding:6px 10px;font-size:13px}}
th{{background:#1e293b}} .ok{{color:#4ade80;font-weight:bold}} .bad{{color:#f87171;font-weight:bold}} .meta{{color:#94a3b8}}
.card{{background:#1e293b;border-radius:8px;padding:12px 16px;margin:10px 0;font-size:13px;line-height:1.7}}
small{{color:#94a3b8}}</style></head><body>
<h1>gateway-app 测试报告 · {esc(meta.get('instance'))} <small>（合成 {esc(meta.get('generated_at'))} · 60s 自动刷新 · host 模式）</small></h1>
<h2>服务健康（{ready_n}/{len(rows)} ready）</h2>
<table><tr><th>服务</th><th>状态</th><th>入口/URL</th><th>探测时点</th><th>last_ok</th><th>失败原因</th></tr>{tr}</table>
<h2>excluded（net 域——零触碰零探测，调整②口径）</h2>
<table><tr><th>项</th><th>说明</th></tr>{xr}</table>
<h2>访问入口（变量占位——零硬编码 IP，调整①口径）</h2>
<ul class="card">{acc}</ul>
<h2>端点</h2><div class="card">NET 页={esc((meta.get('endpoints') or {}).get('net_page',''))} · 报告={esc((meta.get('endpoints') or {}).get('report',''))} · 反代={eps}</div>
<small>gateway-app · 服务平面 · 探测=可达性/状态码断言（零凭据） · 形态对齐 net report-refresh（60s/原子替换/probed_at 逐项）</small></body></html>"""


if __name__ == "__main__":
    import json
    import os
    import sys
    meta = json.load(open(sys.argv[1], encoding="utf-8")) if len(sys.argv) > 1 else {}
    out = sys.argv[2] if len(sys.argv) > 2 else "/dev/stdout"
    text = render_html(meta)
    tmp = out + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, out)
    print(f"report-render: {out} 渲染完成（services={len(meta.get('services') or [])}）")
