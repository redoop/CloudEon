#!/usr/bin/env bash
# S4 打包镜像：运行镜像 + assembly 包 + 版本标签 + 内容指纹 label（对应 P7）
# 并把镜像归档到 Nexus docker 仓库（Registry 8083，HTTP；用 skopeo 绕开 daemon 的 insecure 限制）
. "$(dirname "$0")/00-env.sh"
: "${NEXUS_USER:?NEXUS_USER required}"
: "${NEXUS_PASS:?NEXUS_PASS required}"

TAR="$BUILD_DIR/cloudeon-assembly/target/$TARBALL"
assert_file "$TAR"

COMMIT=$(cat "$CI_ROOT/ci/.last-commit" 2>/dev/null || git -C "$BUILD_DIR" rev-parse HEAD)
FP=$(fingerprint "$COMMIT")
BUILD_NO="${BUILD_NUMBER:-$(date +%Y%m%d%H%M%S)}"
IMG_BUILD="${IMAGE}-b${BUILD_NO}"   # 不可变构建标签
log "  指纹 = $FP (commit ${COMMIT:0:8}, build #$BUILD_NO)"

cp -f "$TAR" "$BUILD_DIR/docker/"
docker build -t "$IMAGE" \
  --label "com.dromara.cloudeon.version=$VERSION" \
  --label "com.dromara.cloudeon.revision=$COMMIT" \
  --label "com.dromara.cloudeon.fingerprint=$FP" \
  --label "com.dromara.cloudeon.build=$BUILD_NO" \
  --build-arg CLOUDEON_VERSION="$VERSION" \
  --build-arg BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  "$BUILD_DIR/docker"
docker inspect -f '{{.Id}}' "$IMAGE" > /dev/null || die "断言失败：镜像不存在 $IMAGE"

# 归档到 Nexus docker 仓库：docker save -> skopeo(docker-archive) -> registry
# 只推不可变构建标签（${VERSION}-b<build>），避免可移动 tag 带来的重复上传与不可追溯
mkdir -p "$CI_ROOT/image"
IMG_TAR="$CI_ROOT/image/cloudeon-${VERSION}.tar"
log "  归档镜像到 ${REGISTRY}（标签 ${VERSION} / ${VERSION}-b${BUILD_NO}）"
docker save "$IMAGE" -o "$IMG_TAR"
chmod 0644 "$IMG_TAR"
TAG="${VERSION}-b${BUILD_NO}"
docker run --rm --network host \
  -v "$IMG_TAR":/img.tar:ro \
  quay.io/skopeo/stable:latest copy --insecure-policy --dest-tls-verify=false \
  --dest-creds "${NEXUS_USER}:${NEXUS_PASS}" \
  docker-archive:/img.tar "docker://${REGISTRY}/cloudeon:${TAG}" >/dev/null 2>&1 \
  || die "镜像推送失败：${REGISTRY}/cloudeon:${TAG}"
# 断言：registry 中可检出该镜像
docker run --rm --network host quay.io/skopeo/stable:latest inspect --insecure-policy --tls-verify=false \
  --creds "${NEXUS_USER}:${NEXUS_PASS}" "docker://${REGISTRY}/cloudeon:${TAG}" >/dev/null 2>&1 \
  || die "断言失败：Nexus registry 中检不出 cloudeon:${TAG}"
rm -f "$IMG_TAR"

echo "$FP" > "$CI_ROOT/ci/.last-fingerprint"
log "S4 完成：镜像 $(docker inspect -f '{{.Id}}' "$IMAGE" | cut -c1-19) 指纹 $FP，已归档 ${REGISTRY}/cloudeon:${TAG}"
