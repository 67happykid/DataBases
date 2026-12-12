-- Текущие остатки
EXPLAIN (ANALYZE, BUFFERS)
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
-- Один общий материализованный результат вместо повторения трёх JOIN.
completed_movements AS MATERIALIZED (
    SELECT
        t.document_no,
        t.source_warehouse_id,
        t.target_warehouse_id,
        e.article,
        SUM(e.quantity) AS quantity
    FROM Transfer t
    JOIN Transfer_item ti ON ti.document_no = t.document_no
    JOIN Equipment e ON e.equipment_id = ti.equipment_id
    WHERE t.status = 'Завершено'
    GROUP BY t.document_no, t.source_warehouse_id, t.target_warehouse_id, e.article
),
movement_rows AS (
    SELECT document_no, source_warehouse_id AS warehouse_id,
           article, quantity, 'outgoing' AS direction
    FROM completed_movements
    UNION ALL
    SELECT document_no, target_warehouse_id AS warehouse_id,
           article, quantity, 'incoming' AS direction
    FROM completed_movements
),
-- Счёт перемещений и перемещённых единиц техники
movement_stats AS (
    SELECT
        warehouse_id,
        article,
        COUNT(*) FILTER (
            WHERE direction = 'incoming'
        ) AS incoming_transfers,
        COUNT(*) FILTER (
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

FROM stock s
FULL JOIN movement_stats ms
    ON ms.warehouse_id = s.warehouse_id
   AND ms.article = s.article
JOIN Warehouse w
    ON w.warehouse_id = COALESCE(s.warehouse_id, ms.warehouse_id)
JOIN Model m
    ON m.article = COALESCE(s.article, ms.article)
LEFT JOIN reservation_stats r
    ON r.warehouse_id = w.warehouse_id
   AND r.article = m.article
LEFT JOIN warehouse_rating wr
    ON wr.warehouse_id = w.warehouse_id

ORDER BY
    wr.warehouse_rank NULLS LAST,
    w.warehouse_id,
    m.article;
