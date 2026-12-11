#!/usr/bin/env bash
# S3 编译：JDK8 + Maven 容器内编译（后端 3 模块 + 前端 umi），产物 tar.gz
. "$(dirname "$0")/00-env.sh"
log "S3 编译（容器 $MVN_IMG）"
mkdir -p "$M2_CACHE" "$YARN_CACHE"

docker run --rm --network host \
  -v "$BUILD_DIR":/src -w /src \
  -v "$M2_CACHE":/root/.m2 \
  -v "$YARN_CACHE":/root/.cache/yarn \
  -v "$CI_ROOT/ci/maven-settings.xml":/root/.m2/settings.xml:ro \
  "$MVN_IMG" mvn -B -DskipTests clean package

# 断言：产物必须存在且非空（对应 P8）
TAR="$BUILD_DIR/cloudeon-assembly/target/$TARBALL"
assert_file "$TAR"
[ "$(stat -c%s "$TAR")" -gt 50000000 ] || die "断言失败：assembly 包过小（$(stat -c%s "$TAR") bytes）"
JAR=$(ls "$BUILD_DIR"/cloudeon-assembly/target/cloudeon-assembly-*.jar 2>/dev/null | head -1)
assert_file "$JAR"

sha256sum "$TAR" | awk '{print $1}' > "$CI_ROOT/ci/.last-sha256"
log "S3 完成：$TAR ($(du -h "$TAR" | cut -f1), sha256=$(cat "$CI_ROOT/ci/.last-sha256" | cut -c1-16)…)"
