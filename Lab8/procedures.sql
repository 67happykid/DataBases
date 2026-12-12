BEGIN;
ALTER TABLE Delivery_trip ADD COLUMN IF NOT EXISTS max_goods_quantity INTEGER
    NOT NULL DEFAULT 100 CHECK (max_goods_quantity > 0);

CREATE OR REPLACE PROCEDURE lab8_assign_task(
    p_trip INTEGER, p_order INTEGER, p_source INTEGER,
    p_mode TEXT DEFAULT 'naive', p_delay DOUBLE PRECISION DEFAULT 0
)
LANGUAGE plpgsql AS $$
DECLARE lim INTEGER; current_qty BIGINT; new_qty BIGINT;
BEGIN
    IF p_mode NOT IN ('naive', 'row_lock', 'advisory') OR p_mode IS NULL THEN
        RAISE EXCEPTION 'Invalid mode: %', p_mode;
    END IF;
    IF p_mode = 'advisory' THEN
        PERFORM pg_advisory_xact_lock(8008, p_trip);
    END IF;
    IF p_mode = 'row_lock' THEN
        SELECT max_goods_quantity INTO lim FROM Delivery_trip
        WHERE trip_id = p_trip FOR UPDATE;
    ELSE
        SELECT max_goods_quantity INTO lim FROM Delivery_trip WHERE trip_id = p_trip;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Trip % not found', p_trip; END IF;
    IF NOT EXISTS (SELECT 1 FROM Orders WHERE order_id = p_order) THEN
        RAISE EXCEPTION 'Order % not found', p_order;
    END IF;
    IF EXISTS (SELECT 1 FROM Delivery_task WHERE trip_id=p_trip AND order_id=p_order) THEN
        RAISE EXCEPTION 'Order % already assigned to trip %', p_order, p_trip;
    END IF;
    SELECT COALESCE(sum(oi.quantity), 0) INTO current_qty FROM Order_item oi
    WHERE EXISTS (SELECT 1 FROM Delivery_task t
                  WHERE t.trip_id=p_trip AND t.order_id=oi.order_id);
    SELECT COALESCE(sum(quantity), 0) INTO new_qty FROM Order_item WHERE order_id=p_order;
    IF new_qty = 0 THEN RAISE EXCEPTION 'Order has no items'; END IF;
    IF current_qty + new_qty > lim THEN
        RAISE EXCEPTION 'Trip %: assigned %, requested %, limit %',
            p_trip, current_qty, new_qty, lim;
    END IF;
    PERFORM pg_sleep(p_delay);
    INSERT INTO Delivery_task(source_warehouse_id, order_id, trip_id, status)
    VALUES(p_source, p_order, p_trip, 'Assigned');
END $$;

CREATE OR REPLACE PROCEDURE lab8_naive(p_trip INTEGER, p_order INTEGER, p_source INTEGER, p_delay DOUBLE PRECISION DEFAULT 0)
LANGUAGE plpgsql AS $$ BEGIN CALL lab8_assign_task(p_trip, p_order, p_source, 'naive', p_delay); END $$;
CREATE OR REPLACE PROCEDURE lab8_row_lock(p_trip INTEGER, p_order INTEGER, p_source INTEGER, p_delay DOUBLE PRECISION DEFAULT 0)
LANGUAGE plpgsql AS $$ BEGIN CALL lab8_assign_task(p_trip, p_order, p_source, 'row_lock', p_delay); END $$;
CREATE OR REPLACE PROCEDURE lab8_advisory(p_trip INTEGER, p_order INTEGER, p_source INTEGER, p_delay DOUBLE PRECISION DEFAULT 0)
LANGUAGE plpgsql AS $$ BEGIN CALL lab8_assign_task(p_trip, p_order, p_source, 'advisory', p_delay); END $$;
COMMIT;
