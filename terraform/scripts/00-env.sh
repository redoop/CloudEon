#!/usr/bin/env bash
# CloudEon CI —— 公共环境与工具（对应方法论 S0 环境）
# 所有阶段脚本 source 本文件，只读取环境，不产生副作用
set -euo pipefail

export CI_ROOT="${CI_ROOT:-/opt/ci-cache/cloudeon}"
export BUILD_DIR="${BUILD_DIR:-$CI_ROOT/src}"
export M2_CACHE="${M2_CACHE:-$CI_ROOT/m2}"
export YARN_CACHE="${YARN_CACHE:-$CI_ROOT/yarn}"
export RUNTIME_DIR="${RUNTIME_DIR:-$CI_ROOT/runtime}"
export MVN_IMG="${MVN_IMG:-maven:3.9-eclipse-temurin-8}"

export GIT_URL="${GIT_URL:-https://github.com/redoop/CloudEon.git}"
export GIT_BRANCH="${GIT_BRANCH:-dev2.0}"
export VERSION="${VERSION:-v2.0.0-beta.2}"
export APP_NAME="${APP_NAME:-cloudeon}"
export DEPLOY_PORT="${DEPLOY_PORT:-7700}"
export DEPLOY_HOST="${DEPLOY_HOST:-192.168.100.103}"

export NEXUS_URL="${NEXUS_URL:-http://192.168.100.103:8081}"
export NEXUS_NPM="${NEXUS_NPM:-$NEXUS_URL/repository/npm-group/}"
export REGISTRY="${REGISTRY:-192.168.100.103:8083}"

export IMAGE="${IMAGE:-${APP_NAME}:${VERSION}}"
export TARBALL="cloudeon-assembly-${VERSION}-release.tar.gz"

log()  { printf "\n[%s] %s\n" "$(date +%H:%M:%S)" "$*"; }
die()  { printf "\n[FATAL] %s\n" "$*" >&2; exit 1; }
assert_file() { [ -f "$1" ] || die "断言失败：文件不存在 $1"; }
assert_dir()  { [ -d "$1" ] || die "断言失败：目录不存在 $1"; }

# 内容指纹：源码提交 + 构建脚本 + 镜像基线 + 版本（对应 P7）
fingerprint() {
  local commit="$1"
  printf '%s' "${commit}|${VERSION}|$(sha256sum "$CI_ROOT/ci/03-build.sh" "$CI_ROOT/ci/04-image.sh" 2>/dev/null | awk '{print $1}' | tr '\n' ',' )" \
    | sha256sum | cut -c1-16
}
