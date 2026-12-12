#!/usr/bin/env bash
# S5 数据初始化 + S6 起栈：容器化启动（H2 + Flyway 自动建表），健康探活失败即退出交给 restart
. "$(dirname "$0")/00-env.sh"
log "S5/S6 部署 $IMAGE"

FP=$(cat "$CI_ROOT/ci/.last-fingerprint" 2>/dev/null || echo unknown)
REV=$(cat "$CI_ROOT/ci/.last-commit" 2>/dev/null || echo unknown)

docker rm -f "$APP_NAME" >/dev/null 2>&1 || true
mkdir -p "$RUNTIME_DIR"/db "$RUNTIME_DIR"/log

docker run -d --name "$APP_NAME" --restart unless-stopped \
  -p "${DEPLOY_PORT}:7700" \
  -e TZ=Asia/Shanghai \
  -e IN_CONTAINER=1 \
  -e SERVER_PORT=7700 \
  -e DB_ACTIVE=h2 \
  -e PROFILE_ACTIVE=prod \
  --label "com.dromara.cloudeon.version=$VERSION" \
  --label "com.dromara.cloudeon.revision=$REV" \
  --label "com.dromara.cloudeon.fingerprint=$FP" \
  -v "$RUNTIME_DIR"/db:/opt/cloudeon/db \
  -v "$RUNTIME_DIR"/log:/opt/cloudeon/log \
  "$IMAGE"

# 若存在 kind 模拟 K8S 网络，把容器接入（否则 CloudEon 无法 SSH 到 kind 节点）
if docker network inspect kind >/dev/null 2>&1; then
  if ! docker inspect "$APP_NAME" --format '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' | grep -qw kind; then
    docker network connect kind "$APP_NAME" 2>/dev/null && log "  已把容器接入 kind 网络" || true
  fi
fi

for i in $(seq 1 60); do
  state=$(docker inspect -f '{{.State.Status}}' "$APP_NAME" 2>/dev/null || echo missing)
  [ "$state" = "running" ] || { docker logs --tail 80 "$APP_NAME" 2>&1; die "容器状态异常：$state"; }
  if curl -fsS "http://${DEPLOY_HOST}:${DEPLOY_PORT}/actuator/health" 2>/dev/null | grep -q '"status":"UP"'; then
    log "S6 完成：容器 running，健康 UP（$(docker inspect -f '{{.State.StartedAt}}' "$APP_NAME")）"
    exit 0
  fi
  sleep 3
done

docker logs --tail 120 "$APP_NAME" 2>&1 || true
die "健康检查超时（180s）：$APP_NAME 未就绪"
