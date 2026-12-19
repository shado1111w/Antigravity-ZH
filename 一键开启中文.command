#!/usr/bin/python3 -I
"""从 Google 签名的 Antigravity.app 读取本机资源，仅在内存中启用简体中文。"""
import argparse
import http.server
import io
import json
import mmap
import os
from pathlib import Path
import plistlib
import re
import select
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import zipfile

HOME = Path.home()
APP = Path("/Applications/Antigravity.app")
MAIN = APP / "Contents/MacOS/Antigravity"
SERVER = APP / "Contents/Resources/bin/language_server"
STATE = HOME / "Library/Application Support/Antigravity-ZH"
HELPER = STATE / "local-ui.py"
LOG = HOME / "Library/Logs/Antigravity-ZH.log"
PROFILE = HOME / ".zlogin"
ZH, EN = "i18n/zh-CN.json", "i18n/en.json"
START = "# >>> Antigravity-ZH (managed) >>>"
END = "# <<< Antigravity-ZH (managed) <<<"
HOOK = START + r"""
if [[ ${ANTIGRAVITY_RESOLVING_ENVIRONMENT:-} == 1 && -z ${AGY_DEV_UI_URL:-} && -r "$HOME/Library/Application Support/Antigravity-ZH/local-ui.py" ]]; then
    if _agy_zh_local_url="$(/usr/bin/python3 -I "$HOME/Library/Application Support/Antigravity-ZH/local-ui.py" --prepare "$PPID" 2>>"$HOME/Library/Logs/Antigravity-ZH.log")" && [[ $_agy_zh_local_url == http://127.0.0.1:<1-65535> ]]; then
        export AGY_DEV_UI_URL="$_agy_zh_local_url"
    fi
    unset _agy_zh_local_url
fi
""" + END + "\n"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def log(message):
    with LOG.open("a") as out:
        print(time.strftime("%Y-%m-%d %H:%M:%S"), message, file=out)


def verify():
    meta = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    require(meta["CFBundleIdentifier"] == "com.google.antigravity", "原版标识不匹配。")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "-R",
                    '=anchor apple generic and certificate leaf[subject.OU] = "EQHXZ8M8AV"', APP],
                   check=True, timeout=5)
    return meta["CFBundleShortVersionString"]


