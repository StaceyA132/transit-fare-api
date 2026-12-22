"""Oracle connection pool shared by every request."""
from __future__ import annotations

from contextlib import contextmanager
from typing import Iterator

import oracledb
from flask import Flask, current_app

_POOL_KEY = "oracle_pool"


def init_pool(app: Flask) -> None:
    cfg = app.config
    app.extensions[_POOL_KEY] = oracledb.create_pool(
        user=cfg["DB_USER"],
        password=cfg["DB_PASSWORD"],
        dsn=cfg["DB_DSN"],
        min=cfg["DB_POOL_MIN"],
        max=cfg["DB_POOL_MAX"],
        increment=1,
    )


@contextmanager
def get_cursor(commit: bool = False) -> Iterator[oracledb.Cursor]:
    """Yield a cursor; commit on success when asked, roll back on any error."""
    pool: oracledb.ConnectionPool = current_app.extensions[_POOL_KEY]
    with pool.acquire() as conn:
        cursor = conn.cursor()
        try:
            yield cursor
            if commit:
                conn.commit()
        except Exception:
            conn.rollback()
            raise


def rows_as_dicts(cursor: oracledb.Cursor) -> list[dict]:
    columns = [col[0].lower() for col in cursor.description]
    return [dict(zip(columns, row)) for row in cursor.fetchall()]
