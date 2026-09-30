import os
import sys
from fastapi import FastAPI, HTTPException
from dotenv import load_dotenv

load_dotenv()

REQUIRED_SECRETS = ["MOCK_API_KEY", "MOCK_DB_PASSWORD"]
missing_secrets = [key for key in REQUIRED_SECRETS if not os.getenv(key)]

if missing_secrets:
    print(
        f"[FATAL] Startup aborted. Missing required environment variables: {', '.join(missing_secrets)}",
        file=sys.stderr,
    )
    sys.exit(1)

app = FastAPI(title="Secrets Injection Demo", version="1.0.0")

APP_ENV = os.getenv("APP_ENV", "development")
MOCK_API_KEY = os.getenv("MOCK_API_KEY")
MOCK_DB_PASSWORD = os.getenv("MOCK_DB_PASSWORD")


@app.get("/health")
def health():
    """Unauthenticated liveness probe."""
    return {"status": "healthy"}


@app.get("/status")
def status():
    """Simulates an internal authenticated dependency check."""
    masked_key = MOCK_API_KEY[:2] + "****" + MOCK_API_KEY[-2:] if len(MOCK_API_KEY) >= 4 else "****"
    masked_pw = "****"

    return {
        "status": "ready",
        "environment": APP_ENV,
        "dependencies": {
            "mock_api": {"connected": True, "key_preview": masked_key},
            "mock_db": {"connected": True, "password_masked": masked_pw},
        },
    }