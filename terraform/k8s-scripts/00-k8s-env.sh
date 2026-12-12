#!/usr/bin/env bash
# K8S 阶段公共环境（kind 模拟集群 → 注册 CloudEon → 绑定节点）
set -euo pipefail

export CI_ROOT="${CI_ROOT:-/opt/ci-cache/cloudeon}"
export KIND_CLUSTER="${KIND_CLUSTER:-cloudeon-k8s}"
export KIND_K8S_IMAGE="${KIND_K8S_IMAGE:-docker.m.daocloud.io/kindest/node:v1.29.0}"
export KIND_API_PORT="${KIND_API_PORT:-16443}"
export KIND_WORKERS="${KIND_WORKERS:-3}"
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
