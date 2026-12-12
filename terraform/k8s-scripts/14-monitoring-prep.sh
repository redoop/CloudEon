#!/usr/bin/env bash
# S-K5：监控组件前置（解决 kube-prometheus-stack 安装失败的两类问题）
#   1) chart 渲染清单直接引用 monitoring 命名空间 → 必须先存在（K1 已确保）
#   2) 栈默认 image.registry.proxy.k8s=k8s-gcr.libcuda.so 已不可用
#      → 服务实例配置改为 registry.k8s.io，并把 jkroepke/kube-webhook-certgen
#        （上游在 ghcr.io）预拉到各 worker 并打上 registry.k8s.io 路径，命中本地镜像
. "$(dirname "$0")/00-k8s-env.sh"
log "S-K5 监控前置"

CERTGEN_REPO="${KPS_CERTGEN_REPO:-jkroepke/kube-webhook-certgen:1.11.2}"
CERTGEN_SRC="${KPS_CERTGEN_SRC:-ghcr.io}/${CERTGEN_REPO}"
CERTGEN_DST="${KPS_IMAGE_REGISTRY:-registry.k8s.io}/${CERTGEN_REPO}"
KSM_IMAGE="${KPS_KSM_IMAGE:-registry.k8s.io/kube-state-metrics/kube-state-metrics:v2.21.0}"

# 1) 预拉并打标（幂等）
for N in $(kind get nodes --name "$KIND_CLUSTER" | grep worker); do
  docker exec "$N" sh -c "
    crictl pull '$CERTGEN_SRC' >/dev/null 2>&1 || exit 1
    ctr -n k8s.io images tag '$CERTGEN_SRC' '$CERTGEN_DST' >/dev/null 2>&1 || true
    crictl pull '$KSM_IMAGE' >/dev/null 2>&1 || exit 1
    ctr -n k8s.io images ls -q | grep -q '$CERTGEN_DST' || exit 1
    ctr -n k8s.io images ls -q | grep -q '$KSM_IMAGE' || exit 1
  " >/dev/null 2>&1 || die "断言失败：$N 镜像预置失败"
  log "  [image] $N 已预置 certgen + kube-state-metrics"
done

# 2) 服务实例配置：kube-prometheus-stack 的 image.registry.proxy.k8s
export CLOUDEON_URL CLOUDEON_USER CLOUDEON_PASS CLOUDEON_CLUSTER_NAME
export KPS_IMAGE_REGISTRY="${KPS_IMAGE_REGISTRY:-registry.k8s.io}"
python3 - <<'PY'
import json, os, sys, urllib.request
BASE = os.environ["CLOUDEON_URL"]; NAME = os.environ["CLOUDEON_CLUSTER_NAME"]; WANT = os.environ["KPS_IMAGE_REGISTRY"]
def req(path, data=None, token=None):
    hdr = {"Content-Type": "application/json"}
    if token: hdr["satoken"] = token
    body = json.dumps(data).encode() if data is not None else None
    r = urllib.request.Request(BASE + path, data=body, headers=hdr, method="POST" if body is not None else "GET")
    with urllib.request.urlopen(r, timeout=90) as resp:
        return json.loads(resp.read().decode())
tok = req("/apiPre/acc/doLogin?name=%s&pwd=%s" % (os.environ["CLOUDEON_USER"], os.environ["CLOUDEON_PASS"]))["data"]
cid = next((c["id"] for c in (req("/apiPre/cluster/list", token=tok)["data"] or []) if c["clusterCode"] == NAME), None)
if cid is None: sys.exit("集群不存在")
insts = req("/apiPre/service/listServiceInstance?clusterId=%d" % cid, token=tok)["data"] or []
sid = next((i["id"] for i in insts if i.get("serviceName") == "kube-prometheus-stack"), None)
if sid is None:
    print("  [skip] 尚未安装 kube-prometheus-stack 服务实例"); sys.exit(0)
confs = req("/apiPre/service/listConfs?serviceInstanceId=%d" % sid, token=tok)["data"]["confs"]
cur = next((c["value"] for c in confs if c["name"] == "image.registry.proxy.k8s"), None)
if cur is None:
    print("  [skip] 无 image.registry.proxy.k8s 配置"); sys.exit(0)
if cur == WANT:
    print("  [skip] image.registry.proxy.k8s 已是 %s" % WANT); sys.exit(0)
preset = [{"id": c["id"], "name": c["name"], "value": c["value"]} for c in confs]
for p in preset:
    if p["name"] == "image.registry.proxy.k8s": p["value"] = WANT
res = req("/apiPre/service/serviceInstanceSaveConf", data={"serviceInstanceId": sid, "presetConfList": preset, "customConfList": []}, token=tok)
if not res.get("success"): sys.exit("保存配置失败: %s" % res)
now = next(c["value"] for c in req("/apiPre/service/listConfs?serviceInstanceId=%d" % sid, token=tok)["data"]["confs"] if c["name"] == "image.registry.proxy.k8s")
if now != WANT: sys.exit("断言失败：%s != %s" % (now, WANT))
print("  [patch] image.registry.proxy.k8s %s -> %s" % (cur, now))
PY
log "S-K5 完成：监控前置就绪"
