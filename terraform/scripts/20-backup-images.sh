#!/usr/bin/env bash
# 镜像备份：把 CloudEon 服务相关镜像归档为 tar.gz 并上传 Nexus raw
#   -> $NEXUS_URL/repository/raw/cloudeon/images/
# 两条产线：
#   1) kind 预置镜像（registry.k8s.io/*、docker.io/kindest/*）：从节点 containerd 导出（层完整）
#   2) 其余镜像：节点上 containerd 配置了 discard_unpacked_layers，层已被丢弃，
#      改用 skopeo 从源仓库直接归档（流式，不落本地磁盘）
# 幂等：目标已存在且 >1MB 则跳过；存在但过小（历史失败产物）先删除再补
. "$(dirname "$0")/00-env.sh"
: "${NEXUS_USER:?NEXUS_USER required}"
: "${NEXUS_PASS:?NEXUS_PASS required}"

K8S_KC="${K8S_KC:-/opt/ci-cache/cloudeon/kind/cloudeon-k8s.conf}"
KIND_CLUSTER="${KIND_CLUSTER:-cloudeon-k8s}"
RAW_BASE="${RAW_BASE:-$NEXUS_URL/repository/raw/cloudeon/images}"
STAMP=$(date +%Y%m%d%H%M%S)
ENTRIES=$(mktemp)
LIST=$(mktemp)
trap 'rm -f "$ENTRIES" "$LIST"' EXIT

safe_name() { echo "$1" | sed 's|[/:@]|_|g'; }

# 清单：集群实际使用 + CloudEon 应用镜像
{
  kubectl --kubeconfig "$K8S_KC" get pods -A -o jsonpath='{range .items[*]}{.spec.containers[*].image}{"\n"}{.spec.initContainers[*].image}{"\n"}{end}' 2>/dev/null
  docker images --format '{{.Repository}}:{{.Tag}}' | grep -E '^cloudeon:' || true
} | tr ' ' '\n' | grep -E '^[a-zA-Z0-9._/-]+:[A-Za-z0-9._-]+$' | sort -u > "$LIST"
TOTAL=$(wc -l < "$LIST")
log "S-B1 镜像备份：共 $TOTAL 个镜像 -> $RAW_BASE"

asset_id() { # $1 = 目标 URL；回显 Nexus asset id（不存在则空）
  local dst="$1"
  curl -s -u "$NEXUS_USER:$NEXUS_PASS" \
    "$NEXUS_URL/service/rest/v1/search/assets?repository=raw&q=$(basename "$dst")" \
  | python3 -c "
import sys,json
want=sys.argv[1]
d=json.load(sys.stdin)
for a in d.get('items',[]):
    if a['downloadUrl']==want: print(a['id']); break
" "$dst"
}

node_producer() { # $1=image；成功则回显容器名
  local img="$1" n
  for n in $(kind get nodes --name "$KIND_CLUSTER" 2>/dev/null); do
    if docker exec "$n" sh -c "ctr -n k8s.io images ls -q 2>/dev/null | grep -Fxq '$img'"; then
      echo "$n"; return 0
    fi
  done
  return 1
}

