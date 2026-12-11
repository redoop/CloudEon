#!/usr/bin/env bash
# S1 取源码：blobless + depth 1 克隆；已存在则复用并 hard reset（可重入）
. "$(dirname "$0")/00-env.sh"
log "S1 取源码 $GIT_URL ($GIT_BRANCH) -> $BUILD_DIR"

if [ -d "$BUILD_DIR/.git" ]; then
  log "复用已有仓库，fetch 增量"
  git -C "$BUILD_DIR" fetch --depth 1 origin "$GIT_BRANCH"
  git -C "$BUILD_DIR" checkout -B ci-deploy FETCH_HEAD
  git -C "$BUILD_DIR" reset --hard FETCH_HEAD
else
  rm -rf "$BUILD_DIR"
  mkdir -p "$(dirname "$BUILD_DIR")"
  git clone --filter=blob:none --depth 1 --branch "$GIT_BRANCH" "$GIT_URL" "$BUILD_DIR"
fi

COMMIT=$(git -C "$BUILD_DIR" rev-parse HEAD)
echo "$COMMIT" > "$CI_ROOT/ci/.last-commit"
log "HEAD = $COMMIT"
git -C "$BUILD_DIR" log --oneline -1

# 断言：编译必需路径存在（对应 P8）
for p in pom.xml cloudeon-server cloudeon-ui cloudeon-assembly docker; do
  [ -e "$BUILD_DIR/$p" ] || die "断言失败：源码缺少 $p"
done
log "S1 完成：源码就绪（$(du -sh "$BUILD_DIR" | cut -f1)）"
