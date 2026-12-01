"""Exercise a real Iodine listener and require graceful shutdown."""
from http.client import HTTPConnection
from pathlib import Path
import os
import signal
import socket
import subprocess
import sys
import time


def check(port, path, status, body, payload=None, content_type="text/plain"):
    conn = HTTPConnection("127.0.0.1", port, timeout=2)
    try:
        conn.request("POST" if payload else "GET", path, body=payload)
        response = conn.getresponse()
        actual = (response.status, response.read())
        if actual != (status, body):
            raise ValueError(f"{path}: expected {(status, body)!r}, got {actual!r}")
        if status == 200 and response.getheader("Content-Type") != content_type:
            raise ValueError(f"{path}: unexpected Content-Type")
    finally:
        conn.close()


def main(config):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    native = Path(config).suffix not in (".ru", ".nru")
    hello = Path(config).parent.name == "hello"
    command = [config] if native else ["bundle", "exec", "ruby", "-e", 'load Gem.bin_path("iodine","iodine")',
               "--", "-w", "1", "-t", "1", "-b", "127.0.0.1", "-p", str(port), config]
    log = Path("build") / (Path(config).name + ".server.log")
    with log.open("w") as output:
        server = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT,
                                  env=dict(os.environ, PORT=str(port)))
        try:
            deadline = time.monotonic() + 5
            while True:
                if server.poll() is not None:
                    raise RuntimeError(log.read_text())
                try:
                    if native:
                        check(port, "/", 200, b"Hello, world!\n", content_type="text/plain; charset=utf-8")
                    elif hello:
                        check(port, "/", 200, b"Hello, world!")
                    else:
                        check(port, "/", 200, b"ok")
                    break
                except ConnectionRefusedError:
                    if time.monotonic() > deadline:
                        raise TimeoutError(log.read_text())
                    time.sleep(.05)
            if hello:
                check(port, "/hello/Ada", 200, b"Hello, Ada!")
                check(port, "/hello/Grace", 200, b"Hello, Grace!")
                check(port, "/missing", 404, b"")
            elif not native:
                check(port, "/answer", 200, b"42")
                check(port, "/missing", 404, b"")
                check(port, "/echo", 200, b"posted body", b"posted body")
            if config.endswith(".nru"):
                check(port, "/stream", 200, b"first\nsecond\n")
        finally:
            if server.poll() is None:
                server.send_signal(signal.SIGTERM)
                try:
                    server.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()
                    raise
        if server.returncode:
            raise RuntimeError(log.read_text())
    print("ok")


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
        sys.exit(str(error))
