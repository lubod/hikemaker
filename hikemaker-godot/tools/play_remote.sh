#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

PID_FILE="/tmp/hikemaker_remote.pid"
LOG_FILE="/tmp/hikemaker_remote.log"
LAUNCH_SCRIPT="/tmp/hikemaker_launch.sh"

ACTION="start"
DAEMON=0
PORT=8080
WEBRTC_PORT=8081
MODE="websockets"
QUALITY="laptop"
FPS=60
BITRATE=12000
HIDPI=0
MANUAL_RES=""
PERF_LOG=0
USE_DESKTOP=0
USE_EDITOR=0
PUBLIC=0
DRI_NODE="/dev/dri/renderD128"

usage() {
  cat <<'EOF'
Usage: play_remote.sh [start|stop|status] [options]

Starts HikeMaker 3D inside Selkies (headless Wayland + AMD Vulkan + VA-API H.264)
for low-latency browser streaming over SSH to macOS/Windows/Linux.

Options:
  --daemon               Run detached in the background (logs -> /tmp/hikemaker_remote.log)
  --port PORT            HTTP/WebSocket port (default: 8080)
  --webrtc-port PORT     WebRTC ICE-TCP mux port (default: 8081)
  --mode MODE            Initial transport: websockets | webrtc (default: websockets)
  --quality QUALITY      Game preset: laptop | low | high | ultra (default: laptop)
  --fps N                Target FPS (default: 60)
  --bitrate KBPS         Initial CBR video bitrate in kbps (default: 12000)
  --hidpi                Enable full HiDPI 2x Retina rendering (default: off, 1x CSS scaling)
  --res WxH              Lock manual stream resolution (e.g. 1920x1080 or 1280x720)
  --perf-log             Log Godot FPS / draw calls / VRAM every 3s
  --dri PATH             DRI render node (default: /dev/dri/renderD128)
  --desktop              Start full Selkies desktop shell instead of kiosk game window
  --editor               Launch Godot Editor instead of running the game
  --public               Bind all interfaces (0.0.0.0 / ::) — requires SELKIES_BASIC_AUTH_PASSWORD
                         or SELKIES_BASIC_AUTH_PASSWORD_FILE
  -h, --help             Show this help

Examples:
  ./hikemaker-godot/tools/play_remote.sh --daemon
  ./hikemaker-godot/tools/play_remote.sh status
  ./hikemaker-godot/tools/play_remote.sh stop
  ./hikemaker-godot/tools/play_remote.sh --quality ultra --fps 60 --bitrate 25000
  ./hikemaker-godot/tools/play_remote.sh --editor
EOF
}

resolve_godot() {
  if [[ -x "/home/ubuntu/.local/bin/godot" ]]; then
    echo "/home/ubuntu/.local/bin/godot"
  elif command -v godot >/dev/null 2>&1; then
    command -v godot
  else
    echo "ERROR: Godot binary not found (/home/ubuntu/.local/bin/godot or in PATH)." >&2
    exit 1
  fi
}

resolve_selkies() {
  if [[ -x "/usr/bin/selkies" ]]; then
    echo "/usr/bin/selkies"
  elif command -v selkies >/dev/null 2>&1; then
    command -v selkies
  else
    echo "ERROR: selkies binary not found (/usr/bin/selkies or in PATH)." >&2
    exit 1
  fi
}

is_running() {
  [[ -f "$PID_FILE" ]] || return 1
  local pid
  pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null
}

show_status() {
  if is_running; then
    local pid
    pid="$(cat "$PID_FILE")"
    echo "RUNNING (pid=$pid)"
    echo "Log: $LOG_FILE"
    ss -tlnp 2>/dev/null | grep -E ":(${PORT}|${WEBRTC_PORT})\b" || true
    echo "--- last 20 log lines ---"
    tail -n 20 "$LOG_FILE" 2>/dev/null || true
  else
    echo "STOPPED"
    if [[ -f "$PID_FILE" ]]; then
      echo "(stale pid file present: $PID_FILE)"
    fi
  fi
}

