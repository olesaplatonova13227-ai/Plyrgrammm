# PlyrGram v34 — упоминания участников групп

## Реализовано

- В серверном чате Flutter добавлена подсказка участников при вводе `@` в групповом чате.
- Список подсказок загружается через защищённый `GET /chats/{id}/members`; доступны только участники текущего чата.
- Выбор участника вставляет `@username` в позицию курсора, не стирая остальной текст.
- Backend при отправке текстового сообщения разбирает `@username` и записывает в `payload.mentions` только совпавших участников текущего разговора (кроме автора).
- Несуществующие пользователи и пользователи вне чата остаются обычным текстом и не получают mention metadata.
- Добавлен API regression test на успешное упоминание участника, исключение постороннего и запрет просмотра списка участников не-членом.
- Версия Android поднята до `1.0.0+134`.

## Проверки

- `pytest -q backend/tests/test_api.py scripts/tests`: 60 passed, 2 subtests passed.
- `python -m compileall -q backend/app backend/tests bot scripts`: passed.
- `python scripts/validate_assets.py`: 231/231 assets referenced.
- `python scripts/validate_dart_modules.py`: 15 Dart part modules structurally valid.
- Release preflight: 6 внешних/релизных ворот ещё не подтверждены.

## Ограничения

- Адресные push-уведомления о mention ещё не реализованы; mention metadata уже присутствует в сообщении.
- Подсветка упоминаний и переход к профилю по нажатию ещё не реализованы.
- Flutter SDK отсутствует в рабочей среде: `flutter analyze`, `flutter test` и сборка APK не выполнялись.
- Production backend, Firebase credentials и ручная проверка на двух Android-устройствах не предоставлены.
