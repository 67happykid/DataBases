"""Расширенное наполнение отдельной базы ЛР7. Запуск рядом с generate_test_data.py."""
import argparse
from pathlib import Path
from generate_test_data import generate

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--batches', type=int, default=200)
parser.add_argument('--output', type=Path, default=Path('lab7_data.sql'))
args = parser.parse_args()
if not 1 <= args.batches <= 1000:
    parser.error('--batches должен быть от 1 до 1000')

with args.output.open('w', encoding='utf-8') as output:
    output.write('-- Только для отдельной базы ЛР7 без триггеров ЛР6. Загрузить один раз.\n')
    for seed in range(1000, 1000 + args.batches):
        sql, _ = generate(seed)
        # Делаем trade-in связанным с выполненными заказами.
        extra = '''
    UPDATE Tradein_object
    SET order_id = b_orders + (object_id - b_tradein_object) * 10
    WHERE object_id > b_tradein_object
      AND object_id <= b_tradein_object + 20;
'''
        output.write(sql.replace('END;\n$generated$;', extra + 'END;\n$generated$;'))
    output.write('\nANALYZE;\n')
print(f'Создан: {args.output.resolve()}')
print(f'Будет добавлено {args.batches * 500} экземпляров и {args.batches * 200} заказов.')