def embedded_zip(server):
    # 从 ZIP 目录尾倒推边界，避免把可执行文件里其他 ZIP 当作界面资源。
    with server.open("rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as buf:
        require(buf.find(b"AGY_DEV_UI_URL") >= 0, "此版本未找到本地界面入口。")
        marker = buf.find(ZH.encode())
        require(marker >= 0, "客户端没有内置简体中文。")
        end = buf.find(b"PK\x05\x06", marker)
        while end >= 0 and end + 22 <= len(buf):
            size, offset, comment = struct.unpack_from("<IIH", buf, end + 12)
            start = end - size - offset
            if (0 <= start < marker and buf[start:start+4] == b"PK\x03\x04"
                    and buf[end-size:end-size+4] == b"PK\x01\x02"):
                return io.BytesIO(buf[start:end+22+comment])
            end = buf.find(b"PK\x05\x06", end + 4)
    raise ValueError("找不到完整的内置界面资源。")


def parse_version(version):
    parts = [int(p) for p in re.findall(r"\d+", version)[:3]]
    require(len(parts) >= 2, "无法解析客户端版本号。")
    return tuple(parts + [0] * (3 - len(parts)))


def verify_i18n_flag(js, func_name):
    start = js.find(b"async function " + func_name + b"(")
    require(start >= 0 and b'"enable-i18n"' in js[start:start+600], "语言实验开关校验失败。")


def enable_i18n_241(js):
    # 2.41.x：storageService 回调内联在开关调用中，无独立的 storageService 选项。
    pattern = (
        rb'enabled:([\w$]+)\([\w$]+,\(\)=>[\w$]+\.then\([\w$]+=>[\w$]+\.storageService\)\)'
        rb',appConfigLocale:window\.__APP_CONFIG__\?\.locale\|\|void 0'
    )
    hits = list(re.finditer(pattern, js))
    require(len(hits) == 1, "2.41.x 语言开关位置不唯一或版本不兼容。")
    hit = hits[0]
    verify_i18n_flag(js, hit[1])
    return js[:hit.start()] + b'enabled:true,appConfigLocale:"zh-CN"' + js[hit.end():]


def enable_i18n_242(js):
    # 2.42.0+：新增 storageService 持久化与设置页语言选择器，storage getter 被提取为复用变量。
    pattern = (
        rb'enabled:([\w$]+)\([\w$]+,([\w$]+)\)'
        rb'(,storageService:\2\(\),)'
        rb'appConfigLocale:window\.__APP_CONFIG__\?\.locale\|\|void 0'
    )
    hits = list(re.finditer(pattern, js))
    require(len(hits) == 1, "2.42.0+ 语言开关位置不唯一或版本不兼容。")
    hit = hits[0]
    verify_i18n_flag(js, hit[1])
    replacement = b'enabled:true' + hit[3] + b'appConfigLocale:"zh-CN"'
    return js[:hit.start()] + replacement + js[hit.end():]


def enable_i18n(js, version):
    # 按客户端版本分支处理，仅启用 i18n 并设置默认语言，保留其余实验与持久化逻辑。
    if parse_version(version) >= (2, 42, 0):
        return enable_i18n_242(js)
    return enable_i18n_241(js)


def resources():
    version = verify()
    with zipfile.ZipFile(embedded_zip(SERVER)) as z:
        names = z.namelist()
        require(len(set(names)) == len(names) and {ZH, EN, "main.js", "index.html"} <= set(names),
                "界面资源不完整。")
        zh, en = json.loads(z.read(ZH)), json.loads(z.read(EN))
        require(zh and zh.keys() == en.keys(), "官方语言包不完整。")
        files = {name: z.read(name) for name in names if not name.endswith("/")}
    files["main.js"] = enable_i18n(files["main.js"], version)
    return files, version, len(zh)


MIME = {".html": "text/html; charset=utf-8", ".js": "text/javascript", ".mjs": "text/javascript",
        ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml",
        ".png": "image/png", ".mp3": "audio/mpeg", ".wasm": "application/wasm",
        ".woff2": "font/woff2", ".webp": "image/webp"}


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass  # 不记录请求路径、请求头或账号信息。

    def setup(self):
        super().setup()
        self.connection.settimeout(5)

    def do_HEAD(self):
        self.respond(False)

    def do_GET(self):
        self.respond(True)

    def respond(self, body):
        # 只按包内文件名读取内存字典。绝不把请求映射到磁盘文件或代理到第三方。
        host = self.headers.get("Host", "").split(":")[0].lower()
        if host not in ("127.0.0.1", "localhost"):
            return self.send_error(403)
        name = urllib.parse.unquote(self.path.partition("?")[0]).lstrip("/") or "index.html"
        if ".." in name.split("/") or "\\" in name:
            return self.send_error(404)
        if name not in self.server.files and ("text/html" in self.headers.get("Accept", "")
                                              or name.startswith(("c/", "settings/"))):
            name = "index.html"
        data = self.server.files.get(name)
        if data is None:
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Type", MIME.get(Path(name).suffix, "application/octet-stream"))
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        if body:
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError, socket.timeout):
                return
            if name in ("main.js", ZH) and name not in self.server.seen:
                self.server.seen.add(name)
                log("已提供 " + name)


class LocalServer(http.server.ThreadingHTTPServer):
    request_queue_size = 64
    allow_reuse_address = False

    def handle_error(self, request, client_address):
        pass


def is_original(pid):
    result = subprocess.run(["/bin/ps", "-p", str(pid), "-o", "comm="],
                            stdout=subprocess.PIPE, text=True, timeout=2)
    return result.returncode == 0 and result.stdout.strip() == str(MAIN)


