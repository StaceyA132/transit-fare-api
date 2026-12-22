"""Shared fixtures.

Unit tests run anywhere. Integration tests need a throwaway Oracle database and only run
when TEST_DB_DSN is set, because they wipe its data. scripts/run_tests.sh starts one in
Docker for you; CI uses a GitHub Actions service container.
"""
from __future__ import annotations

import os

import oracledb
import pytest

TEST_DSN = os.environ.get("TEST_DB_DSN")
TEST_USER = os.environ.get("TEST_DB_USER", "fares_test")
TEST_PASSWORD = os.environ.get("TEST_DB_PASSWORD", "TestPass123")


def pytest_collection_modifyitems(config, items):
    if TEST_DSN:
        return
    skip = pytest.mark.skip(reason="set TEST_DB_DSN (or use scripts/run_tests.sh) to run database tests")
    for item in items:
        if "integration" in item.keywords:
            item.add_marker(skip)


@pytest.fixture(scope="session")
def test_config():
    from app.config import Config

    class TestConfig(Config):
        TESTING = True
        DB_USER = TEST_USER
        DB_PASSWORD = TEST_PASSWORD
        DB_DSN = TEST_DSN
        DB_POOL_MIN = 1
        DB_POOL_MAX = 2

    return TestConfig


@pytest.fixture(scope="session")
def app(test_config):
    from app import create_app
    from db.migrate import migrate

    migrate(reset=True, config=test_config)
    return create_app(test_config)


@pytest.fixture(scope="session")
def raw_conn(test_config):
    conn = oracledb.connect(user=test_config.DB_USER, password=test_config.DB_PASSWORD,
                            dsn=test_config.DB_DSN)
    yield conn
    conn.close()


@pytest.fixture(autouse=True)
def clean_data(request):
    """Give every integration test the same starting data (seed cards, original prices)."""
    if "integration" not in request.keywords:
        yield
        return
    request.getfixturevalue("app")  # make sure the schema exists first
    raw_conn = request.getfixturevalue("raw_conn")
    cur = raw_conn.cursor()
    for table in ("sale_audit", "fare_price_history", "sales", "fare_cards"):
        cur.execute(f"DELETE FROM {table}")
    cur.execute("UPDATE fare_products SET base_price = 3.00 WHERE code = 'SINGLE_RIDE'")
    cur.execute("DELETE FROM fare_price_history")
    cur.execute("UPDATE ticket_machines SET status = 'ACTIVE' WHERE machine_id <> 'TVM-401'")
    cur.executemany(
        "INSERT INTO fare_cards (card_number, rider_type, balance, status) VALUES (:1, :2, :3, :4)",
        [
            ("1000200030004000", "FULL", 20.00, "ACTIVE"),
            ("1000200030004001", "REDUCED", 10.00, "ACTIVE"),
            ("1000200030004002", "FULL", 5.00, "BLOCKED"),
        ],
    )
    raw_conn.commit()
    yield


@pytest.fixture
def client(app):
    return app.test_client()


@pytest.fixture
def sql(raw_conn):
    """Run a query directly against the test schema and return all rows."""
    def run(statement: str, **binds):
        cur = raw_conn.cursor()
        cur.execute(statement, binds)
        rows = cur.fetchall() if cur.description else []
        raw_conn.commit()
        return rows
    return run
