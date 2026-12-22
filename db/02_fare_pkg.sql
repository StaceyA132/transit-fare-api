-- fare_pkg: all fare math and every write to sales and fare_cards goes through here,
-- so the rules live in one place in the database instead of being copied into the API.
--
-- Application errors (raised with RAISE_APPLICATION_ERROR):
--   -20001 product not found or inactive     -20006 invalid amount
--   -20002 invalid quantity                  -20007 sale not found
--   -20003 machine not found or out of order -20008 sale already refunded
--   -20004 card not found or blocked         -20009 unknown rider type
--   -20005 insufficient card balance         -20010 invalid payment method for this action

CREATE OR REPLACE PACKAGE fare_pkg AS
    c_max_quantity   CONSTANT PLS_INTEGER := 10;
    c_min_reload     CONSTANT NUMBER := 1;
    c_max_reload     CONSTANT NUMBER := 200;

    FUNCTION unit_price(p_product_code IN VARCHAR2, p_rider_type IN VARCHAR2) RETURN NUMBER;

    FUNCTION calc_fare(
        p_product_code IN VARCHAR2,
        p_rider_type   IN VARCHAR2,
        p_quantity     IN NUMBER
    ) RETURN NUMBER;

    PROCEDURE record_sale(
        p_machine_id     IN  VARCHAR2,
        p_product_code   IN  VARCHAR2,
        p_rider_type     IN  VARCHAR2,
        p_quantity       IN  NUMBER,
        p_payment_method IN  VARCHAR2,
        p_card_number    IN  VARCHAR2 DEFAULT NULL,
        o_sale_id        OUT NUMBER,
        o_total          OUT NUMBER
    );

    PROCEDURE issue_card(
        p_rider_type  IN  VARCHAR2,
        o_card_number OUT VARCHAR2
    );

    PROCEDURE reload_card(
        p_card_number    IN  VARCHAR2,
        p_amount         IN  NUMBER,
        p_machine_id     IN  VARCHAR2,
        p_payment_method IN  VARCHAR2,
        o_sale_id        OUT NUMBER,
        o_new_balance    OUT NUMBER
    );

    PROCEDURE refund_sale(
        p_sale_id       IN  NUMBER,
        o_refund_amount OUT NUMBER
    );
END fare_pkg;
/

