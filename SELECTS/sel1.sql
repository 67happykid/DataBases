-- Текущие остатки
WITH stock AS (
    SELECT
        c.warehouse_id,
        e.article,
        SUM(e.quantity) AS total_quantity,
        COALESCE(
            SUM(e.quantity) FILTER (
                WHERE e.status = 'На складе'
            ), 0
        ) AS available_quantity,
        COALESCE(
            SUM(e.quantity) FILTER (
                WHERE e.status = 'Зарезервирован'
            ), 0
        ) AS reserved_quantity
    FROM Equipment e
    JOIN Cell c ON c.cell_id = e.cell_id
    WHERE e.status IN ('На складе', 'Зарезервирован')
    GROUP BY c.warehouse_id, e.article
),
-- Резервы
warehouse_reservations AS (
    SELECT DISTINCT
        c.warehouse_id,
        e.article,
        r.reservation_id,
        r.reserve_date + r.reserve_time AS reserved_at,
        r.expires_at
    FROM Equipment e
    JOIN Cell c ON c.cell_id = e.cell_id
    JOIN Reservation r ON r.reservation_id = e.reservation_id
    WHERE e.status = 'Зарезервирован'
),
-- Просрочка и средний установленный срок
reservation_stats AS (
    SELECT
        warehouse_id,
        article,
        COUNT(*) FILTER (
            WHERE expires_at < LOCALTIMESTAMP
        ) AS expired_reservations,
        ROUND(
            AVG(
                EXTRACT(EPOCH FROM (expires_at - reserved_at))
                / 3600
            ), 2
        ) AS avg_reservation_hours
    FROM warehouse_reservations
    GROUP BY warehouse_id, article
),
-- Общая доля резервов для каждого склада
warehouse_totals AS (
    SELECT
        warehouse_id,
        SUM(reserved_quantity)::NUMERIC
            / SUM(total_quantity) AS reserved_share
    FROM stock
    GROUP BY warehouse_id
),
-- Присвоение мест складам по доле резервов
warehouse_rating AS (
    SELECT
        warehouse_id,
        ROUND(
            100 * reserved_share, 2
        ) AS warehouse_reserved_percent,
        DENSE_RANK() OVER (
            ORDER BY reserved_share DESC
        ) AS warehouse_rank
    FROM warehouse_totals
),
-- Завершённые перемещения
movement_rows AS (
    SELECT
        t.document_no,
        t.source_warehouse_id AS warehouse_id,
        e.article,
        e.quantity,
        'outgoing' AS direction
    FROM Transfer t
    JOIN Transfer_item ti ON ti.document_no = t.document_no
    JOIN Equipment e ON e.equipment_id = ti.equipment_id
    WHERE t.status = 'Завершено'

    UNION ALL

    SELECT
        t.document_no,
        t.target_warehouse_id AS warehouse_id,
        e.article,
        e.quantity,
        'incoming' AS direction
    FROM Transfer t
    JOIN Transfer_item ti ON ti.document_no = t.document_no
    JOIN Equipment e ON e.equipment_id = ti.equipment_id
    WHERE t.status = 'Завершено'
),
-- Счёт перемещений и перемещённых единиц техники
movement_stats AS (
    SELECT
        warehouse_id,
        article,
        COUNT(DISTINCT document_no) FILTER (
            WHERE direction = 'incoming'
        ) AS incoming_transfers,
        COUNT(DISTINCT document_no) FILTER (
            WHERE direction = 'outgoing'
        ) AS outgoing_transfers,
        COALESCE(
            SUM(quantity) FILTER (
                WHERE direction = 'incoming'
            ), 0
        ) AS incoming_quantity,
        COALESCE(
            SUM(quantity) FILTER (
                WHERE direction = 'outgoing'
            ), 0
        ) AS outgoing_quantity
    FROM movement_rows
    GROUP BY warehouse_id, article
),
-- Сбор пар Склад - Модель
report_keys AS (
    SELECT warehouse_id, article FROM stock
    UNION
    SELECT warehouse_id, article FROM movement_stats
)
SELECT
    w.warehouse_id,
    w.address,
    m.article,
    m.model_name,

    COALESCE(s.total_quantity, 0) AS total_quantity,
    COALESCE(s.available_quantity, 0) AS available_quantity,
    COALESCE(s.reserved_quantity, 0) AS reserved_quantity,

    ROUND(
        100.0 * s.reserved_quantity
        / NULLIF(s.total_quantity, 0),
        2
    ) AS reserved_percent,

    COALESCE(r.expired_reservations, 0) AS expired_reservations,
    r.avg_reservation_hours,
    wr.warehouse_reserved_percent,
    wr.warehouse_rank,

    COALESCE(ms.incoming_transfers, 0) AS incoming_transfers,
    COALESCE(ms.outgoing_transfers, 0) AS outgoing_transfers,
    COALESCE(ms.incoming_quantity, 0) AS incoming_quantity,
    COALESCE(ms.outgoing_quantity, 0) AS outgoing_quantity

