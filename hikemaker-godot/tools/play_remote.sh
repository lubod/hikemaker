#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

ACTION="start"
DAEMON=0
HUB_MODE=0
PORT=""
WEBRTC_PORT=""
BIND_ADDR=""
USE_HTTPS=0
MODE="websockets"
MAP_MODE="tatry"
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
for low-latency browser streaming over SSH or Tailscale Hub HTTPS.

Options:
  --daemon               Run detached in the background
  --hub                  Tailscale Hub mode: bind 100.64.0.7,127.0.0.1 on HTTPS port 8088
                         (WebRTC TCP mux 8089), no SSH tunnel needed
  --addr ADDR            Comma-separated bind address(es) (default: 127.0.0.1)
  --https                Serve HTTPS using a self-signed certificate in ~/.local/state/selkies
  --port PORT            HTTP(S)/WebSocket port (default: 8080, or 8088 with --hub)
  --webrtc-port PORT     WebRTC ICE-TCP mux port (default: 8081, or 8089 with --hub)
  --mode MODE            Initial transport: websockets | webrtc (default: websockets)
  --map MAP              World map: tatry | nizke_tatry | slovensky_raj | velicka | teryho | wilderness (default: tatry)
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
  ./hikemaker-godot/tools/play_remote.sh --hub --daemon
  ./hikemaker-godot/tools/play_remote.sh --hub status
  ./hikemaker-godot/tools/play_remote.sh --hub stop
  ./hikemaker-godot/tools/play_remote.sh --daemon
  ./hikemaker-godot/tools/play_remote.sh --quality ultra --fps 60 --bitrate 25000
  ./hikemaker-godot/tools/play_remote.sh --editor
EOF
}

require_arg() {
  local opt="$1"
  local count="$2"
  if [[ "$count" -lt 2 ]]; then
    echo "ERROR: Option $opt requires a value." >&2
    exit 1
  fi
}

require_uint() {
  local opt="$1"
  local val="$2"
  if [[ ! "$val" =~ ^[0-9]+$ ]] || [[ "$val" -le 0 ]]; then
    echo "ERROR: Option $opt must be a positive integer, got '$val'." >&2
    exit 1
  fi
}

resolve_godot() {
  if command -v godot >/dev/null 2>&1; then
    command -v godot
  elif [[ -x "$HOME/.local/bin/godot" ]]; then
    echo "$HOME/.local/bin/godot"
  else
    echo "ERROR: Godot binary not found in PATH or \$HOME/.local/bin/godot." >&2
    exit 1
  fi
}

resolve_selkies() {
  if command -v selkies >/dev/null 2>&1; then
    command -v selkies
  elif [[ -x "/usr/bin/selkies" ]]; then
    echo "/usr/bin/selkies"
  else
    echo "ERROR: selkies binary not found in PATH or /usr/bin/selkies." >&2
    exit 1
  fi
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
    --hub)
      HUB_MODE=1
      shift
      ;;
    --addr)
      require_arg "$1" "$#"
      BIND_ADDR="$2"
      shift 2
      ;;
    --https)
      USE_HTTPS=1
      shift
      ;;
    --port)
      require_arg "$1" "$#"
      require_uint "$1" "$2"
      PORT="$2"
      shift 2
      ;;
    --webrtc-port)
      require_arg "$1" "$#"
      require_uint "$1" "$2"
      WEBRTC_PORT="$2"
      shift 2
      ;;
    --mode)
      require_arg "$1" "$#"
      MODE="$2"
      shift 2
      ;;
    --map)
      require_arg "$1" "$#"
      MAP_MODE="$2"
      [[ "$MAP_MODE" == "tatry_full" ]] && MAP_MODE="tatry" # the former name, a part of this map
      shift 2
      ;;
    --quality)
      require_arg "$1" "$#"
      QUALITY="$2"
      shift 2
      ;;
    --fps)
      require_arg "$1" "$#"
      require_uint "$1" "$2"
      FPS="$2"
      shift 2
      ;;
    --bitrate)
      require_arg "$1" "$#"
      require_uint "$1" "$2"
      BITRATE="$2"
      shift 2
      ;;
    --hidpi)
      HIDPI=1
      shift
      ;;
    --res)
      require_arg "$1" "$#"
      MANUAL_RES="$2"
      shift 2
      ;;
    --perf-log)
      PERF_LOG=1
      shift
      ;;
    --dri)
      require_arg "$1" "$#"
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

