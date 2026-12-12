#!/usr/bin/env bash
# S-K4：CloudEon 全局监控方案归一
# 背景：默认 INTERNAL_HELM_KUBE_PROMETHEUS 需要集群里已装 kube-prometheus-stack；
#       未装时「应用角色相关监控配置」任务会因缺少 ServiceMonitor/PrometheusRule CRD 失败，
#       导致服务初始化整体 ERROR（ZooKeeper 即卡在这一步）。
# 做法：把该集群 GLOBAL 服务实例的 global.monitor.type 设为期望值（默认 NONE），幂等。
. "$(dirname "$0")/00-k8s-env.sh"
log "S-K4 全局监控方案 -> ${CLOUDEON_MONITOR_TYPE:-NONE}"

export CLOUDEON_URL CLOUDEON_USER CLOUDEON_PASS CLOUDEON_CLUSTER_NAME CLOUDEON_NS
export CLOUDEON_MONITOR_TYPE="${CLOUDEON_MONITOR_TYPE:-NONE}"
python3 - <<'PY'
import json, os, sys, urllib.request

BASE = os.environ["CLOUDEON_URL"]
NAME = os.environ["CLOUDEON_CLUSTER_NAME"]
WANT = os.environ["CLOUDEON_MONITOR_TYPE"]

def req(path, data=None, token=None):
    hdr = {"Content-Type": "application/json"}
    if token:
        hdr["satoken"] = token
    body = json.dumps(data).encode() if data is not None else None
    r = urllib.request.Request(BASE + path, data=body, headers=hdr,
                               method="POST" if body is not None else "GET")
    with urllib.request.urlopen(r, timeout=90) as resp:
        return json.loads(resp.read().decode())

tok = req("/apiPre/acc/doLogin?name=%s&pwd=%s" % (os.environ["CLOUDEON_USER"], os.environ["CLOUDEON_PASS"]))["data"]
clusters = req("/apiPre/cluster/list", token=tok)["data"] or []
cid = next((c["id"] for c in clusters if c["clusterCode"] == NAME), None)
if cid is None:
    sys.exit("集群不存在：%s" % NAME)

instances = req("/apiPre/service/listServiceInstance?clusterId=%d" % cid, token=tok)["data"] or []
gid = next((i["id"] for i in instances if str(i.get("serviceName", "")).upper() == "GLOBAL"), None)
if gid is None:
    print("  [skip] 该集群尚未创建 GLOBAL 服务实例")
    sys.exit(0)

confs = req("/apiPre/service/listConfs?serviceInstanceId=%d" % gid, token=tok)["data"]["confs"]
cur = next((c["value"] for c in confs if c["name"] == "global.monitor.type"), None)
if cur is None:
    print("  [skip] 未找到 global.monitor.type 配置")
    sys.exit(0)
if cur == WANT:
    print("  [skip] global.monitor.type 已是 %s" % WANT)
    sys.exit(0)

preset = [{"id": c["id"], "name": c["name"], "value": c["value"]} for c in confs]
for p in preset:
    if p["name"] == "global.monitor.type":
        p["value"] = WANT
res = req("/apiPre/service/serviceInstanceSaveConf",
          data={"serviceInstanceId": gid, "presetConfList": preset, "customConfList": []}, token=tok)
if not res.get("success"):
    sys.exit("保存配置失败: %s" % res)

confs2 = req("/apiPre/service/listConfs?serviceInstanceId=%d" % gid, token=tok)["data"]["confs"]
now = next(c["value"] for c in confs2 if c["name"] == "global.monitor.type")
if now != WANT:
    sys.exit("断言失败：global.monitor.type=%s != %s" % (now, WANT))
print("  [patch] global.monitor.type %s -> %s" % (cur, now))
print("  断言通过：全局监控方案 = %s" % now)
PY
log "S-K4 完成：监控方案 ${CLOUDEON_MONITOR_TYPE:-NONE}"
