# PlyrGram v38 — уведомления об упоминаниях и подсветка

## Что изменено

- Backend извлекает только корректные положительные `user_id` из уже разрешённых упоминаний сообщения.
- FCM доставка группируется по двум независимым признакам: настройка показа текста и факт адресного упоминания.
- Упомянутый участник получает отдельный тип push-события `chat_mention` с заголовком «Вас упомянули»; обычные участники получают `chat_message`. Дублирующее уведомление упомянутому пользователю не отправляется.
- Сохранено уважение к настройке `show_preview`: на устройствах с отключённым предпросмотром тело уведомления остаётся общим.
- Сохранено исключение замьюченных чатов из push-доставки.
- В Flutter-чате `@username` визуально выделяется цветом и жирным начертанием.
- Версия Android поднята до `1.0.0+138`.

## Проверки

- `python -m pytest -q backend/tests/test_api.py scripts/tests/test_prepare_android.py scripts/tests/test_dart_module_layout.py` — 66 passed, 2 subtests passed.
- `python -m compileall -q backend/app backend/tests bot scripts` — passed.
- `python scripts/validate_assets.py` — 231/231 assets referenced.
- `python scripts/validate_dart_modules.py` — 16 Dart part modules structurally valid.
- `python scripts/release_preflight.py` — выполнен; внешние релизные ворота остаются открытыми.

## Ограничения

- Фактическая доставка FCM не проверена: Firebase service account и конфигурация приложения не предоставлены.
- Нажатие на push пока не открывает автоматически конкретный чат; маршрутизация уведомлений требует отдельного deep-link/navigation этапа.
- Flutter SDK отсутствует в рабочей среде, поэтому `flutter analyze`, Flutter tests и Release APK не запускались.
- Требуется ручная проверка уведомлений на двух реальных Android-устройствах.