FROM report_keys k
JOIN Warehouse w ON w.warehouse_id = k.warehouse_id
JOIN Model m ON m.article = k.article
LEFT JOIN stock s
    ON s.warehouse_id = k.warehouse_id
   AND s.article = k.article
LEFT JOIN reservation_stats r
    ON r.warehouse_id = k.warehouse_id
   AND r.article = k.article
LEFT JOIN warehouse_rating wr
    ON wr.warehouse_id = k.warehouse_id
LEFT JOIN movement_stats ms
    ON ms.warehouse_id = k.warehouse_id
   AND ms.article = k.article

ORDER BY
    wr.warehouse_rank NULLS LAST,
    w.warehouse_id,
    m.article;


-- Запрос 2. Анализ оплат и эффективности trade-in
-- Суммируем успешные платежи по каждому заказу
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

-- Запрос 2. Рейтинг моделей по продажам в заказах с trade-in
-- Статистика продаж для каждой модели в заказах с trade-in
WITH model_sales AS (
    SELECT
        m.article,
        m.model_name,
        COUNT(DISTINCT o.order_id) AS tradein_orders_count,
        SUM(oi.quantity) AS sold_quantity
    FROM Orders o
    JOIN Order_item oi ON oi.order_id = o.order_id
    JOIN Model m ON m.article = oi.article

    WHERE o.status = 'Выполнен'
      AND EXISTS (
          SELECT 1
          FROM Tradein_object t
          WHERE t.order_id = o.order_id
      )

    GROUP BY m.article, m.model_name
)
SELECT
    article,
    model_name,
    tradein_orders_count,
    sold_quantity,
    DENSE_RANK() OVER (
        ORDER BY sold_quantity DESC
    ) AS model_rank
FROM model_sales
ORDER BY model_rank, article;


-- Запрос 3.1. Эффективность рейсов доставки
-- Получаем количество товаром в каждом заказе
WITH order_quantities AS (
    SELECT
        order_id,
        SUM(quantity) AS goods_quantity
    FROM Order_item
    GROUP BY order_id
),
-- Считаем назначенные задания и заказы для рейсов
trip_tasks AS (
    SELECT
        trip_id,
        COUNT(*) AS tasks_count,
        COUNT(DISTINCT order_id) AS orders_count
    FROM Delivery_task
    WHERE trip_id IS NOT NULL
    GROUP BY trip_id
),
-- Выделяем уникальные пары рейс-заказ
trip_orders AS (
    SELECT DISTINCT trip_id, order_id
    FROM Delivery_task
    WHERE trip_id IS NOT NULL
),
-- Суммируем количество заказов на рейс
trip_goods AS (
    SELECT
        t.trip_id,
        SUM(q.goods_quantity) AS goods_quantity
    FROM trip_orders t
    JOIN order_quantities q ON q.order_id = t.order_id
    GROUP BY t.trip_id
),
-- Через задания связываем попытки с рейсом и считываем успешные и неудачные попытки
trip_attempts AS (
    SELECT
        t.trip_id,
        COUNT(*) AS attempts_count,
        COUNT(*) FILTER (
            WHERE a.result = 'Доставлено'
        ) AS successful_attempts,
        COUNT(*) FILTER (
            WHERE a.result = 'Не доставлено'
        ) AS failed_attempts
    FROM Delivery_task t
    JOIN Delivery_attempt a ON a.task_id = t.task_id
    WHERE t.trip_id IS NOT NULL
    GROUP BY t.trip_id
)
SELECT
    dt.trip_id,
    dt.trip_date,
    dt.vehicle,
    dt.status,

    COALESCE(tt.tasks_count, 0) AS tasks_count,
    COALESCE(tt.orders_count, 0) AS orders_count,
    COALESCE(tg.goods_quantity, 0) AS goods_quantity,

    COALESCE(ta.attempts_count, 0) AS attempts_count,
    COALESCE(ta.successful_attempts, 0) AS successful_attempts,
    COALESCE(ta.failed_attempts, 0) AS failed_attempts,

    ROUND(
        100.0 * ta.successful_attempts
        / NULLIF(ta.attempts_count, 0),
        2
    ) AS successful_attempts_percent,

    CASE
        WHEN dt.actual_start IS NOT NULL THEN
            ROUND(
                GREATEST(
                    EXTRACT(
                        EPOCH FROM (dt.actual_start - dt.planned_start)
                    ) / 60,
                    0
                ),
                2
            )
    END AS departure_delay_minutes

