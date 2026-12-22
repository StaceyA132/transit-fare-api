-- Sample data. Prices and station names are made up for the demo.
INSERT INTO rider_types (code, label, discount_pct) VALUES ('FULL', 'Full fare', 0);
INSERT INTO rider_types (code, label, discount_pct) VALUES ('REDUCED', 'Reduced fare (seniors, riders with disabilities)', 50);
INSERT INTO rider_types (code, label, discount_pct) VALUES ('STUDENT', 'Student', 25);

INSERT INTO fare_products (code, name, product_type, base_price, valid_days) VALUES ('SINGLE_RIDE', 'Single ride', 'SINGLE', 3.00, NULL);
INSERT INTO fare_products (code, name, product_type, base_price, valid_days) VALUES ('EXPRESS_RIDE', 'Express bus ride', 'SINGLE', 7.25, NULL);
INSERT INTO fare_products (code, name, product_type, base_price, valid_days) VALUES ('PASS_7DAY', '7-day unlimited pass', 'PASS', 35.00, 7);
INSERT INTO fare_products (code, name, product_type, base_price, valid_days) VALUES ('PASS_30DAY', '30-day unlimited pass', 'PASS', 132.00, 30);
INSERT INTO fare_products (code, name, product_type, base_price, valid_days) VALUES ('CARD_RELOAD', 'Fare card reload', 'CARD_RELOAD', NULL, NULL);

INSERT INTO stations (name, borough) VALUES ('Central Plaza', 'Manhattan');
INSERT INTO stations (name, borough) VALUES ('Riverside Junction', 'Bronx');
INSERT INTO stations (name, borough) VALUES ('Harbor Point', 'Brooklyn');
INSERT INTO stations (name, borough) VALUES ('Airport Link', 'Queens');

INSERT INTO ticket_machines (machine_id, station_id, status) VALUES ('TVM-101', 1, 'ACTIVE');
INSERT INTO ticket_machines (machine_id, station_id, status) VALUES ('TVM-102', 1, 'ACTIVE');
INSERT INTO ticket_machines (machine_id, station_id, status) VALUES ('TVM-201', 2, 'ACTIVE');
INSERT INTO ticket_machines (machine_id, station_id, status) VALUES ('TVM-301', 3, 'ACTIVE');
INSERT INTO ticket_machines (machine_id, station_id, status) VALUES ('TVM-401', 4, 'OUT_OF_SERVICE');

INSERT INTO fare_cards (card_number, rider_type, balance) VALUES ('1000200030004000', 'FULL', 20.00);
INSERT INTO fare_cards (card_number, rider_type, balance) VALUES ('1000200030004001', 'REDUCED', 10.00);
INSERT INTO fare_cards (card_number, rider_type, balance, status) VALUES ('1000200030004002', 'FULL', 5.00, 'BLOCKED');

COMMIT;
