SELECT t.trip_id, t.max_goods_quantity,
       COALESCE((SELECT SUM(oi.quantity) FROM Order_item oi
                 WHERE EXISTS (SELECT 1 FROM Delivery_task d
                               WHERE d.trip_id=t.trip_id AND d.order_id=oi.order_id)), 0) AS assigned_quantity
FROM Delivery_trip t WHERE t.route_description='LAB8_A';