FROM Delivery_trip dt
LEFT JOIN trip_tasks tt ON tt.trip_id = dt.trip_id
LEFT JOIN trip_goods tg ON tg.trip_id = dt.trip_id
LEFT JOIN trip_attempts ta ON ta.trip_id = dt.trip_id

ORDER BY dt.trip_date, dt.trip_id;


-- Запрос 3.2. Месячная статистика и рейтинг автомобилей
-- Считаем количество товаров для заказов
WITH order_quantities AS (
    SELECT order_id, SUM(quantity) AS goods_quantity
    FROM Order_item
    GROUP BY order_id
),
-- Выделяем уникальные заказы для каждого рейса
trip_orders AS (
    SELECT DISTINCT trip_id, order_id
    FROM Delivery_task
    WHERE trip_id IS NOT NULL
),
-- Считаем количество заказов для рейсов
trip_goods AS (
    SELECT
        t.trip_id,
        SUM(q.goods_quantity) AS goods_quantity
    FROM trip_orders t
    JOIN order_quantities q ON q.order_id = t.order_id
    GROUP BY t.trip_id
),
-- Считаем все успешные попытки для каждого рейса
trip_attempts AS (
    SELECT
        t.trip_id,
        COUNT(*) AS attempts_count,
        COUNT(*) FILTER (
            WHERE a.result = 'Доставлено'
        ) AS successful_attempts
    FROM Delivery_task t
    JOIN Delivery_attempt a ON a.task_id = t.task_id
    WHERE t.trip_id IS NOT NULL
    GROUP BY t.trip_id
),
-- Группирует рейсы по автомобилю и месяцу
-- Считаем рейсы, среднее количество товаров, опоздания и успешность попыток
monthly_stats AS (
    SELECT
        dt.vehicle,
        DATE_TRUNC('month', dt.trip_date)::DATE AS trip_month,
        COUNT(*) AS trips_count,

        AVG(COALESCE(tg.goods_quantity, 0))
            AS avg_goods_quantity,

        COUNT(*) FILTER (
            WHERE dt.actual_start > dt.planned_start
        ) AS late_departures,

        COUNT(*) FILTER (
            WHERE dt.actual_start IS NOT NULL
        ) AS departures_with_actual_time,

        ROUND(
            AVG(
                EXTRACT(
                    EPOCH FROM (dt.actual_start - dt.planned_start)
                ) / 60
            ) FILTER (
                WHERE dt.actual_start > dt.planned_start
            ),
            2
        ) AS avg_late_departure_minutes,

        COALESCE(SUM(ta.attempts_count), 0) AS attempts_count,
        COALESCE(SUM(ta.successful_attempts), 0)
            AS successful_attempts,

        100.0 * COALESCE(SUM(ta.successful_attempts), 0)
            / NULLIF(SUM(ta.attempts_count), 0)
            AS successful_attempts_percent

    FROM Delivery_trip dt
    LEFT JOIN trip_goods tg ON tg.trip_id = dt.trip_id
    LEFT JOIN trip_attempts ta ON ta.trip_id = dt.trip_id

    GROUP BY
        dt.vehicle,
        DATE_TRUNC('month', dt.trip_date)::DATE
),
-- Получаем предыдущий месяц и его успешность для того же автомобиля
comparison AS (
    SELECT
        ms.*,
        LAG(trip_month) OVER (
            PARTITION BY vehicle ORDER BY trip_month
        ) AS previous_month,
        LAG(successful_attempts_percent) OVER (
            PARTITION BY vehicle ORDER BY trip_month
        ) AS previous_success_percent
    FROM monthly_stats ms
)
SELECT
    vehicle,
    trip_month,
    trips_count,
    ROUND(avg_goods_quantity, 2) AS avg_goods_quantity,
    late_departures,

    ROUND(
        100.0 * late_departures
        / NULLIF(departures_with_actual_time, 0),
        2
    ) AS late_departures_percent,

    avg_late_departure_minutes,
    attempts_count,
    successful_attempts,

    ROUND(successful_attempts_percent, 2)
        AS successful_attempts_percent,

    CASE
        WHEN previous_month =
             (trip_month - INTERVAL '1 month')::DATE
        THEN ROUND(
            successful_attempts_percent - previous_success_percent,
            2
        )
    END AS success_change_pp,

    DENSE_RANK() OVER (
        PARTITION BY trip_month
        ORDER BY avg_goods_quantity DESC
    ) AS goods_rank,

    DENSE_RANK() OVER (
        PARTITION BY trip_month
        ORDER BY late_departures ASC
    ) AS punctuality_rank

