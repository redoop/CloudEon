#!/usr/bin/env bash
# K8S 阶段公共环境（kind 模拟集群 → 注册 CloudEon → 绑定节点）
set -euo pipefail

export CI_ROOT="${CI_ROOT:-/opt/ci-cache/cloudeon}"
export KIND_CLUSTER="${KIND_CLUSTER:-cloudeon-k8s}"
export KIND_K8S_IMAGE="${KIND_K8S_IMAGE:-docker.m.daocloud.io/kindest/node:v1.29.0}"
export KIND_API_PORT="${KIND_API_PORT:-16443}"
export KIND_WORKERS="${KIND_WORKERS:-4}"
export KIND_NODE_SSH_USER="${KIND_NODE_SSH_USER:-root}"
export KIND_NODE_SSH_PASS="${KIND_NODE_SSH_PASS:-Kind@CloudEon2026}"
export HOST_IP="${HOST_IP:-192.168.100.103}"

export KIND_DIR="${KIND_DIR:-$CI_ROOT/kind}"
export KUBECONFIG="$KIND_DIR/${KIND_CLUSTER}.conf"
export KIND_KC_CLOUDEON="$KIND_DIR/${KIND_CLUSTER}-for-cloudeon.conf"

export CLOUDEON_URL="${CLOUDEON_URL:-http://192.168.100.103:7700}"
export CLOUDEON_USER="${CLOUDEON_USER:-admin}"
export CLOUDEON_PASS="${CLOUDEON_PASS:-admin}"
export CLOUDEON_CLUSTER_NAME="${CLOUDEON_CLUSTER_NAME:-$KIND_CLUSTER}"
export CLOUDEON_NS="${CLOUDEON_NS:-cloudeon}"
export CLOUDEON_STACK_ID="${CLOUDEON_STACK_ID:-1}"
export CLOUDEON_CONTAINER="${CLOUDEON_CONTAINER:-cloudeon}"

log() { printf "\n[%s] %s\n" "$(date +%H:%M:%S)" "$*"; }
die() { printf "\n[FATAL] %s\n" "$*" >&2; exit 1; }

# 在 kind 节点内安装/启动 sshd 并设置 root 口令（CloudEon 节点绑定只支持密码认证）
ensure_node_sshd() {  # $1 = 节点容器名
  local N="$1"
  if ! docker exec "$N" sh -c 'command -v sshd' >/dev/null 2>&1; then
    log "  [安装] $N openssh-server"
    docker exec "$N" sh -c '
      printf "deb http://archive.debian.org/debian bullseye main\ndeb http://archive.debian.org/debian-security bullseye/updates main\n" > /etc/apt/sources.list
      echo "Acquire::Check-Valid-Until \"false\";" > /etc/apt/apt.conf.d/99no-check
      apt-get update -qq >/dev/null 2>&1
      DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssh-server >/dev/null 2>&1
    ' || true
  else
    log "  [skip] $N 已安装 sshd"
  fi
  docker exec "$N" sh -c "
    sed -i 's/^#*PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
    grep -q '^PermitRootLogin yes' /etc/ssh/sshd_config || echo 'PermitRootLogin yes' >> /etc/ssh/sshd_config
    echo '${KIND_NODE_SSH_USER}:${KIND_NODE_SSH_PASS}' | chpasswd
    mkdir -p /run/sshd
    pgrep -x sshd >/dev/null || /usr/sbin/sshd -p 22
  " >/dev/null 2>&1
  docker exec "$N" sh -c "(ss -lnt 2>/dev/null || netstat -lnt 2>/dev/null) | grep -q ':22 '" \
    || die "断言失败：$N sshd 未监听 22"
}
