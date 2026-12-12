BEGIN;
DO $$
DECLARE
    a VARCHAR(50);
    o INTEGER;
    tag TEXT;
BEGIN
    IF EXISTS (SELECT 1 FROM Delivery_trip WHERE route_description IN ('LAB8_A', 'LAB8_B'))
       OR EXISTS (SELECT 1 FROM Orders WHERE customer_info IN ('LAB8_A', 'LAB8_B')) THEN
        RAISE EXCEPTION 'Test data already exists';
    END IF;
    SELECT article INTO a FROM Model ORDER BY article LIMIT 1;
    IF a IS NULL OR NOT EXISTS (SELECT 1 FROM Warehouse) THEN
        RAISE EXCEPTION 'Model and warehouse required';
    END IF;
    FOREACH tag IN ARRAY ARRAY['LAB8_A', 'LAB8_B'] LOOP
        INSERT INTO Delivery_trip(trip_date, route_description, vehicle, planned_start, status, max_goods_quantity)
        VALUES(CURRENT_DATE, tag, 'LAB008', '09:00', 'Planned', 3);
        INSERT INTO Orders(order_date, order_time, customer_info, status)
        VALUES(CURRENT_DATE, LOCALTIME, tag, 'New') RETURNING order_id INTO o;
        INSERT INTO Order_item(order_id, article, quantity) VALUES(o, a, 2);
    END LOOP;
END $$;
COMMIT;
