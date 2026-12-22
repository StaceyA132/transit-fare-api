"""Tests that need no database: SQL script splitting, input validation, error parsing."""
from datetime import date
from types import SimpleNamespace

import pytest

from app import validation as v
from app.errors import ApiError, plsql_message
from db.migrate import DB_DIR, split_statements


class TestSplitStatements:
    def test_plain_sql_split_on_semicolons(self):
        sql = "-- comment\nCREATE TABLE a (x NUMBER);\n\nINSERT INTO a VALUES (1);\n"
        assert split_statements(sql) == ["CREATE TABLE a (x NUMBER)", "INSERT INTO a VALUES (1)"]

    def test_plsql_block_keeps_inner_semicolons(self):
        sql = (
            "CREATE OR REPLACE TRIGGER t\nBEFORE INSERT ON a\nFOR EACH ROW\n"
            "BEGIN\n  :NEW.x := 1;\nEND;\n/\nSELECT 1 FROM dual;\n"
        )
        statements = split_statements(sql)
        assert len(statements) == 2
        assert statements[0].endswith("END;")
        assert ":NEW.x := 1;" in statements[0]
        assert statements[1] == "SELECT 1 FROM dual"

    def test_multi_line_statement(self):
        sql = "CREATE VIEW v AS\nSELECT 1 AS one\nFROM dual;\n"
        assert split_statements(sql) == ["CREATE VIEW v AS\nSELECT 1 AS one\nFROM dual"]

    @pytest.mark.parametrize("name,expected", [
        ("02_fare_pkg.sql", 2),   # package spec + body
        ("03_triggers.sql", 3),
        ("04_views.sql", 2),
    ])
    def test_project_scripts_split_cleanly(self, name, expected):
        assert len(split_statements((DB_DIR / name).read_text())) == expected


class TestValidation:
    @pytest.mark.parametrize("value,expected", [(1, 1), ("3", 3), (" 10 ", 10), ("-1", -1)])
    def test_quantity_accepts_whole_numbers(self, value, expected):
        assert v.quantity(value) == expected   # range is checked by fare_pkg

    @pytest.mark.parametrize("value", [1.5, "two", None, True, "1.0"])
    def test_quantity_rejects_non_integers(self, value):
        with pytest.raises(ApiError):
            v.quantity(value)

    def test_card_number_strips_spaces(self):
        assert v.card_number("1000 2000 3000 4000") == "1000200030004000"

    @pytest.mark.parametrize("value", ["123", "abcdabcdabcdabcd", "10002000300040001"])
    def test_card_number_rejects_bad_values(self, value):
        with pytest.raises(ApiError):
            v.card_number(value)

    def test_card_number_optional(self):
        assert v.card_number(None, required=False) is None

    def test_payment_method_is_case_insensitive(self):
        assert v.payment_method("fare_card") == "FARE_CARD"

    def test_payment_method_rejects_unknown(self):
        with pytest.raises(ApiError, match="payment_method"):
            v.payment_method("BITCOIN")

    def test_code_rejects_sql_like_input(self):
        with pytest.raises(ApiError):
            v.code("SINGLE'; DROP TABLE sales--", "product")

    def test_amount_parses_numbers(self):
        assert v.amount("7.5") == 7.5
        assert v.amount(20) == 20.0

    @pytest.mark.parametrize("value", ["ten", None, True])
    def test_amount_rejects_non_numbers(self, value):
        with pytest.raises(ApiError):
            v.amount(value)

    def test_iso_date_defaults_to_today(self):
        assert v.iso_date(None) == date.today()

    def test_iso_date_rejects_garbage(self):
        with pytest.raises(ApiError):
            v.iso_date("12/22/2026")

    @pytest.mark.parametrize("value,expected", [(None, 20), ("5", 5), ("0", 1), ("500", 100)])
    def test_limit_is_clamped(self, value, expected):
        assert v.limit(value) == expected


def test_plsql_message_strips_error_stack():
    error = SimpleNamespace(message="ORA-20005: Insufficient balance: card has 1.00\nORA-06512: at line 4")
    assert plsql_message(error) == "Insufficient balance: card has 1.00"
