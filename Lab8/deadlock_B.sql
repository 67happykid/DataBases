BEGIN;
SELECT trip_id FROM Delivery_trip WHERE route_description='LAB8_B' FOR UPDATE;
SELECT trip_id FROM Delivery_trip WHERE route_description='LAB8_A' FOR UPDATE;
ROLLBACK;