if [[ "$HUB_MODE" -eq 1 ]]; then
  PORT="${PORT:-8088}"
  WEBRTC_PORT="${WEBRTC_PORT:-8089}"
  BIND_ADDR="${BIND_ADDR:-100.64.0.7,127.0.0.1}"
  USE_HTTPS=1
else
  PORT="${PORT:-8080}"
  WEBRTC_PORT="${WEBRTC_PORT:-8081}"
  BIND_ADDR="${BIND_ADDR:-127.0.0.1}"
fi

RUN_USER="${USER:-$(id -un)}"
RUN_UID="$(id -u)"
if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" && -w "$XDG_RUNTIME_DIR" ]]; then
  RUN_DIR="$XDG_RUNTIME_DIR"
elif [[ -d "/run/user/$RUN_UID" && -w "/run/user/$RUN_UID" ]]; then
  RUN_DIR="/run/user/$RUN_UID"
else
  RUN_DIR="/tmp"
fi
PID_FILE="$RUN_DIR/hikemaker_remote_${RUN_USER}_${PORT}.pid"
LOG_FILE="/tmp/hikemaker_remote_${RUN_USER}_${PORT}.log"
LAUNCH_SCRIPT="$RUN_DIR/hikemaker_launch_${RUN_USER}_${PORT}.sh"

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
    echo "RUNNING (pid=$pid, port=$PORT)"
    echo "Log: $LOG_FILE"
    ss -tlnp 2>/dev/null | grep -E ":(${PORT}|${WEBRTC_PORT})\b" || true
    echo "--- last 20 log lines ---"
    tail -n 20 "$LOG_FILE" 2>/dev/null || true
  else
    echo "STOPPED (port=$PORT)"
    if [[ -f "$PID_FILE" ]]; then
      echo "(stale pid file present: $PID_FILE)"
    fi
  fi
}

stop_remote() {
  if ! [[ -f "$PID_FILE" ]]; then
    rm -f "$LAUNCH_SCRIPT"
    echo "Not running (no pid file at $PID_FILE)."
    return 0
  fi
  local pid
  pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ -z "$pid" ]] || ! kill -0 "$pid" 2>/dev/null; then
    rm -f "$PID_FILE" "$LAUNCH_SCRIPT"
    echo "Not running (removed stale pid file)."
    return 0
  fi

  echo "Stopping HikeMaker remote session (pid=$pid, port=$PORT)..."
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
  rm -f "$PID_FILE" "$LAUNCH_SCRIPT"
  echo "Stopped."
}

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

if [[ "$PORT" -lt 1 || "$PORT" -gt 65535 ]]; then
  echo "ERROR: --port must be 1-65535, got '$PORT'." >&2
  exit 1
fi
if [[ "$WEBRTC_PORT" -lt 1 || "$WEBRTC_PORT" -gt 65535 ]]; then
  echo "ERROR: --webrtc-port must be 1-65535, got '$WEBRTC_PORT'." >&2
  exit 1
fi
if [[ "$MODE" != "websockets" && "$MODE" != "webrtc" ]]; then
  echo "ERROR: --mode must be 'websockets' or 'webrtc', got '$MODE'." >&2
  exit 1
fi
if [[ "$QUALITY" != "laptop" && "$QUALITY" != "low" && "$QUALITY" != "high" && "$QUALITY" != "ultra" ]]; then
  echo "ERROR: --quality must be 'laptop', 'low', 'high', or 'ultra', got '$QUALITY'." >&2
  exit 1
fi
if [[ "$MAP_MODE" != "tatry" && "$MAP_MODE" != "nizke_tatry" && "$MAP_MODE" != "slovensky_raj" && "$MAP_MODE" != "velicka" && "$MAP_MODE" != "teryho" && "$MAP_MODE" != "wilderness" ]]; then
  echo "ERROR: --map must be 'tatry', 'nizke_tatry', 'slovensky_raj', 'velicka', 'teryho', or 'wilderness', got '$MAP_MODE'." >&2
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
  {
    printf '%s\n' '#!/usr/bin/env bash'
    printf '%s\n' 'export SDL_VIDEODRIVER=wayland'
    printf 'exec %q -e --path %q --display-driver wayland --rendering-driver vulkan --gpu-index 0\n' "$GODOT_BIN" "$PROJECT_DIR"
  } >"$LAUNCH_SCRIPT"
