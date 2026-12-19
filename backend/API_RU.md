# PlyrGram 1.0.0 — API reference

Все приватные маршруты требуют `Authorization: Bearer <access_token>`. Токен выдаётся после проверки одноразового пятизначного кода.

## Auth / account
- `GET /public/config`, `GET /health`
- `POST /bot/identities` — внутренний PlyrGram ID; требует `X-Bot-Secret`.
- `POST /auth/code/request` — запрос кода на внутренний ID; сервер доставляет его через настроенного PlyrGram Telegram-бота.
- `POST /auth/register/complete`, `POST /auth/code/verify` — регистрация/вход после проверки кода.
- `GET /me`, `PATCH /me` — профиль.
- `GET /me/sessions`, `DELETE /me/sessions/{session_id}` — сеансы.
- `POST /devices/push-token`, `DELETE /devices/push-token`, `GET /devices` — регистрация, удаление и список push-токенов устройств. Сами FCM/APNs-уведомления пока не отправляются; endpoint хранит токен для следующего этапа интеграции. Список устройств никогда не возвращает секретный токен.
- `POST /auth/logout`.
- `GET /me/privacy`, `PATCH /me/privacy`.
- `GET /me/blocked`, `POST /me/blocked`, `DELETE /me/blocked/{username}`.
- `GET /contacts`, `POST /contacts`, `DELETE /contacts/{username}`.

Код одноразовый, хранится в виде HMAC-хеша, действует 5 минут, ограничен числом попыток и серверным cooldown. Внутренний ID не является телефонным номером и не принимает SMS/звонки.

## Users / search / reports
- `GET /users/search?q=...` — поиск пользователей, исключает взаимные блокировки.
- `GET /search/messages?q=...` — поиск по доступным чатам, исключает удалённые сообщения и диалоги с заблокированными пользователями.
- `POST /reports` — жалоба на пользователя.
- `GET /creator/reports?status=pending|reviewed|dismissed|all` — только Creator.
- `PATCH /creator/reports/{id}` with `action=review|dismiss|ban` — только Creator.
- `PATCH /creator/users/{username}/verified` with `verified` — выдача/снятие синей галочки, только Creator.
- `PATCH /creator/users/{username}/ban` with `banned` and `reason` — блокировка/разблокировка, только Creator.

Права Creator проверяются сервером по переменной `CREATOR_USERNAME`; скрытие кнопки в интерфейсе не является защитой.

## Chats
- `GET /chats?folder=...` — список, включая unread count и per-user preferences.
- `POST /chats/direct`, `POST /chats/group`, `POST /chats/saved`.
- `GET /chats/{id}/messages`, `POST /chats/{id}/messages`.
- `GET/POST /chats/{id}/scheduled-messages` — список и создание отложенных текстовых сообщений; дата должна содержать часовой пояс, отправка планируется минимум за минуту и максимум за год.
- `DELETE /scheduled-messages/{scheduled_message_id}` — отмена собственного сообщения, пока оно ожидает отправки.
- `PATCH /messages/{id}`, `DELETE /messages/{id}`, `POST /messages/{id}/reactions`.
- `POST /messages/{id}/forward` with `target_chat_id` — пересылает текстовое сообщение.
- `GET /chats/{id}/settings`, `PATCH /chats/{id}/settings` — pin/mute/archive/custom folder.
- `POST /chats/{id}/read` — отметка прочтения.
- `GET /chats/{id}/members`, `POST /chats/{id}/members`.
- `DELETE /chats/{id}/members/{username}`, `PATCH /chats/{id}/members/{username}/role`.
- `PATCH /chats/{id}` — переименование группы.
- `GET /chats/{id}/pins`, `POST /chats/{id}/pins/{message_id}`, `DELETE /chats/{id}/pins/{message_id}`.
- `WS /ws/chats/{id}` — WebSocket; первым JSON-сообщением передать `{"token":"..."}`.

## Public channels
- `POST /channels` — создать публичный канал с уникальным username.
- `GET /channels/search?q=...`
- `POST /channels/{id}/subscribe`, `DELETE /channels/{id}/subscribe`
- Канал отображается как чат. Писать и загружать вложения могут только администраторы; подписчики читают.

