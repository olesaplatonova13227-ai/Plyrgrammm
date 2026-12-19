# PlyrGram v35 — профили пользователей

## Реализовано

- Добавлен `GET /users/{username}`.
- Публичный профиль возвращает имя, username, описание, avatar_id и статус верификации.
- Внутренний идентификатор не раскрывается по умолчанию и подчиняется настройке `show_internal_id`; владелец видит собственный ID.
- Фото профиля учитывает `show_profile_photo`.
- Добавлены признаки `is_contact`, `is_self` и список общих групп (только тех, в которых состоят оба пользователя).
- Если один пользователь заблокировал другого, профиль по этому маршруту отвечает 404.
- Нажатие на участника в списке группы открывает профильную карточку.
- В карточке можно добавить/удалить контакт, открыть личный чат или заблокировать пользователя.
- Версия Android поднята до `1.0.0+135`.

## Проверки

- `python -m pytest -q backend/tests/test_api.py scripts/tests`: 63 passed, 2 subtests passed.
- `python -m compileall -q backend/app backend/tests bot scripts`: passed.
- `python scripts/validate_assets.py`: 231/231 assets referenced.
- `python scripts/validate_dart_modules.py`: 15 Dart part modules structurally valid.
- `python scripts/release_preflight.py`: внешние релизные ворота по-прежнему требуют Flutter SDK, APK, production deployment, Firebase credentials и проверки на двух Android-устройствах.

## Ограничения

- Flutter SDK отсутствует в текущей рабочей среде, поэтому `flutter analyze`, `flutter test` и сборка APK не выполнялись.
- Профиль открывается из списка участников группы; переход по нажатию на автора сообщения и аватарки в других местах интерфейса ещё предстоит подключить.
- Фото пока выбирается из встроенного набора аватаров; загрузка пользовательской фотографии требует отдельного безопасного upload-flow.
