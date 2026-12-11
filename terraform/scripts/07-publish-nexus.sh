#!/usr/bin/env bash
# S8 收口：产物入 Nexus（assembly 包 -> maven-releases，构建清单 -> raw）
# 幂等策略：
#   1) 首次发布用正式版本号；
#   2) 版本已存在且内容 sha256 一致 -> 视为成功（跳过）；
#   3) 版本已存在但内容不同（重新编译）-> 追加构建号后缀，保证产物不可变、不覆盖历史。
. "$(dirname "$0")/00-env.sh"
: "${NEXUS_USER:?NEXUS_USER required}"
: "${NEXUS_PASS:?NEXUS_PASS required}"

BUILD_NO="${BUILD_NUMBER:-$(date +%Y%m%d%H%M%S)}"
TAR="$BUILD_DIR/cloudeon-assembly/target/$TARBALL"
assert_file "$TAR"
COMMIT=$(cat "$CI_ROOT/ci/.last-commit" 2>/dev/null || git -C "$BUILD_DIR" rev-parse HEAD)
FP=$(cat "$CI_ROOT/ci/.last-fingerprint" 2>/dev/null || echo unknown)
SHA=$(sha256sum "$TAR" | awk '{print $1}')
ART_URL_PATH="org/dromara/cloudeon-assembly"

log "S8 发布到 Nexus（build #$BUILD_NO，sha256=${SHA:0:12}…）"

deploy_file() { # $1 = 发布版本
  docker run --rm --network host \
    -v "$BUILD_DIR/cloudeon-assembly/target":/art:ro -w /tmp \
    -e NU="$NEXUS_USER" -e NP="$NEXUS_PASS" -e URL="$NEXUS_URL" -e VER="$1" \
    "$MVN_IMG" bash -c '
set -e
cat > /tmp/settings.xml <<XML
<settings><servers><server><id>nexus</id><username>${NU}</username><password>${NP}</password></server></servers></settings>
XML
mvn -B -q -s /tmp/settings.xml deploy:deploy-file \
  -Dfile=/art/cloudeon-assembly-'"${VERSION}"'-release.tar.gz \
  -DgroupId=org.dromara -DartifactId=cloudeon-assembly -Dversion=${VER} \
  -Dpackaging=tar.gz -DgeneratePom=true \
  -Durl=${URL}/repository/maven-releases/ -DrepositoryId=nexus
' >/dev/null 2>&1
}

PUB_VER="$VERSION"
if deploy_file "$VERSION"; then
  log "  已发布 maven-releases:org.dromara:cloudeon-assembly:${VERSION}"
else
  REMOTE_SHA=$(curl -s -u "${NEXUS_USER}:${NEXUS_PASS}" \
    "${NEXUS_URL}/repository/maven-releases/${ART_URL_PATH}/${VERSION}/cloudeon-assembly-${VERSION}.tar.gz" \
    | sha256sum | awk '{print $1}')
  if [ "$REMOTE_SHA" = "$SHA" ]; then
    log "  版本 ${VERSION} 已存在且内容一致，跳过（幂等）"
  else
    PUB_VER="${VERSION}-b${BUILD_NO}"
    deploy_file "$PUB_VER" || die "发布失败（${VERSION} 与 ${PUB_VER} 均不可用）"
    log "  版本 ${VERSION} 已存在且内容不同，改发 ${PUB_VER}（产物不可变）"
  fi
fi

# 同时把 tar.gz 原始包放到 Nexus raw 仓库（browse:raw:cloudeon）
RAW_PATH="cloudeon/releases/${PUB_VER}"
RAW_URL="${NEXUS_URL}/repository/raw/${RAW_PATH}/${TARBALL}"
code=$(curl -sS -u "${NEXUS_USER}:${NEXUS_PASS}" --upload-file "$TAR" "$RAW_URL" -o /dev/null -w '%{http_code}')
case "$code" in
  201|204)
    log "  raw 包已上传: raw/${RAW_PATH}/${TARBALL}"
    ;;
  400|409)
    REMOTE_RAW_SHA=$(curl -s -u "${NEXUS_USER}:${NEXUS_PASS}" "$RAW_URL" | sha256sum | awk '{print $1}')
    if [ "$REMOTE_RAW_SHA" = "$SHA" ]; then
      log "  raw 包已存在且内容一致，跳过（幂等）"
    else
      die "raw 包冲突且内容不同：${RAW_URL}"
    fi
    ;;
  *)
    die "raw 上传失败（HTTP $code）：${RAW_URL}"
    ;;
esac

# 构建清单（可追溯：commit / 指纹 / sha256 / 镜像），文件名带构建号避免覆盖
MANIFEST=$(mktemp)
cat > "$MANIFEST" <<JSON
{
  "project": "CloudEon",
  "version": "${VERSION}",
  "publishedVersion": "${PUB_VER}",
  "buildNumber": "${BUILD_NO}",
  "git": "${GIT_URL}#${GIT_BRANCH}",
  "commit": "${COMMIT}",
  "fingerprint": "${FP}",
  "artifact": "${TARBALL}",
  "artifactSha256": "${SHA}",
  "image": "${IMAGE}",
  "imageId": "$(docker inspect -f '{{.Id}}' "$IMAGE" 2>/dev/null || echo unknown)",
  "builtAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "buildUrl": "${BUILD_URL:-local}"
}
JSON
code=$(curl -sS -u "${NEXUS_USER}:${NEXUS_PASS}" --upload-file "$MANIFEST" \
  "${NEXUS_URL}/repository/raw/cloudeon/manifests/${VERSION}-b${BUILD_NO}.json" \
  -o /dev/null -w '%{http_code}')
log "  manifest -> HTTP $code"
[ "$code" = "201" ] || [ "$code" = "204" ] || die "清单上传失败（HTTP $code）"
rm -f "$MANIFEST"
log "S8 完成：${PUB_VER} 已归档（含可追溯清单）"
