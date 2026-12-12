BEGIN;
SELECT trip_id FROM Delivery_trip
WHERE route_description IN ('LAB8_A', 'LAB8_B')
ORDER BY trip_id FOR UPDATE;
ROLLBACK;
