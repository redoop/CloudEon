#!/usr/bin/env bash
# S3 编译（Jenkins 引擎）：触发 Jenkins 编译任务并等待，产物与本地容器编译完全一致
. "$(dirname "$0")/00-env.sh"
: "${JENKINS_PASS:?JENKINS_PASS required（export JENKINS_PASS=...）}"

JENKINS_USER="${JENKINS_USER:-admin}"
JENKINS_URL="${JENKINS_URL:-http://192.168.100.103:8089}"
JENKINS_JOB="${JENKINS_JOB:-cloudeon-compile}"
AUTH="${JENKINS_USER}:${JENKINS_PASS}"
COOKIE=$(mktemp)
trap 'rm -f "$COOKIE"' EXIT

log "S3 编译（Jenkins 引擎：${JENKINS_URL}/job/${JENKINS_JOB}）"
CRUMB=$(curl -s -c "$COOKIE" -u "$AUTH" "$JENKINS_URL/crumbIssuer/api/json" | sed -n 's/.*"crumb":"\([^"]*\)".*/\1/p')

field() { { echo "$1" | grep -o "\"$2\":[^,}]*" | head -1 | cut -d: -f2 | tr -d '"'; } || true; }

PREV=$(field "$(curl -s -u "$AUTH" "$JENKINS_URL/job/$JENKINS_JOB/lastBuild/api/json")" number)
case "$PREV" in ''|null) PREV=0;; esac

CODE=$(curl -s -b "$COOKIE" -u "$AUTH" -H "Jenkins-Crumb: $CRUMB" -X POST \
  "$JENKINS_URL/job/$JENKINS_JOB/buildWithParameters?VERSION=${VERSION}&GIT_BRANCH=${GIT_BRANCH}" -o /dev/null -w '%{http_code}')
if [ "$CODE" != "201" ]; then
  # 首次运行尚未注册参数，退化为普通触发
  CODE=$(curl -s -b "$COOKIE" -u "$AUTH" -H "Jenkins-Crumb: $CRUMB" -X POST "$JENKINS_URL/job/$JENKINS_JOB/build" -o /dev/null -w '%{http_code}')
fi
[ "$CODE" = "201" ] || die "触发 Jenkins 失败（HTTP $CODE）"

NUM=$PREV; RESULT=""
for _ in $(seq 1 240); do
  sleep 10
  INFO=$(curl -s -u "$AUTH" "$JENKINS_URL/job/$JENKINS_JOB/lastBuild/api/json")
  NUM=$(field "$INFO" number); case "$NUM" in ''|null) NUM=$PREV;; esac
  BUILDING=$(field "$INFO" building)
  RESULT=$(field "$INFO" result)
  if [ "$NUM" -gt "$PREV" ] && [ "$BUILDING" = "false" ]; then
    if [ "$RESULT" = "SUCCESS" ]; then log "  Jenkins #$NUM 编译成功"; break; fi
    curl -s -u "$AUTH" "$JENKINS_URL/job/$JENKINS_JOB/$NUM/consoleText" | tail -60
    die "Jenkins #$NUM 编译失败（$RESULT）"
  fi
done
[ "$RESULT" = "SUCCESS" ] || die "等待 Jenkins 编译超时（>40min）"

TAR="$BUILD_DIR/cloudeon-assembly/target/$TARBALL"
assert_file "$TAR"
[ "$(stat -c%s "$TAR")" -gt 50000000 ] || die "断言失败：assembly 包过小"
sha256sum "$TAR" | awk '{print $1}' > "$CI_ROOT/ci/.last-sha256"
log "S3 完成：$TAR（Jenkins #$NUM，sha256=$(cut -c1-16 "$CI_ROOT/ci/.last-sha256")…）"
