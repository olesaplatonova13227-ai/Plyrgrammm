# Настройка Firebase для PlyrGram (Android)

FCM-клиент и регистрация токена в API добавлены. Без конфигурации Firebase приложение продолжает работать, но удалённые push не доставляются.

## 1. Создать Firebase-проект

1. Открой Firebase Console: https://console.firebase.google.com/ и создай проект PlyrGram.
2. Добавь Android-приложение с package name, который workflow выводит в шаге `Configure Firebase for Android` (applicationId). Он должен совпадать символ в символ.
3. Скачай `google-services.json`. Не редактируй его вручную.
4. В GitHub репозитории открой Settings → Secrets and variables → Actions → New repository secret.
5. Имя секрета: `FIREBASE_ANDROID_CONFIG_BASE64`. Значение — Base64 от всего файла `google-services.json` (команда Linux/macOS: `base64 -w 0 google-services.json`; на macOS: `base64 google-services.json | tr -d '\n'`). Не публикуй сам файл или секрет в чате/коммитах.

## 2. Собрать APK

Запусти Actions → Build Android APK → Run workflow. Если секрет корректный, workflow добавит Google Services Gradle plugin и конфигурацию Firebase. Если секрета нет, APK всё равно соберётся, но FCM останется выключенным.

## 3. Настроить отправку с backend

1. В Firebase Console → Project settings → Service accounts создай приватный ключ сервисного аккаунта.
2. Сохрани JSON на сервере в `.env` как `FIREBASE_SERVICE_ACCOUNT_JSON` (однострочный JSON) или `FIREBASE_SERVICE_ACCOUNT_BASE64` (Base64 всего файла). Docker Compose передаёт эту переменную только API-контейнеру; секрет не должен попадать в Git или мобильный APK.
3. Установи обновлённые `backend/requirements.txt` и перезапусти API. Никогда не добавляй ключ в GitHub репозиторий или мобильный APK.
4. Отправь тестовое сообщение из одного аккаунта в другой, у которого зарегистрирован FCM-токен.

## 4. Текущее состояние

- Flutter: Firebase Core + Firebase Messaging SDK.
- При запуске запрашивается разрешение на уведомления; FCM-токен отправляется на `POST /devices/push-token` после входа и при обновлении токена.
- API умеет отвязывать токен через `DELETE /devices/push-token`; клиентский метод для выхода подготовлен.
- Нажатие на push пока не открывает конкретный чат; deep-link маршрутизация будет отдельным этапом.
- Backend: отправка FCM реализована через Firebase Admin SDK при наличии `FIREBASE_SERVICE_ACCOUNT_JSON` или `FIREBASE_SERVICE_ACCOUNT_BASE64`. Сервер отправляет уведомление участникам чата, исключает отправителя и чаты с отключёнными уведомлениями, удаляет недействительные токены. Без ключа функция безопасно отключена. Само наличие FCM-токена не означает доставку, пока секрет не настроен.
- iOS требует отдельной конфигурации APNs и `GoogleService-Info.plist`; этот workflow собирает только Android APK.
