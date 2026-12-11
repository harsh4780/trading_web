"""Authentication helpers for Dashboard (Basic Auth) and MT5/API clients (API Key)."""

import logging
import secrets
from typing import Optional

from fastapi import Depends, HTTPException, Header, Request, status
from fastapi.security import HTTPBasic, HTTPBasicCredentials

from app.config import settings

security = HTTPBasic(auto_error=False)
logger = logging.getLogger("uvicorn.error")


def verify_dashboard_user(
    credentials: Optional[HTTPBasicCredentials] = Depends(security),
) -> str:
    """Protect dashboard pages and browser API calls with HTTP Basic Auth."""
    if credentials is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Authentication required",
            headers={"WWW-Authenticate": "Basic"},
        )

    valid_user = secrets.compare_digest(
        credentials.username.encode("utf-8"),
        settings.dashboard_username.encode("utf-8"),
    )
    valid_pass = secrets.compare_digest(
        credentials.password.encode("utf-8"),
        settings.dashboard_password.encode("utf-8"),
    )

    if not (valid_user and valid_pass):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid username or password",
            headers={"WWW-Authenticate": "Basic"},
        )

    return credentials.username


def verify_api_key(request: Request, x_api_key: Optional[str] = Header(default=None)) -> str:
    """Protect MT5 Controller EA endpoints with X-API-Key header."""
    if not x_api_key or not secrets.compare_digest(
        x_api_key.encode("utf-8"),
        settings.api_key.encode("utf-8"),
    ):
        logger.warning("EA request from %s rejected: wrong/missing X-API-Key (EA ApiKey must equal API_KEY in .env)",
                       request.client.host if request.client else "?")
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or missing X-API-Key",
        )
    return x_api_key