else
  EXTRA_GODOT_ARGS=("--map" "$MAP_MODE" "--quality" "$QUALITY" "--fps-cap" "$FPS")
  LAUNCH_PREFIX=""
  if [[ "$PERF_LOG" -eq 1 ]]; then
    EXTRA_GODOT_ARGS+=("--perf-log")
    if command -v stdbuf >/dev/null 2>&1; then
      LAUNCH_PREFIX="stdbuf -oL "
    fi
  fi
  EXTRA_QUOTED=""
  for a in "${EXTRA_GODOT_ARGS[@]}"; do
    EXTRA_QUOTED+="$(printf '%q ' "$a")"
  done
  {
    printf '%s\n' '#!/usr/bin/env bash'
    printf '%s\n' 'export SDL_VIDEODRIVER=wayland'
    printf 'exec %s%q --path %q --display-driver wayland --rendering-driver vulkan --gpu-index 0 --fullscreen -- %s\n' \
      "$LAUNCH_PREFIX" "$GODOT_BIN" "$PROJECT_DIR" "$EXTRA_QUOTED"
  } >"$LAUNCH_SCRIPT"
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
    "--desktop=false|locked"
    "--wm-maximize=true|locked"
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
  SELKIES_ARGS+=("--addr=$BIND_ADDR" "--enable-basic-auth=false")
  if [[ "$USE_HTTPS" -eq 1 ]]; then
    SELKIES_ARGS+=("--enable-https=true")
  else
    SELKIES_ARGS+=("--enable-https=false")
  fi
  if [[ "$BIND_ADDR" == "127.0.0.1" ]]; then
    SELKIES_ARGS+=("--webrtc-public-ip=127.0.0.1")
  fi
fi

SCHEME="http"
if [[ "$PUBLIC" -eq 1 || "$USE_HTTPS" -eq 1 ]]; then
  SCHEME="https"
fi

if [[ "$HUB_MODE" -eq 1 ]]; then
  ACCESS_URL="${SCHEME}://100.64.0.7:${PORT}/"
elif [[ "$PUBLIC" -eq 1 ]]; then
  ACCESS_URL="${SCHEME}://<server>:${PORT}/"
else
  ACCESS_URL="${SCHEME}://127.0.0.1:${PORT}/"
fi

print_connect_help() {
  if [[ "$HUB_MODE" -eq 1 ]]; then
    echo "  URL (Tailscale): $ACCESS_URL (accept self-signed cert once)"
    echo "  Hub:             http://100.64.0.7:8080/"
  elif [[ "$PUBLIC" -eq 1 ]]; then
    echo "  URL:             $ACCESS_URL"
  else
    echo "  Web UI:          $ACCESS_URL"
    echo ""
    echo "From macOS Terminal:"
    if [[ "$MODE" == "webrtc" ]]; then
      echo "  ssh -L $PORT:127.0.0.1:$PORT -L $WEBRTC_PORT:127.0.0.1:$WEBRTC_PORT <user>@<server>"
    else
      echo "  ssh -L $PORT:127.0.0.1:$PORT <user>@<server>"
    fi
    echo "Then open ${SCHEME}://localhost:${PORT}/ in Chrome/Brave/Edge (or Safari)."
  fi
}

if [[ "$DAEMON" -eq 1 ]]; then
  if is_running; then
    echo "Already running (pid=$(cat "$PID_FILE"), port=$PORT). Run '$0 $([[ "$HUB_MODE" -eq 1 ]] && echo "--hub ")stop' first."
    exit 1
  fi
  : >"$LOG_FILE"
  setsid "$SELKIES_BIN" "${SELKIES_ARGS[@]}" </dev/null >>"$LOG_FILE" 2>&1 &
  pid=$!
  echo "$pid" >"$PID_FILE"
  sleep 1
  if ! kill -0 "$pid" 2>/dev/null; then
    rm -f "$PID_FILE" "$LAUNCH_SCRIPT"
    echo "ERROR: Selkies exited immediately. Log:" >&2
    cat "$LOG_FILE" >&2
    exit 1
  fi
  echo "Started HikeMaker remote stream (pid=$pid)"
  echo "  Log:             $LOG_FILE"
  print_connect_help
else
  echo "Starting HikeMaker remote stream in foreground (Ctrl+C to stop)..."
  echo "  Quality:         $QUALITY | FPS: $FPS | Bitrate: ${BITRATE} kbps | Mode: $MODE"
  print_connect_help
  exec "$SELKIES_BIN" "${SELKIES_ARGS[@]}"
fi
