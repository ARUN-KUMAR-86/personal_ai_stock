"""Database engine, session management, and table initialization."""

import os
from typing import Generator
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker, Session
from app.core.config import settings
from app.core.logging import logger
from app.database.base import Base

# Configure engine based on database dialect
db_url = settings.DATABASE_URL
if db_url.startswith("postgres://"):
    db_url = db_url.replace("postgres://", "postgresql://", 1)

# Ensure relative SQLite path resolves canonically to backend/stock_intel.db
if db_url in ("sqlite:///./stock_intel.db", "sqlite:///stock_intel.db"):
    canonical_db_path = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "stock_intel.db"))
    db_url = f"sqlite:///{canonical_db_path}"

connect_args = {}
if db_url.startswith("sqlite"):
    connect_args["check_same_thread"] = False
    sqlite_path = db_url.replace("sqlite:///", "", 1)
    sqlite_dir = os.path.dirname(sqlite_path)
    if sqlite_dir:
        os.makedirs(sqlite_dir, exist_ok=True)

engine = create_engine(
    db_url,
    connect_args=connect_args,
    pool_pre_ping=True,
    echo=False,
)

SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)


def _migrate_sqlite_columns():
    """Ensures newly added columns exist in existing SQLite databases."""
    if not db_url.startswith("sqlite"):
        return
    import sqlite3
    db_path = db_url.replace("sqlite:///", "")
    try:
        conn = sqlite3.connect(db_path)
        cursor = conn.cursor()

        # Check stock_signals columns
        cursor.execute("PRAGMA table_info(stock_signals);")
        sig_cols = [row[1] for row in cursor.fetchall()]
        if sig_cols:
            new_sig_cols = {
                "company_name": "VARCHAR(100)",
                "entry_range_low": "FLOAT",
                "entry_range_high": "FLOAT",
                "holding_period_hours": "INTEGER DEFAULT 48",
                "data_source": "VARCHAR(100) DEFAULT 'Verified Market Data'",
                "data_freshness": "VARCHAR(50) DEFAULT 'Live'",
                "liquidity_summary": "TEXT",
                "financial_news": "JSON",
                "risk_factors": "JSON",
                "score_breakdown": "JSON",
                "ai_thesis": "JSON",
                "priority": "VARCHAR(20) DEFAULT 'MEDIUM'",
            }
            for col, col_type in new_sig_cols.items():
                if col not in sig_cols:
                    cursor.execute(f"ALTER TABLE stock_signals ADD COLUMN {col} {col_type};")

        # Check portfolio_positions columns
        cursor.execute("PRAGMA table_info(portfolio_positions);")
        pos_cols = [row[1] for row in cursor.fetchall()]
        if pos_cols:
            new_pos_cols = {
                "company_name": "VARCHAR(100)",
                "holding_period_hours": "INTEGER DEFAULT 48",
                "exit_deadline": "DATETIME",
                "auto_sell_enabled": "BOOLEAN DEFAULT 0",
                "exit_strategy": "VARCHAR(50) DEFAULT 'MANUAL_GROWW_MONITOR'",
                "exit_triggered": "BOOLEAN DEFAULT 0",
                "exit_reason": "VARCHAR(100)",
                "monitored_at": "DATETIME",
                "mode": "VARCHAR(20) DEFAULT 'GROWW_MANUAL'",
                "order_id": "VARCHAR(64)",
                "charges": "FLOAT DEFAULT 0.0",
                "purchase_date": "DATETIME",
                "priority": "VARCHAR(10) DEFAULT 'P2'",
                "status": "VARCHAR(20) DEFAULT 'ACTIVE'",
                "triggered_thresholds": "JSON",
                "custom_thresholds": "JSON",
            }
            for col, col_type in new_pos_cols.items():
                if col not in pos_cols:
                    cursor.execute(f"ALTER TABLE portfolio_positions ADD COLUMN {col} {col_type};")

        # Check broker_accounts columns
        cursor.execute("PRAGMA table_info(broker_accounts);")
        broker_cols = [row[1] for row in cursor.fetchall()]
        if broker_cols:
            new_broker_cols = {
                "account_id": "VARCHAR(100) DEFAULT 'GROWW-ARUN-PRIMARY'",
                "account_holder_name": "VARCHAR(100) DEFAULT 'Arun Kumar'",
                "auth_status": "VARCHAR(30) DEFAULT 'CONNECTED'",
                "token_expiry": "DATETIME",
                "account_balance": "FLOAT DEFAULT 1000.0",
                "trading_budget": "FLOAT DEFAULT 300.0",
                "max_amount_per_trade": "FLOAT DEFAULT 100.0",
                "daily_loss_limit": "FLOAT DEFAULT 50.0",
                "auto_withdraw_profits": "BOOLEAN DEFAULT 0",
                "auto_withdraw_threshold": "FLOAT DEFAULT 100.0",
                "is_trading_active": "BOOLEAN DEFAULT 1",
                "trading_mode": "VARCHAR(50) DEFAULT 'Notification + Approval'",
                "active_algorithm": "VARCHAR(100) DEFAULT 'Highest Profit Maximizer (Auto Take Money)'",
                "auto_take_profit": "BOOLEAN DEFAULT 1",
            }
            for col, col_type in new_broker_cols.items():
                if col not in broker_cols:
                    cursor.execute(f"ALTER TABLE broker_accounts ADD COLUMN {col} {col_type};")

        # Check alert_history columns
        cursor.execute("PRAGMA table_info(alert_history);")
        alert_cols = [row[1] for row in cursor.fetchall()]
        if alert_cols:
            new_alert_cols = {
                "priority": "VARCHAR(10) DEFAULT 'P2'",
                "threshold_key": "VARCHAR(50)",
                "pnl_inr": "FLOAT",
                "pnl_pct": "FLOAT",
                "delivery_status": "VARCHAR(30) DEFAULT 'DELIVERED'",
                "position_id": "INTEGER",
                "action": "VARCHAR(10) DEFAULT 'BUY'",
                "suggested_investment": "FLOAT DEFAULT 100.0",
                "estimated_quantity": "INTEGER DEFAULT 1",
                "estimated_order_value": "FLOAT DEFAULT 100.0",
                "reason": "TEXT",
                "risk_level": "VARCHAR(20) DEFAULT 'Medium'",
                "stop_loss": "FLOAT",
                "target": "FLOAT",
                "gemini_research": "JSON",
                "time_horizon": "VARCHAR(20) DEFAULT '1-DAY'",
                "status": "VARCHAR(30) DEFAULT 'PENDING_APPROVAL'",
                "responded_at": "DATETIME",
                "order_id": "VARCHAR(64)",
                "broker_verified": "BOOLEAN DEFAULT 0",
                "execution_result": "JSON",
            }
            for col, col_type in new_alert_cols.items():
                if col not in alert_cols:
                    cursor.execute(f"ALTER TABLE alert_history ADD COLUMN {col} {col_type};")

        # Check stock_predictions columns
        cursor.execute("PRAGMA table_info(stock_predictions);")
        pred_cols = [row[1] for row in cursor.fetchall()]
        if pred_cols:
            new_pred_cols = {
                "prob_up": "FLOAT",
                "prob_down": "FLOAT",
                "prob_sideways": "FLOAT",
                "market_regime": "VARCHAR(50)",
                "candlestick_patterns": "JSON",
                "dimension_scores": "JSON",
                "approval_status": "VARCHAR(50) DEFAULT 'APPROVED'",
                "outcome_status": "VARCHAR(30) DEFAULT 'PENDING'",
                "actual_future_price": "FLOAT",
                "actual_return_pct": "FLOAT",
                "outcome_evaluated_at": "DATETIME",
                "model_version": "VARCHAR(30) DEFAULT 'v2.0-ensemble'",
            }
            for col, col_type in new_pred_cols.items():
                if col not in pred_cols:
                    cursor.execute(f"ALTER TABLE stock_predictions ADD COLUMN {col} {col_type};")


        conn.commit()
        conn.close()
    except Exception as e:
        logger.warning(f"SQLite auto-migration check note: {e}")


def init_db() -> None:
    """Creates database tables if they do not exist."""
    # Import all models to ensure they are registered with Base.metadata
    import app.models  # noqa: F401
    Base.metadata.create_all(bind=engine)
    _migrate_sqlite_columns()

    # Automatically ensure full universe (NSE + US Mega-Caps) is synchronized
    try:
        from app.scanner.engine import scanner_engine
        db = SessionLocal()
        scanner_engine.sync_universe(db, exchange="ALL")
        db.close()
    except Exception as e:
        logger.warning(f"Universe auto-sync note during init_db: {e}")

    logger.info("Database tables initialized successfully.")


def get_db() -> Generator[Session, None, None]:
    """Dependency that yields a database session and closes it afterwards."""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
