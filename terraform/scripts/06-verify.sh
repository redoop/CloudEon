#!/usr/bin/env bash
# S7 冒烟验证：不验"进程在跑"，验"链路通"（对应 P8 可断言）
# 探针覆盖：健康 → 前端 → 鉴权拦截 → 真实登录 → 带 token 的业务接口 → 日志错误扫描
. "$(dirname "$0")/00-env.sh"
log "S7 冒烟验证 http://${DEPLOY_HOST}:${DEPLOY_PORT}"
BASE="http://${DEPLOY_HOST}:${DEPLOY_PORT}"
FAIL=0
pass() { log "  [PASS] $*"; }
fail() { log "  [FAIL] $*"; FAIL=1; }

# 1) 健康探针
code=$(curl -s -o /tmp/h.$$ -w '%{http_code}' --max-time 15 "$BASE/actuator/health" || echo 000)
[ "$code" = "200" ] && pass "健康探针 HTTP 200" || fail "健康探针 HTTP $code"
grep -q '"status":"UP"' /tmp/h.$$ 2>/dev/null && pass "health = UP" || fail "health != UP"

# 2) 前端静态资源
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "$BASE/" || echo 000)
[ "$code" = "200" ] && pass "前端首页 HTTP 200" || fail "前端首页 HTTP $code"

# 3) 未登录访问受保护接口：应命中 Sa-Token 拦截器并返回业务 JSON（不是 404/500）
body=$(curl -s --max-time 15 "$BASE/apiPre/acc/isLogin")
echo "$body" | grep -q '未能读取到有效Token' && pass "鉴权拦截器生效（未登录被拦截）" || fail "鉴权拦截器异常：$body"

# 4) 业务级验收：真实登录（DB 查询 + 密码校验 + 会话签发）
login=$(curl -s -X POST --max-time 20 "$BASE/apiPre/acc/doLogin?name=admin&pwd=admin")
TOKEN=$(echo "$login" | sed -n 's/.*"data":"\([^"]*\)".*/\1/p')
if echo "$login" | grep -q '"success":true' && [ -n "$TOKEN" ]; then
  pass "登录成功（token ${TOKEN:0:8}…）"
else
  fail "登录失败：$login"
fi

# 5) 带 token 访问业务接口：证明 MVC → 拦截器 → 业务查询 → H2 全链路
if [ -n "$TOKEN" ]; then
  api=$(curl -s --max-time 20 -H "satoken: $TOKEN" "$BASE/apiPre/service/listServiceInstance")
  echo "$api" | grep -q '"success":true' && pass "业务接口 /apiPre/service/listServiceInstance 通" || fail "业务接口异常：$api"
fi

# 6) 启动级错误扫描
ERRS=$(docker logs --since 30m "$APP_NAME" 2>&1 | grep -cE "APPLICATION FAILED TO START|BeanCreationException|FlywayException" || true)
[ "${ERRS:-0}" -eq 0 ] && pass "日志无启动级错误" || fail "日志出现 $ERRS 处启动错误"

rm -f /tmp/h.$$ 2>/dev/null || true
[ "$FAIL" -eq 0 ] || die "冒烟验证未通过"
log "S7 完成：全部探针通过"
