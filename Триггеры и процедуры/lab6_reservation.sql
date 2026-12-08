-- Контроль резервирования.
BEGIN;

CREATE OR REPLACE FUNCTION check_equipment_reservation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    r Reservation%ROWTYPE;
    old_expires TIMESTAMP;
    label TEXT;
BEGIN
    label := COALESCE(NEW.serial_number, 'без серийного номера')
             || ' (ID ' || NEW.equipment_id || ')';

    -- Снятие резерва разрешено, проверяется только назначенная ссылка.
    IF NEW.reservation_id IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT * INTO r
    FROM Reservation
    WHERE reservation_id = NEW.reservation_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Техника %: резерв % не существует',
            label, NEW.reservation_id;
    END IF;

    IF NEW.article IS DISTINCT FROM r.article THEN
        RAISE EXCEPTION 'Техника %: артикул не соответствует резерву', label;
    END IF;

    IF NEW.status NOT IN ('На складе', 'Зарезервирован') THEN
        RAISE EXCEPTION 'Техника %: резервирование запрещено при статусе "%"',
            label, NEW.status;
    END IF;

    IF r.expires_at <= LOCALTIMESTAMP THEN
        RAISE EXCEPTION 'Техника %: срок выбранного резерва истёк', label;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        IF OLD.reservation_id IS NOT NULL
           AND OLD.reservation_id IS DISTINCT FROM NEW.reservation_id THEN
            SELECT expires_at INTO old_expires
            FROM Reservation
            WHERE reservation_id = OLD.reservation_id
            FOR UPDATE;

            IF old_expires > LOCALTIMESTAMP THEN
                RAISE EXCEPTION 'Техника %: уже назначен активный резерв %',
                    label, OLD.reservation_id;
            END IF;
        END IF;
    END IF;

    NEW.status := 'Зарезервирован';
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS equipment_reservation_check ON Equipment;
CREATE TRIGGER equipment_reservation_check
BEFORE INSERT OR UPDATE OF reservation_id ON Equipment
FOR EACH ROW
EXECUTE FUNCTION check_equipment_reservation();

-- Проверяем связанные экземпляры при изменении самого резерва.
CREATE OR REPLACE FUNCTION check_reservation_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    e RECORD;
BEGIN
    FOR e IN
        SELECT equipment_id, serial_number, article, status
        FROM Equipment
        WHERE reservation_id = OLD.reservation_id
        ORDER BY equipment_id
        FOR UPDATE
    LOOP
        IF e.article IS DISTINCT FROM NEW.article THEN
            RAISE EXCEPTION 'Техника % (ID %): артикул не соответствует изменённому резерву',
                COALESCE(e.serial_number, 'без серийного номера'), e.equipment_id;
        END IF;

        IF e.status NOT IN ('На складе', 'Зарезервирован') THEN
            RAISE EXCEPTION 'Техника % (ID %): изменение резерва запрещено при статусе "%"',
                COALESCE(e.serial_number, 'без серийного номера'), e.equipment_id, e.status;
        END IF;

        IF NEW.expires_at <= LOCALTIMESTAMP THEN
            RAISE EXCEPTION 'Техника % (ID %): новый срок резерва уже истёк',
                COALESCE(e.serial_number, 'без серийного номера'), e.equipment_id;
        END IF;
    END LOOP;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS reservation_change_check ON Reservation;
CREATE TRIGGER reservation_change_check
BEFORE UPDATE OF order_id, article, reserve_date, reserve_time, expires_at
ON Reservation
FOR EACH ROW
EXECUTE FUNCTION check_reservation_change();

COMMIT;
