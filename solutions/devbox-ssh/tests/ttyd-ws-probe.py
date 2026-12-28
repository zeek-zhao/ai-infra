#!/usr/bin/env python3
# solutions/devbox-ssh/tests/ttyd-ws-probe.py —— ttyd WebSocket 功能探针（stdlib-only）
# 复刻 ttyd 1.7.7 页面 JS 同款握手序列（取证自 GET / 返回的 index.html）：
#   1) GET /token → {"token": ...}
#   2) WS Upgrade /ws，Sec-WebSocket-Protocol: tty（页面 new WebSocket(url, ["tty"])）
#   3) onopen 后先发 TEXT 帧 JSON {"AuthToken":..,"columns":..,"rows":..}
#   4) 二进制帧首字节=类型字符："0"=OUTPUT/INPUT，"1"=SET_WINDOW_TITLE/RESIZE_TERMINAL
# 客户端帧按 RFC6455 必须掩码；此处实现最小读写。
# 用法: ttyd-ws-probe.py <host> <port>   （exit 0 = 实发命令回显命中）
import base64
import json
import os
import socket
import sys
import time

host = sys.argv[1]
port = int(sys.argv[2])
marker = "ttyd-ws-ok-%d" % os.getpid()


def http_token(host, port):
    s = socket.create_connection((host, port), timeout=10)
    s.sendall(("GET /token HTTP/1.1\r\nHost: %s:%d\r\nConnection: close\r\n\r\n" % (host, port)).encode())
    data = b""
    while True:
        chunk = s.recv(4096)
        if not chunk:
            break
        data += chunk
    s.close()
    body = data.split(b"\r\n\r\n", 1)[1]
    token = json.loads(body.decode()).get("token", "")
    print("[probe] /token -> %r" % token)
    return token


def ws_upgrade(host, port):
    key = base64.b64encode(os.urandom(16)).decode()
    s = socket.create_connection((host, port), timeout=10)
    req = (
        "GET /ws HTTP/1.1\r\nHost: %s:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
        "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: tty\r\n\r\n"
        % (host, port, key)
    )
    s.sendall(req.encode())
    resp = b""
    while b"\r\n\r\n" not in resp:
        chunk = s.recv(4096)
        if not chunk:
            break
        resp += chunk
    head, _, rest = resp.partition(b"\r\n\r\n")
    lines = head.decode(errors="replace").splitlines()
    status = lines[0]
    proto = [ln.split(":", 1)[1].strip() for ln in lines if ln.lower().startswith("sec-websocket-protocol")]
    print("[probe] ws upgrade -> %s | subprotocol echoed: %s" % (status, proto or "NONE"))
    assert " 101 " in status + " ", "ws upgrade failed: %s" % status
    return s, rest


def send_frame(sock, opcode, payload):
    frame = bytearray([0x80 | opcode])
    n = len(payload)
    mask = os.urandom(4)
    if n < 126:
        frame.append(0x80 | n)
    elif n < 65536:
        frame.append(0x80 | 126)
        frame += n.to_bytes(2, "big")
    else:
        frame.append(0x80 | 127)
        frame += n.to_bytes(8, "big")
    frame += mask
    frame += bytes(c ^ mask[i % 4] for i, c in enumerate(payload))
    sock.sendall(bytes(frame))


def recv_frames(sock, seconds):
    sock.settimeout(0.5)
    end = time.time() + seconds
    buf = b""
    frames = []
    while time.time() < end:
        try:
            chunk = sock.recv(65536)
            if not chunk:
                break
            buf += chunk
        except socket.timeout:
            continue
        while True:
            if len(buf) < 2:
                break
            opcode = buf[0] & 0x0F
            length = buf[1] & 0x7F
            off = 2
            if length == 126:
                if len(buf) < 4:
                    break
                length = int.from_bytes(buf[2:4], "big")
                off = 4
            elif length == 127:
                if len(buf) < 10:
                    break
                length = int.from_bytes(buf[2:10], "big")
                off = 10
            if len(buf) < off + length:
                break
            frames.append((opcode, buf[off : off + length]))
            buf = buf[off + length :]
    return frames


def output_text(frames):
    return b"".join(p[1:] for op, p in frames if op == 0x2 and p[:1] == b"0").decode(errors="replace")


token = http_token(host, port)
sock, rest = ws_upgrade(host, port)
init = json.dumps({"AuthToken": token, "columns": 80, "rows": 24})
send_frame(sock, 0x1, init.encode())  # TEXT 帧：页面 onSocketOpen 同款首包
first = recv_frames(sock, 5)
title = b"".join(p[1:] for op, p in first if op == 0x2 and p[:1] == b"1").decode(errors="replace")
out_first = output_text(first)
print("[probe] window title: %r" % title.strip())
print("[probe] 初始 OUTPUT 尾部: %r" % out_first[-80:])
send_frame(sock, 0x2, ("0" + "echo %s; pwd\n" % marker).encode())  # BINARY INPUT：类型"0"+命令（单帧回显+pwd）
second = recv_frames(sock, 6)
out_second = output_text(second)
hit = marker in out_second
print("[probe] 实发命令回显: %s（marker=%s）" % ("命中" if hit else "未命中", marker))
print("[probe] 回显尾部: %r" % out_second[-120:])
ok = hit
# 可选：启动目录断言（第 3 参=期望 cwd，如 /work——ttyd 默认目录特性实证；pwd 与
# marker 同帧下发，取 marker 之后的首个输出行）
if len(sys.argv) > 3 and sys.argv[3]:
    cwd_hit = False
    after = out_second.split(marker, 1)
    if len(after) == 2:
        tail = after[1]
        cwd_hit = sys.argv[3] in tail
    print("[probe] ttyd 启动目录=%s: %s" % (sys.argv[3], "命中" if cwd_hit else "未命中"))
    ok = ok and cwd_hit
sock.close()
sys.exit(0 if ok else 1)
