-- Revenue per day and payment method. Refunded sales are counted separately, not as revenue.
CREATE OR REPLACE VIEW v_daily_revenue AS
SELECT TRUNC(s.sold_at)                                              AS sale_date,
       s.payment_method,
       COUNT(CASE WHEN s.status = 'COMPLETED' THEN 1 END)            AS sales_count,
       NVL(SUM(CASE WHEN s.status = 'COMPLETED' THEN s.total_amount END), 0) AS revenue,
       COUNT(CASE WHEN s.status = 'REFUNDED' THEN 1 END)             AS refund_count,
       NVL(SUM(CASE WHEN s.status = 'REFUNDED' THEN s.total_amount END), 0)  AS refunded_amount
FROM sales s
GROUP BY TRUNC(s.sold_at), s.payment_method;

-- Revenue per day and station, for spotting busy or idle machines.
CREATE OR REPLACE VIEW v_station_revenue AS
SELECT TRUNC(s.sold_at)                                              AS sale_date,
       st.station_id,
       st.name                                                       AS station_name,
       st.borough,
       COUNT(CASE WHEN s.status = 'COMPLETED' THEN 1 END)            AS sales_count,
       NVL(SUM(CASE WHEN s.status = 'COMPLETED' THEN s.total_amount END), 0) AS revenue
FROM sales s
JOIN ticket_machines m ON m.machine_id = s.machine_id
JOIN stations st       ON st.station_id = m.station_id
GROUP BY TRUNC(s.sold_at), st.station_id, st.name, st.borough;