def serve(pid):
    require(is_original(pid), "原版进程已退出。")
    events = select.kqueue()
    event = select.kevent(pid, filter=select.KQ_FILTER_PROC, flags=select.KQ_EV_ADD | select.KQ_EV_ONESHOT,
                          fflags=select.KQ_NOTE_EXIT)
    events.control([event], 0, 0)
    files, version, count = resources()
    with LocalServer(("127.0.0.1", 0), Handler) as server:
        server.files, server.seen = files, set()
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        log("原版 %s，中文 %d 条，关联进程 %d，服务就绪。" % (version, count, pid))
        print("http://127.0.0.1:%d" % server.server_port, flush=True)
        sys.stdout.close()
        events.control([], 1, None)
        server.shutdown()
    events.close()
    log("原版进程 %d 已退出，资源服务已关闭。" % pid)


def prepare(pid):
    # 非原版进程不启动服务，包括旧的中文副本、远端会话和普通终端。
    if not is_original(pid):
        return 1
    with LOG.open("a") as out:
        child = subprocess.Popen(["/usr/bin/python3", "-I", HELPER, "--serve", str(pid)],
                                 stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=out,
                                 cwd=STATE, start_new_session=True,
                                 env={"HOME": str(HOME), "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"})
        try:
            require(select.select([child.stdout], [], [], 7)[0], "资源初始化超时。")
            url = child.stdout.readline().decode().strip()
            require(re.fullmatch(r"http://127\.0\.0\.1:\d+", url), "资源初始化失败。")
            print(url, flush=True)
        except Exception:
            if child.poll() is None:
                child.terminate()
            raise
    return 0


def write_atomic(dest, data, mode):
    with tempfile.NamedTemporaryFile(dir=dest.parent, delete=False) as f:
        f.write(data)
        os.fchmod(f.fileno(), mode)
    os.replace(f.name, dest)


def configure(enable):
    require(not PROFILE.is_symlink(), "~/.zlogin 为符号链接，未修改。")
    previous = PROFILE.read_bytes() if PROFILE.exists() else b""
    block = HOOK.encode()
    if START.encode() in previous or END.encode() in previous:
        require(previous.count(block) == 1 and previous.count(START.encode()) == 1, "已有启动段被修改，已保留。")
        if enable:
            return
        updated = previous.replace(block, b"", 1)
    elif enable:
        updated = previous + (b"\n" if previous and not previous.endswith(b"\n") else b"") + block
    else:
        return
    if not updated:
        PROFILE.unlink()
        return
    subprocess.run(["/bin/zsh", "-fn"], input=updated, check=True)
    mode = PROFILE.stat().st_mode & 0o777 if PROFILE.exists() else 0o600
    write_atomic(PROFILE, updated, mode)


def main():
    p = argparse.ArgumentParser(description="Antigravity 原版免重签中文")
    g = p.add_mutually_exclusive_group()
    g.add_argument("--prepare", type=int, help=argparse.SUPPRESS)
    g.add_argument("--serve", type=int, help=argparse.SUPPRESS)
    g.add_argument("--check", action="store_true", help="只检查本机原版和语言包")
    g.add_argument("--install", action="store_true", help="只安装，不打开应用")
    g.add_argument("--restore", action="store_true", help="移除中文启动配置")
    args = p.parse_args()
    if args.prepare:
        return prepare(args.prepare)
    if args.serve:
        return serve(args.serve)
    if args.restore:
        configure(False)
        if HELPER.is_file() and not HELPER.is_symlink() and HELPER.read_bytes() == Path(__file__).read_bytes():
            HELPER.unlink()
        print("已移除原版中文启动配置。用 ⌘Q 完全退出后重新打开原版生效。")
        return
    files, version, count = resources()
    print("Google 签名验证通过，Antigravity %s，官方中文 %d 条。" % (version, count))
    if args.check:
        return
    require(os.environ.get("SHELL", "/bin/zsh") == "/bin/zsh", "此版本仅支持 zsh。")
    require(not STATE.is_symlink() and not HELPER.is_symlink(), "安装目录异常。")
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    LOG.parent.mkdir(parents=True, exist_ok=True)
    write_atomic(HELPER, Path(__file__).read_bytes(), 0o600)
    configure(True)
    print("已开启原版中文。正在运行的客户端需要完全退出后再打开。")
    if not args.install:
        subprocess.run(["/usr/bin/open", APP], check=True)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        sys.exit("Antigravity-ZH: " + str(exc))
