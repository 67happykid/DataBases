#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

usage() {
    cat <<'HELP'
Использование:
  bash build_database.sh create    Создать новую базу и загрузить все данные
  bash build_database.sh recreate  Удалить базу и создать заново (с подтверждением)
  bash build_database.sh check     Показать количество строк во всех таблицах

Подключение: PGHOST=127.0.0.1 PGPORT=5433 PGUSER=<текущий пользователь>
База: PGDATABASE=m_audio_db. Для другой базы задайте PGDATABASE.
Пароль при необходимости запрашивает PostgreSQL; в скрипте он не хранится.
HELP
}
mode="${1:-}"
case "$mode" in
    create|recreate|check) ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 1 ;;
esac
if [ "$#" -ne 1 ]; then usage; exit 1; fi
export PGHOST="${PGHOST:-127.0.0.1}"
export PGPORT="${PGPORT:-5433}"
export PGUSER="${PGUSER:-$(id -un)}"
export PGDATABASE="${PGDATABASE:-m_audio_db}"
export PGCONNECT_TIMEOUT="${PGCONNECT_TIMEOUT:-5}"
maintenance_db="${MAINTENANCE_DB:-postgres}"
for program in psql; do
    command -v "$program" >/dev/null || { echo "Не найдена программа $program. Установите клиент PostgreSQL." >&2; exit 1; }
done

check_counts() {
    psql -X -v ON_ERROR_STOP=1 <<'SQL'
SELECT 'Model' AS table_name, count(*) AS rows FROM public.Model
UNION ALL SELECT 'Warehouse', count(*) FROM public.Warehouse
UNION ALL SELECT 'Cell', count(*) FROM public.Cell
UNION ALL SELECT 'Orders', count(*) FROM public.Orders
UNION ALL SELECT 'Order_item', count(*) FROM public.Order_item
UNION ALL SELECT 'Reservation', count(*) FROM public.Reservation
UNION ALL SELECT 'Equipment', count(*) FROM public.Equipment
UNION ALL SELECT 'Transfer', count(*) FROM public.Transfer
UNION ALL SELECT 'Transfer_item', count(*) FROM public.Transfer_item
UNION ALL SELECT 'Payment', count(*) FROM public.Payment
UNION ALL SELECT 'Delivery_trip', count(*) FROM public.Delivery_trip
UNION ALL SELECT 'Delivery_task', count(*) FROM public.Delivery_task
UNION ALL SELECT 'Delivery_attempt', count(*) FROM public.Delivery_attempt
UNION ALL SELECT 'Install_request', count(*) FROM public.Install_request
UNION ALL SELECT 'Install_act', count(*) FROM public.Install_act
UNION ALL SELECT 'Tradein_object', count(*) FROM public.Tradein_object
UNION ALL SELECT 'Tradein_appraisal', count(*) FROM public.Tradein_appraisal
UNION ALL SELECT 'Warranty_claim', count(*) FROM public.Warranty_claim
UNION ALL SELECT 'Service_work', count(*) FROM public.Service_work
ORDER BY table_name;
SQL
}
if [ "$mode" = check ]; then check_counts; exit 0; fi
for program in python3 createdb dropdb; do
    command -v "$program" >/dev/null || { echo "Не найдена программа $program." >&2; exit 1; }
done
for file in Tables.sql first_data.sql generate_test_data.py; do
    [ -r "$file" ] || { echo "Нет файла $file рядом со скриптом." >&2; exit 1; }
done
case "$PGDATABASE" in
    postgres|template0|template1|"$maintenance_db")
        echo 'Системную базу или базу подключения для обслуживания использовать нельзя.' >&2; exit 1 ;;
esac

exists=$(psql -X -d "$maintenance_db" -v ON_ERROR_STOP=1 -At -v target="$PGDATABASE" <<'SQL'
SELECT count(*) FROM pg_database WHERE datname = :'target';
SQL
)
if [ "$mode" = create ] && [ "$exists" = 1 ]; then
    echo "База $PGDATABASE уже существует. Режим create ничего не изменил." >&2
    echo 'Для полного пересоздания используйте режим recreate.' >&2
    exit 1
fi

generated_sql=$(mktemp "${TMPDIR:-/tmp}/maudio-data.XXXXXX")
trap 'rm -f -- "$generated_sql"' EXIT
python3 generate_test_data.py --seed 42 --output "$generated_sql"
if [ "$mode" = recreate ] && [ "$exists" = 1 ]; then
    echo "Будет полностью удалена база $PGDATABASE на $PGHOST:$PGPORT и все её данные."
    read -r -p 'Для подтверждения введите точное имя базы: ' confirmation
    if [ "$confirmation" != "$PGDATABASE" ]; then echo 'Отменено. База не изменена.'; exit 1; fi

    dropdb --maintenance-db="$maintenance_db" -- "$PGDATABASE"
fi
createdb --maintenance-db="$maintenance_db" --template=template0 --encoding=UTF8 -- "$PGDATABASE"
trap 'echo "Загрузка прервана. База могла остаться частично заполненной; исправьте причину и используйте recreate." >&2' ERR

export PGOPTIONS="${PGOPTIONS:-} -c search_path=public"
psql -X -v ON_ERROR_STOP=1 -f Tables.sql
psql -X -v ON_ERROR_STOP=1 -f first_data.sql
psql -X -v ON_ERROR_STOP=1 -f "$generated_sql"
check_counts
printf '\nБаза %s готова. Ожидается: 54 модели, 507 экземпляров, 204 заказа.\n' "$PGDATABASE"
