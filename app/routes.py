"""REST endpoints. Reads use plain SQL; every write calls a fare_pkg procedure."""
from __future__ import annotations

from decimal import Decimal

import oracledb
from flask import Blueprint, current_app, jsonify, request

from . import validation as v
from .db import get_cursor, rows_as_dicts
from .errors import ApiError

api = Blueprint("api", __name__, url_prefix="/api")

SALE_COLUMNS = """
    s.sale_id, s.machine_id, st.name AS station_name, p.code AS product_code,
    p.name AS product_name, s.rider_type, s.quantity, s.unit_price, s.total_amount,
    s.payment_method, c.card_number, s.status, s.sold_at
"""
SALE_JOINS = """
    FROM sales s
    JOIN fare_products p   ON p.product_id = s.product_id
    JOIN ticket_machines m ON m.machine_id = s.machine_id
    JOIN stations st       ON st.station_id = m.station_id
    LEFT JOIN fare_cards c ON c.card_id = s.card_id
"""


def _money(value) -> float | None:
    return None if value is None else float(Decimal(str(value)).quantize(Decimal("0.01")))


def _clean(row: dict) -> dict:
    """Make Oracle values JSON friendly: money as 2-decimal floats, timestamps as ISO text.

    The database container runs in UTC, so timestamps get a 'Z' suffix and the browser
    shows them in the rider's own time zone.
    """
    for key, value in row.items():
        if hasattr(value, "isoformat"):
            row[key] = value.isoformat() + ("Z" if getattr(value, "hour", None) is not None else "")
        elif key in {"unit_price", "total_amount", "balance", "base_price", "revenue",
                     "refunded_amount", "amount", "old_price", "new_price"}:
            row[key] = _money(value)
    return row


def _fetch_sale(cursor: oracledb.Cursor, sale_id: int) -> dict:
    cursor.execute(f"SELECT {SALE_COLUMNS} {SALE_JOINS} WHERE s.sale_id = :id", id=sale_id)
    rows = rows_as_dicts(cursor)
    if not rows:
        raise ApiError(f"Sale not found: {sale_id}", 404)
    return _clean(rows[0])


@api.get("/health")
def health():
    with get_cursor() as cur:
        cur.execute("SELECT 1 FROM dual")
        cur.fetchone()
    return jsonify(status="ok", database="up")


@api.get("/products")
def list_products():
    with get_cursor() as cur:
        cur.execute(
            """SELECT code, name, product_type, base_price, valid_days
               FROM fare_products WHERE active = 'Y' ORDER BY product_id"""
        )
        return jsonify([_clean(r) for r in rows_as_dicts(cur)])


@api.get("/rider-types")
def list_rider_types():
    with get_cursor() as cur:
        cur.execute("SELECT code, label, discount_pct FROM rider_types ORDER BY discount_pct, code")
        rows = rows_as_dicts(cur)
    for row in rows:
        row["discount_pct"] = float(row["discount_pct"])
    return jsonify(rows)


@api.get("/machines")
def list_machines():
    with get_cursor() as cur:
        cur.execute(
            """SELECT m.machine_id, m.status, st.name AS station_name, st.borough
               FROM ticket_machines m JOIN stations st ON st.station_id = m.station_id
               ORDER BY m.machine_id"""
        )
        return jsonify(rows_as_dicts(cur))


@api.get("/quote")
def quote():
    product = v.code(request.args.get("product"), "product")
    rider_type = v.code(request.args.get("rider_type") or "FULL", "rider_type")
    qty = v.quantity(request.args.get("quantity", "1"))
    with get_cursor() as cur:
        unit = cur.callfunc("fare_pkg.unit_price", oracledb.DB_TYPE_NUMBER, [product, rider_type])
        total = cur.callfunc("fare_pkg.calc_fare", oracledb.DB_TYPE_NUMBER, [product, rider_type, qty])
    return jsonify(product=product, rider_type=rider_type, quantity=qty,
                   unit_price=_money(unit), total=_money(total))


@api.post("/sales")
def create_sale():
    body = v.require_json(request.get_json(silent=True))
    machine = v.code(body.get("machine_id"), "machine_id")
    product = v.code(body.get("product_code"), "product_code")
    method = v.payment_method(body.get("payment_method"))
    card = v.card_number(body.get("card_number"), required=method == "FARE_CARD")
    rider_type = v.code(body.get("rider_type") or "FULL", "rider_type")
    qty = v.quantity(body.get("quantity", 1))

    with get_cursor(commit=True) as cur:
        sale_id = cur.var(oracledb.DB_TYPE_NUMBER)
        total = cur.var(oracledb.DB_TYPE_NUMBER)
        cur.callproc("fare_pkg.record_sale",
                     [machine, product, rider_type, qty, method, card, sale_id, total])
        sale = _fetch_sale(cur, int(sale_id.getvalue()))
    current_app.logger.info("sale %s recorded at %s", sale["sale_id"], machine)
    return jsonify(sale), 201