stop_remote() {
  if ! [[ -f "$PID_FILE" ]]; then
    echo "Not running (no pid file at $PID_FILE)."
    return 0
  fi
  local pid
  pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ -z "$pid" ]] || ! kill -0 "$pid" 2>/dev/null; then
    rm -f "$PID_FILE"
    echo "Not running (removed stale pid file)."
    return 0
  fi

  echo "Stopping HikeMaker remote session (pid=$pid)..."
  # Send SIGTERM to process group first if started with setsid, then direct PID
  kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  for _ in $(seq 1 20); do
    if ! kill -0 "$pid" 2>/dev/null; then
      break
    fi
    sleep 0.25
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
  fi
  rm -f "$PID_FILE"
  echo "Stopped."
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    start|stop|status)
      ACTION="$1"
      shift
      ;;
    --daemon)
      DAEMON=1
      shift
      ;;
    --port)
      PORT="$2"
      shift 2
      ;;
    --webrtc-port)
      WEBRTC_PORT="$2"
      shift 2
      ;;
    --mode)
      MODE="$2"
      shift 2
      ;;
    --quality)
      QUALITY="$2"
      shift 2
      ;;
    --fps)
      FPS="$2"
      shift 2
      ;;
    --bitrate)
      BITRATE="$2"
      shift 2
      ;;
    --hidpi)
      HIDPI=1
      shift
      ;;
    --res)
      MANUAL_RES="$2"
      shift 2
      ;;
    --perf-log)
      PERF_LOG=1
      shift
      ;;
    --dri)
      DRI_NODE="$2"
      shift 2
      ;;
    --desktop)
      USE_DESKTOP=1
      shift
      ;;
    --editor)
      USE_EDITOR=1
      shift
      ;;
    --public)
      PUBLIC=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

case "$ACTION" in
  status)
    show_status
    exit 0
    ;;
  stop)
    stop_remote
    exit 0
    ;;
  start)
    ;;
esac

if [[ "$MODE" != "websockets" && "$MODE" != "webrtc" ]]; then
  echo "ERROR: --mode must be 'websockets' or 'webrtc', got '$MODE'." >&2
  exit 1
fi

if [[ "$QUALITY" != "laptop" && "$QUALITY" != "low" && "$QUALITY" != "high" && "$QUALITY" != "ultra" ]]; then
  echo "ERROR: --quality must be 'laptop', 'low', 'high', or 'ultra', got '$QUALITY'." >&2
  exit 1
fi

if [[ "$PUBLIC" -eq 1 ]]; then
  if [[ -z "${SELKIES_BASIC_AUTH_PASSWORD:-}" && -z "${SELKIES_BASIC_AUTH_PASSWORD_FILE:-}" ]]; then
    echo "ERROR: --public requires SELKIES_BASIC_AUTH_PASSWORD or SELKIES_BASIC_AUTH_PASSWORD_FILE." >&2
    exit 1
  fi
fi

GODOT_BIN="$(resolve_godot)"
SELKIES_BIN="$(resolve_selkies)"

if [[ ! -d /tmp/.X11-unix ]]; then
  mkdir -p /tmp/.X11-unix 2>/dev/null || true
  chmod 1777 /tmp/.X11-unix 2>/dev/null || true
fi

if [[ "$USE_EDITOR" -eq 1 ]]; then
  cat >"$LAUNCH_SCRIPT" <<EOF
#!/usr/bin/env bash
export SDL_VIDEODRIVER=wayland
exec "$GODOT_BIN" -e --path "$PROJECT_DIR" --display-driver wayland --rendering-driver vulkan --gpu-index 0
EOF
else
  EXTRA_GODOT_ARGS=("--quality" "$QUALITY" "--fps-cap" "$FPS")
  LAUNCH_PREFIX=""
  if [[ "$PERF_LOG" -eq 1 ]]; then
    EXTRA_GODOT_ARGS+=("--perf-log")
    if command -v stdbuf >/dev/null 2>&1; then
      LAUNCH_PREFIX="stdbuf -oL "
    fi
  fi
  cat >"$LAUNCH_SCRIPT" <<EOF
#!/usr/bin/env bash
export SDL_VIDEODRIVER=wayland
exec ${LAUNCH_PREFIX}"$GODOT_BIN" --path "$PROJECT_DIR" --display-driver wayland --rendering-driver vulkan --gpu-index 0 -- ${EXTRA_GODOT_ARGS[*]}
EOF
fi
chmod +x "$LAUNCH_SCRIPT"