FROM comparison
ORDER BY trip_month, goods_rank, vehicle;

-- Запрос 4.1. Работа мастеров по месяцам
-- Количество заявок и результаты актов
SELECT
    r.executor AS master,
    DATE_TRUNC('month', a.act_date)::DATE AS installation_month,

    COUNT(*) AS acts_count,

    COUNT(*) FILTER (
        WHERE a.result = 'Установлено'
    ) AS successful_acts,

    COUNT(*) FILTER (
        WHERE a.result <> 'Установлено'
    ) AS other_acts,

    COUNT(DISTINCT a.request_id) FILTER (
        WHERE a.result = 'Установлено'
    ) AS completed_requests,

    ROUND(
        100.0 * COUNT(*) FILTER (
            WHERE a.result = 'Установлено'
        ) / COUNT(*),
        2
    ) AS successful_acts_percent

FROM Install_act a
JOIN Install_request r
    ON r.request_id = a.request_id

GROUP BY
    r.executor,
    DATE_TRUNC('month', a.act_date)::DATE

ORDER BY installation_month, master;

-- Исполнитель заявки
WITH act_stats AS (
    SELECT
        r.executor AS master,
        DATE_TRUNC('month', a.act_date)::DATE
            AS installation_month,

        COUNT(*) AS acts_count,

        COUNT(*) FILTER (
            WHERE a.result = 'Установлено'
        ) AS successful_acts,

        COUNT(*) FILTER (
            WHERE a.result <> 'Установлено'
        ) AS other_acts,

        ROUND(
            100.0 * COUNT(*) FILTER (
                WHERE a.result = 'Установлено'
            ) / COUNT(*),
            2
        ) AS successful_acts_percent

    FROM Install_act a
    JOIN Install_request r ON r.request_id = a.request_id

    GROUP BY
        r.executor,
        DATE_TRUNC('month', a.act_date)::DATE
),
-- Находим дату и время первого успешного акта заявки
first_success AS (
    SELECT
        request_id,
        MIN(act_date + act_time) AS completed_at
    FROM Install_act
    WHERE result = 'Установлено'
    GROUP BY request_id
),
-- 	Считаем выполненные заявки и среднее время от подачи заявки до первого успешного акта
completion_stats AS (
    SELECT
        r.executor AS master,
        DATE_TRUNC('month', f.completed_at)::DATE
            AS installation_month,

        COUNT(*) AS completed_requests,

        AVG(
            EXTRACT(
                EPOCH FROM (
                    f.completed_at
                    - (r.request_date + r.request_time)
                )
            ) / 3600
        ) AS avg_completion_hours

    FROM first_success f
    JOIN Install_request r ON r.request_id = f.request_id

    GROUP BY
        r.executor,
        DATE_TRUNC('month', f.completed_at)::DATE
),
-- Объединяем статистику актов и завершённых заявок по мастеру и месяцу
monthly_stats AS (
    SELECT
        a.*,
        COALESCE(c.completed_requests, 0) AS completed_requests,
        c.avg_completion_hours
    FROM act_stats a
    LEFT JOIN completion_stats c
        ON c.master IS NOT DISTINCT FROM a.master
       AND c.installation_month = a.installation_month
),
-- Получаем предыдущий представленный месяц и его среднее время выполнения для того же мастера
comparison AS (
    SELECT
        ms.*,

        LAG(installation_month) OVER (
            PARTITION BY master
            ORDER BY installation_month
        ) AS previous_month,

        LAG(avg_completion_hours) OVER (
            PARTITION BY master
            ORDER BY installation_month
        ) AS previous_avg_hours

    FROM monthly_stats ms
)
SELECT
    master,
    installation_month,
    acts_count,
    successful_acts,
    other_acts,
    completed_requests,
    successful_acts_percent,

    ROUND(avg_completion_hours, 2) AS avg_completion_hours,

    CASE
        WHEN previous_month =
             (installation_month - INTERVAL '1 month')::DATE
        THEN ROUND(
            avg_completion_hours - previous_avg_hours,
            2
        )
    END AS completion_change_hours

