#!/usr/bin/env bash
set -euo pipefail

page_size=$(sysctl -n hw.pagesize)

vm_pages() {
  local label="$1"
  vm_stat | awk -v label="$label" '$0 ~ label { gsub(/\./, "", $NF); print $NF; exit }'
}

human_bytes() {
  awk -v b="$1" 'BEGIN {
    if (b >= 1073741824) printf "%.2f GiB", b/1073741824
    else if (b >= 1048576) printf "%.2f MiB", b/1048576
    else if (b >= 1024) printf "%.2f KiB", b/1024
    else printf "%d B", b
  }'
}

system_available_bytes() {
  local free inactive speculative
  free=$(vm_pages "Pages free:")
  inactive=$(vm_pages "Pages inactive:")
  speculative=$(vm_pages "Pages speculative:")
  echo $(( (free + inactive + speculative) * page_size ))
}

print_system_memory() {
  local label="$1"
  local total_mem avail_bytes active wired compressor
  total_mem=$(sysctl -n hw.memsize)
  avail_bytes=$(system_available_bytes)
  active=$(vm_pages "Pages active:")
  wired=$(vm_pages "Pages wired down:")
  compressor=$(vm_pages "Pages occupied by compressor:")

  echo "--- System memory ($label) ---"
  echo "  Total RAM:  $(human_bytes "$total_mem")"
  echo "  Available:  $(human_bytes "$avail_bytes")  (free + inactive + speculative)"
  echo "  Active:     $(human_bytes $((active * page_size)))"
  echo "  Wired:      $(human_bytes $((wired * page_size)))"
  if [ -n "${compressor:-}" ] && [ "$compressor" -gt 0 ]; then
    echo "  Compressor: $(human_bytes $((compressor * page_size)))"
  fi
}

# PIDs for ollama service/processes (excludes this script).
ollama_pids() {
  local pid cmd
  while read -r pid; do
    [ -z "$pid" ] && continue
    [ "$pid" -eq "$$" ] && continue
    cmd=$(ps -o command= -p "$pid" 2>/dev/null || true)
    case "$cmd" in
      *ollama-unload*) continue ;;
    esac
    echo "$pid"
  done < <(pgrep -f ollama 2>/dev/null || true)
}

ollama_rss_bytes() {
  local pids=() pid rss total_rss=0
  while read -r pid; do
    [ -n "$pid" ] && pids+=("$pid")
  done < <(ollama_pids)
  [ ${#pids[@]} -eq 0 ] && echo 0 && return

  while read -r _pid rss; do
    [ -z "$_pid" ] && continue
    total_rss=$((total_rss + rss))
  done < <(ps -o pid=,rss= -p "${pids[@]}" 2>/dev/null)

  echo $((total_rss * 1024))
}

print_ollama_memory() {
  local label="$1"
  local pids=() pid rss comm total_bytes
  while read -r pid; do
    [ -n "$pid" ] && pids+=("$pid")
  done < <(ollama_pids)

  echo "--- Ollama memory ($label) ---"
  if [ ${#pids[@]} -eq 0 ]; then
    echo "  No ollama processes running."
    return
  fi

  while read -r pid rss comm; do
    [ -z "$pid" ] && continue
    echo "  PID $pid: $(human_bytes $((rss * 1024))) RSS — $comm"
  done < <(ps -o pid=,rss=,comm= -p "${pids[@]}" 2>/dev/null)

  total_bytes=$(ollama_rss_bytes)
  echo "  Total (RSS sum): $(human_bytes "$total_bytes")"
}

format_delta() {
  local bytes=$1
  if [ "$bytes" -eq 0 ]; then
    human_bytes 0
    return
  fi
  if [ "$bytes" -lt 0 ]; then
    echo "-$(human_bytes $((-bytes)))"
  else
    echo "+$(human_bytes "$bytes")"
  fi
}

print_freed_summary() {
  local before_avail="$1" after_avail="$2"
  local before_ollama="$3" after_ollama="$4"
  local avail_freed=$((after_avail - before_avail))
  local ollama_freed=$((before_ollama - after_ollama))

  echo "--- Memory freed ---"
  echo "  System available: $(format_delta "$avail_freed")"
  echo "  Ollama RSS:       $(format_delta "$ollama_freed")"
}

BEFORE_AVAIL=$(system_available_bytes)
BEFORE_OLLAMA=$(ollama_rss_bytes)

print_system_memory "before"
print_ollama_memory "before"
echo

echo "Attempting graceful stop with 'ollama stop' (if installed)..."
if command -v ollama >/dev/null 2>&1; then
  ollama stop || true
else
  echo "ollama CLI not found; skipping."
fi

PLISTS=(
  "/Library/LaunchDaemons/com.ollama.ollama.plist"
  "/Library/LaunchAgents/com.ollama.ollama.plist"
  "$HOME/Library/LaunchAgents/com.ollama.ollama.plist"
)

for p in "${PLISTS[@]}"; do
  if [ -f "$p" ]; then
    echo "Unloading launchd job: $p"
    sudo launchctl bootout system "$p" 2>/dev/null || sudo launchctl unload "$p" 2>/dev/null || sudo launchctl bootout gui/$(id -u) "$p" 2>/dev/null || true
  fi
done

echo "Searching for running ollama processes..."
PIDS=$(ollama_pids | tr '\n' ' ' | sed 's/ $//')
if [ -n "$PIDS" ]; then
  echo "Found PIDs: $PIDS"
  echo "Sending TERM to ollama processes..."
  echo "$PIDS" | xargs sudo kill
  sleep 2
  STILL=$(ollama_pids | tr '\n' ' ' | sed 's/ $//')
  if [ -n "$STILL" ]; then
    echo "Processes still running; sending KILL..."
    echo "$STILL" | xargs sudo kill -9
  fi
else
  echo "No ollama processes found."
fi

AFTER_AVAIL=$(system_available_bytes)
AFTER_OLLAMA=$(ollama_rss_bytes)

echo
print_system_memory "after"
print_ollama_memory "after"
echo
print_freed_summary "$BEFORE_AVAIL" "$AFTER_AVAIL" "$BEFORE_OLLAMA" "$AFTER_OLLAMA"
echo
echo "Done. Models should be unloaded and memory freed."
