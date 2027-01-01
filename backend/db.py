"""MySQL access. Every call uses the dedicated local runtime role."""

import json
import os
from contextlib import contextmanager
from pathlib import Path
from datetime import datetime, date
from decimal import Decimal
from backend.portal import UserError

ROOT = Path(__file__).resolve().parents[1]
CONFIG = Path(
    os.getenv("SCHOLARLINK_CONFIG", str(ROOT / "backend" / ".private" / "phase3.json"))
)


def settings():
    if not CONFIG.exists():
        raise SystemExit(
            "Run python -m backend.setup_db first, or use bash backend/start.command."
        )
    cfg = json.loads(CONFIG.read_text())
    if cfg.get("version") != 3 or "lookup" not in cfg:
        raise SystemExit(
            "Incompatible local configuration. Use a separate Phase 3 config path."
        )
    return cfg


def connect(config, role):
    import mysql.connector

    return mysql.connector.connect(
        **config["server"],
        database=config["database"],
        user=config["prefix"] + role,
        password=config["passwords"][role],
        autocommit=False,
        time_zone="+07:00",
        charset="utf8mb4",
        connection_timeout=6,
        use_pure=True,
    )


def check_version(cnx):
    """MySQL 8.0.22 can crash inside a trigger, and older releases refuse the sign-in query."""
    found = str(one(cnx, "SELECT VERSION() AS v")["v"])
    if tuple(int(n) for n in found.split("-")[0].split(".")[:3]) < (8, 0, 23):
        raise SystemExit(
            f"MySQL {found} is not supported by the web application. Install MySQL 8.0.23 or later."
        )


@contextmanager
def session_db(config, role):
    db = connect(config, role)
    try:
        yield db
        db.commit()
    except Exception:
        db.rollback()
        raise
    finally:
        db.close()


def rows(db, q, params=()):
    with db.cursor(dictionary=True, buffered=True) as c:
        c.execute(q, tuple(params))
        return c.fetchall()


def one(db, q, params=()):
    data = rows(db, q, params)
    return data[0] if data else None


def write(db, q, params=()):
    with db.cursor() as c:
        c.execute(q, tuple(params))
        return c.lastrowid


def call(db, q, params=()):
    with db.cursor(dictionary=True, buffered=True) as c:
        c.execute(q, tuple(params))
        out = []
        while True:
            if c.with_rows:
                out.extend(c.fetchall())
            if not c.nextset():
                break
        return out


def scalar(x):
    if isinstance(x, (date, datetime)):
        return x.isoformat()
    if isinstance(x, Decimal):
        return float(x)
    if isinstance(x, dict):
        return {k: scalar(v) for k, v in x.items()}
    if isinstance(x, (list, tuple)):
        return [scalar(v) for v in x]
    return x


def need(ok, message="Invalid form data."):
    if not ok:
        raise UserError(message)


def ident(value):
    need(type(value) is int and 0 < value <= 2147483647, "Invalid record ID.")
    return value


def string(value, limit=120, required=True):
    if value is None and not required:
        return ""
    need(
        isinstance(value, str) and len(value) <= limit and "\0" not in value,
        "Check the length and format of your input.",
    )
    if required:
        need(value.strip(), "Complete all required fields.")
    return value.strip()


def enum(value, allowed):
    need(isinstance(value, str) and value in allowed, "Choose a valid option.")
    return value


def check_date(s):
    try:
        return date.fromisoformat(s)
    except (ValueError, TypeError):
        raise UserError("Enter a valid date.") from None