## Attachments and stories
- `POST /chats/{id}/attachments` — multipart field `upload`; PNG/JPEG/WebP/PDF/UTF-8 text up to 15 MiB.
- `GET /attachments/{attachment_id}` — скачать; сервер повторно проверяет членство.
- `GET /stories`, `POST /stories`, `POST /stories/media`.
- `POST /stories/{id}/view`, `GET /stories/{id}/views`, `GET /stories/{id}/media`, `DELETE /stories/{id}`.
- `POST /stories/{id}/reaction` with `emoji` from the existing safe reaction allow-list. A user has at most one reaction per story; sending the same emoji again removes it, another emoji replaces it.
- `POST /stories/{id}/reply` with `content` (1–500 chars). Creates/reuses a direct chat with the story owner and sends a message referencing the story. Own/private/expired/blocked stories cannot be replied to.
- `GET /stories` includes `reaction_counts` and the current user's `my_reaction`.
- Story media accepts PNG/JPEG/WebP up to 15 MiB and MP4 up to 50 MiB.
- Visibility: `everyone` or `only_me`; stories expire after 24 hours.

Файлы хранятся в Docker volume `plyrgram_uploads`; имена хранения генерируются сервером.

## Gifts, collectibles and marketplace
- `GET /gifts`, `POST /gifts/purchase`, `POST /chats/{id}/gifts`, `GET /wallet`, `GET /gifts/transfers`.
- `GET /me/collection` возвращает только активные экземпляры владельца.
- `POST /collectibles/craft` принимает `collectible_ids` из 1–4 уникальных ID. Сервер проверяет владельца, активный статус и отсутствие активного объявления; выбирает подарок следующей редкости от самого низкого уровня входов; одной транзакцией помечает входы `consumed`, создаёт результат и записывает `gift_craft_events`. Крафт гарантирован и не списывает Stars.
- `PATCH /collectibles/{id}/style` сохраняет фон и узор.
- `POST /collectibles/{id}/wear`, `GET /me/featured-gift`, `DELETE /me/featured-gift` управляют подарком в профиле.
- `POST /collectibles/{id}/transfer`, `GET /collectibles/{id}/history`.
- `POST /collectibles/{id}/upgrade` — дополнительное изменение атрибутов за 50 тестовых Plyr Stars (отдельно от крафта).
- `GET /marketplace/listings`.
- `POST /collectibles/{id}/list` — минимальная цена 125 тестовых Plyr Stars.
- `DELETE /marketplace/listings/{listing_id}`.
- `POST /marketplace/listings/{listing_id}/buy` — транзакционно обновляет тестовые балансы и владельца, комиссия 0%.

`Plyr Stars` — немонетарные тестовые баллы. Collectibles — серверные записи, не blockchain NFTs и не crypto assets. Real payments, cash-out and blockchain transfers are not implemented.

Plyr Stars — немонетарные тестовые баллы. Collectibles — серверные записи, не blockchain NFTs и не crypto assets. Real payments, cash-out and blockchain transfers are not implemented.

## Deployment / current limitations
Production backend requires a non-default JWT secret, PostgreSQL, explicit CORS origins, `BOT_API_SECRET`, Telegram bot token and bot username. Set `CREATOR_USERNAME` to the account that should own Creator controls. `UPLOAD_DIR` must be backed by persistent storage.

This is a pre-release API, not proof of a released product. Audio/video calls are excluded from 1.0.0; voice messages are separate. Push delivery still needs Firebase credentials and device verification. E2E secret chats have server groundwork only; the Flutter cryptographic client and key verification are not implemented. Full bot/mini-app runtime and Premium subscription/payment systems are not implemented. Flutter build and Android device testing remain required.

## Комментарии каналов и архив историй (v13)

- `GET /channels/{channel_id}/posts/{post_id}/comments` — получить комментарии публикации. Требуется членство в канале.
- `POST /channels/{channel_id}/posts/{post_id}/comments` — добавить комментарий: `{ "content": "...", "parent_comment_id": null }`. `content` 1–1000 символов; поле `parent_comment_id` необязательно для ответа в ветке.
- `DELETE /channels/{channel_id}/posts/{post_id}/comments/{comment_id}` — мягко удалить собственный комментарий; администратор канала также может удалять комментарии. Удалённая запись остаётся в ветке с текстом «Комментарий удалён».
- Создавать и читать комментарии могут только участники/подписчики. Сервер проверяет принадлежность публикации каналу и принадлежность родительского комментария той же публикации.
- `GET /stories/archive` — приватный архив собственных историй с истёкшим 24-часовым сроком, количеством просмотров и сведениями о медиа.
- `GET /stories/{story_id}/media` для истёкшей истории разрешён только её владельцу; для остальных пользователей истёкшее медиа по-прежнему скрыто.

## Секретные личные чаты — серверная основа (v18, не production E2E)

