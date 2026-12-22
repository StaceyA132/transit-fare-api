"""End-to-end tests: Flask test client -> python-oracledb -> PL/SQL in a real Oracle database."""
import pytest

pytestmark = pytest.mark.integration

FULL_CARD = "1000200030004000"      # FULL fare, $20.00
REDUCED_CARD = "1000200030004001"   # REDUCED fare, $10.00
BLOCKED_CARD = "1000200030004002"


def buy(client, **overrides):
    body = {"machine_id": "TVM-101", "product_code": "SINGLE_RIDE", "quantity": 1,
            "payment_method": "CASH", **overrides}
    return client.post("/api/sales", json=body)


def card_balance(client, number):
    return client.get(f"/api/cards/{number}").get_json()["balance"]


# ---------- reference data ----------

def test_health(client):
    assert client.get("/api/health").get_json() == {"status": "ok", "database": "up"}


def test_products_are_listed_in_order(client):
    codes = [p["code"] for p in client.get("/api/products").get_json()]
    assert codes[:4] == ["SINGLE_RIDE", "EXPRESS_RIDE", "PASS_7DAY", "PASS_30DAY"]


def test_machines_show_status(client):
    machines = {m["machine_id"]: m["status"] for m in client.get("/api/machines").get_json()}
    assert machines["TVM-101"] == "ACTIVE"
    assert machines["TVM-401"] == "OUT_OF_SERVICE"


def test_index_page_is_served(client):
    response = client.get("/")
    assert response.status_code == 200
    assert b"Transit Fare Console" in response.data


# ---------- fare math (fare_pkg.calc_fare) ----------

@pytest.mark.parametrize("product,rider,qty,total", [
    ("SINGLE_RIDE", "FULL", 1, 3.00),
    ("SINGLE_RIDE", "REDUCED", 2, 3.00),      # 50% off
    ("PASS_7DAY", "STUDENT", 1, 26.25),       # 25% off
    ("EXPRESS_RIDE", "REDUCED", 3, 10.89),    # 3.625 rounds to 3.63 per ticket
    ("PASS_30DAY", "FULL", 10, 1320.00),
])
def test_quote(client, product, rider, qty, total):
    response = client.get(f"/api/quote?product={product}&rider_type={rider}&quantity={qty}")
    assert response.status_code == 200
    assert response.get_json()["total"] == total


@pytest.mark.parametrize("qty", [0, 11])
def test_quote_rejects_quantity_out_of_range(client, qty):
    response = client.get(f"/api/quote?product=SINGLE_RIDE&quantity={qty}")
    assert response.status_code == 400
    assert "Quantity" in response.get_json()["error"]


def test_quote_unknown_product_is_404(client):
    assert client.get("/api/quote?product=GOLD_PASS").status_code == 404


def test_quote_unknown_rider_type_is_400(client):
    response = client.get("/api/quote?product=SINGLE_RIDE&rider_type=VIP")
    assert response.status_code == 400


# ---------- sales (fare_pkg.record_sale) ----------

def test_cash_sale_is_recorded_and_audited(client, sql):
    response = buy(client, quantity=2)
    assert response.status_code == 201
    sale = response.get_json()
    assert sale["total_amount"] == 6.00
    assert sale["status"] == "COMPLETED"
    assert sale["station_name"] == "Central Plaza"

    audit = client.get(f"/api/sales/{sale['sale_id']}/audit").get_json()
    assert [(a["action"], a["new_status"], a["amount"]) for a in audit] == [("SALE", "COMPLETED", 6.00)]


def test_fare_card_sale_uses_card_rider_type_and_deducts_balance(client):
    sale = buy(client, payment_method="FARE_CARD", card_number=REDUCED_CARD,
               rider_type="FULL", quantity=2).get_json()
    assert sale["rider_type"] == "REDUCED"          # the card decides, not the request
    assert sale["total_amount"] == 3.00
    assert card_balance(client, REDUCED_CARD) == 7.00


def test_insufficient_balance_is_rejected_and_nothing_changes(client, sql):
    response = buy(client, product_code="PASS_7DAY", payment_method="FARE_CARD", card_number=FULL_CARD)
    assert response.status_code == 409
    assert "Insufficient balance" in response.get_json()["error"]
    assert card_balance(client, FULL_CARD) == 20.00
    assert sql("SELECT COUNT(*) FROM sales")[0][0] == 0


def test_blocked_card_cannot_pay(client):
    response = buy(client, payment_method="FARE_CARD", card_number=BLOCKED_CARD)
    assert response.status_code == 404
    assert "blocked" in response.get_json()["error"]


def test_fare_card_payment_needs_card_number(client):
    response = buy(client, payment_method="FARE_CARD")
    assert response.status_code == 400


def test_out_of_service_machine_cannot_sell(client):
    response = buy(client, machine_id="TVM-401")
    assert response.status_code == 409
    assert "out of service" in response.get_json()["error"]


def test_card_reload_product_cannot_be_sold_directly(client):
    assert buy(client, product_code="CARD_RELOAD").status_code == 400


def test_bad_json_body_is_400(client):
    response = client.post("/api/sales", data="not json", content_type="application/json")
    assert response.status_code == 400


def test_sales_list_filters_and_limits(client):
    buy(client)
    buy(client, machine_id="TVM-201")
    buy(client, machine_id="TVM-201")
    assert len(client.get("/api/sales?machine_id=TVM-201").get_json()) == 2
    newest_first = client.get("/api/sales?limit=2").get_json()
    assert len(newest_first) == 2
    assert newest_first[0]["sale_id"] > newest_first[1]["sale_id"]


