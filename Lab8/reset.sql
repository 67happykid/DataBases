BEGIN;
DELETE FROM Delivery_task
WHERE trip_id IN (SELECT trip_id FROM Delivery_trip WHERE route_description IN ('LAB8_A', 'LAB8_B'));
COMMIT;
