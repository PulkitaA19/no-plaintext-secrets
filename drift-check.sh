#!/usr/bin/env bash
set -euo pipefail

STATE_FILE="${1:-deploy-state.json}"
LOG_FILE="/var/log/app-drift.log"

log_msg() {
    local level="$1"
    local message="$2"
    local timestamp
    timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    local entry="[$timestamp] [$level] $message"
    echo "$entry"
    echo "$entry" >> "$LOG_FILE" 2>/dev/null || true
}

if [ ! -f "$STATE_FILE" ]; then
    log_msg "ERROR" "State file '$STATE_FILE' not found. Cannot perform drift check."
    exit 2
fi

# Load expected state
EXPECTED_APP_NAME=$(jq -r '.app_name' "$STATE_FILE")
EXPECTED_IMAGE=$(jq -r '.image' "$STATE_FILE")
EXPECTED_PORT=$(jq -r '.port' "$STATE_FILE")

# Check 1: Is the container running?
LIVE_CONTAINER_INFO=$(docker ps --filter "name=^/${EXPECTED_APP_NAME}$" --format '{{.ID}}|{{.Image}}|{{.Status}}')

if [ -z "$LIVE_CONTAINER_INFO" ]; then
    log_msg "ALERT_DRIFT" "Container '${EXPECTED_APP_NAME}' is NOT running! Expected image: ${EXPECTED_IMAGE}"
    exit 1
fi

IFS="|" read -r LIVE_ID LIVE_IMAGE LIVE_STATUS <<< "$LIVE_CONTAINER_INFO"

DRIFT_FOUND=0

# Check 2: Has the image drifted?
if [ "$LIVE_IMAGE" != "$EXPECTED_IMAGE" ]; then
    log_msg "ALERT_DRIFT" "Image mismatch detected! Expected: '${EXPECTED_IMAGE}', Live: '${LIVE_IMAGE}'"
    DRIFT_FOUND=1
fi

# Check 3: Is the service healthy?
HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:${EXPECTED_PORT}/health" || echo "000")
if [ "$HTTP_STATUS" != "200" ]; then
    log_msg "ALERT_HEALTH" "Health check failed! Endpoint returned HTTP ${HTTP_STATUS} on port ${EXPECTED_PORT}"
    DRIFT_FOUND=1
fi

if [ "$DRIFT_FOUND" -eq 0 ]; then
    log_msg "OK" "State in sync. Container '${EXPECTED_APP_NAME}' (${LIVE_ID:0:12}) running image '${EXPECTED_IMAGE}' is healthy."
    exit 0
else
    exit 1
fi