SELKIES_ARGS=(
  session
  "--wayland"
  "--wm"
  "--port=$PORT"
  "--mode=$MODE"
  "--enable-dual-mode=true"
  "--encoder=h264enc"
  "--encode-dri=$DRI_NODE"
  "--render-dri=$DRI_NODE"
  "--framerate=$FPS"
  "--video-bitrate=$BITRATE"
  "--video-streaming-mode=true"
  "--audio-enabled=true"
  "--webrtc-tcp-mux-port=$WEBRTC_PORT"
  "--webrtc-ice-lite"
)

if [[ -n "$MANUAL_RES" ]]; then
  if [[ ! "$MANUAL_RES" =~ ^([0-9]+)x([0-9]+)$ ]]; then
    echo "ERROR: --res must be WxH (e.g. 1920x1080), got '$MANUAL_RES'." >&2
    exit 1
  fi
  SELKIES_ARGS+=(
    "--enable-resize=false"
    "--manual-resolution=true"
    "--manual-width=${BASH_REMATCH[1]}"
    "--manual-height=${BASH_REMATCH[2]}"
  )
elif [[ "$HIDPI" -eq 1 ]]; then
  SELKIES_ARGS+=("--use-css-scaling=false")
else
  SELKIES_ARGS+=("--use-css-scaling=true")
fi

if [[ "$USE_DESKTOP" -eq 1 ]]; then
  SELKIES_ARGS+=("--desktop=true" "--wm-decorations=true")
else
  SELKIES_ARGS+=(
    "--session=$LAUNCH_SCRIPT"
    "--desktop=false"
    "--wm-maximize=true"
    "--wm-decorations=false"
    "--wm-keybinds=false"
    "--wm-menus=false"
  )
  if [[ "$USE_EDITOR" -eq 0 ]]; then
    SELKIES_ARGS+=("--keyboard-keys-only=true|locked")
  fi
fi

if [[ "$PUBLIC" -eq 1 ]]; then
  SELKIES_ARGS+=("--public" "--enable-https=true" "--enable-basic-auth=true")
else
  SELKIES_ARGS+=(
    "--addr=127.0.0.1"
    "--enable-https=false"
    "--enable-basic-auth=false"
    "--webrtc-public-ip=127.0.0.1"
  )
fi

if [[ "$DAEMON" -eq 1 ]]; then
  if is_running; then
    echo "Already running (pid=$(cat "$PID_FILE")). Run '$0 stop' first."
    exit 1
  fi
  : >"$LOG_FILE"
  setsid "$SELKIES_BIN" "${SELKIES_ARGS[@]}" </dev/null >>"$LOG_FILE" 2>&1 &
  pid=$!
  echo "$pid" >"$PID_FILE"
  sleep 1
  if ! kill -0 "$pid" 2>/dev/null; then
    rm -f "$PID_FILE"
    echo "ERROR: Selkies exited immediately. Log:" >&2
    cat "$LOG_FILE" >&2
    exit 1
  fi
  echo "Started HikeMaker remote stream (pid=$pid)"
  echo "  Web UI:     http://127.0.0.1:$PORT"
  echo "  WebRTC TCP: 127.0.0.1:$WEBRTC_PORT"
  echo "  Log:        $LOG_FILE"
  echo ""
  echo "From macOS Terminal:"
  echo "  ssh -L $PORT:127.0.0.1:$PORT -L $WEBRTC_PORT:127.0.0.1:$WEBRTC_PORT <user>@<server>"
  echo "Then open http://localhost:$PORT in Chrome/Brave/Edge (or Safari)."
else
  echo "Starting HikeMaker remote stream in foreground (Ctrl+C to stop)..."
  echo "  Web UI:     http://127.0.0.1:$PORT"
  echo "  WebRTC TCP: 127.0.0.1:$WEBRTC_PORT"
  echo "  Quality:    $QUALITY | FPS: $FPS | Bitrate: ${BITRATE} kbps | Mode: $MODE"
  exec "$SELKIES_BIN" "${SELKIES_ARGS[@]}"
fi
