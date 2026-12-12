-- Запрос 2: одна агрегация заказов по месяцам, без окон и DISTINCT в оценках.
EXPLAIN (ANALYZE, BUFFERS)
WITH order_payments AS (
    SELECT order_id, COUNT(*) AS successful_payments, SUM(amount) AS paid_amount
    FROM Payment
    WHERE status = 'Успешен'
    GROUP BY order_id
),
appraisal_arrays AS (
    SELECT object_id,
           ARRAY_AGG(appraisal_amount ORDER BY appraisal_date, appraisal_time, appraisal_id) AS amounts
    FROM Tradein_appraisal
    GROUP BY object_id
),
appraisal_values AS (
    SELECT object_id,
           amounts[1] AS initial_amount,
           amounts[CARDINALITY(amounts)] AS final_amount
    FROM appraisal_arrays
),
-- Одна строка на заказ: несколько объектов не размножают оплаты и заказы.
order_tradein AS (
    SELECT t.order_id,
           COUNT(a.object_id) AS appraised_objects_count,
           SUM(a.initial_amount) AS initial_appraisal_total,
           SUM(a.final_amount) AS final_appraisal_total,
           SUM(a.final_amount - a.initial_amount) AS appraisal_difference
    FROM Tradein_object t
    LEFT JOIN appraisal_values a ON a.object_id = t.object_id
    WHERE t.order_id IS NOT NULL
    GROUP BY t.order_id
),
monthly_orders AS (
    SELECT DATE_TRUNC('month', o.order_date)::DATE AS order_month,
           COUNT(*) AS orders_count,
           COUNT(p.order_id) AS orders_with_payments,
           COALESCE(SUM(p.successful_payments), 0) AS successful_payments_count,
           COALESCE(SUM(p.paid_amount), 0) AS paid_amount,
           ROUND(100.0 * COUNT(p.order_id) / COUNT(*), 2) AS orders_with_payments_percent,
           COUNT(t.order_id) AS tradein_orders_count,
           100.0 * COUNT(t.order_id) / COUNT(*) AS tradein_orders_percent,
           COALESCE(SUM(t.appraised_objects_count), 0)::BIGINT AS appraised_objects_count,
           ROUND(SUM(t.final_appraisal_total) / NULLIF(SUM(t.appraised_objects_count), 0), 2)
               AS avg_final_appraisal,
           SUM(t.initial_appraisal_total) AS initial_appraisal_total,
           SUM(t.final_appraisal_total) AS final_appraisal_total,
           SUM(t.appraisal_difference) AS appraisal_difference
    FROM Orders o
    LEFT JOIN order_payments p ON p.order_id = o.order_id
    LEFT JOIN order_tradein t ON t.order_id = o.order_id
    GROUP BY DATE_TRUNC('month', o.order_date)::DATE
),
monthly_comparison AS (
    SELECT mo.*,
           LAG(order_month) OVER (ORDER BY order_month) AS previous_month,
           LAG(tradein_orders_percent) OVER (ORDER BY order_month) AS previous_tradein_percent
    FROM monthly_orders mo
)
SELECT order_month, orders_count, orders_with_payments,
       successful_payments_count, paid_amount, orders_with_payments_percent,
       tradein_orders_count, ROUND(tradein_orders_percent, 2) AS tradein_orders_percent,
       CASE WHEN previous_month = (order_month - INTERVAL '1 month')::DATE
            THEN ROUND(tradein_orders_percent - previous_tradein_percent, 2)
       END AS tradein_change_pp,
       appraised_objects_count, avg_final_appraisal,
       initial_appraisal_total, final_appraisal_total, appraisal_difference
FROM monthly_comparison
ORDER BY order_month;