i=0
while read -r IMG; do
  [ -n "$IMG" ] || continue
  i=$((i + 1))
  NAME=$(safe_name "$IMG")
  DST="$RAW_BASE/${NAME}.tar.gz"
  printf "[%02d/%02d] %-68s " "$i" "$TOTAL" "$IMG"

  code=$(curl -s -o /dev/null -w '%{http_code}' -I -u "$NEXUS_USER:$NEXUS_PASS" "$DST" || true)
  if [ "$code" = "200" ]; then
    size=$(curl -s -I -u "$NEXUS_USER:$NEXUS_PASS" "$DST" | awk 'tolower($1)=="content-length:"{print $2}' | tr -d '\r')
    if [ "${size:-0}" -gt 1048576 ]; then
      echo "skip(已存在 $((size / 1048576))MB)"
      printf '%s\t%s\t%s\t%s\n' "$IMG" "$DST" "$size" "exists" >> "$ENTRIES"
      continue
    fi
    id=$(asset_id "$DST")
    [ -n "$id" ] && curl -s -X DELETE -u "$NEXUS_USER:$NEXUS_PASS" \
      "$NEXUS_URL/service/rest/v1/assets/$id" -o /dev/null
    printf "补传(旧文件无效) "
  fi

  # 磁盘保护：剩余空间不足 4GB 就中止，避免拖垮 Nexus/CI
  FREE_MB=$(df -Pm / | awk 'NR==2{print $4}')
  if [ "${FREE_MB:-0}" -lt 4096 ]; then
    echo "ABORT(磁盘剩余 ${FREE_MB}MB < 4096MB)"
    break
  fi

  TMPTAR=$(mktemp -u /tmp/img-backup-XXXXXX.tar)
  MODE="skopeo"
  if NODE=$(node_producer "$IMG"); then
    # 节点能匹配到镜像名，但 containerd 开了 discard_unpacked_layers，
    # 被 kubelet 拉取过的镜像层可能已被丢弃 → 导出为空，此时回退 skopeo
    docker exec "$NODE" sh -c "ctr -n k8s.io images export - '$IMG'" > "$TMPTAR" 2>/dev/null || true
    if [ -s "$TMPTAR" ] && [ "$(stat -c%s "$TMPTAR")" -gt 1048576 ]; then
      MODE="node:$NODE"
    else
      rm -f "$TMPTAR"
    fi
  fi
  if [ "$MODE" = "skopeo" ]; then
    # 直连 quay.io 在国内经常卡死/超时，改用 daocloud 镜像源
    SRC="docker://$IMG"
    case "$IMG" in
      quay.io/*) SRC="docker://quay.m.daocloud.io/${IMG#quay.io/}" ;;
      gcr.io/*)  SRC="docker://gcr.m.daocloud.io/${IMG#gcr.io/}" ;;
    esac
    # 加超时：个别镜像源会卡在某一层，超时即跳过，避免阻塞整批
    timeout "${SKOPEO_TIMEOUT:-1800}" skopeo copy --insecure-policy --src-tls-verify=false --retry-times 2 \
      "$SRC" "docker-archive:$TMPTAR" >/dev/null 2>&1 || true
  fi

  if [ ! -s "$TMPTAR" ] || [ "$(stat -c%s "$TMPTAR")" -lt 1048576 ]; then
    echo "FAIL(导出为空)"
    rm -f "$TMPTAR"
    continue
  fi
  # 上传前校验：docker-archive 必须包含 manifest.json，否则说明导出被截断
  if ! tar -tf "$TMPTAR" 2>/dev/null | grep -qx manifest.json; then
    echo "FAIL(归档不完整：缺 manifest.json)"
    rm -f "$TMPTAR"
    continue
  fi
  SHA=$(sha256sum "$TMPTAR" | cut -d' ' -f1)
  SIZE=$(gzip -1 -c "$TMPTAR" | curl -s -u "$NEXUS_USER:$NEXUS_PASS" --upload-file - "$DST" \
         -o /dev/null -w '%{size_upload}' || echo 0)
  rm -f "$TMPTAR"

  if [ "${SIZE:-0}" -gt 1048576 ]; then
    echo "OK $((SIZE / 1048576))MB ${SHA:0:12} ($MODE)"
    printf '%s\t%s\t%s\t%s\n' "$IMG" "$DST" "$SIZE" "$SHA" >> "$ENTRIES"
  else
    echo "FAIL (size=${SIZE:-0})"
  fi
done < "$LIST"

python3 - "$ENTRIES" "$RAW_BASE/manifest-${STAMP}.json" "$NEXUS_USER" "$NEXUS_PASS" <<'PY'
import base64, datetime, json, sys, urllib.request
entries_file, dst, user, pwd = sys.argv[1:5]
items = []
for line in open(entries_file):
    p = line.rstrip("\n").split("\t")
    if len(p) == 4:
        items.append({"image": p[0], "url": p[1],
                      "size": None if p[2] == "exists" else int(p[2]),
                      "sha256": None if p[3] == "exists" else p[3]})
body = json.dumps({"project": "CloudEon",
                   "generatedAt": datetime.datetime.utcnow().isoformat() + "Z",
                   "count": len(items), "images": items}, indent=2).encode()
req = urllib.request.Request(dst, data=body, method="PUT",
        headers={"Content-Type": "application/json",
                 "Authorization": "Basic " + base64.b64encode(f"{user}:{pwd}".encode()).decode()})
with urllib.request.urlopen(req, timeout=60) as r:
    print("manifest -> HTTP", r.status, dst)
PY
log "S-B1 完成：$TOTAL 个镜像处理完毕（清单 manifest-${STAMP}.json）"
