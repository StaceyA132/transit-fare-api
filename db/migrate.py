"""Apply the SQL files in this folder to the Oracle schema.

Usage:
    python -m db.migrate           # create tables and seed data if missing, always refresh PL/SQL
    python -m db.migrate --reset   # drop everything and rebuild from scratch

Plain SQL statements end with ';'. PL/SQL blocks (packages, triggers, BEGIN ... END)
end with a line holding only '/', the same convention SQL*Plus uses, so every file
here also runs unchanged in SQL*Plus or SQL Developer.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

import oracledb

from app.config import Config

DB_DIR = Path(__file__).resolve().parent
DROP_FILE = "00_drop.sql"
TABLE_FILES = ["01_tables.sql"]
CODE_FILES = ["02_fare_pkg.sql", "03_triggers.sql", "04_views.sql"]
SEED_FILES = ["05_seed.sql"]

_PLSQL_START = re.compile(
    r"^\s*(CREATE\s+(OR\s+REPLACE\s+)?(PACKAGE|TRIGGER|PROCEDURE|FUNCTION|TYPE)\b|BEGIN\b|DECLARE\b)",
    re.IGNORECASE,
)


def split_statements(sql: str) -> list[str]:
    """Split a SQL script into statements that python-oracledb can execute one by one."""
    statements: list[str] = []
    buffer: list[str] = []
    in_plsql = False

    for line in sql.splitlines():
        stripped = line.strip()
        if not buffer:
            if not stripped or stripped.startswith("--"):
                continue
            in_plsql = bool(_PLSQL_START.match(line))

        if in_plsql:
            if stripped == "/":
                statements.append("\n".join(buffer).strip())
                buffer, in_plsql = [], False
            else:
                buffer.append(line)
        else:
            buffer.append(line)
            if stripped.endswith(";"):
                statement = "\n".join(buffer).strip()
                statements.append(statement[:-1].rstrip())
                buffer = []

    leftover = "\n".join(buffer).strip()
    if leftover:
        statements.append(leftover.rstrip(";").rstrip())
    return statements


def run_file(cursor: oracledb.Cursor, name: str) -> int:
    statements = split_statements((DB_DIR / name).read_text())
    for statement in statements:
        if statement.upper() == "COMMIT":
            cursor.connection.commit()
            continue
        try:
            cursor.execute(statement)
        except oracledb.DatabaseError as exc:
            raise RuntimeError(f"{name} failed on:\n{statement[:200]}\n{exc}") from exc
    return len(statements)


def check_compile_errors(cursor: oracledb.Cursor) -> None:
    cursor.execute(
        "SELECT name, type, line, text FROM user_errors ORDER BY name, type, sequence"
    )
    errors = cursor.fetchall()
    if errors:
        details = "\n".join(f"{n} {t} line {l}: {msg}" for n, t, l, msg in errors)
        raise RuntimeError(f"PL/SQL compile errors:\n{details}")


def schema_exists(cursor: oracledb.Cursor) -> bool:
    cursor.execute("SELECT COUNT(*) FROM user_tables WHERE table_name = 'SALES'")
    return cursor.fetchone()[0] > 0


def migrate(reset: bool = False, config: type[Config] = Config) -> None:
    with oracledb.connect(user=config.DB_USER, password=config.DB_PASSWORD, dsn=config.DB_DSN) as conn:
        cursor = conn.cursor()
        files: list[str] = []
        if reset:
            files.append(DROP_FILE)
        fresh = reset or not schema_exists(cursor)
        if fresh:
            files += TABLE_FILES
        files += CODE_FILES
        if fresh:
            files += SEED_FILES

        for name in files:
            count = run_file(cursor, name)
            print(f"  {name}: {count} statements")
        conn.commit()
        check_compile_errors(cursor)
    print("Database is up to date.")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--reset", action="store_true", help="drop and rebuild every object")
    args = parser.parse_args(argv)
    migrate(reset=args.reset)
    return 0


if __name__ == "__main__":
    sys.exit(main())