@api.get("/sales")
def list_sales():
    max_rows = v.limit(request.args.get("limit"))
    machine = v.code(request.args.get("machine_id"), "machine_id", required=False)
    where, binds = "", {"max_rows": max_rows}
    if machine:
        where, binds["machine"] = "WHERE s.machine_id = :machine", machine
    with get_cursor() as cur:
        cur.execute(
            f"SELECT {SALE_COLUMNS} {SALE_JOINS} {where} "
            "ORDER BY s.sale_id DESC FETCH FIRST :max_rows ROWS ONLY",
            binds,
        )
        return jsonify([_clean(r) for r in rows_as_dicts(cur)])


@api.get("/sales/<int:sale_id>")
def get_sale(sale_id: int):
    with get_cursor() as cur:
        return jsonify(_fetch_sale(cur, sale_id))


@api.post("/sales/<int:sale_id>/refund")
def refund_sale(sale_id: int):
    with get_cursor(commit=True) as cur:
        refund = cur.var(oracledb.DB_TYPE_NUMBER)
        cur.callproc("fare_pkg.refund_sale", [sale_id, refund])
        sale = _fetch_sale(cur, sale_id)
    return jsonify(refunded_amount=_money(refund.getvalue()), sale=sale)


@api.get("/sales/<int:sale_id>/audit")
def sale_audit(sale_id: int):
    with get_cursor() as cur:
        cur.execute(
            """SELECT audit_id, action, old_status, new_status, amount, changed_by, changed_at
               FROM sale_audit WHERE sale_id = :id ORDER BY audit_id""",
            id=sale_id,
        )
        rows = [_clean(r) for r in rows_as_dicts(cur)]
    if not rows:
        raise ApiError(f"No audit history for sale {sale_id}", 404)
    return jsonify(rows)


@api.post("/cards")
def issue_card():
    body = v.require_json(request.get_json(silent=True) or {})
    rider_type = v.code(body.get("rider_type") or "FULL", "rider_type")
    with get_cursor(commit=True) as cur:
        number = cur.var(str)
        cur.callproc("fare_pkg.issue_card", [rider_type, number])
        card = _fetch_card(cur, number.getvalue())
    return jsonify(card), 201


def _fetch_card(cur: oracledb.Cursor, number: str) -> dict:
    cur.execute(
        """SELECT c.card_number, c.rider_type, r.label AS rider_label, c.balance, c.status, c.issued_at
           FROM fare_cards c JOIN rider_types r ON r.code = c.rider_type
           WHERE c.card_number = :num""",
        num=number,
    )
    rows = rows_as_dicts(cur)
    if not rows:
        raise ApiError(f"Card not found: {number}", 404)
    return _clean(rows[0])


@api.get("/cards/<card_number>")
def get_card(card_number: str):
    number = v.card_number(card_number)
    with get_cursor() as cur:
        card = _fetch_card(cur, number)
        cur.execute(
            f"""SELECT {SALE_COLUMNS} {SALE_JOINS} WHERE c.card_number = :num
                ORDER BY s.sale_id DESC FETCH FIRST 10 ROWS ONLY""",
            num=number,
        )
        card["recent_activity"] = [_clean(r) for r in rows_as_dicts(cur)]
    return jsonify(card)


@api.post("/cards/<card_number>/reload")
def reload_card(card_number: str):
    number = v.card_number(card_number)
    body = v.require_json(request.get_json(silent=True))
    reload_amount = v.amount(body.get("amount"))
    machine = v.code(body.get("machine_id"), "machine_id")
    method = v.payment_method(body.get("payment_method"))
    with get_cursor(commit=True) as cur:
        sale_id = cur.var(oracledb.DB_TYPE_NUMBER)
        balance = cur.var(oracledb.DB_TYPE_NUMBER)
        cur.callproc("fare_pkg.reload_card", [number, reload_amount, machine, method, sale_id, balance])
    return jsonify(card_number=number, sale_id=int(sale_id.getvalue()),
                   amount=reload_amount, new_balance=_money(balance.getvalue())), 201


@api.get("/reports/daily")
def daily_report():
    day = v.iso_date(request.args.get("date"))
    with get_cursor() as cur:
        cur.execute(
            """SELECT payment_method, sales_count, revenue, refund_count, refunded_amount
               FROM v_daily_revenue WHERE sale_date = :day ORDER BY payment_method""",
            day=day,
        )
        by_payment = [_clean(r) for r in rows_as_dicts(cur)]
        cur.execute(
            """SELECT station_name, borough, sales_count, revenue
               FROM v_station_revenue WHERE sale_date = :day ORDER BY revenue DESC""",
            day=day,
        )
        by_station = [_clean(r) for r in rows_as_dicts(cur)]
    return jsonify(
        date=day.isoformat(),
        total_revenue=_money(sum(r["revenue"] for r in by_payment)),
        total_sales=sum(r["sales_count"] for r in by_payment),
        total_refunds=sum(r["refund_count"] for r in by_payment),
        by_payment_method=by_payment,
        by_station=by_station,
    )
