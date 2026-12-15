#!/usr/bin/env bash
# Stop the PD split.  --free-arena also deletes the shared expert arena: it is a tmpfs file, so it keeps ~47 GiB of
# RAM after the engines stop (the next pd_up.sh reuses it and starts faster).  Free it before running anything else
# that needs the RAM.
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/pd.env"
CONTAINER_PREFIX="${CONTAINER_PREFIX:-pdhm}"
if [[ ! "$CONTAINER_PREFIX" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
  echo "invalid CONTAINER_PREFIX: use letters, digits, dot, underscore or hyphen" >&2; exit 1
fi
PD_LABEL="pdhm.project=$CONTAINER_PREFIX"
if [ "${1:-}" = "--free-arena" ]; then
  case "$ARENA" in "/dev/shm/$CONTAINER_PREFIX/"*) ;; *) echo "refusing to free arena outside /dev/shm/$CONTAINER_PREFIX" >&2; exit 1 ;; esac
  case "$SLOTS" in "/dev/shm/$CONTAINER_PREFIX/"*) ;; *) echo "refusing to free slots outside /dev/shm/$CONTAINER_PREFIX" >&2; exit 1 ;; esac
fi
mapfile -t containers < <(docker ps -aq --filter "label=$PD_LABEL")
if ((${#containers[@]})); then
  docker stop -t 60 "${containers[@]}" >/dev/null 2>&1 || true
  docker rm "${containers[@]}" >/dev/null 2>&1 || true
fi
echo "containers stopped for prefix $CONTAINER_PREFIX"
if [ "${1:-}" = "--free-arena" ]; then
  sudo -n rm -f "$ARENA" "$SLOTS"/*.bin 2>/dev/null && echo "arena removed"   # created by root inside the containers
fi
free -g | sed -n 2p
