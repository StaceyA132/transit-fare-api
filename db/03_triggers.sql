-- Keeps total_amount consistent with unit_price * quantity no matter who inserts the row.
CREATE OR REPLACE TRIGGER trg_sales_before_insert
BEFORE INSERT ON sales
FOR EACH ROW
BEGIN
    :NEW.total_amount := ROUND(:NEW.unit_price * :NEW.quantity, 2);
    :NEW.status := NVL(:NEW.status, 'COMPLETED');
END;
/

-- Writes an audit row for every new sale and every status change (such as a refund).
CREATE OR REPLACE TRIGGER trg_sales_audit
AFTER INSERT OR UPDATE OF status ON sales
FOR EACH ROW
BEGIN
    IF INSERTING THEN
        INSERT INTO sale_audit (sale_id, action, old_status, new_status, amount)
        VALUES (:NEW.sale_id, 'SALE', NULL, :NEW.status, :NEW.total_amount);
    ELSIF :OLD.status <> :NEW.status THEN
        INSERT INTO sale_audit (sale_id, action, old_status, new_status, amount)
        VALUES (:NEW.sale_id,
                CASE WHEN :NEW.status = 'REFUNDED' THEN 'REFUND' ELSE 'STATUS_CHANGE' END,
                :OLD.status, :NEW.status, :NEW.total_amount);
    END IF;
END;
/

-- Records every fare change so past sales can be explained later.
CREATE OR REPLACE TRIGGER trg_fare_price_history
AFTER UPDATE OF base_price ON fare_products
FOR EACH ROW
WHEN (NVL(OLD.base_price, -1) <> NVL(NEW.base_price, -1))
BEGIN
    INSERT INTO fare_price_history (product_id, old_price, new_price)
    VALUES (:NEW.product_id, :OLD.base_price, :NEW.base_price);
END;
/
