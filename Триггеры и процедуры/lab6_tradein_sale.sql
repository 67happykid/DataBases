-- Адаптация: последняя запись оценки считается подтверждённой.
-- Стоимость заказа рассчитывается по текущим Model.unit_price.
-- Каждая запись Equipment продаётся целиком (включая quantity партии).
BEGIN;
ALTER TABLE Tradein_object
    ADD COLUMN IF NOT EXISTS applied_discount NUMERIC(12,2)
        CHECK (applied_discount >= 0);
ALTER TABLE Payment
    ADD COLUMN IF NOT EXISTS operation_type VARCHAR(10)
        NOT NULL DEFAULT 'payment'
        CHECK (operation_type IN ('payment', 'refund'));

CREATE OR REPLACE PROCEDURE sell_with_tradein(
    p_order_id INTEGER,
    p_object_id INTEGER,
    p_final_amount NUMERIC
)
LANGUAGE plpgsql
AS $$
DECLARE
    order_row Orders%ROWTYPE;
    object_row Tradein_object%ROWTYPE;
    latest_amount NUMERIC;
    gross_amount NUMERIC;
    previous_discount NUMERIC;
    new_discount NUMERIC;
    due_amount NUMERIC;
    paid_amount NUMERIC;
    item RECORD;
    reserved_quantity BIGINT;
BEGIN
    IF p_final_amount IS NULL OR p_final_amount < 0
       OR p_final_amount::TEXT IN ('NaN', 'Infinity', '-Infinity')
       OR p_final_amount <> round(p_final_amount, 2) THEN
        RAISE EXCEPTION 'Оценка должна быть неотрицательной суммой с точностью до копеек';
    END IF;

    SELECT * INTO order_row FROM Orders
    WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Заказ % не найден', p_order_id; END IF;
    IF order_row.status NOT IN ('Новый', 'Зарезервирован') THEN
        RAISE EXCEPTION 'Заказ %: продажа запрещена при статусе "%"',
            p_order_id, order_row.status;
    END IF;

    SELECT * INTO object_row FROM Tradein_object
    WHERE object_id = p_object_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Объект trade-in % не найден', p_object_id; END IF;
    IF object_row.status = 'Использован'
       OR object_row.applied_discount IS NOT NULL THEN
        RAISE EXCEPTION 'Объект trade-in % уже использован', p_object_id;
    END IF;
    IF object_row.order_id IS NOT NULL AND object_row.order_id <> p_order_id THEN
        RAISE EXCEPTION 'Объект trade-in % уже связан с другим заказом %',
            p_object_id, object_row.order_id;
    END IF;

    SELECT appraisal_amount INTO latest_amount
    FROM Tradein_appraisal WHERE object_id = p_object_id
    ORDER BY appraisal_date DESC, appraisal_time DESC, appraisal_id DESC
    LIMIT 1 FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Объект trade-in %: подтверждённая оценка отсутствует', p_object_id;
    END IF;
    IF latest_amount <> p_final_amount THEN
        RAISE EXCEPTION 'Оценка объекта % не совпадает: передано %, последняя оценка %',
            p_object_id, p_final_amount, latest_amount;
    END IF;

    PERFORM 1 FROM Order_item WHERE order_id = p_order_id
    ORDER BY article FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Заказ % не содержит позиций', p_order_id; END IF;

    SELECT SUM(oi.quantity * m.unit_price) INTO gross_amount
    FROM Order_item oi JOIN Model m ON m.article = oi.article
    WHERE oi.order_id = p_order_id;

    SELECT COALESCE(SUM(applied_discount), 0) INTO previous_discount
    FROM Tradein_object WHERE order_id = p_order_id;
    IF previous_discount > gross_amount THEN
        RAISE EXCEPTION 'Ранее применённые скидки превышают стоимость заказа %', p_order_id;
    END IF;
    -- Скидка не может превратить остаток стоимости в отрицательную сумму.
    new_discount := LEAST(p_final_amount, gross_amount - previous_discount);
    due_amount := gross_amount - previous_discount - new_discount;

    PERFORM 1 FROM Payment WHERE order_id = p_order_id
    ORDER BY payment_id FOR UPDATE;
    SELECT COALESCE(SUM(
        CASE WHEN operation_type = 'payment' THEN amount ELSE -amount END
    ), 0) INTO paid_amount
    FROM Payment WHERE order_id = p_order_id AND status = 'Успешен';
    IF paid_amount < due_amount THEN
        RAISE EXCEPTION 'Заказ %: оплачено с учётом возвратов %, требуется %, недостаёт %',
            p_order_id, paid_amount, due_amount, due_amount - paid_amount;
    END IF;

    PERFORM 1 FROM Reservation WHERE order_id = p_order_id
    ORDER BY reservation_id FOR UPDATE;
    PERFORM 1 FROM Equipment e
    JOIN Reservation r ON r.reservation_id = e.reservation_id
    WHERE r.order_id = p_order_id
    ORDER BY e.equipment_id FOR UPDATE OF e;

    IF EXISTS (
        SELECT 1 FROM Equipment e
        JOIN Reservation r ON r.reservation_id = e.reservation_id
        WHERE r.order_id = p_order_id
          AND (e.article <> r.article OR e.status <> 'Зарезервирован'
               OR r.expires_at <= LOCALTIMESTAMP)
    ) THEN
        RAISE EXCEPTION 'Заказ %: обнаружена техника с недействительным резервом или статусом', p_order_id;
    END IF;

    FOR item IN SELECT article, quantity FROM Order_item WHERE order_id = p_order_id
    LOOP
        SELECT COALESCE(SUM(e.quantity), 0) INTO reserved_quantity
        FROM Equipment e
        JOIN Reservation r ON r.reservation_id = e.reservation_id
        WHERE r.order_id = p_order_id AND e.article = item.article;
        IF reserved_quantity <> item.quantity THEN
            RAISE EXCEPTION 'Заказ %, артикул %: требуется % единиц, зарезервировано %',
                p_order_id, item.article, item.quantity, reserved_quantity;
        END IF;
    END LOOP;

    UPDATE Tradein_object
    SET order_id = p_order_id, applied_discount = new_discount, status = 'Использован'
    WHERE object_id = p_object_id;

    UPDATE Equipment e
    SET status = 'Продан', cell_id = NULL, reservation_id = NULL
    FROM Reservation r
    WHERE e.reservation_id = r.reservation_id AND r.order_id = p_order_id;

    UPDATE Orders SET status = 'Выполнен' WHERE order_id = p_order_id;
    RAISE NOTICE 'Заказ % завершён: стоимость %, прежние скидки %, новая скидка %, к оплате %, оплачено %',
        p_order_id, gross_amount, previous_discount, new_discount, due_amount, paid_amount;
END;
$$;
COMMIT;