FROM comparison
ORDER BY installation_month, master;


-- Запрос 4.2. Рейтинг мастеров и интервалы между завершениями
-- Находим первое успешное завершение каждой заявки
WITH first_success AS (
    SELECT
        request_id,
        MIN(act_date + act_time) AS completed_at
    FROM Install_act
    WHERE result = 'Установлено'
    GROUP BY request_id
),
-- Соединяем завершённые заявки с мастерами и рассчитываем время их выполнения
completed_requests AS (
    SELECT
        r.executor AS master,
        f.request_id,
        f.completed_at,
        EXTRACT(
            EPOCH FROM (
                f.completed_at
                - (r.request_date + r.request_time)
            )
        ) / 3600 AS completion_hours
    FROM first_success f
    JOIN Install_request r ON r.request_id = f.request_id
),
-- Находим предыдущее завершение заявки того же мастера и
-- вычисляем интервал между завершениями
completion_intervals AS (
    SELECT
        *,
        completed_at - LAG(completed_at) OVER (
            PARTITION BY master
            ORDER BY completed_at, request_id
        ) AS completion_interval
    FROM completed_requests
),
-- Считаем выполненные заявки, среднее время выполнения и
-- средний интервал между завершениями
master_stats AS (
    SELECT
        master,
        COUNT(*) AS completed_requests,
        AVG(completion_hours) AS avg_completion_hours,
        AVG(
            EXTRACT(EPOCH FROM completion_interval) / 3600
        ) AS avg_interval_hours
    FROM completion_intervals
    GROUP BY master
)
SELECT
    master,
    completed_requests,
    ROUND(avg_completion_hours, 2) AS avg_completion_hours,
    ROUND(avg_interval_hours, 2) AS avg_interval_hours,

    DENSE_RANK() OVER (
        ORDER BY completed_requests DESC
    ) AS master_rank

FROM master_stats
ORDER BY master_rank, master;