CREATE OR REPLACE PACKAGE BODY fare_pkg AS

    PROCEDURE check_rider_type(p_rider_type IN VARCHAR2) IS
        l_count PLS_INTEGER;
    BEGIN
        SELECT COUNT(*) INTO l_count FROM rider_types WHERE code = p_rider_type;
        IF l_count = 0 THEN
            RAISE_APPLICATION_ERROR(-20009, 'Unknown rider type: ' || p_rider_type);
        END IF;
    END check_rider_type;

    PROCEDURE check_machine(p_machine_id IN VARCHAR2) IS
        l_status ticket_machines.status%TYPE;
    BEGIN
        SELECT status INTO l_status FROM ticket_machines WHERE machine_id = p_machine_id;
        IF l_status <> 'ACTIVE' THEN
            RAISE_APPLICATION_ERROR(-20003, 'Machine ' || p_machine_id || ' is out of service');
        END IF;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20003, 'Machine not found: ' || p_machine_id);
    END check_machine;

    FUNCTION get_product(p_product_code IN VARCHAR2) RETURN fare_products%ROWTYPE IS
        l_product fare_products%ROWTYPE;
    BEGIN
        SELECT * INTO l_product FROM fare_products WHERE code = p_product_code AND active = 'Y';
        RETURN l_product;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20001, 'Product not found or inactive: ' || p_product_code);
    END get_product;

    -- Locks the card row so two machines cannot spend the same balance at once.
    FUNCTION lock_card(p_card_number IN VARCHAR2) RETURN fare_cards%ROWTYPE IS
        l_card fare_cards%ROWTYPE;
    BEGIN
        SELECT * INTO l_card FROM fare_cards WHERE card_number = p_card_number FOR UPDATE;
        IF l_card.status <> 'ACTIVE' THEN
            RAISE_APPLICATION_ERROR(-20004, 'Card is blocked: ' || p_card_number);
        END IF;
        RETURN l_card;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20004, 'Card not found: ' || p_card_number);
    END lock_card;

    FUNCTION unit_price(p_product_code IN VARCHAR2, p_rider_type IN VARCHAR2) RETURN NUMBER IS
        l_product  fare_products%ROWTYPE;
        l_discount rider_types.discount_pct%TYPE;
    BEGIN
        l_product := get_product(p_product_code);
        IF l_product.product_type = 'CARD_RELOAD' THEN
            RAISE_APPLICATION_ERROR(-20010, 'Card reloads have no fixed price; use reload_card');
        END IF;
        BEGIN
            SELECT discount_pct INTO l_discount FROM rider_types WHERE code = p_rider_type;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20009, 'Unknown rider type: ' || p_rider_type);
        END;
        RETURN ROUND(l_product.base_price * (100 - l_discount) / 100, 2);
    END unit_price;

    FUNCTION calc_fare(
        p_product_code IN VARCHAR2,
        p_rider_type   IN VARCHAR2,
        p_quantity     IN NUMBER
    ) RETURN NUMBER IS
    BEGIN
        IF p_quantity IS NULL OR p_quantity <> TRUNC(p_quantity)
           OR p_quantity < 1 OR p_quantity > c_max_quantity THEN
            RAISE_APPLICATION_ERROR(-20002, 'Quantity must be a whole number from 1 to ' || c_max_quantity);
        END IF;
        RETURN unit_price(p_product_code, p_rider_type) * p_quantity;
    END calc_fare;

    PROCEDURE record_sale(
        p_machine_id     IN  VARCHAR2,
        p_product_code   IN  VARCHAR2,
        p_rider_type     IN  VARCHAR2,
        p_quantity       IN  NUMBER,
        p_payment_method IN  VARCHAR2,
        p_card_number    IN  VARCHAR2 DEFAULT NULL,
        o_sale_id        OUT NUMBER,
        o_total          OUT NUMBER
    ) IS
        l_product    fare_products%ROWTYPE;
        l_card       fare_cards%ROWTYPE;
        l_rider_type rider_types.code%TYPE := p_rider_type;
        l_unit       NUMBER;
    BEGIN
        check_machine(p_machine_id);
        l_product := get_product(p_product_code);

        IF p_payment_method NOT IN ('CASH', 'CREDIT', 'DEBIT', 'FARE_CARD') OR p_payment_method IS NULL THEN
            RAISE_APPLICATION_ERROR(-20010, 'Unknown payment method: ' || p_payment_method);
        END IF;

        -- A fare card carries its own rider type (for example a reduced-fare card).
        IF p_payment_method = 'FARE_CARD' THEN
            IF p_card_number IS NULL THEN
                RAISE_APPLICATION_ERROR(-20004, 'A card number is required to pay with a fare card');
            END IF;
            l_card := lock_card(p_card_number);
            l_rider_type := l_card.rider_type;
        END IF;

        check_rider_type(l_rider_type);
        o_total := calc_fare(p_product_code, l_rider_type, p_quantity);
        l_unit  := unit_price(p_product_code, l_rider_type);

        IF p_payment_method = 'FARE_CARD' THEN
            IF l_card.balance < o_total THEN
                RAISE_APPLICATION_ERROR(-20005,
                    'Insufficient balance: card has ' || TO_CHAR(l_card.balance, 'FM9990.00')
                    || ', fare is ' || TO_CHAR(o_total, 'FM9990.00'));
            END IF;
            UPDATE fare_cards SET balance = balance - o_total WHERE card_id = l_card.card_id;
        END IF;

        INSERT INTO sales (machine_id, product_id, rider_type, quantity, unit_price,
                           total_amount, payment_method, card_id)
        VALUES (p_machine_id, l_product.product_id, l_rider_type, p_quantity, l_unit,
                o_total, p_payment_method, l_card.card_id)
        RETURNING sale_id INTO o_sale_id;
    END record_sale;

    PROCEDURE issue_card(
        p_rider_type  IN  VARCHAR2,
        o_card_number OUT VARCHAR2
    ) IS
    BEGIN
        check_rider_type(p_rider_type);
        -- Retry on the rare chance a random 16-digit number is already taken.
        FOR attempt IN 1 .. 5 LOOP
            o_card_number := TO_CHAR(TRUNC(DBMS_RANDOM.VALUE(1000000000000000, 9999999999999999)));
            BEGIN
                INSERT INTO fare_cards (card_number, rider_type) VALUES (o_card_number, p_rider_type);
                RETURN;
            EXCEPTION
                WHEN DUP_VAL_ON_INDEX THEN
                    NULL;
            END;
        END LOOP;
        RAISE_APPLICATION_ERROR(-20004, 'Could not generate a unique card number');
    END issue_card;

    PROCEDURE reload_card(
        p_card_number    IN  VARCHAR2,
        p_amount         IN  NUMBER,
        p_machine_id     IN  VARCHAR2,
        p_payment_method IN  VARCHAR2,
        o_sale_id        OUT NUMBER,
        o_new_balance    OUT NUMBER
    ) IS
        l_card    fare_cards%ROWTYPE;
        l_product fare_products%ROWTYPE;
    BEGIN
        IF p_amount IS NULL OR p_amount < c_min_reload OR p_amount > c_max_reload
           OR p_amount <> ROUND(p_amount, 2) THEN
            RAISE_APPLICATION_ERROR(-20006,
                'Reload amount must be between ' || c_min_reload || ' and ' || c_max_reload);
        END IF;
        IF p_payment_method NOT IN ('CASH', 'CREDIT', 'DEBIT') OR p_payment_method IS NULL THEN
            RAISE_APPLICATION_ERROR(-20010, 'Reloads must be paid with CASH, CREDIT or DEBIT');
        END IF;

        check_machine(p_machine_id);
        l_card := lock_card(p_card_number);
        SELECT * INTO l_product FROM fare_products WHERE product_type = 'CARD_RELOAD' AND active = 'Y'
        FETCH FIRST 1 ROW ONLY;

        UPDATE fare_cards SET balance = balance + p_amount
        WHERE card_id = l_card.card_id
        RETURNING balance INTO o_new_balance;

        INSERT INTO sales (machine_id, product_id, rider_type, quantity, unit_price,
                           total_amount, payment_method, card_id)
        VALUES (p_machine_id, l_product.product_id, l_card.rider_type, 1, p_amount,
                p_amount, p_payment_method, l_card.card_id)
        RETURNING sale_id INTO o_sale_id;
    END reload_card;

    PROCEDURE refund_sale(
        p_sale_id       IN  NUMBER,
        o_refund_amount OUT NUMBER
    ) IS
        l_sale         sales%ROWTYPE;
        l_product_type fare_products.product_type%TYPE;
        l_balance      fare_cards.balance%TYPE;
    BEGIN
        BEGIN
            SELECT * INTO l_sale FROM sales WHERE sale_id = p_sale_id FOR UPDATE;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20007, 'Sale not found: ' || p_sale_id);
        END;
        IF l_sale.status = 'REFUNDED' THEN
            RAISE_APPLICATION_ERROR(-20008, 'Sale ' || p_sale_id || ' was already refunded');
        END IF;

        SELECT product_type INTO l_product_type FROM fare_products WHERE product_id = l_sale.product_id;

        IF l_product_type = 'CARD_RELOAD' THEN
            -- Take the reloaded money back off the card, but only if it has not been spent.
            SELECT balance INTO l_balance FROM fare_cards WHERE card_id = l_sale.card_id FOR UPDATE;
            IF l_balance < l_sale.total_amount THEN
                RAISE_APPLICATION_ERROR(-20005, 'Card balance is lower than the reload; it was already spent');
            END IF;
            UPDATE fare_cards SET balance = balance - l_sale.total_amount WHERE card_id = l_sale.card_id;
        ELSIF l_sale.payment_method = 'FARE_CARD' THEN
            UPDATE fare_cards SET balance = balance + l_sale.total_amount WHERE card_id = l_sale.card_id;
        END IF;

        UPDATE sales SET status = 'REFUNDED' WHERE sale_id = p_sale_id;
        o_refund_amount := l_sale.total_amount;
    END refund_sale;

END fare_pkg;
/
