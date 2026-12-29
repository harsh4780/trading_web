"""Lightweight SQLite database manager with WAL mode for reliable persistence."""

import sqlite3
from contextlib import contextmanager
from typing import Generator

from app.config import settings


def init_db() -> None:
    """Ensure database directory exists and initialize core schema."""
    db_path = settings.resolved_db_path
    db_path.parent.mkdir(parents=True, exist_ok=True)

    with get_db_connection() as conn:
        # Enable WAL mode for better concurrency between MT5 ticks and dashboard requests
        conn.execute("PRAGMA journal_mode=WAL;")
        conn.execute("PRAGMA foreign_keys=ON;")

        # Core settings table (used across phases for persistent app/telegram settings)
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS app_settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL,
                updated_at TEXT DEFAULT CURRENT_TIMESTAMP
            );
            """
        )
        # Phase 2: registered MT5 terminals
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS terminals (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL UNIQUE,
                token TEXT NOT NULL UNIQUE,
                account_login TEXT DEFAULT '',
                account_name TEXT DEFAULT '',
                broker TEXT DEFAULT '',
                server TEXT DEFAULT '',
                currency TEXT DEFAULT '',
                balance REAL DEFAULT 0,
                equity REAL DEFAULT 0,
                algo_enabled INTEGER DEFAULT 0,
                is_connected INTEGER DEFAULT 0,
                last_heartbeat TEXT,
                created_at TEXT DEFAULT CURRENT_TIMESTAMP
            );
            """
        )
        # Phase 4: algo ON/OFF command queue (audit trail + duplicate protection)
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS commands (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                terminal_id INTEGER NOT NULL REFERENCES terminals(id) ON DELETE CASCADE,
                type TEXT NOT NULL,
                target_state INTEGER NOT NULL,
                status TEXT NOT NULL DEFAULT 'pending',
                message TEXT DEFAULT '',
                created_at TEXT NOT NULL,
                sent_at TEXT,
                acked_at TEXT
            );
            """
        )
        # Phase 4: optional MT5 terminal path & live P&L / SL risk (migration for existing databases)
        cols = [r["name"] for r in conn.execute("PRAGMA table_info(terminals)").fetchall()]
        for col, ddl in [
            ("path", "TEXT DEFAULT ''"),
            ("floating_pnl", "REAL DEFAULT 0"),
            ("sl_risk", "REAL DEFAULT 0"),
            ("open_positions", "INTEGER DEFAULT 0"),
            ("no_sl_positions", "INTEGER DEFAULT 0"),
            ("trend", "TEXT DEFAULT ''"),
            ("tb_px", "REAL DEFAULT 0"),
            ("tb_pnl", "REAL DEFAULT 0"),
            ("tb_n", "INTEGER DEFAULT 0"),
            ("ts_px", "REAL DEFAULT 0"),
            ("ts_pnl", "REAL DEFAULT 0"),
            ("ts_n", "INTEGER DEFAULT 0"),
            ("ff_px", "REAL DEFAULT 0"),
            ("ff_pnl", "REAL DEFAULT 0"),
        ]:
            if col not in cols:
                conn.execute(f"ALTER TABLE terminals ADD COLUMN {col} {ddl}")
        cmd_cols = [r["name"] for r in conn.execute("PRAGMA table_info(commands)").fetchall()]
        if "payload" not in cmd_cols:
            conn.execute("ALTER TABLE commands ADD COLUMN payload TEXT DEFAULT ''")
        # Symbols the user wants streamed from connected terminals
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS watchlist (
                symbol TEXT PRIMARY KEY,
                created_at TEXT DEFAULT CURRENT_TIMESTAMP
            );
            """
        )
        if conn.execute("SELECT COUNT(*) AS n FROM watchlist").fetchone()["n"] == 0:
            for s in settings.watch_symbols.split(","):
                if s.strip():
                    conn.execute("INSERT OR IGNORE INTO watchlist (symbol) VALUES (?)", (s.strip().upper(),))
        # Phase 5: price alerts & triggered history
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS price_alerts (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                symbol TEXT NOT NULL,
                condition TEXT NOT NULL,
                target_price REAL NOT NULL,
                notify TEXT NOT NULL DEFAULT 'both',
                status TEXT NOT NULL DEFAULT 'active',
                triggered_price REAL,
                triggered_at TEXT,
                created_at TEXT DEFAULT CURRENT_TIMESTAMP
            );
            """
        )
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS alert_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                alert_id INTEGER,
                symbol TEXT NOT NULL,
                condition TEXT NOT NULL,
                target_price REAL NOT NULL,
                triggered_price REAL NOT NULL,
                notify TEXT NOT NULL,
                triggered_at TEXT NOT NULL
            );
            """
        )
        # Event log: errors / failed commands / disconnects, kept for cross-checking
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS event_log (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at TEXT DEFAULT CURRENT_TIMESTAMP,
                level TEXT NOT NULL,
                source TEXT NOT NULL,
                terminal_id INTEGER,
                terminal_name TEXT DEFAULT '',
                message TEXT DEFAULT ''
            );
            """
        )
        conn.commit()


@contextmanager
def get_db_connection() -> Generator[sqlite3.Connection, None, None]:
    """Yield a SQLite connection with row_factory set to sqlite3.Row."""
    db_path = settings.resolved_db_path
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db_path), timeout=10.0, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys=ON;")
    try:
        yield conn
    finally:
        conn.close()
