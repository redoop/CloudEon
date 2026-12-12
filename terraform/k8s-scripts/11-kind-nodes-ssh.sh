#!/usr/bin/env bash
# S-K2：让 kind 节点可被 CloudEon 纳管
#   1) 节点内安装并启动 sshd（kind 镜像默认没有），设置 root 口令
#   2) 把 CloudEon 容器接入 kind 网络（否则跨网段不可达）
. "$(dirname "$0")/00-k8s-env.sh"
log "S-K2 节点 SSH 与网络互通"

mapfile -t WORKERS < <(kind get nodes --name "$KIND_CLUSTER" 2>/dev/null | grep worker || true)
[ "${#WORKERS[@]}" -ge "$KIND_WORKERS" ] || die "断言失败：worker 数量 ${#WORKERS[@]} < $KIND_WORKERS"

for N in "${WORKERS[@]}"; do
  ensure_node_sshd "$N"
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
