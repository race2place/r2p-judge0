# Shared by staging scripts. Only prepare and cleanup modify host mounts.
stage=/run/r2p-staging
project=r2p-judge0-staging
controllers=(memory cpuacct cpuset)
devices=(null zero random urandom)

fail() {
  echo "$*" >&2
  exit 1
}

check_host() {
  local marker=/etc/r2p-staging-host
  [[ -f "$marker" && ! -L "$marker" && -r "$marker" &&
     "$(stat -c %u "$marker")" == 0 && "$(stat -c %a "$marker")" =~ ^(600|644|400|444)$ &&
     -s /etc/machine-id &&
     "$(cat "$marker")" == "$(cat /etc/machine-id)" ]] ||
    fail "Require a readable root-owned staging marker matching /etc/machine-id"
  [[ -z "${DOCKER_HOST:-}" && -z "${DOCKER_CONTEXT:-}" && "$(docker context show)" == default ]] ||
    fail "Use the local default Docker context"
  local version
  version=$(docker info --format '{{.CgroupVersion}}') ||
    fail "Local Docker access required. Use sudo for manage if Docker requires root"
  [[ "$version" == 1 &&
     "$(stat -fc %T /sys/fs/cgroup)" != cgroup2fs ]] || fail "Native cgroup v1 required"
}

check_empty_host() {
  [[ "$EUID" == 0 ]] || fail "Run with sudo bash scripts/staging/$(basename "$0")"
  check_host
  local running
  running=$(docker ps -q)
  [[ -z "$running" ]] || fail "Dedicated staging host must have no running containers"
}

check_directory() {
  [[ -d "$1" && ! -L "$1" && "$(stat -c %u "$1")" == 0 &&
     "$(stat -c %a "$1")" =~ ^(755|700)$ ]] || fail "Unexpected staging directory: $1"
}

select_slot() {
  suffix=""
  if (( $1 > 0 )); then suffix="-$1"; fi
  boxes="$stage/boxes$suffix"
}

check_boxes() {
  [[ ! -L "$boxes" && "$(stat -fc %T "$boxes")" == tmpfs ]] &&
    mountpoint -q "$boxes" || fail "Missing staging tmpfs"
}

check_controller() {
  parent="/sys/fs/cgroup/$1"
  path="$parent/$project$suffix"
  [[ "$(stat -fc %T "$parent")" == cgroupfs && -f "$parent/tasks" ]] ||
    fail "Missing v1 controller: $parent"
}
