#!/usr/bin/env bash
# S-K0：把 worker 扩到期望数量
# kind 不支持热加节点，这里按 kind 的节点规格创建容器（关键：/var 必须是独立卷，
# 否则 containerd 跑在 overlay 上会报 failed to mount rootfs component），再执行 kubeadm join。
# 只扩容、不缩容；已满足则跳过。
. "$(dirname "$0")/00-k8s-env.sh"
log "S-K0 确保 worker 数量 = $KIND_WORKERS"

CP="${KIND_CLUSTER}-control-plane"
docker inspect "$CP" >/dev/null 2>&1 || die "控制面容器不存在：$CP"

mapfile -t WORKERS < <(kind get nodes --name "$KIND_CLUSTER" 2>/dev/null | grep worker || true)
cur=${#WORKERS[@]}
if [ "$cur" -ge "$KIND_WORKERS" ]; then
  log "  [skip] 现有 worker=$cur，期望=$KIND_WORKERS（不缩容）"
  exit 0
fi
log "  现有 worker=$cur，需新增 $((KIND_WORKERS - cur)) 个"

JOIN=$(docker exec "$CP" kubeadm token create --print-join-command 2>/dev/null || true)
TOKEN=$(echo "$JOIN" | sed -n 's/.*--token \([^ ]*\).*/\1/p')
HASH=$(echo "$JOIN" | sed -n 's/.*--discovery-token-ca-cert-hash \([^ ]*\).*/\1/p')
[ -n "$TOKEN" ] && [ -n "$HASH" ] || die "获取 kubeadm join token 失败"

start_idx=$((cur + 1))
for idx in $(seq "$start_idx" "$KIND_WORKERS"); do
  name="${KIND_CLUSTER}-worker"
  [ "$idx" -gt 1 ] && name="${KIND_CLUSTER}-worker${idx}"
  log "  [create] $name"
  docker rm -f "$name" >/dev/null 2>&1 || true
  docker create --name "$name" --hostname "$name" \
    --privileged --network kind --restart=on-failure:1 \
    --security-opt seccomp=unconfined --security-opt apparmor=unconfined --security-opt label=disable \
    --tmpfs /run --tmpfs /tmp -v /lib/modules:/lib/modules:ro -v /var \
    --label "io.x-k8s.kind.cluster=$KIND_CLUSTER" --label io.x-k8s.kind.role=worker \
    --env container=docker --entrypoint /usr/local/bin/entrypoint \
    "$KIND_K8S_IMAGE" /sbin/init >/dev/null || die "创建容器失败：$name"

  cfg=$(mktemp)
  cat > "$cfg" <<YAML
apiVersion: kubeadm.k8s.io/v1beta3
kind: JoinConfiguration
discovery:
  bootstrapToken:
    apiServerEndpoint: ${CP}:6443
    token: ${TOKEN}
    unsafeSkipCAVerification: true
nodeRegistration:
  criSocket: unix:///run/containerd/containerd.sock
  kubeletExtraArgs:
    node-labels: ""
    provider-id: kind://docker/${KIND_CLUSTER}/${name}
skipPhases:
- preflight
YAML
  docker cp "$cfg" "$name:/kind/kubeadm.conf"
  rm -f "$cfg"
  docker start "$name" >/dev/null
  sleep 15
  docker exec "$name" kubeadm join --config /kind/kubeadm.conf >/dev/null 2>&1 \
    || die "kubeadm join 失败：$name"

  st=""
  for _ in $(seq 1 30); do
    st=$(kubectl --kubeconfig "$KUBECONFIG" get node "$name" --no-headers 2>/dev/null | awk '{print $2}')
    [ "$st" = "Ready" ] && break
    sleep 5
  done
  [ "$st" = "Ready" ] || die "断言失败：$name 未 Ready（${st:-unknown}）"

  # 同名节点重建后，旧节点上的 pod sandbox 会卡住 → 删掉让控制器重建
  kubectl --kubeconfig "$KUBECONFIG" get pods -A -o wide --no-headers 2>/dev/null \
    | awk -v n="$name" '$7 == n {print $1"|"$2}' \
    | while IFS='|' read -r ns pod; do
        kubectl --kubeconfig "$KUBECONFIG" -n "$ns" delete pod "$pod" --ignore-not-found >/dev/null 2>&1 || true
      done
  ensure_node_sshd "$name"
done

total=$(kind get nodes --name "$KIND_CLUSTER" | grep -c worker)
[ "$total" -eq "$KIND_WORKERS" ] || die "断言失败：worker 数 $total != $KIND_WORKERS"
log "S-K0 完成：worker 数量 = $total"