- `POST /chats/{conversation_id}/e2e/keys` — зарегистрировать публичный identity key устройства, signed prekey и подпись. Приватные ключи запрещено отправлять на сервер.
- `GET /chats/{conversation_id}/e2e/keys` — получить публичные ключи устройств участников личного чата.
- `POST /chats/{conversation_id}/encrypted-messages` — сохранить и разослать opaque envelope с `nonce` и `ciphertext`. Только личные чаты, только зарегистрированные устройства.
- `GET /chats/{conversation_id}/messages` возвращает encrypted envelope как обычный message type `encrypted`; клиент должен расшифровать его локально.

Ограничения v18: мобильное шифрование/дешифрование не подключено; клиентская проверка signed-prekey signature и fingerprint не реализована; нет key transparency, Double Ratchet, forward secrecy и полноценного multi-device key distribution. Серверный каталог ключей сам по себе не защищает от подмены ключа сервером. Не считать функцию готовым E2E до клиентской реализации, проверки fingerprint между собеседниками и независимого security review.

### История улучшений подарков

`GET /collectibles/craft-history?limit=50` — возвращает последние операции улучшения только текущего аккаунта. `limit` автоматически ограничивается диапазоном 1–100. Для каждой операции возвращаются входные ID/серийные номера, переход редкости, результат и признак активности результата. История не удаляется при последующей продаже или передаче предмета.

## Scheduled messages

Отложенные сообщения сохраняются на сервере и отправляются фоновым диспетчером после наступления `scheduled_at`. Диспетчер проверяет членство автора в чате и права администратора канала перед отправкой; после отправки создаётся обычное сообщение, событие рассылается через WebSocket, push отправляется через существующий FCM-контур. Сейчас диспетчер рассчитан на один экземпляр backend (Docker запускает один Uvicorn worker). До масштабирования на несколько реплик нужно добавить распределённую блокировку/очередь, иначе возможна повторная обработка одного задания.

## Отчёты о прочтении сообщений

- `POST /chats/{conversation_id}/read` сохраняет позицию прочтения для счётчиков непрочитанных сообщений.
- Если `read_receipts=true` в `PATCH /me/privacy`, сервер рассылает участникам WebSocket-событие `read_receipt` с ID читателя и последним прочитанным ID сообщения.
- `GET /chats/{conversation_id}/messages` добавляет к собственным сообщениям поле `read_by` — список участников, чьё прочтение доступно отправителю.
- Если пользователь отключил отчёты, его позиция прочтения не попадает в `read_by` и событие не рассылается. Счётчик непрочитанных сообщений продолжает обновляться.
- В групповом чате `read_by` позволяет показывать число участников, прочитавших сообщение; текущий интерфейс использует двойную отметку при наличии хотя бы одного читателя.


## Импорт наборов стикеров Telegram (v41)

- `POST /stickers/import-telegram` — принимает `pack_url` формата `https://t.me/addstickers/<short_name>` или `https://t.me/addemoji/<short_name>`. Сервер получает публичный набор через Telegram Bot API; для этого на сервере должен быть настроен `TELEGRAM_BOT_TOKEN`. Импорт ограничен 120 элементами и 20 МБ на набор.
- Поддерживаемые форматы: статические WEBP, анимированные TGS (gzip/Lottie JSON) и видео WEBM. Для файлов проверяются сигнатура, структура TGS и лимиты размера.
- `GET /stickers/packs` — список установленных пользователем наборов.
- `DELETE /stickers/packs/{pack_id}` — удалить свой импортированный набор.
- `POST /chats/{conversation_id}/stickers/{item_id}` — отправить стикер из собственного набора.
- `GET /stickers/items/{item_id}` — получить файл; владелец набора или участник чата, в котором этот стикер был отправлен.

Импортируемые наборы хранятся в личной библиотеке установившего пользователя. Это не означает автоматическое копирование всего каталога Telegram в PlyrGram; права на содержимое сторонних наборов должен учитывать пользователь, который их импортирует.

## Стикеры: избранное и недавние (v42)

- `GET /stickers/preferences` — возвращает `favorites` и `recent` для текущего аккаунта.
- `PUT /stickers/preferences` — атомарно заменяет оба списка. Максимум 200 избранных и 50 недавно использованных элементов.
- Допустимые ключи: встроенные `assets/plyrgram/stickers/sticker_01.png`–`sticker_80.png` и `remote:<item-id>` для стикеров из установленных наборов текущего пользователя.
- Списки синхронизируются на уровне аккаунта; клиент сохраняет локальный кэш для офлайн-доступа.
- Миграция: `0008_sticker_preferences`.
