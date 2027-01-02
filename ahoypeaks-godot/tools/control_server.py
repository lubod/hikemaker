#!/usr/bin/env python3
"""Lightweight HTTP control API for starting, stopping, and monitoring AhoyPeaks 3D."""

from __future__ import annotations

import datetime as dt
import getpass
import json
import os
import signal
import socket
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

HOST = os.environ.get("AHOYPEAKS_CTL_HOST", "100.64.0.7")
PORT = int(os.environ.get("AHOYPEAKS_CTL_PORT", "8087"))
STREAM_HOST = os.environ.get("AHOYPEAKS_STREAM_HOST", "100.64.0.7")
STREAM_PORT = int(os.environ.get("AHOYPEAKS_STREAM_PORT", "8088"))
STREAM_URL = f"https://{STREAM_HOST}:{STREAM_PORT}/"
# The page with the panel; a hub behind a login gateway has its address only in the settings of the service
HUB_URL = os.environ.get("AHOYPEAKS_HUB_URL", "http://100.64.0.7:8080/")

SCRIPT_DIR = Path(__file__).resolve().parent
PLAY_SCRIPT = SCRIPT_DIR / "play_remote.sh"
WEB_DIR = SCRIPT_DIR.parents[1] / "web-control"

RUN_USER = os.environ.get("USER") or getpass.getuser()
_xdg = os.environ.get("XDG_RUNTIME_DIR")
if _xdg and Path(_xdg).is_dir() and os.access(_xdg, os.W_OK):
    RUN_DIR = Path(_xdg)
elif Path(f"/run/user/{os.getuid()}").is_dir() and os.access(f"/run/user/{os.getuid()}", os.W_OK):
    RUN_DIR = Path(f"/run/user/{os.getuid()}")
else:
    RUN_DIR = Path("/tmp")

PID_FILE = RUN_DIR / f"ahoypeaks_remote_{RUN_USER}_{STREAM_PORT}.pid"
STATE_FILE = RUN_DIR / "ahoypeaks_ctl_state.json"
LOG_FILE = Path(f"/tmp/ahoypeaks_remote_{RUN_USER}_{STREAM_PORT}.log")

ALLOWED_ORIGINS = {
    "http://100.64.0.7:8080",
    "{0.scheme}://{0.netloc}".format(urlsplit(HUB_URL)),
    "http://100.64.0.7:8087",
    "http://localhost:8080",
    "http://127.0.0.1:8080",
}

VALID_MAPS = {"tatry", "nizke_tatry", "slovensky_raj", "velicka", "teryho", "wilderness"}
VALID_QUALITIES = {"laptop", "low", "high", "ultra"}
VALID_FPS = {30, 45, 60}
DEFAULT_CONFIG: dict[str, Any] = {
    "map": "tatry",
    "quality": "laptop",
    "fps": 60,
    "bitrate": 12000,
    "hidpi": False,
}

STATIC_FILES: dict[str, tuple[str, str]] = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/index.html": ("index.html", "text/html; charset=utf-8"),
    "/style.css": ("style.css", "text/css; charset=utf-8"),
    "/app.js": ("app.js", "application/javascript; charset=utf-8"),
}

MAX_BODY_BYTES = 16 * 1024
_action_lock = threading.Lock()
_action_in_progress = threading.Event()


