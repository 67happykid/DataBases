-- ЛР4 Начальное наполнение всех 19 таблиц.
BEGIN;

INSERT INTO Model (article, model_name, category, manufacturer, specifications, unit_price) VALUES
('WM-001', 'Стиральная машина А', 'Стиральные машины', 'Washinger', 'Загрузка 7 кг', 35000),
('RF-001', 'Холодильник Б', 'Холодильники', 'Froster', 'Объём 300 л', 45000),
('VC-001', 'Пылесос В', 'Пылесосы', 'Cleaner', 'Мощность 1800 Вт', 10000),
('AC-001', 'Фильтр для пылесоса', 'Аксессуары', 'Cleaner filter', 'Без серийного номера', 500);

INSERT INTO Warehouse (warehouse_id, status, address, warehouse_type) VALUES
(1, 'Работает', 'Москва, улица Пупкина, 1', 'Центральный склад'),
(2, 'Работает', 'Москва, проспект Мира, 2', 'Склад магазина');

INSERT INTO Cell (cell_id, warehouse_id, capacity, cell_type, status) VALUES
(1, 1, 20, 'Крупная техника', 'Доступна'),
(2, 1, 100, 'Мелкая техника и аксессуары', 'Доступна'),
(3, 2, 20, 'Крупная техника', 'Доступна'),
(4, 2, 100, 'Мелкая техника и аксессуары', 'Доступна');

INSERT INTO Orders (order_id, order_date, order_time, customer_info, status) VALUES
(1, '2026-10-01', '10:00', 'Покупатель 1', 'Выполнен'),
(2, '2026-10-02', '11:00', 'Покупатель 2', 'Выполнен'),
(3, '2026-10-03', '12:00', 'Покупатель 3', 'Отменён'),
(4, '2026-10-27', '09:00', 'Покупатель 4', 'Зарезервирован');

INSERT INTO Order_item (order_id, article, quantity) VALUES
(1, 'WM-001', 1), (1, 'AC-001', 2),
(2, 'RF-001', 1), (3, 'VC-001', 1), (4, 'VC-001', 1);

INSERT INTO Reservation (reservation_id, order_id, article, reserve_date, reserve_time, expires_at) VALUES
(1, 4, 'VC-001', '2026-10-27', '09:05', '2026-10-29 09:05');

-- Проданная техника не занимает складскую ячейку.
INSERT INTO Equipment (equipment_id, article, cell_id, reservation_id, serial_number, received_on, status, quantity) VALUES
(1, 'WM-001', NULL, NULL, 'WM-SN-001', '2026-09-20', 'Продан', 1),
(2, 'RF-001', NULL, NULL, 'RF-SN-001', '2026-09-20', 'Продан', 1),
(3, 'VC-001', 2, 1, 'VC-SN-001', '2026-09-21', 'Зарезервирован', 1),
(4, 'WM-001', 3, NULL, 'WM-SN-002', '2026-09-21', 'На складе', 1),
(5, 'AC-001', 2, NULL, NULL, '2026-09-22', 'На складе', 20),
(6, 'AC-001', NULL, NULL, NULL, '2026-09-22', 'Продан', 2),
(7, 'VC-001', 4, NULL, 'VC-SN-002', '2026-09-22', 'На складе', 1);

INSERT INTO Transfer (document_no, source_warehouse_id, target_warehouse_id, transfer_date, transfer_time, responsible_person, status) VALUES
('TR-001', 1, 2, '2026-09-25', '10:00', 'Дядя Петя', 'Завершено');

INSERT INTO Transfer_item (document_no, equipment_id, cell_id) VALUES
('TR-001', 4, 3), ('TR-001', 7, 4);

INSERT INTO Payment (payment_id, order_id, transaction_no, payment_date, payment_time, payer, amount, status) VALUES
(1, 1, 'PAY-001', '2026-10-01', '10:15', 'Покупатель 1', 36000, 'Успешен'),
(2, 2, 'PAY-002', '2026-10-02', '11:15', 'Покупатель 2', 45000, 'Успешен');