-- Запрос 5.1. Гарантийные обращения и сервис по моделям
-- Суммируем количество проданной техники по моделям
WITH sold_equipment AS (
    SELECT
        article,
        SUM(quantity) AS sold_quantity
    FROM Equipment
    WHERE status = 'Продан'
    GROUP BY article
),
-- Считаем обращения по каждой техники
equipment_claims AS (
    SELECT
        equipment_id,
        COUNT(*) AS claims_count
    FROM Warranty_claim
    GROUP BY equipment_id
),
-- По моделям считаем обращения, количество записей техники с
-- обращениями и повторные обращения
model_claims AS (
    SELECT
        e.article,
        SUM(ec.claims_count) AS claims_count,
        COUNT(*) AS claimed_equipment_count,
        SUM(ec.claims_count - 1) AS repeat_claims_count
    FROM equipment_claims ec
    JOIN Equipment e ON e.equipment_id = ec.equipment_id
    GROUP BY e.article
),
-- Считаем сервисные работы, завершённые работы, известные стоимости,
-- общую и среднюю стоимость,
-- среднюю длительность завершённых работ
model_service AS (
    SELECT
        e.article,
        COUNT(*) AS service_works_count,

        COUNT(*) FILTER (
            WHERE sw.completed_on IS NOT NULL
        ) AS completed_works_count,

        COUNT(sw.cost) AS works_with_known_cost,
        SUM(sw.cost) AS total_service_cost,
        ROUND(AVG(sw.cost), 2) AS avg_service_cost,

        ROUND(
            AVG(sw.completed_on - sw.started_on) FILTER (
                WHERE sw.completed_on IS NOT NULL
            ),
            2
        ) AS avg_service_days

    FROM Service_work sw
    JOIN Warranty_claim wc ON wc.claim_id = sw.claim_id
    JOIN Equipment e ON e.equipment_id = wc.equipment_id
    GROUP BY e.article
)
SELECT
    m.article,
    m.model_name,
    COALESCE(s.sold_quantity, 0) AS sold_quantity,
    COALESCE(c.claims_count, 0) AS claims_count,

    COALESCE(c.claimed_equipment_count, 0)
        AS claimed_equipment_count,

    COALESCE(c.repeat_claims_count, 0) AS repeat_claims_count,
    COALESCE(sw.service_works_count, 0) AS service_works_count,
    COALESCE(sw.completed_works_count, 0) AS completed_works_count,
    COALESCE(sw.works_with_known_cost, 0) AS works_with_known_cost,
    sw.total_service_cost,
    sw.avg_service_cost,
    sw.avg_service_days

FROM Model m
LEFT JOIN sold_equipment s ON s.article = m.article
LEFT JOIN model_claims c ON c.article = m.article
LEFT JOIN model_service sw ON sw.article = m.article

WHERE s.article IS NOT NULL
   OR c.article IS NOT NULL

ORDER BY m.article;


-- Запрос 5.2. Надёжность проданной серийной техники
-- Выбираем проданную технику с серийным номером
WITH sold_serial AS (
    SELECT equipment_id, article
    FROM Equipment
    WHERE status = 'Продан'
      AND serial_number IS NOT NULL
),
-- 	Считаем обращения каждого экземпляра
equipment_claims AS (
    SELECT
        equipment_id,
        COUNT(*) AS claims_count
    FROM Warranty_claim
    GROUP BY equipment_id
),
-- 	Считаем проданные серийные экземпляры,
-- экземпляры с обращениями и их долю
model_reliability AS (
    SELECT
        e.article,
        COUNT(*) AS sold_serial_quantity,
        COUNT(c.equipment_id) AS claimed_serial_quantity,

        100.0 * COUNT(c.equipment_id) / COUNT(*)
            AS claim_percent

    FROM sold_serial e
    LEFT JOIN equipment_claims c
        ON c.equipment_id = e.equipment_id
    GROUP BY e.article
),
-- 	Вычисляем среднюю известную стоимость сервисной работы для этой техники
model_costs AS (
    SELECT
        e.article,
        COUNT(sw.cost) AS works_with_known_cost,
        AVG(sw.cost) AS avg_service_cost
    FROM sold_serial e
    JOIN Warranty_claim c
        ON c.equipment_id = e.equipment_id
    JOIN Service_work sw
        ON sw.claim_id = c.claim_id
    GROUP BY e.article
)
SELECT
    m.article,
    m.model_name,
    r.sold_serial_quantity,
    r.claimed_serial_quantity,
    ROUND(r.claim_percent, 2) AS claim_percent,

    COALESCE(c.works_with_known_cost, 0)
        AS works_with_known_cost,

    ROUND(c.avg_service_cost, 2) AS avg_service_cost,

    DENSE_RANK() OVER (
        ORDER BY r.claim_percent ASC
    ) AS reliability_rank,

    CASE
        WHEN c.avg_service_cost IS NOT NULL THEN
            DENSE_RANK() OVER (
                ORDER BY c.avg_service_cost ASC NULLS LAST
            )
    END AS service_cost_rank

FROM model_reliability r
JOIN Model m ON m.article = r.article
LEFT JOIN model_costs c ON c.article = r.article

ORDER BY reliability_rank, m.article;


