#!/bin/bash
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
TEST_STATE=$(mktemp -d)
trap 'rm -rf "$TEST_STATE"' EXIT

export ROUTING_STATE_DIR="$TEST_STATE/state"
export ROUTING_SOURCE_FILE="$ROUTING_STATE_DIR/routing-source"
export ROUTING_CACHE_FILE="$ROUTING_STATE_DIR/routing-profile.deeplink"
export ROUTING_BUNDLED_PROFILE="$REPO_ROOT/scripts/lib/templates/happ-routing-ru.json"

source "$REPO_ROOT/scripts/lib/routing.sh"

deeplink=$(routing_normalize_payload "$(<"$ROUTING_BUNDLED_PROFILE")")
[[ "$deeplink" == happ://routing/onadd/* ]]
decoded=$(printf '%s' "${deeplink#happ://routing/onadd/}" | base64 -d)
[[ $(printf '%s' "$decoded" | jq -r .Name) == "RoscomVPN" ]]

default_deeplink=$(routing_normalize_payload "$deeplink" "$ROUTING_DEFAULT_SOURCE")
default_profile=$(printf '%s' "${default_deeplink#happ://routing/onadd/}" | base64 -d)
jq -e --argjson original "$decoded" '
    . == ($original | .ProxySites += [
        "domain:anthropic.com",
        "domain:claude.ai",
        "domain:claude.com",
        "domain:claudeusercontent.com",
        "full:api.ipify.org"
    ])
' <<< "$default_profile" >/dev/null
[[ $(routing_normalize_payload "$default_deeplink" "$ROUTING_DEFAULT_SOURCE") == "$default_deeplink" ]]
[[ $(routing_normalize_payload "$deeplink" "https://example.com/custom.json") == "$deeplink" ]]

invalid='{"Name":"bad","LastUpdated":"1","Geoipurl":"http://unsafe/geoip.dat"}'
if routing_normalize_payload "$invalid" >/dev/null 2>&1; then
    echo "invalid routing profile was accepted" >&2
    exit 1
fi

# Both a fresh download and the fallback paths must publish the same rules.
curl() {
    local headers body
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -D) headers="$2"; shift ;;
            -o) body="$2"; shift ;;
        esac
        shift
    done
    : > "$headers"
    printf '%s' "$deeplink" > "$body"
    printf '200'
}
routing_resolve_profile "$ROUTING_DEFAULT_SOURCE"
[[ "$ROUTING_RESOLVED_DEEPLINK" == "$default_deeplink" ]]
routing_resolve_profile "https://example.com/custom.json"
[[ "$ROUTING_RESOLVED_DEEPLINK" == "$deeplink" ]]

# A network failure must fall back to a validated last-known-good profile.
install -d -m 0700 "$ROUTING_STATE_DIR"
printf '%s\n' "$deeplink" > "$ROUTING_CACHE_FILE"
routing_fetch_profile() { return 1; }
routing_resolve_profile "$ROUTING_DEFAULT_SOURCE"
[[ "$ROUTING_RESOLVED_DEEPLINK" == "$default_deeplink" ]]
routing_commit_profile_state
[[ $(<"$ROUTING_SOURCE_FILE") == "$ROUTING_DEFAULT_SOURCE" ]]
[[ $(<"$ROUTING_CACHE_FILE") == "$default_deeplink" ]]

rm "$ROUTING_CACHE_FILE"
routing_resolve_profile "$ROUTING_DEFAULT_SOURCE"
[[ "$ROUTING_RESOLVED_DEEPLINK" == "$default_deeplink" ]]

echo "test-routing: ok"
