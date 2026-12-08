-- Адаптация: лимит единиц товара вместо массы и объёма.
BEGIN;
ALTER TABLE Delivery_trip
    ADD COLUMN IF NOT EXISTS max_goods_quantity INTEGER;

-- 100 - учебный лимит для уже существующих рейсов.
UPDATE Delivery_trip SET max_goods_quantity = 100
WHERE max_goods_quantity IS NULL;
ALTER TABLE Delivery_trip
    ALTER COLUMN max_goods_quantity SET DEFAULT 100,
    ALTER COLUMN max_goods_quantity SET NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'delivery_trip'::regclass
          AND conname = 'delivery_trip_max_goods_positive'
    ) THEN
        ALTER TABLE Delivery_trip
            ADD CONSTRAINT delivery_trip_max_goods_positive
            CHECK (max_goods_quantity > 0);
    END IF;
END $$;

CREATE OR REPLACE FUNCTION check_trip_goods_capacity()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE
    goods_limit INTEGER;
    goods_total BIGINT;
BEGIN
    IF NEW.trip_id IS NULL THEN RETURN NEW; END IF;

    -- Сериализуем назначения в один рейс через блокировку его строки.
    SELECT max_goods_quantity INTO goods_limit
    FROM Delivery_trip WHERE trip_id = NEW.trip_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Рейс % не существует', NEW.trip_id;
    END IF;

    SELECT COALESCE(SUM(oi.quantity), 0) INTO goods_total
    FROM Order_item oi
    JOIN (
        SELECT order_id FROM Delivery_task
        WHERE trip_id = NEW.trip_id AND task_id <> NEW.task_id
        UNION
        SELECT NEW.order_id
    ) assigned_orders ON assigned_orders.order_id = oi.order_id;

    IF goods_total > goods_limit THEN
        RAISE EXCEPTION
            'Рейс %: превышен лимит товаров. Назначено %, разрешено %, превышение %',
            NEW.trip_id, goods_total, goods_limit, goods_total - goods_limit;
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS delivery_task_capacity_check ON Delivery_task;
CREATE TRIGGER delivery_task_capacity_check
BEFORE INSERT OR UPDATE OF trip_id, order_id ON Delivery_task
FOR EACH ROW EXECUTE FUNCTION check_trip_goods_capacity();

-- Нельзя снизить лимит ниже уже назначенного количества.
CREATE OR REPLACE FUNCTION check_trip_limit_change()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE
    goods_total BIGINT;
BEGIN
    SELECT COALESCE(SUM(oi.quantity), 0) INTO goods_total
    FROM Order_item oi
    WHERE EXISTS (
        SELECT 1 FROM Delivery_task t
        WHERE t.trip_id = OLD.trip_id AND t.order_id = oi.order_id
    );
    IF goods_total > NEW.max_goods_quantity THEN
        RAISE EXCEPTION 'Рейс %: уже назначено % товаров, новый лимит %',
            OLD.trip_id, goods_total, NEW.max_goods_quantity;
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS delivery_trip_limit_check ON Delivery_trip;
CREATE TRIGGER delivery_trip_limit_check
BEFORE UPDATE OF max_goods_quantity ON Delivery_trip
FOR EACH ROW EXECUTE FUNCTION check_trip_limit_change();

-- Состав назначенного заказа фиксирован: сначала снять задания с рейсов.
CREATE OR REPLACE FUNCTION guard_assigned_order_items()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE
    old_order INTEGER;
    new_order INTEGER;
BEGIN
    IF TG_OP <> 'INSERT' THEN old_order := OLD.order_id; END IF;
    IF TG_OP <> 'DELETE' THEN new_order := NEW.order_id; END IF;
    IF EXISTS (
        SELECT 1 FROM Delivery_task
        WHERE trip_id IS NOT NULL
          AND (order_id = old_order OR order_id = new_order)
    ) THEN
        RAISE EXCEPTION
            'Сначала снимите задания заказа с рейсов, затем изменяйте его состав';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS assigned_order_items_check ON Order_item;
CREATE TRIGGER assigned_order_items_check
BEFORE INSERT OR UPDATE OR DELETE ON Order_item
FOR EACH ROW EXECUTE FUNCTION guard_assigned_order_items();

COMMIT;