-- Запрос 5.3. Повторные завершённые ремонты в течение 30 дней
-- Выбираем завершённые работы и получаем окончание предыдущей
-- завершённой работы того же экземпляра
WITH repair_history AS (
    SELECT
        e.article,
        e.equipment_id,
        sw.work_id,
        sw.started_on,
        sw.completed_on,

        LAG(sw.completed_on) OVER (
            PARTITION BY e.equipment_id
            ORDER BY sw.started_on, sw.work_id
        ) AS previous_completed_on

    FROM Service_work sw
    JOIN Warranty_claim wc
        ON wc.claim_id = sw.claim_id
    JOIN Equipment e
        ON e.equipment_id = wc.equipment_id

    WHERE sw.completed_on IS NOT NULL
),
-- Считает завершённые работы, повторные ремонты в пределах 30 дней и
-- разные экземпляры с такими ремонтами
model_repairs AS (
    SELECT
        article,
        COUNT(*) AS completed_repairs,

        COUNT(*) FILTER (
            WHERE started_on >= previous_completed_on
              AND started_on <= previous_completed_on + 30
        ) AS repeat_repairs_30_days,

        COUNT(DISTINCT equipment_id) FILTER (
            WHERE started_on >= previous_completed_on
              AND started_on <= previous_completed_on + 30
        ) AS equipment_with_repeat_repairs

    FROM repair_history
    GROUP BY article
)
SELECT
    m.article,
    m.model_name,
    r.completed_repairs,
    r.repeat_repairs_30_days,
    r.equipment_with_repeat_repairs,

    ROUND(
        100.0 * r.repeat_repairs_30_days
        / r.completed_repairs,
        2
    ) AS repeat_repairs_percent

FROM model_repairs r
JOIN Model m ON m.article = r.article

ORDER BY
    r.repeat_repairs_30_days DESC,
    m.article;


-- Запрос 5.4. Месячная динамика гарантийных обращений
-- 	Считает обращения и разные экземпляры с обращениями по моделям и месяцам
WITH monthly_claims AS (
    SELECT
        e.article,
        DATE_TRUNC('month', wc.claim_date)::DATE AS claim_month,
        COUNT(*) AS claims_count,
        COUNT(DISTINCT wc.equipment_id) AS claimed_equipment_count
    FROM Warranty_claim wc
    JOIN Equipment e ON e.equipment_id = wc.equipment_id
    GROUP BY
        e.article,
        DATE_TRUNC('month', wc.claim_date)::DATE
),
-- Создаём непрерывный список месяцев от первого до последнего обращения
month_calendar AS (
    SELECT
        GENERATE_SERIES(
            DATE_TRUNC('month', MIN(claim_date)),
            DATE_TRUNC('month', MAX(claim_date)),
            INTERVAL '1 month'
        )::DATE AS claim_month
    FROM Warranty_claim
),
-- 	Выделяем модели, по которым хотя бы раз обращались
claimed_models AS (
    SELECT DISTINCT e.article
    FROM Warranty_claim wc
    JOIN Equipment e ON e.equipment_id = wc.equipment_id
),
-- Создаём все пары модель - месяц и подставляем нули для месяцев без обращений
monthly_series AS (
    SELECT
        m.article,
        c.claim_month,
        COALESCE(mc.claims_count, 0) AS claims_count,
        COALESCE(mc.claimed_equipment_count, 0)
            AS claimed_equipment_count
    FROM claimed_models m
    CROSS JOIN month_calendar c
    LEFT JOIN monthly_claims mc
        ON mc.article = m.article
       AND mc.claim_month = c.claim_month
),
-- Получаем количество обращений предыдущего месяца той же модели
comparison AS (
    SELECT
        *,
        LAG(claims_count) OVER (
            PARTITION BY article
            ORDER BY claim_month
        ) AS previous_claims_count
    FROM monthly_series
)
SELECT
    m.article,
    m.model_name,
    c.claim_month,
    c.claims_count,
    c.claimed_equipment_count,
    c.previous_claims_count,

    c.claims_count - c.previous_claims_count
        AS claims_change,

    ROUND(
        100.0 * (c.claims_count - c.previous_claims_count)
        / NULLIF(c.previous_claims_count, 0),
        2
    ) AS claims_change_percent

FROM comparison c
JOIN Model m ON m.article = c.article

ORDER BY m.article, c.claim_month;