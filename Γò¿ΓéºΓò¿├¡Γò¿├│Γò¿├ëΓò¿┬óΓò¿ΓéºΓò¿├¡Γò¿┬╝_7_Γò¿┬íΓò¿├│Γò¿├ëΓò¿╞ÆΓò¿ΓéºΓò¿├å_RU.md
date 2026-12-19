# PlyrGram 1.0.0 — что ещё требуется для публичного релиза

Звонки и видеозвонки исключены из объёма проекта по решению владельца. Они не являются незакрытым этапом. Ниже только внешние работы, которые нельзя честно подтвердить одной правкой исходников.

| Ворота | Статус кода | Что требуется для закрытия |
|---|---|---|
| Секретные чаты E2E | Есть серверный каталог публичных ключей и relay зашифрованных конвертов; Flutter-криптография не готова. | Реализовать клиентскую криптографию, key verification/fingerprints, безопасное хранение, защиту от MITM/replay, аудит. До этого не включать как готовый secret chat. |
| Production-сервер | Docker Compose, PostgreSQL, Redis, Caddy, Alembic и backup script подготовлены. | VPS, домен, секреты, HTTPS, persistent storage, мониторинг и успешная проверка backup/restore. |
| Firebase Push | Код FCM регистрации токена и backend отправки есть. | Firebase Android config и backend service account; реальное тестовое уведомление. |
| Flutter CI | GitHub Actions workflow подготовлен. | Запустить `flutter pub get`, `flutter analyze`, Flutter tests; устранить ошибки сборки. |
| Release APK | Готовый проверенный APK отсутствует. | Успешная Release-сборка, SHA-256, установка и запуск на Android. |
| Два Android-устройства | Фактических device QA результатов нет. | Два независимых телефона/аккаунта: проверить регистрацию, чаты, голосовые, вложения, истории, подарки, маркет, reconnect и push. |

## Что можно проверить локально

Из корня проекта запусти:

```bash
python -m compileall -q backend/app backend/tests bot scripts
python -m pytest -q backend/tests/test_api.py
cd scripts && python -m pytest -q tests/test_prepare_android.py
cd .. && python scripts/validate_assets.py
python scripts/release_preflight.py
```

Эти проверки не подтверждают APK, production deploy, Firebase delivery, E2E security или работу на физических телефонах.

Для фактических двухустройственных тестов используй `RELEASE_DEVICE_TESTS_TEMPLATE.json`, копируя его в `RELEASE_DEVICE_TESTS.json`. Не записывай пароли, access tokens или номера телефонов.
