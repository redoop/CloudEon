#!/usr/bin/env bash
# S-K1：创建（或复用）kind 集群：1 control-plane + N worker，API 绑定 0.0.0.0
# 幂等：集群已存在且节点数/版本一致则跳过创建
. "$(dirname "$0")/00-k8s-env.sh"
mkdir -p "$KIND_DIR"

log "S-K1 kind 集群 $KIND_CLUSTER（1 控制面 + ${KIND_WORKERS} worker，$KIND_K8S_IMAGE）"

existing=$(kind get clusters 2>/dev/null | grep -x "$KIND_CLUSTER" || true)
if [ -n "$existing" ]; then
  nodes=$(kind get nodes --name "$KIND_CLUSTER" 2>/dev/null | wc -l)
  log "  已存在集群，节点数=$nodes"
  if [ "$nodes" -lt "$((KIND_WORKERS + 1))" ]; then
    log "  现有节点 $nodes < 期望 $((KIND_WORKERS + 1))，交由 S-K0 扩容（不重建集群）"
  fi
fi

if [ -z "$existing" ]; then
  cfg=$(mktemp)
  {
    echo "kind: Cluster"
    echo "apiVersion: kind.x-k8s.io/v1alpha4"
    echo "name: $KIND_CLUSTER"
    echo "networking:"
    echo "  apiServerAddress: \"0.0.0.0\""
    echo "  apiServerPort: $KIND_API_PORT"
    echo "nodes:"
    echo "  - role: control-plane"
    for _ in $(seq 1 "$KIND_WORKERS"); do echo "  - role: worker"; done
  } > "$cfg"
  kind create cluster --config "$cfg" --image "$KIND_K8S_IMAGE" --wait 300s >/dev/null
  rm -f "$cfg"
  log "  集群创建完成"
fi

# 生成两个 kubeconfig：本机用（0.0.0.0）与 CloudEon 用（宿主 IP + 跳过 TLS 校验）
kind get kubeconfig --name "$KIND_CLUSTER" > "$KUBECONFIG"
python3 - "$KUBECONFIG" "$KIND_KC_CLOUDEON" "$HOST_IP" "$KIND_API_PORT" <<'PY'
import re, sys
src, dst, host, port = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
s = open(src).read()
s = re.sub(r"server: https://[^\s]+", "server: https://%s:%s" % (host, port), s)
s = re.sub(r"\n\s*certificate-authority-data: \S+", "\n    insecure-skip-tls-verify: true", s)
open(dst, "w").write(s)
PY

# CloudEon 业务命名空间 + 监控命名空间（kube-prometheus-stack 渲染清单里直接引用 monitoring）
for ns in "$CLOUDEON_NS" "${CLOUDEON_MONITOR_NS:-monitoring}"; do
  kubectl --kubeconfig "$KUBECONFIG" create namespace "$ns" >/dev/null 2>&1 || true
  kubectl --kubeconfig "$KUBECONFIG" get namespace "$ns" >/dev/null 2>&1 || die "断言失败：命名空间 $ns 不存在"
done

# 断言：控制面 Ready（worker 数量由 S-K0 保证）
cp_state=$(kubectl --kubeconfig "$KUBECONFIG" get node "${KIND_CLUSTER}-control-plane" --no-headers 2>/dev/null | awk '{print $2}')
[ "$cp_state" = "Ready" ] || die "断言失败：控制面未 Ready（${cp_state:-unknown}）"
ready=$(kubectl --kubeconfig "$KUBECONFIG" get nodes --no-headers 2>/dev/null | grep -c " Ready " || true)
kubectl --kubeconfig "$KIND_KC_CLOUDEON" get nodes --no-headers >/dev/null 2>&1 || die "断言失败：CloudEon 版 kubeconfig 不可用"
log "S-K1 完成：集群就绪（Ready 节点 $ready），kubeconfig=$KIND_KC_CLOUDEON"
