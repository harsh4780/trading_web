"""Application configuration loaded from environment variables (.env)."""

from pathlib import Path
from pydantic_settings import BaseSettings, SettingsConfigDict


BASE_DIR = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    app_name: str = "MT5 Algo Manager & Price Alert Dashboard"
    app_host: str = "127.0.0.1"
    app_port: int = 8000
    debug: bool = False

    # Security
    api_key: str = "change-this-to-a-strong-secret-api-key"
    dashboard_username: str = "admin"
    dashboard_password: str = "change-this-password"

    # Database
    database_path: str = "data/mt5_dashboard.db"

    # MT5 Heartbeat / Connection Timeout
    terminal_timeout_seconds: int = 15

    # Symbols the EA streams ticks for (comma separated). Phase 5 adds symbols from alerts.
    watch_symbols: str = "XAUUSD,BTCUSD,EURUSD"

    # Telegram
    telegram_bot_token: str = ""
    telegram_chat_id: str = ""
    telegram_enabled: bool = False

    model_config = SettingsConfigDict(
        env_file=str(BASE_DIR / ".env"),
        env_file_encoding="utf-8",
        extra="ignore",
    )

    @property
    def resolved_db_path(self) -> Path:
        db_path = Path(self.database_path)
        if not db_path.is_absolute():
            db_path = BASE_DIR / db_path
        return db_path


settings = Settings()
