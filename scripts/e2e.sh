#!/usr/bin/env bash
# End-to-end test: start the real server, exercise every RPC through grpcurl
# (over TLS, verified with the mkcert root CA) and assert on the responses.
#
# Usually run via `mise run e2e`, which provides GRPC_ADDR and the tools.
set -euo pipefail

ADDR="${GRPC_ADDR:-127.0.0.1:8443}"
CACERT="$(mkcert -CAROOT)/rootCA.pem"
LOG="$(mktemp -t grpc-e2e-server.XXXXXX.log)"
GRPCURL=(grpcurl -cacert "$CACERT")

pass=0
fail=0
ok()   { printf '  \033[32m✔\033[0m %s\n' "$1"; pass=$((pass + 1)); }
nok()  { printf '  \033[31m✘\033[0m %s\n' "$1"; fail=$((fail + 1)); }
check() { # check "<description>" <command...>
    local desc="$1"; shift
    if "$@" >/dev/null 2>&1; then ok "$desc"; else nok "$desc"; fi
}

if "${GRPCURL[@]}" "$ADDR" list >/dev/null 2>&1; then
    echo "Something is already listening on $ADDR - stop it first." >&2
    exit 1
fi

echo "▶ starting server on $ADDR (log: $LOG)"
python server.py >"$LOG" 2>&1 &
SERVER_PID=$!
cleanup() {
    kill -TERM "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
}
trap cleanup EXIT

# Wait (max ~10s) until the service reports SERVING
for _ in $(seq 1 50); do
    if "${GRPCURL[@]}" -d '{"service":"basic.v1.BasicService"}' "$ADDR" grpc.health.v1.Health/Check 2>/dev/null \
        | jq -e '.status == "SERVING"' >/dev/null; then
        break
    fi
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
        echo "Server exited early:" >&2; cat "$LOG" >&2; exit 1
    fi
    sleep 0.2
done

echo "▶ reflection"
check "list contains basic.v1.BasicService" \
    bash -c "$(printf '%q ' "${GRPCURL[@]}") '$ADDR' list | grep -qx basic.v1.BasicService"
check "describe shows Hello, Talk, Background" \
    bash -c "out=\$($(printf '%q ' "${GRPCURL[@]}") '$ADDR' describe basic.v1.BasicService) && grep -q 'rpc Hello' <<<\"\$out\" && grep -q 'rpc Talk' <<<\"\$out\" && grep -q 'rpc Background' <<<\"\$out\""

echo "▶ health"
health=$("${GRPCURL[@]}" -d '{"service":"basic.v1.BasicService"}' "$ADDR" grpc.health.v1.Health/Check)
check "BasicService is SERVING" jq -e '.status == "SERVING"' <<<"$health"

echo "▶ Hello (unary, CloudEvent)"
hello=$("${GRPCURL[@]}" -d '{"message":"e2e"}' "$ADDR" basic.v1.BasicService/Hello)
check "specVersion is v1.0"           jq -e '.cloudEvent.specVersion == "v1.0"' <<<"$hello"
check "source is BasicService/Hello"  jq -e '.cloudEvent.source == "basic.v1.BasicService/Hello"' <<<"$hello"
check "type is HelloResponse"         jq -e '.cloudEvent.type == "basic.service.v1.HelloResponse"' <<<"$hello"
check "id is set"                     jq -e '.cloudEvent.id | length > 0' <<<"$hello"
check "time attribute is set"         jq -e '.cloudEvent.attributes.time.ceTimestamp != null' <<<"$hello"
check "payload greeting is 'Hello, e2e'" jq -e '.cloudEvent.protoData.greeting == "Hello, e2e"' <<<"$hello"

echo "▶ Talk (bidi stream)"
talk=$(printf '%s\n' '{"message":"Hello"}' '{"message":"I feel tired"}' '{"message":"bye"}' \
    | "${GRPCURL[@]}" -d @ "$ADDR" basic.v1.BasicService/Talk | jq -s '.')
check "3 answers for 3 messages"  jq -e 'length == 3' <<<"$talk"
check "every answer is non-empty" jq -e 'all(.[]; (.answer | length) > 0)' <<<"$talk"

echo "▶ Background (server stream)"
bg=$("${GRPCURL[@]}" -d '{"processes":3}' "$ADDR" basic.v1.BasicService/Background | jq -s '.')
check "first event is STATE_PROCESS"   jq -e '.[0].cloudEvent.protoData.state == "STATE_PROCESS"' <<<"$bg"
check "last event is STATE_COMPLETE"   jq -e '.[-1].cloudEvent.protoData.state == "STATE_COMPLETE"' <<<"$bg"
check "final event has 3 responses"    jq -e '.[-1].cloudEvent.protoData.responses | length == 3' <<<"$bg"
check "final event has completedAt"    jq -e '.[-1].cloudEvent.protoData.completedAt != null' <<<"$bg"
check "1 start + 3 progress + 1 final" jq -e 'length == 5' <<<"$bg"

echo
if [ "$fail" -eq 0 ]; then
    printf '\033[32m%d passed\033[0m\n' "$pass"
else
    printf '\033[31m%d failed\033[0m, %d passed (server log: %s)\n' "$fail" "$pass" "$LOG"
    exit 1
fi
