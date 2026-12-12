#!/usr/bin/env bash
# S-K2：让 kind 节点可被 CloudEon 纳管
#   1) 节点内安装并启动 sshd（kind 镜像默认没有），设置 root 口令
#   2) 把 CloudEon 容器接入 kind 网络（否则跨网段不可达）
. "$(dirname "$0")/00-k8s-env.sh"
log "S-K2 节点 SSH 与网络互通"

mapfile -t WORKERS < <(kind get nodes --name "$KIND_CLUSTER" 2>/dev/null | grep worker || true)
[ "${#WORKERS[@]}" -eq "$KIND_WORKERS" ] || die "断言失败：worker 数量 ${#WORKERS[@]} != $KIND_WORKERS"

for N in "${WORKERS[@]}"; do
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

  # 断言：22 端口在监听
  docker exec "$N" sh -c "(ss -lnt 2>/dev/null || netstat -lnt 2>/dev/null) | grep -q ':22 '" \
    || die "断言失败：$N sshd 未监听 22"
done

# CloudEon 容器接入 kind 网络（幂等）
if ! docker inspect "$CLOUDEON_CONTAINER" --format '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' | grep -qw kind; then
  docker network connect kind "$CLOUDEON_CONTAINER" || die "接入 kind 网络失败"
  log "  [patch] CloudEon 容器已接入 kind 网络"
else
  log "  [skip] CloudEon 容器已在 kind 网络"
fi

# 断言：CloudEon 容器能连通节点 22 端口
ip=$(kubectl --kubeconfig "$KUBECONFIG" get node "${WORKERS[0]}" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
docker exec "$CLOUDEON_CONTAINER" bash -c "timeout 3 bash -c 'exec 3<>/dev/tcp/$ip/22'" \
  || die "断言失败：CloudEon 容器无法连通节点 $ip:22"
log "S-K2 完成：${#WORKERS[@]} 个 worker SSH 就绪，CloudEon 网络已打通"
