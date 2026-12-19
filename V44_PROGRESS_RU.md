# PlyrGram 1.0.0 — прогресс v44

Дата: 20 декабря 2026 года.

## Исправление

В Flutter API-клиенте `mobile/lib/online/modules/api.dart` метод `PlyrgramApi.request()` не обрабатывал HTTP `PUT`. Вызов сохранения избранных и недавних стикеров отправлял GET из-за общей ветки `default`, поэтому серверный endpoint `PUT /stickers/preferences` не получал ожидаемый запрос.

Исправлено:
- добавлена явная обработка GET, POST, PUT, PATCH и DELETE;
- неизвестный HTTP-метод теперь вызывает `ArgumentError`, а не отправляет GET;
- добавлены три статические регрессионные проверки в `scripts/tests/test_api_client_http_methods.py`.

## Проверки v44

| Проверка | Результат |
|---|---:|
| Backend pytest | 77 passed, 2 subtests passed |
| Android preparation + Dart layout + API HTTP contract | 8 passed |
| Python compileall (backend, bot, scripts) | passed |
| Assets | 487/487 изображений связаны с кодом |
| Dart structure | 2 библиотеки + 16 part-модулей |

## Что всё ещё мешает публичному релизу

- Flutter SDK отсутствует в рабочей среде: `flutter analyze` и `flutter test` не запускались.
- Release APK не собран и не установлен на реальное Android-устройство.
- Два устройства и два независимых аккаунта не прошли сквозную проверку.
- Production VPS, домен, HTTPS, PostgreSQL/Redis, persistent storage и backup/restore не развернуты/не подтверждены.
- Firebase push delivery не проверена реальным уведомлением.
- Клиентское E2E-шифрование и проверка ключей не завершены; серверный relay не считается готовым E2E.
- Визуальное и поведенческое совпадение с ShuzaGram не подтверждено прямым сравнительным тестом.

## Принятые ограничения

- Звонки и видеозвонки исключены из 1.0.0; голосовые сообщения остаются.
- Plyr Stars — тестовые баллы, не деньги и не криптовалюта.
- Коллекционные предметы — записи в базе данных, не блокчейн NFT.

**Статус:** исправление v44 проверено доступными автоматическими тестами. Это обновлённый pre-release архив, не готовый публичный релиз и не APK.
