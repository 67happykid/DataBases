-- Процедура приёмки перемещения.
-- Ячейки назначения задаются в Transfer_item.cell_id.
BEGIN;
ALTER TABLE Transfer_item
    ADD COLUMN IF NOT EXISTS accepted_at TIMESTAMP,
    ADD COLUMN IF NOT EXISTS accepted_by VARCHAR(150),
    ADD COLUMN IF NOT EXISTS discrepancy TEXT;

CREATE OR REPLACE PROCEDURE confirm_transfer(
    p_document_no VARCHAR(50),
    p_employee TEXT,
    p_equipment_ids INTEGER[]
)
LANGUAGE plpgsql
AS $$
DECLARE
    doc Transfer%ROWTYPE;
    item RECORD;
    accepted_count INTEGER;
    total_count INTEGER;
BEGIN
    IF p_employee IS NULL OR btrim(p_employee) = '' OR length(p_employee) > 150 THEN
        RAISE EXCEPTION 'Укажите принимающего сотрудника (от 1 до 150 символов)';
    END IF;
    IF p_equipment_ids IS NULL OR cardinality(p_equipment_ids) = 0 THEN
        RAISE EXCEPTION 'Список поступивших экземпляров не должен быть пустым';
    END IF;
    IF EXISTS (SELECT 1 FROM unnest(p_equipment_ids) AS x(id) WHERE id IS NULL) THEN
        RAISE EXCEPTION 'Список экземпляров содержит NULL';
    END IF;
    IF (SELECT count(DISTINCT id) FROM unnest(p_equipment_ids) AS x(id))
       <> cardinality(p_equipment_ids) THEN
        RAISE EXCEPTION 'Список содержит повторяющиеся ID экземпляров';
    END IF;

    SELECT * INTO doc FROM Transfer
    WHERE document_no = p_document_no FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Перемещение % не найдено', p_document_no; END IF;
    IF doc.status NOT IN ('В перемещении', 'Частично принято') THEN
        RAISE EXCEPTION 'Перемещение %: приёмка запрещена при статусе "%"',
            p_document_no, doc.status;
    END IF;

    PERFORM 1 FROM Transfer_item WHERE document_no = p_document_no
    ORDER BY equipment_id FOR UPDATE;
    IF EXISTS (
        SELECT 1 FROM unnest(p_equipment_ids) AS x(id)
        WHERE NOT EXISTS (
            SELECT 1 FROM Transfer_item ti
            WHERE ti.document_no = p_document_no AND ti.equipment_id = x.id
        )
    ) THEN
        RAISE EXCEPTION 'Перемещение %: список содержит технику вне документа', p_document_no;
    END IF;

    -- Блокируем всю технику документа в постоянном порядке.
    PERFORM 1 FROM Equipment e
    JOIN Transfer_item ti ON ti.equipment_id = e.equipment_id
    WHERE ti.document_no = p_document_no
    ORDER BY e.equipment_id FOR UPDATE OF e;

    FOR item IN
        SELECT ti.*, e.status AS equipment_status, e.reservation_id,
               e.serial_number
        FROM Transfer_item ti
        JOIN Equipment e ON e.equipment_id = ti.equipment_id
        WHERE ti.document_no = p_document_no
        ORDER BY ti.equipment_id
    LOOP
        IF item.accepted_at IS NOT NULL THEN
            IF item.equipment_id = ANY(p_equipment_ids) THEN
                RAISE EXCEPTION 'Экземпляр % уже принят по документу %',
                    item.equipment_id, p_document_no;
            END IF;
            CONTINUE;
        END IF;
        IF item.equipment_status <> 'В перемещении' THEN
            RAISE EXCEPTION 'Экземпляр % (%): ожидается статус "В перемещении", получен "%"',
                item.equipment_id, COALESCE(item.serial_number, 'без номера'), item.equipment_status;
        END IF;
        IF item.reservation_id IS NOT NULL THEN
            RAISE EXCEPTION 'Экземпляр %: сначала снимите связь с резервом', item.equipment_id;
        END IF;

        IF item.equipment_id = ANY(p_equipment_ids) THEN
            IF item.cell_id IS NULL THEN
                RAISE EXCEPTION 'Экземпляр %: не задана ячейка назначения', item.equipment_id;
            END IF;
            PERFORM 1 FROM Cell
            WHERE cell_id = item.cell_id AND warehouse_id = doc.target_warehouse_id
            FOR SHARE;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Экземпляр %: ячейка % не принадлежит складу назначения %',
                    item.equipment_id, item.cell_id, doc.target_warehouse_id;
            END IF;
            UPDATE Equipment SET cell_id = item.cell_id, status = 'На складе'
            WHERE equipment_id = item.equipment_id;
            UPDATE Transfer_item
            SET accepted_at = LOCALTIMESTAMP, accepted_by = btrim(p_employee), discrepancy = NULL
            WHERE document_no = p_document_no AND equipment_id = item.equipment_id;
        ELSE
            UPDATE Transfer_item
            SET discrepancy = 'Не поступил при приёмке ' || LOCALTIMESTAMP::TEXT
                              || '; сотрудник: ' || btrim(p_employee)
            WHERE document_no = p_document_no AND equipment_id = item.equipment_id;
        END IF;
    END LOOP;

    SELECT count(*), count(accepted_at) INTO total_count, accepted_count
    FROM Transfer_item WHERE document_no = p_document_no;
    UPDATE Transfer
    SET status = CASE WHEN accepted_count = total_count THEN 'Завершено'
                      ELSE 'Частично принято' END
    WHERE document_no = p_document_no;
    RAISE NOTICE 'Перемещение %: принято всего % из %',
        p_document_no, accepted_count, total_count;
END;
$$;
COMMIT;
