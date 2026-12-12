-- Запрос 2. Анализ оплат и эффективности trade-in
-- Суммируем успешные платежи по каждому заказу
EXPLAIN (ANALYZE, BUFFERS)
WITH order_payments AS (
    SELECT
        order_id,
        COUNT(*) AS successful_payments,
        SUM(amount) AS paid_amount
    FROM Payment
    WHERE status = 'Успешен'
    GROUP BY order_id
),
-- Первая и последняя оценка каждого принятого устройства
appraisal_values AS (
    SELECT DISTINCT
        object_id,

        FIRST_VALUE(appraisal_amount) OVER (
            PARTITION BY object_id
            ORDER BY appraisal_date, appraisal_time, appraisal_id
            ROWS BETWEEN UNBOUNDED PRECEDING
                     AND UNBOUNDED FOLLOWING
        ) AS initial_amount,

        LAST_VALUE(appraisal_amount) OVER (
            PARTITION BY object_id
            ORDER BY appraisal_date, appraisal_time, appraisal_id
            ROWS BETWEEN UNBOUNDED PRECEDING
                     AND UNBOUNDED FOLLOWING
        ) AS final_amount

    FROM Tradein_appraisal
),
-- Находим заказы с trade-in
tradein_orders AS (
    SELECT DISTINCT order_id
    FROM Tradein_object
    WHERE order_id IS NOT NULL
),
-- Расчёт показателей оценок по месецам
monthly_appraisals AS (
    SELECT
        DATE_TRUNC('month', o.order_date)::DATE AS order_month,
        COUNT(a.object_id) AS appraised_objects_count,
        ROUND(AVG(a.final_amount), 2) AS avg_final_appraisal,
        SUM(a.initial_amount) AS initial_appraisal_total,
        SUM(a.final_amount) AS final_appraisal_total,
        SUM(a.final_amount - a.initial_amount)
            AS appraisal_difference
    FROM Orders o
    JOIN Tradein_object t ON t.order_id = o.order_id
    LEFT JOIN appraisal_values a ON a.object_id = t.object_id
    GROUP BY DATE_TRUNC('month', o.order_date)::DATE
),
-- Счёт заказов, оплаты и долю trade-in по месяцам
monthly_orders AS (
    SELECT
        DATE_TRUNC('month', o.order_date)::DATE AS order_month,
        COUNT(*) AS orders_count,
        COUNT(p.order_id) AS orders_with_payments,

        COALESCE(SUM(p.successful_payments), 0)
            AS successful_payments_count,

        COALESCE(SUM(p.paid_amount), 0) AS paid_amount,

        ROUND(
            100.0 * COUNT(p.order_id) / COUNT(*), 2
        ) AS orders_with_payments_percent,

        COUNT(t.order_id) AS tradein_orders_count,

        100.0 * COUNT(t.order_id) / COUNT(*)
            AS tradein_orders_percent

    FROM Orders o
    LEFT JOIN order_payments p ON p.order_id = o.order_id
    LEFT JOIN tradein_orders t ON t.order_id = o.order_id
    GROUP BY DATE_TRUNC('month', o.order_date)::DATE
),
-- Получаем показатели предыдущего месяца
monthly_comparison AS (
    SELECT
        mo.*,
        LAG(order_month) OVER (
            ORDER BY order_month
        ) AS previous_month,
        LAG(tradein_orders_percent) OVER (
            ORDER BY order_month
        ) AS previous_tradein_percent
    FROM monthly_orders mo
)
SELECT
    mc.order_month,
    mc.orders_count,
    mc.orders_with_payments,
    mc.successful_payments_count,
    mc.paid_amount,
    mc.orders_with_payments_percent,
    mc.tradein_orders_count,

    ROUND(mc.tradein_orders_percent, 2)
        AS tradein_orders_percent,

    CASE
        WHEN mc.previous_month =
             (mc.order_month - INTERVAL '1 month')::DATE
        THEN ROUND(
            mc.tradein_orders_percent
            - mc.previous_tradein_percent,
            2
        )
    END AS tradein_change_pp,

    COALESCE(a.appraised_objects_count, 0)
        AS appraised_objects_count,

    a.avg_final_appraisal,
    a.initial_appraisal_total,
    a.final_appraisal_total,
    a.appraisal_difference

FROM monthly_comparison mc
LEFT JOIN monthly_appraisals a
    ON a.order_month = mc.order_month

ORDER BY mc.order_month;