# ---------- refunds (fare_pkg.refund_sale) ----------

def test_refund_marks_sale_and_writes_audit(client):
    sale_id = buy(client).get_json()["sale_id"]
    response = client.post(f"/api/sales/{sale_id}/refund")
    assert response.status_code == 200
    assert response.get_json()["sale"]["status"] == "REFUNDED"
    actions = [a["action"] for a in client.get(f"/api/sales/{sale_id}/audit").get_json()]
    assert actions == ["SALE", "REFUND"]


def test_refund_twice_is_rejected(client):
    sale_id = buy(client).get_json()["sale_id"]
    client.post(f"/api/sales/{sale_id}/refund")
    assert client.post(f"/api/sales/{sale_id}/refund").status_code == 409


def test_refund_unknown_sale_is_404(client):
    assert client.post("/api/sales/999999/refund").status_code == 404


def test_refunding_fare_card_sale_returns_money_to_card(client):
    sale_id = buy(client, payment_method="FARE_CARD", card_number=FULL_CARD, quantity=3).get_json()["sale_id"]
    assert card_balance(client, FULL_CARD) == 11.00
    client.post(f"/api/sales/{sale_id}/refund")
    assert card_balance(client, FULL_CARD) == 20.00


# ---------- fare cards ----------

def test_issue_card_and_look_it_up(client):
    response = client.post("/api/cards", json={"rider_type": "STUDENT"})
    assert response.status_code == 201
    card = response.get_json()
    assert len(card["card_number"]) == 16 and card["card_number"].isdigit()
    assert card["balance"] == 0.0
    assert client.get(f"/api/cards/{card['card_number']}").get_json()["rider_type"] == "STUDENT"


def test_unknown_card_is_404(client):
    assert client.get("/api/cards/9999888877776666").status_code == 404


def test_reload_adds_balance_and_records_sale(client):
    response = client.post(f"/api/cards/{FULL_CARD}/reload",
                           json={"amount": 15, "machine_id": "TVM-201", "payment_method": "DEBIT"})
    assert response.status_code == 201
    assert response.get_json()["new_balance"] == 35.00
    activity = client.get(f"/api/cards/{FULL_CARD}").get_json()["recent_activity"]
    assert activity[0]["product_code"] == "CARD_RELOAD"


@pytest.mark.parametrize("amount", [0, 500])
def test_reload_amount_limits(client, amount):
    response = client.post(f"/api/cards/{FULL_CARD}/reload",
                           json={"amount": amount, "machine_id": "TVM-101", "payment_method": "CASH"})
    assert response.status_code == 400


def test_reload_cannot_be_paid_with_a_fare_card(client):
    response = client.post(f"/api/cards/{FULL_CARD}/reload",
                           json={"amount": 10, "machine_id": "TVM-101", "payment_method": "FARE_CARD"})
    assert response.status_code == 400


def test_spent_reload_cannot_be_refunded(client):
    reload_id = client.post(f"/api/cards/{REDUCED_CARD}/reload",
                            json={"amount": 10, "machine_id": "TVM-101", "payment_method": "CASH"}
                            ).get_json()["sale_id"]
    buy(client, product_code="PASS_7DAY", payment_method="FARE_CARD", card_number=REDUCED_CARD)  # $17.50
    response = client.post(f"/api/sales/{reload_id}/refund")
    assert response.status_code == 409
    assert card_balance(client, REDUCED_CARD) == 2.50


# ---------- reports and triggers ----------

def test_daily_report_counts_refunds_separately(client):
    buy(client, quantity=2)                                   # 6.00 cash
    buy(client, machine_id="TVM-201", payment_method="CREDIT")  # 3.00 credit
    refunded = buy(client).get_json()["sale_id"]              # 3.00 cash, refunded
    client.post(f"/api/sales/{refunded}/refund")

    sale_date = client.get(f"/api/sales/{refunded}").get_json()["sold_at"][:10]
    report = client.get(f"/api/reports/daily?date={sale_date}").get_json()
    assert report["total_revenue"] == 9.00
    assert report["total_sales"] == 2
    assert report["total_refunds"] == 1
    stations = {s["station_name"]: s["revenue"] for s in report["by_station"]}
    assert stations == {"Central Plaza": 6.00, "Riverside Junction": 3.00}


def test_fare_change_is_logged_by_trigger(sql):
    sql("UPDATE fare_products SET base_price = 3.25 WHERE code = 'SINGLE_RIDE'")
    assert sql("SELECT old_price, new_price FROM fare_price_history") == [(3, 3.25)]


def test_total_trigger_overrides_wrong_total(sql):
    sql("""INSERT INTO sales (machine_id, product_id, rider_type, quantity, unit_price, total_amount, payment_method)
           SELECT 'TVM-101', product_id, 'FULL', 4, 3.00, 1.00, 'CASH' FROM fare_products WHERE code = 'SINGLE_RIDE'""")
    assert sql("SELECT total_amount FROM sales")[0][0] == 12


def test_balance_can_never_go_negative(sql):
    import oracledb
    with pytest.raises(oracledb.DatabaseError, match="CK_CARD_BALANCE"):
        sql("UPDATE fare_cards SET balance = -1 WHERE card_number = :num", num=FULL_CARD)
