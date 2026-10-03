#!/usr/bin/env bash
set -euo pipefail

SPEC_FILE="${1:-deploy-spec.json}"

if [ ! -f "$SPEC_FILE" ]; then
    echo "[ERROR] Deployment spec file '$SPEC_FILE' not found." >&2
    exit 1
fi

echo "[INFO] Reading deployment spec from $SPEC_FILE..."
APP_NAME=$(jq -r '.app_name' "$SPEC_FILE")
IMAGE_NAME=$(jq -r '.image' "$SPEC_FILE")
HOST_PORT=$(jq -r '.port' "$SPEC_FILE")
AWS_REGION=$(jq -r '.aws_region' "$SPEC_FILE")
SECRET_NAME=$(jq -r '.secret_name' "$SPEC_FILE")

echo "[INFO] Fetching secrets into memory from AWS Secrets Manager ($SECRET_NAME)..."
SECRET_JSON=$(aws secretsmanager get-secret-value \
  --secret-id "$SECRET_NAME" \
  --region "$AWS_REGION" \
  --query SecretString \
  --output text)

if [ -z "$SECRET_JSON" ]; then
    echo "[ERROR] Retrieved secret payload is empty!" >&2
    exit 1
fi

MOCK_API_KEY=$(echo "$SECRET_JSON" | jq -r '.MOCK_API_KEY')
MOCK_DB_PASSWORD=$(echo "$SECRET_JSON" | jq -r '.MOCK_DB_PASSWORD')

if docker ps -a --format '{{.Names}}' | grep -q "^${APP_NAME}$"; then
    echo "[INFO] Stopping and cleaning up existing container: $APP_NAME..."
    docker stop "$APP_NAME" > /dev/null 2>&1 || true
    docker rm "$APP_NAME" > /dev/null 2>&1 || true
fi

echo "[INFO] Launching container '$APP_NAME' using image '$IMAGE_NAME'..."
CONTAINER_ID=$(docker run -d \
  --name "$APP_NAME" \
  -p "${HOST_PORT}:8000" \
  -e "APP_ENV=production" \
  -e "MOCK_API_KEY=${MOCK_API_KEY}" \
  -e "MOCK_DB_PASSWORD=${MOCK_DB_PASSWORD}" \
  --restart unless-stopped \
  "$IMAGE_NAME")

unset SECRET_JSON MOCK_API_KEY MOCK_DB_PASSWORD

echo "[INFO] Container started: $CONTAINER_ID"

sleep 2

if curl -sf "http://localhost:${HOST_PORT}/health" > /dev/null; then
    echo "[SUCCESS] Service is live and responding on port $HOST_PORT."
else
    echo "[WARNING] Service did not return 200 OK on /health. Check 'docker logs $APP_NAME'."
fi

STATE_FILE="deploy-state.json"
cat <<EOF > "$STATE_FILE"
{
  "app_name": "$APP_NAME",
  "container_id": "$CONTAINER_ID",
  "image": "$IMAGE_NAME",
  "port": $HOST_PORT,
  "deployed_at": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
}
EOF

echo "[INFO] Deployment state recorded to $STATE_FILE."