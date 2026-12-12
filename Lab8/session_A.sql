SELECT pg_backend_pid();
BEGIN ISOLATION LEVEL READ COMMITTED;
DO $$
DECLARE
    t INTEGER;
    o INTEGER;
    w INTEGER;
BEGIN
    SELECT trip_id INTO STRICT t FROM Delivery_trip WHERE route_description='LAB8_A';
    SELECT order_id INTO STRICT o FROM Orders WHERE customer_info='LAB8_A';
    SELECT warehouse_id INTO STRICT w FROM Warehouse ORDER BY warehouse_id LIMIT 1;
    CALL lab8_assign_task(t, o, w, 'naive');
END $$;
COMMIT;
