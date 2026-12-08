import argparse
import random
from collections import defaultdict
from datetime import date, timedelta
from pathlib import Path


class Ref(str):
    pass


def ref(table, number):
    return Ref(f'b_{table} + {number}')


def literal(value):
    if isinstance(value, Ref):
        return str(value)
    if value is None:
        return 'NULL'
    if isinstance(value, (int, float)):
        return str(value)
    return "'" + str(value).replace("'", "''") + "'"


IDS = dict(warehouse='warehouse_id', cell='cell_id', orders='order_id',
           reservation='reservation_id', equipment='equipment_id', payment='payment_id',
           delivery_trip='trip_id', delivery_task='task_id', delivery_attempt='attempt_id',
           install_request='request_id', install_act='act_id', tradein_object='object_id',
           tradein_appraisal='appraisal_id', warranty_claim='claim_id', service_work='work_id')


def generate(seed):
    rng = random.Random(seed)
    rows = defaultdict(list)
    columns = {}

    def add(table, cols, *values):
        columns[table] = cols
        rows[table].append(values)

    prefix = f'GEN{seed}'
    articles = [f'{prefix}-{i:03}' for i in range(1, 51)]
    categories = ['Стиральные машины', 'Холодильники', 'Пылесосы', 'Посудомоечные машины', 'Телевизоры']
    prices = [rng.randrange(10, 101) * 1000 for _ in articles]
    for i, article in enumerate(articles):
        add('model', 'article, model_name, category, manufacturer, specifications, unit_price',
            article, f'{categories[i % 5]} — модель {i + 1}', categories[i % 5],
            f'Производитель {i % 7 + 1}', f'Учебная модель, серия {i + 1}', prices[i])
    for i in range(1, 4):
        add('warehouse', 'warehouse_id, status, address, warehouse_type', ref('warehouse', i),
            'Работает', f'Москва, Тестовая улица, {i}', 'Склад магазина' if i == 3 else 'Распределительный склад')
    for i in range(1, 13):
        add('cell', 'cell_id, warehouse_id, capacity, cell_type, status', ref('cell', i),
            ref('warehouse', (i - 1) // 4 + 1), 100, 'Универсальная', 'Доступна')

    equipment = {}
    sale_info = []
    counters = defaultdict(int)

    def number(table):
        counters[table] += 1
        return counters[table]

    for order in range(1, 201):
        state = ['Выполнен', 'Выполнен', 'Отменён', 'Зарезервирован', 'Новый'][order % 5]
        day = date(2026, 1, 1) + timedelta(days=rng.randrange(240)) if state in ('Выполнен', 'Отменён') else date(2026, 10, 27)
        customer = f'Тестовый покупатель {order}'
        add('orders', 'order_id, order_date, order_time, customer_info, status',
            ref('orders', order), day, '10:00', customer, state)
        choices = rng.sample(range(50), rng.randint(1, 2))
        total = 0
        for pos, model in enumerate(choices):
            article = articles[model]
            total += prices[model]
            add('order_item', 'order_id, article, quantity', ref('orders', order), article, 1)
            eq = number('equipment')
            cell = (eq - 1) % 12 + 1
            reserve = None
            if state == 'Зарезервирован':
                reserve = number('reservation')
                add('reservation', 'reservation_id, order_id, article, reserve_date, reserve_time, expires_at',
                    ref('reservation', reserve), ref('orders', order), article, day, '10:05', f'{day + timedelta(days=2)} 10:05')
            equipment[eq] = [article, None if state == 'Выполнен' else cell,
                             reserve, 'Продан' if state == 'Выполнен' else ('Зарезервирован' if reserve else 'На складе')]
            if state == 'Выполнен':
                sale_info.append((order, eq, model, day, customer, pos))
        if state == 'Выполнен':
            pay = number('payment')
            add('payment', 'payment_id, order_id, transaction_no, payment_date, payment_time, payer, amount, status',
                ref('payment', pay), ref('orders', order), f'{prefix}-PAY-{pay}', day, '10:10', customer, total, 'Успешен')
            trip = number('delivery_trip')
            delivery_day = day + timedelta(days=1)
            add('delivery_trip', 'trip_id, trip_date, route_description, vehicle, planned_start, actual_start, status',
                ref('delivery_trip', trip), delivery_day, f'Доставка покупателю {order}', 'Т001ТТ', '09:00', '09:10', 'Завершён')
            add('delivery_task', 'task_id, source_warehouse_id, order_id, trip_id, executor, status',
                ref('delivery_task', trip), ref('warehouse', 1), ref('orders', order), ref('delivery_trip', trip),
                f'Курьер {order % 5 + 1}', 'Выполнено')
            if order % 10 == 0:
                attempt = number('delivery_attempt')
                add('delivery_attempt', 'attempt_id, task_id, attempt_date, attempt_time, result, failure_reason',
                    ref('delivery_attempt', attempt), ref('delivery_task', trip), delivery_day, '11:00', 'Не доставлено', 'Не удалось связаться с покупателем')
            attempt = number('delivery_attempt')
            add('delivery_attempt', 'attempt_id, task_id, attempt_date, attempt_time, result, failure_reason',
                ref('delivery_attempt', attempt), ref('delivery_task', trip), delivery_day, '15:00', 'Доставлено', None)

    for eq in range(len(equipment) + 1, 501):
        equipment[eq] = [rng.choice(articles), (eq - 1) % 12 + 1, None, 'На складе']
    for eq, (article, cell, reserve, state) in equipment.items():
        add('equipment', 'equipment_id, article, cell_id, reservation_id, serial_number, received_on, status, quantity',
            ref('equipment', eq), article, ref('cell', cell) if cell else None,
            ref('reservation', reserve) if reserve else None, f'{prefix}-SN-{eq:05}', '2025-12-01', state, 1)

    free = [(eq, value) for eq, value in equipment.items() if value[3] == 'На складе'][:30]
    for i, (eq, value) in enumerate(free, 1):
        target = (value[1] - 1) // 4 + 1
        source = target % 3 + 1
        doc = f'{prefix}-TR-{i:03}'
        add('transfer', 'document_no, source_warehouse_id, target_warehouse_id, transfer_date, transfer_time, responsible_person, status',
            doc, ref('warehouse', source), ref('warehouse', target), '2025-12-20', '12:00', 'Тестовый кладовщик', 'Завершено')
        add('transfer_item', 'document_no, equipment_id, cell_id', doc, ref('equipment', eq), ref('cell', value[1]))

    for order, eq, model, day, customer, pos in sale_info:
        if model % 5 in (0, 3):
            request = number('install_request')
            add('install_request', 'request_id, order_id, article, request_date, request_time, applicant_info, executor, status',
                ref('install_request', request), ref('orders', order), articles[model], day, '10:15', customer, 'Тестовый установщик', 'Выполнена')
            add('install_act', 'act_id, equipment_id, act_date, act_time, result, failure_reason, request_id',
                ref('install_act', request), ref('equipment', eq), day + timedelta(days=2), '14:00', 'Установлено', None, ref('install_request', request))
        if order % 10 == 0 and pos == 0:
            claim = number('warranty_claim')
            closed = claim % 2 == 0
            add('warranty_claim', 'claim_id, equipment_id, receipt_no, client_info, claim_date, claim_time, defect_description, status',
                ref('warranty_claim', claim), ref('equipment', eq), f'{prefix}-CHECK-{order}', customer,
                day + timedelta(days=10), '11:00', 'Техника не включается', 'Закрыто' if closed else 'В работе')
            add('service_work', 'work_id, started_on, completed_on, claim_id, executor, result_description, status, cost',
                ref('service_work', claim), day + timedelta(days=11), day + timedelta(days=13) if closed else None,
                ref('warranty_claim', claim), 'Тестовый мастер', 'Блок питания заменён' if closed else None,
                'Завершена' if closed else 'Диагностика', 0 if closed else None)
    for i in range(1, 21):
        add('tradein_object', 'object_id, order_id, article, client_info, condition_desc, received_on, status',
            ref('tradein_object', i), None, articles[i - 1], f'Тестовый клиент trade-in {i}', 'Бывший в употреблении', '2026-10-01', 'Оценён')
        add('tradein_appraisal', 'appraisal_id, object_id, appraisal_amount, appraisal_date, appraisal_time',
            ref('tradein_appraisal', i), ref('tradein_object', i), prices[i - 1] // 5, '2026-10-02', '12:00')

    order = ['model', 'warehouse', 'cell', 'orders', 'order_item', 'reservation', 'equipment',
             'transfer', 'transfer_item', 'payment', 'delivery_trip', 'delivery_task', 'delivery_attempt',
             'install_request', 'install_act', 'tradein_object', 'tradein_appraisal', 'warranty_claim', 'service_work']
    sql = ['-- ЛР4. Сгенерированные данные. Выполнить целиком один раз после data.sql.',
           '-- Совпадающий префикс при повторном запуске вызовет ошибку и откат транзакции.',
           'BEGIN;', 'DO $generated$', 'DECLARE']
    for table, col in IDS.items():
        sql.append(f'    b_{table} INTEGER;')
    sql.append('BEGIN')
    sql.append('    LOCK TABLE ' + ', '.join(order) + ' IN SHARE ROW EXCLUSIVE MODE;')
    for table, col in IDS.items():
        sql.append(f'    SELECT COALESCE(max({col}), 0) INTO b_{table} FROM {table};')
    for table in order:
        sql.append(f'    INSERT INTO {table} ({columns[table]}) VALUES')
        sql.append(',\n'.join('    (' + ', '.join(map(literal, row)) + ')' for row in rows[table]) + ';')
    for table, col in IDS.items():
        sql.append(f"    PERFORM setval(pg_get_serial_sequence('{table}', '{col}'), (SELECT max({col}) FROM {table}), true);")
    sql.extend(['END;', '$generated$;', 'COMMIT;', ''])
    return '\n'.join(sql), {table: len(rows[table]) for table in order}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--seed', type=int, default=42, help='Зерно генератора и префикс данных (по умолчанию 42)')
    parser.add_argument('--output', type=Path, default=Path(__file__).with_name('test_data.sql'))
    args = parser.parse_args()
    if not 0 <= args.seed <= 999999999:
        parser.error('--seed должен быть от 0 до 999999999')
    sql, counts = generate(args.seed)
    args.output.write_text(sql, encoding='utf-8')
    print(f'Создан файл: {args.output.resolve()}')
    for table, count in counts.items():
        print(f'{table}: {count}')


if __name__ == '__main__':
    main()