INSERT INTO Delivery_trip (trip_id, trip_date, route_description, vehicle, planned_start, actual_start, status) VALUES
(1, '2026-10-02', 'Склад 1 — покупатели 1 и 2', 'А001АА', '09:00', '09:10', 'Завершён'),
(2, '2026-10-03', 'Склад 1 — покупатель 2, повторная доставка', 'А001АА', '09:00', '09:00', 'Завершён');

INSERT INTO Delivery_task (task_id, source_warehouse_id, order_id, trip_id, executor, status) VALUES
(1, 1, 1, 1, 'Шнырь-курьер', 'Выполнено'),
(2, 1, 2, 2, 'Нормисный курьер', 'Выполнено');

INSERT INTO Delivery_attempt (attempt_id, task_id, attempt_date, attempt_time, result, failure_reason) VALUES
(1, 1, '2026-10-02', '10:00', 'Доставлено', NULL),
(2, 2, '2026-10-02', '11:00', 'Не доставлено', 'Покупатель отсутствовал'),
(3, 2, '2026-10-03', '10:00', 'Доставлено', NULL);

INSERT INTO Install_request (request_id, order_id, article, request_date, request_time, applicant_info, executor, status) VALUES
(1, 1, 'WM-001', '2026-10-01', '10:20', 'Покупатель 1', 'Учебный установщик', 'Выполнена');

INSERT INTO Install_act (act_id, equipment_id, act_date, act_time, result, failure_reason, request_id) VALUES
(1, 1, '2026-10-02', '14:00', 'Установлено', NULL, 1);

-- Объект принят отдельно; к заказу ещё не привязан.
INSERT INTO Tradein_object (object_id, order_id, article, client_info, condition_desc, received_on, status) VALUES
(1, NULL, 'RF-001', 'Клиент trade-in', 'Бывший в употреблении, исправен', '2026-10-04', 'Оценён');

INSERT INTO Tradein_appraisal (appraisal_id, object_id, appraisal_amount, appraisal_date, appraisal_time) VALUES
(1, 1, 5000, '2026-10-04', '15:00');

INSERT INTO Warranty_claim (claim_id, equipment_id, receipt_no, client_info, claim_date, claim_time, defect_description, status) VALUES
(1, 1, 'CHECK-001', 'Покупатель 1', '2026-10-10', '10:00', 'Не сливает воду', 'Закрыто'),
(2, 2, 'CHECK-002', 'Покупатель 2', '2026-10-25', '11:00', 'Повышенный шум', 'В работе');

INSERT INTO Service_work (work_id, started_on, completed_on, claim_id, executor, result_description, status, cost) VALUES
(1, '2026-10-11', '2026-10-12', 1, 'Мастер без Маргариты', 'Насос заменён', 'Завершена', 0),
(2, '2026-10-26', NULL, 2, 'Мастер-ломастер', NULL, 'Диагностика', NULL);

DO $$
DECLARE
    t TEXT;
    id_col TEXT;
    max_id BIGINT;
BEGIN
    FOR t, id_col IN
        SELECT * FROM (VALUES
            ('warehouse', 'warehouse_id'), ('cell', 'cell_id'),
            ('orders', 'order_id'), ('reservation', 'reservation_id'),
            ('equipment', 'equipment_id'), ('payment', 'payment_id'),
            ('delivery_trip', 'trip_id'), ('delivery_task', 'task_id'),
            ('delivery_attempt', 'attempt_id'), ('install_request', 'request_id'),
            ('install_act', 'act_id'), ('tradein_object', 'object_id'),
            ('tradein_appraisal', 'appraisal_id'), ('warranty_claim', 'claim_id'),
            ('service_work', 'work_id')
        ) AS ids(table_name, column_name)
    LOOP
        EXECUTE format('SELECT max(%I) FROM %I', id_col, t) INTO max_id;
        PERFORM setval(pg_get_serial_sequence(t, id_col), max_id, true);
    END LOOP;
END $$;

COMMIT;
