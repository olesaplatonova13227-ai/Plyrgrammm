# PlyrGram 1.0.0 — release readiness

Актуальный список релизных ворот обновлён в `ОСТАЛОСЬ_7_ЭТАПОВ_RU.md`. Название файла историческое: звонки WebRTC удалены и не входят в PlyrGram 1.0.0. Не восстанавливать их при дальнейшей разработке.

На текущем этапе подтверждены: 47 backend API tests, 3 Android preparation tests, Python compileall, 231 asset references и Alembic migration до `0003_server_gift_crafting`.

Не подтверждены без внешних ресурсов: Flutter analyzer/build и Release APK; production VPS/domain/secrets/backup restore; Firebase push delivery; клиентская E2E криптография и security audit; двухустройственный QA.

Запусти `python scripts/release_preflight.py` для актуального отчёта.