def _load_state() -> dict[str, Any]:
    try:
        data = json.loads(STATE_FILE.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            return data
    except (OSError, json.JSONDecodeError):
        pass
    return {"config": dict(DEFAULT_CONFIG), "started_at": None}


def _save_state(config: dict[str, Any], started_at: str | None) -> None:
    tmp = STATE_FILE.with_suffix(".json.tmp")
    payload = {"config": config, "started_at": started_at}
    try:
        tmp.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
        os.replace(tmp, STATE_FILE)
    except OSError:
        try:
            tmp.unlink(missing_ok=True)
        except OSError:
            pass


def _get_selkies_pid() -> int | None:
    try:
        raw = PID_FILE.read_text(encoding="utf-8").strip()
        if not raw.isdigit():
            return None
        pid = int(raw)
        os.kill(pid, 0)
        cmdline = Path(f"/proc/{pid}/cmdline").read_bytes()
        if b"selkies" not in cmdline:
            return None
        return pid
    except (OSError, ValueError):
        return None


def _get_godot_pid() -> int | None:
    proc = Path("/proc")
    try:
        for entry in proc.iterdir():
            if not entry.name.isdigit():
                continue
            try:
                cmd = (entry / "cmdline").read_bytes()
            except OSError:
                continue
            # The program itself: this server and the tests have the name of the project in their commands too
            args = cmd.split(b"\0")
            if Path(os.fsdecode(args[0])).name.lower().startswith("godot") and b"ahoypeaks-godot" in cmd and b"--headless" not in args:
                return int(entry.name)
    except OSError:
        return None
    return None


def _check_tcp(host: str, port: int, timeout: float = 0.5) -> bool:
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except OSError:
        return False


def _proc_uptime_sec(pid: int) -> int | None:
    try:
        sys_uptime = float(Path("/proc/uptime").read_text(encoding="utf-8").split()[0])
        stat_txt = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8")
        rparen = stat_txt.rfind(")")
        if rparen == -1:
            return None
        fields = stat_txt[rparen + 2 :].split()
        # starttime is field 22 (1-indexed), index 19 after comm + ')'
        start_ticks = int(fields[19])
        clk_tck = os.sysconf("SC_CLK_TCK")
        uptime = sys_uptime - (start_ticks / clk_tck)
        return max(0, int(uptime))
    except (OSError, ValueError, IndexError):
        return None


def _system_stats() -> dict[str, Any]:
    load1: float | None = None
    mem_avail_mb: int | None = None
    gpu_busy_pct: int | None = None

    try:
        load1 = round(float(Path("/proc/loadavg").read_text(encoding="utf-8").split()[0]), 2)
    except (OSError, ValueError, IndexError):
        pass

    try:
        for line in Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            if line.startswith("MemAvailable:"):
                kb = int(line.split()[1])
                mem_avail_mb = kb // 1024
                break
    except (OSError, ValueError, IndexError):
        pass

    try:
        for p in sorted(Path("/sys/class/drm").glob("card*/device/gpu_busy_percent")):
            try:
                val = p.read_text(encoding="utf-8").strip()
                if val.isdigit():
                    gpu_busy_pct = int(val)
                    break
            except OSError:
                continue
    except OSError:
        pass

    return {
        "load1": load1,
        "mem_avail_mb": mem_avail_mb,
        "gpu_busy_pct": gpu_busy_pct,
    }


def _read_log_tail(max_lines: int = 40, max_bytes: int = 8192) -> str:
    try:
        size = LOG_FILE.stat().st_size
        with LOG_FILE.open("rb") as fh:
            if size > max_bytes:
                fh.seek(size - max_bytes)
            chunk = fh.read()
        text = chunk.decode("utf-8", errors="replace")
        lines = text.splitlines()
        return "\n".join(lines[-max_lines:])
    except OSError:
        return ""


def _parse_config(payload: Any, fallback: dict[str, Any]) -> dict[str, Any]:
    if payload is None:
        return dict(fallback)
    if not isinstance(payload, dict):
        raise ValueError("JSON telo musí byť objekt.")

    map_mode = payload.get("map", fallback.get("map", DEFAULT_CONFIG["map"]))
    if map_mode == "tatry_full":  # saved by an older version; that map is a part of this one
        map_mode = "tatry"
    if not isinstance(map_mode, str) or map_mode not in VALID_MAPS:
        raise ValueError(f"Neplatná mapa '{map_mode}'. Povolené: tatry, nizke_tatry, slovensky_raj, velicka, teryho, wilderness.")

    quality = payload.get("quality", fallback.get("quality", DEFAULT_CONFIG["quality"]))
    if not isinstance(quality, str) or quality not in VALID_QUALITIES:
        raise ValueError(f"Neplatná kvalita '{quality}'. Povolené: laptop, low, high, ultra.")

    fps_raw = payload.get("fps", fallback.get("fps", DEFAULT_CONFIG["fps"]))
    if isinstance(fps_raw, bool):
        raise ValueError("Neplatné FPS.")
    try:
        fps = int(fps_raw)
    except (TypeError, ValueError) as exc:
        raise ValueError(f"Neplatné FPS '{fps_raw}'.") from exc
    if fps not in VALID_FPS:
        raise ValueError(f"Neplatné FPS '{fps}'. Povolené: 30, 45, 60.")

    bitrate_raw = payload.get("bitrate", fallback.get("bitrate", DEFAULT_CONFIG["bitrate"]))
    if isinstance(bitrate_raw, bool):
        raise ValueError("Neplatný bitrate.")
    try:
        bitrate = int(bitrate_raw)
    except (TypeError, ValueError) as exc:
        raise ValueError(f"Neplatný bitrate '{bitrate_raw}'.") from exc
    if not (4000 <= bitrate <= 35000):
        raise ValueError("Bitrate musí byť medzi 4000 a 35000 kbps.")

    hidpi_raw = payload.get("hidpi", fallback.get("hidpi", DEFAULT_CONFIG["hidpi"]))
    if not isinstance(hidpi_raw, bool):
        raise ValueError("Parameter 'hidpi' musí byť boolean.")

    return {
        "map": map_mode,
        "quality": quality,
        "fps": fps,
        "bitrate": bitrate,
        "hidpi": hidpi_raw,
    }


def _run_play_script(args: list[str], timeout: int = 25) -> subprocess.CompletedProcess[str]:
    cmd = [str(PLAY_SCRIPT), *args]
    return subprocess.run(
        cmd,
        cwd=str(PLAY_SCRIPT.parent.parent),
        capture_output=True,
        text=True,
        timeout=timeout,
        check=False,
    )


def _wait_for_port(target_open: bool, timeout_sec: float, check_pid: bool = False) -> bool:
    deadline = time.monotonic() + timeout_sec
    while time.monotonic() < deadline:
        is_open = _check_tcp(STREAM_HOST, STREAM_PORT, timeout=0.4)
        if is_open == target_open:
            return True
        if check_pid and target_open and _get_selkies_pid() is None:
            return False
        time.sleep(0.25)
    return _check_tcp(STREAM_HOST, STREAM_PORT, timeout=0.4) == target_open


def build_status() -> dict[str, Any]:
    saved = _load_state()
    pid = _get_selkies_pid()
    godot_pid = _get_godot_pid()
    port_ready = _check_tcp(STREAM_HOST, STREAM_PORT, timeout=0.4)

    if pid is not None and port_ready:
        state = "running"
        running = True
    elif pid is not None:
        state = "starting"
        running = True
    else:
        state = "stopped"
        running = False

    uptime_sec = _proc_uptime_sec(pid) if pid is not None else None
    cfg = saved.get("config")
    if not isinstance(cfg, dict):
        cfg = dict(DEFAULT_CONFIG)

    return {
        "running": running,
        "state": state,
        "pid": pid,
        "godot_running": godot_pid is not None,
        "godot_pid": godot_pid,
        "port_ready": port_ready,
        "stream_url": STREAM_URL,
        "hub_url": HUB_URL,
        "config": cfg,
        "started_at": saved.get("started_at") if running else None,
        "uptime_sec": uptime_sec,
        "system": _system_stats(),
        "log_tail": _read_log_tail(),
        "busy": _action_in_progress.is_set(),
        "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
    }


def _start_locked(cfg: dict[str, Any]) -> tuple[int, dict[str, Any]]:
    if _get_selkies_pid() is not None:
        return 200, {"ok": True, "already_running": True, "status": build_status()}

    args = [
        "--hub",
        "--daemon",
        "--map",
        cfg.get("map", "tatry"),
        "--quality",
        cfg["quality"],
        "--fps",
        str(cfg["fps"]),
        "--bitrate",
        str(cfg["bitrate"]),
    ]
    if cfg["hidpi"]:
        args.append("--hidpi")

    try:
        res = _run_play_script(args, timeout=25)
    except subprocess.TimeoutExpired:
        return 500, {"ok": False, "error": "Spúšťanie vypršalo (timeout).", "status": build_status()}

    output = ((res.stdout or "") + "\n" + (res.stderr or "")).strip()
    if res.returncode != 0:
        return 500, {
            "ok": False,
            "error": output or f"play_remote.sh skončil s kódom {res.returncode}.",
            "status": build_status(),
        }

    started_at = dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")
    _save_state(cfg, started_at)
    ready = _wait_for_port(target_open=True, timeout_sec=8.0, check_pid=True)
    if not ready and _get_selkies_pid() is None:
        return 500, {
            "ok": False,
            "error": "Selkies sa ukončil hneď po štarte. Skontroluj log.",
            "output": output,
            "status": build_status(),
        }

    return 200, {"ok": True, "output": output, "status": build_status()}


def _stop_locked() -> tuple[int, dict[str, Any]]:
    try:
        res = _run_play_script(["--hub", "stop"], timeout=25)
    except subprocess.TimeoutExpired:
        return 500, {"ok": False, "error": "Zastavovanie vypršalo (timeout).", "status": build_status()}

    output = ((res.stdout or "") + "\n" + (res.stderr or "")).strip()
    _wait_for_port(target_open=False, timeout_sec=3.0)
    if res.returncode != 0:
        return 500, {
            "ok": False,
            "error": output or f"stop skončil s kódom {res.returncode}.",
            "status": build_status(),
        }
    return 200, {"ok": True, "output": output, "status": build_status()}


class ControlServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True


class ControlHandler(BaseHTTPRequestHandler):
    def _cors_headers(self, origin: str | None) -> dict[str, str]:
        headers = {
            "Vary": "Origin",
            "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
            "Access-Control-Allow-Headers": "Content-Type, X-AhoyPeaks-Control",
            "Access-Control-Allow-Private-Network": "true",
        }
        if origin and origin in ALLOWED_ORIGINS:
            headers["Access-Control-Allow-Origin"] = origin
        return headers

    def _send_json(self, status: int, data: dict[str, Any], origin: str | None) -> None:
        body = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        for k, v in self._cors_headers(origin).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _send_static(self, rel_name: str, content_type: str, send_body: bool) -> None:
        target = (WEB_DIR / rel_name).resolve()
        if target.parent != WEB_DIR.resolve() or not target.is_file():
            self.send_response(404)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", "10")
            self.end_headers()
            if send_body:
                self.wfile.write(b"Not Found\n")
            return
        body = target.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-cache")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        if send_body:
            self.wfile.write(body)

    def _read_json_body(self) -> Any:
        raw_len = self.headers.get("Content-Length")
        if not raw_len:
            return None
        length = int(raw_len)
        if length < 0 or length > MAX_BODY_BYTES:
            raise ValueError("Požiadavka je príliš veľká.")
        if length == 0:
            return None
        raw = self.rfile.read(length)
        return json.loads(raw.decode("utf-8"))

    def do_OPTIONS(self) -> None:
        origin = self.headers.get("Origin")
        if origin and origin not in ALLOWED_ORIGINS:
            self._send_json(403, {"ok": False, "error": "Nepovolený pôvod (Origin)."}, origin)
            return
        self.send_response(204)
        self.send_header("Content-Length", "0")
        for k, v in self._cors_headers(origin).items():
            self.send_header(k, v)
        self.end_headers()

    def do_GET(self) -> None:
        origin = self.headers.get("Origin")
        path = urlsplit(self.path).path

        if path == "/health":
            self._send_json(200, {"ok": True}, origin)
            return
        if path == "/api/status":
            self._send_json(200, build_status(), origin)
            return
        if path in STATIC_FILES:
            rel_name, ctype = STATIC_FILES[path]
            self._send_static(rel_name, ctype, send_body=True)
            return
        self._send_json(404, {"ok": False, "error": "Not found"}, origin)

    def do_HEAD(self) -> None:
        path = urlsplit(self.path).path
        if path in STATIC_FILES:
            rel_name, ctype = STATIC_FILES[path]
            self._send_static(rel_name, ctype, send_body=False)
            return
        self.send_response(404)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_POST(self) -> None:
        origin = self.headers.get("Origin")
        path = urlsplit(self.path).path

        if path not in ("/api/start", "/api/stop", "/api/restart"):
            self._send_json(404, {"ok": False, "error": "Not found"}, origin)
            return

        if origin and origin not in ALLOWED_ORIGINS:
            self._send_json(403, {"ok": False, "error": "Nepovolený pôvod (Origin)."}, origin)
            return

        ctl_header = self.headers.get("X-AhoyPeaks-Control")
        ctype = (self.headers.get("Content-Type") or "").lower()
        if ctl_header != "1" and not ctype.startswith("application/json"):
            self._send_json(403, {"ok": False, "error": "Chýba kontrolná hlavička."}, origin)
            return

        try:
            payload = self._read_json_body()
        except (ValueError, json.JSONDecodeError) as exc:
            self._send_json(400, {"ok": False, "error": f"Neplatný JSON: {exc}"}, origin)
            return

        if not _action_lock.acquire(blocking=False):
            self._send_json(
                409,
                {"ok": False, "error": "Prebieha iná operácia, skús o chvíľu."},
                origin,
            )
            return

        _action_in_progress.set()
        try:
            saved_cfg = _load_state().get("config")
            fallback = saved_cfg if isinstance(saved_cfg, dict) else DEFAULT_CONFIG

            if path == "/api/start":
                try:
                    cfg = _parse_config(payload, fallback)
                except ValueError as exc:
                    self._send_json(400, {"ok": False, "error": str(exc)}, origin)
                    return
                code, resp = _start_locked(cfg)
                self._send_json(code, resp, origin)
                return

            if path == "/api/stop":
                code, resp = _stop_locked()
                self._send_json(code, resp, origin)
                return

            if path == "/api/restart":
                try:
                    cfg = _parse_config(payload, fallback)
                except ValueError as exc:
                    self._send_json(400, {"ok": False, "error": str(exc)}, origin)
                    return
                if _get_selkies_pid() is not None or _check_tcp(STREAM_HOST, STREAM_PORT, timeout=0.4):
                    stop_code, stop_resp = _stop_locked()
                    if stop_code != 200:
                        self._send_json(stop_code, stop_resp, origin)
                        return
                code, resp = _start_locked(cfg)
                self._send_json(code, resp, origin)
                return
        finally:
            _action_in_progress.clear()
            _action_lock.release()

    def log_message(self, format: str, *args: Any) -> None:
        print(f"{self.client_address[0]} - {format % args}", flush=True)


def main() -> None:
    server = ControlServer((HOST, PORT), ControlHandler)

    def _handle_term(signum: int, frame: Any) -> None:
        raise KeyboardInterrupt()

    signal.signal(signal.SIGTERM, _handle_term)
    print(f"AhoyPeaks control server running on http://{HOST}:{PORT}/", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
