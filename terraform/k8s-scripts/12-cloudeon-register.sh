#!/usr/bin/env bash
# S-K3：把 kind 集群注册进 CloudEon，并绑定 worker 节点
# 幂等：集群按 clusterCode 查重；节点按 ip 查重
. "$(dirname "$0")/00-k8s-env.sh"
log "S-K3 注册到 CloudEon（$CLOUDEON_URL）"

KC="$KIND_KC_CLOUDEON"
[ -f "$KC" ] || die "断言失败：缺少 kubeconfig $KC"

# 取 worker 的 k8s 内部 IP / 主机名
mapfile -t ROWS < <(kubectl --kubeconfig "$KUBECONFIG" get nodes -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.addresses[?(@.type=="InternalIP")].address}{"\n"}{end}' | grep worker)
[ "${#ROWS[@]}" -ge "$KIND_WORKERS" ] || die "断言失败：worker 行数 ${#ROWS[@]} < $KIND_WORKERS"
EXPECT_BIND=${#ROWS[@]}

CLOUDEON_URL="$CLOUDEON_URL" CLOUDEON_USER="$CLOUDEON_USER" CLOUDEON_PASS="$CLOUDEON_PASS" \
CLOUDEON_CLUSTER_NAME="$CLOUDEON_CLUSTER_NAME" CLOUDEON_NS="$CLOUDEON_NS" \
CLOUDEON_STACK_ID="$CLOUDEON_STACK_ID" KIND_NODE_SSH_USER="$KIND_NODE_SSH_USER" \
KIND_NODE_SSH_PASS="$KIND_NODE_SSH_PASS" KIND_WORKERS="$EXPECT_BIND" KC="$KC" \
python3 - "${ROWS[@]}" <<'PY'
import json, os, sys, urllib.request

BASE = os.environ["CLOUDEON_URL"]
NAME = os.environ["CLOUDEON_CLUSTER_NAME"]
NS = os.environ["CLOUDEON_NS"]
STACK_ID = int(os.environ["CLOUDEON_STACK_ID"])
SSH_USER = os.environ["KIND_NODE_SSH_USER"]
SSH_PASS = os.environ["KIND_NODE_SSH_PASS"]
EXPECT = int(os.environ["KIND_WORKERS"])
KC = open(os.environ["KC"]).read()
rows = [r.split() for r in sys.argv[1:]]

def req(path, data=None, token=None):
    hdr = {"Content-Type": "application/json"}
    if token:
        hdr["satoken"] = token
    body = json.dumps(data).encode() if data is not None else None
    r = urllib.request.Request(BASE + path, data=body, headers=hdr,
                               method="POST" if body is not None else "GET")
    with urllib.request.urlopen(r, timeout=90) as resp:
        return json.loads(resp.read().decode())

tok = req("/apiPre/acc/doLogin?name=%s&pwd=%s" % (os.environ["CLOUDEON_USER"], os.environ["CLOUDEON_PASS"]))
tok = tok["data"]

clusters = req("/apiPre/cluster/list", token=tok)["data"] or []
cid = next((c["id"] for c in clusters if c["clusterCode"] == NAME), None)
if cid is None:
    res = req("/apiPre/cluster/save", data={"id": None, "stackId": STACK_ID, "clusterName": NAME,
              "namespace": NS, "clusterCode": NAME, "kubeConfig": KC}, token=tok)
    if not res.get("success"):
        raise SystemExit("注册失败: %s" % res)
    clusters = req("/apiPre/cluster/list", token=tok)["data"] or []
    cid = next((c["id"] for c in clusters if c["clusterCode"] == NAME), None)
    print("  已注册集群 id=%s" % cid)
else:
    print("  [skip] 集群已存在 id=%s" % cid)

bound = {n["ip"] for n in (req("/apiPre/node/list?clusterId=%d" % cid, token=tok)["data"] or [])}
for name, ip in rows:
    if ip in bound:
        print("  [skip] 节点 %s (%s) 已绑定" % (name, ip))
        continue
    res = req("/apiPre/node/add", data={"ip": ip, "hostname": name, "sshUser": SSH_USER,
              "sshPassword": SSH_PASS, "sshPort": 22, "clusterId": cid,
              "sshAuthType": "PASSWORD"}, token=tok)
    if not res.get("success"):
        raise SystemExit("绑定节点 %s 失败: %s" % (ip, res))
    print("  [bind] %s (%s)" % (name, ip))

nodes = req("/apiPre/node/list?clusterId=%d" % cid, token=tok)["data"] or []
if len(nodes) != EXPECT:
    raise SystemExit("断言失败：CloudEon 绑定节点数 %d != %d" % (len(nodes), EXPECT))
cl = next(c for c in (req("/apiPre/cluster/list", token=tok)["data"] or []) if c["id"] == cid)
if cl.get("nodeCnt") != EXPECT:
    raise SystemExit("断言失败：集群节点数 %s != %d" % (cl.get("nodeCnt"), EXPECT))
print("  断言通过：集群 id=%s，绑定节点 %d 台" % (cid, len(nodes)))
PY
log "S-K3 完成：集群 ${CLOUDEON_CLUSTER_NAME} 已纳入 CloudEon（${KIND_WORKERS} 个 worker）"
