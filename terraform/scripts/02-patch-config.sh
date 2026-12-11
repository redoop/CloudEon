#!/usr/bin/env bash
# S2 配置归一：幂等改写上游"环境假设"，不改上游代码结构（对应 P5）
# 幂等性：先比较内容，不同才写；重复执行结果一致
. "$(dirname "$0")/00-env.sh"
log "S2 配置归一"

patch_once() {  # $1=file $2=sed 表达式 $3=说明
  local f="$1" expr="$2" desc="$3" before after
  [ -f "$f" ] || die "断言失败：待打补丁文件不存在 $f"
  before=$(sha256sum "$f" | awk '{print $1}')
  sed -i "$expr" "$f"
  after=$(sha256sum "$f" | awk '{print $1}')
  if [ "$before" = "$after" ]; then
    log "  [skip] $desc（已是目标状态）"
  else
    log "  [patch] $desc"
  fi
}

# 1) 前端依赖解析：仓库无 yarn.lock，新版 node-releases 要求 node>=18，而项目锁定 node16
patch_once "$BUILD_DIR/cloudeon-ui/pom.xml" \
  's|<arguments>install</arguments>|<arguments>install --ignore-engines</arguments>|' \
  "yarn install 忽略 engine 校验"

# 2) 运行镜像基线：openjdk:8 官方标签已下架，换 eclipse-temurin:8-jre
patch_once "$BUILD_DIR/docker/Dockerfile" \
  's|^FROM openjdk:8$|FROM eclipse-temurin:8-jre|' \
  "基础镜像 openjdk:8 -> eclipse-temurin:8-jre"

# 3) 运行镜像无 curl，健康检查改用 bash /dev/tcp（仅当仍是 curl 版本时改写）
if grep -q '^HEALTHCHECK CMD curl' "$BUILD_DIR/docker/Dockerfile"; then
  patch_once "$BUILD_DIR/docker/Dockerfile" \
    's|^HEALTHCHECK.*|HEALTHCHECK CMD bash -c "exec 3<>/dev/tcp/127.0.0.1/7700"|' \
    "健康检查 curl -> bash /dev/tcp"
else
  log "  [skip] 健康检查已是目标状态"
fi

# 4) 依赖本地化：yarn 走内网 Nexus npm-group
mkdir -p "$BUILD_DIR/cloudeon-ui"
YARNRC_CONTENT="registry \"$NEXUS_NPM\"
network-timeout 600000"
if [ -f "$BUILD_DIR/cloudeon-ui/.yarnrc" ] && [ "$(cat "$BUILD_DIR/cloudeon-ui/.yarnrc")" = "$YARNRC_CONTENT" ]; then
  log "  [skip] .yarnrc 已是 Nexus npm-group"
else
  printf '%s\n' "$YARNRC_CONTENT" > "$BUILD_DIR/cloudeon-ui/.yarnrc"
  log "  [patch] .yarnrc -> Nexus npm-group"
fi

# 断言 + 残留扫描（对应 P8：把"漏改"变成显式告警）
grep -q -- '--ignore-engines' "$BUILD_DIR/cloudeon-ui/pom.xml" || die "断言失败：yarn 参数未生效"
grep -q '^FROM eclipse-temurin:8-jre' "$BUILD_DIR/docker/Dockerfile" || die "断言失败：基础镜像未替换"
! grep -q -- '--ignore-engines --ignore-engines' "$BUILD_DIR/cloudeon-ui/pom.xml" || die "断言失败：补丁不幂等（重复追加）"

if grep -rn "openjdk:8" "$BUILD_DIR/docker" "$BUILD_DIR/pom.xml" 2>/dev/null | grep -v '^Binary'; then
  log "  [warn] 仍存在 openjdk:8 引用，请确认是否影响构建"
fi
log "S2 完成：配置已归一"
