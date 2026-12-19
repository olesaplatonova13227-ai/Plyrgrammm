# PlyrGram 1.0.0 — актуальный статус проекта (19.12.2026, v28)

Продолжается существующий проект, актуальная рабочая версия — v30. Стек: Flutter + FastAPI + PostgreSQL + Telegram bot + Docker. Flutter-клиент разделён на feature-модули; основной экран переписки использует серверный API/WebSocket, а черновики хранятся на аккаунте и восстанавливаются между устройствами. Звонки/видеозвонки исключены по решению владельца; голосовые сообщения остаются. Серверная основа E2E добавлена, но клиентского шифрования и проверки ключей ещё нет, поэтому функцию нельзя выдавать за готовые секретные чаты.

В v39 каталог графики расширен до 487 изображений: 246 emoji/reaction images и 80 стикеров; в чате доступны категории эмодзи, а backend проверяет допустимые пути изображений. Проверки текущего пакета: 64 теста, Python compileall и asset validation 487/487. Flutter analyzer и APK build не запускались: Flutter SDK в среде подготовки отсутствует. См. `V39_PROGRESS_RU.md`, `ASSETS_UPDATE.md`, `STAGES_1_7_STATUS_RU.md` и `RELEASE_CHECKLIST_RU.md`.

---

# PlyrGram 1.0.0 — текущее состояние pre-release

> Последнее обновление: 19 декабря 2026 года, пакет v28. Это pre-release; публичный APK ещё не собран и не проверен на устройстве.
> Работа продолжается от последнего существующего архива PlyrGram v27; исходный проект и графические ресурсы сохранены.
> После авторизации основная вкладка «Чаты» в `MainShell` использует серверный `_OnlineDashboard` и API `/chats`; legacy `ChatsPage` остаётся неиспользуемым demo-кодом.
> Последняя локальная проверка: 49 backend-тестов и 3 Android preparation tests прошли; Alembic migration проверена на чистой SQLite test DB; Python compileall и проверка ресурсов (231/231) успешны.
> Stories поддерживают полноэкранный просмотр текста/фото/MP4, просмотры, удаление, emoji-реакции и ответы, создающие сообщение в личном чате автора.
> Flutter analyze и APK-сборка в этой среде не запускались: Flutter SDK отсутствует. Полный pre-release статус — `STAGES_1_7_STATUS_RU.md`.
> Подробная таблица незавершённых работ: `STAGES_1_7_STATUS_RU.md`.


# Plyrgram

Starter monorepo: Flutter mobile UI, FastAPI backend, Telegram bot starter, and GitHub Actions APK workflow.

## Build APK
Push to GitHub, open Actions → Build Android APK → Run workflow. Download `plyrgram-release-apk` after a successful run.

The workflow generates Android platform files with Flutter, runs the analyzer, builds a release APK, and attaches its SHA-256 checksum. The backend Docker image runs Alembic migrations before starting Uvicorn; Docker Compose includes PostgreSQL, Redis and Caddy.

## Safety and scope
The displayed +7-style Plyrgram ID is an internal app identifier only, not a real phone number. It cannot receive SMS or calls and is not a Telegram login number. No Telegram login codes are used. Plyr Stars are test-only points; no real payments, withdrawals, or crypto are included.

The bot below uses in-memory demo storage and is not production-ready. The backend verification endpoint is scaffolded but needs a secure bot delivery worker before use. Configure `JWT_SECRET` before deployment. Use PostgreSQL, HTTPS, rate limiting, and secure secret management for production.


## Gifts, collectibles and upgrade flow

В v28 добавлены карточки подарков в чате, анимированная распаковка с сохранением в локальную демо-коллекцию, поиск/фильтры подарков, фильтры маркетплейса и подтверждение покупки. Визуальные ориентиры документированы в `TELEGRAM_VISUAL_REFERENCES_RU.md`.

For a signed-in account configured against the PlyrGram API, the gift system uses the server as the source of truth:
- 35-entry catalog, rarity filters, and virtual Plyr Stars pricing.
- Purchases create server-owned collectible instances with serial numbers and style indices.
- Craft/Upgrade accepts **1–4 gifts**; one gift is enough to start. The next rarity is selected from the lowest rarity among the inputs, the transaction is atomic, and consumed inputs are retained in the audit history.
- A craft result reveal animation, floating collectible figurines, rarity backgrounds and 30 patterns.
- Wear/pin a gift on the profile, remove it from the profile, transfer it to another user, or list/buy/cancel a marketplace offer. Marketplace commission is 0%; minimum ask price is 125 test Stars.
- 16 separate original 3D figurine illustrations are shared across the store, collection cards, item detail, crafting animation and profile preview.

The local SharedPreferences collection remains a fallback demo when no API session is connected. Plyr Stars are test points only; collectibles are PostgreSQL records, not blockchain NFTs. Real-money top-ups, crypto wallets, blockchain minting and chance-based item loss are not enabled. The ShuzoGram reference guided the interaction flow; PlyrGram uses its own artwork and implementation.

## Additional feature areas

Added original UI prototypes for:
- Plyrgram Premium preview and benefit list.
- Sticker pack browser with install/remove toggles and emoji preview.
- Chat reaction picker preview, animated-reaction setting, and Stars reaction placeholder.
- Giveaway list and create-flow explanation.
- Plyr Stars wallet with demo balance and transaction history.

All state is currently in-memory and resets when the app restarts. These screens are not a
complete clone of Mechagram. The APK inventory confirms resource families for gifts, Stars,
wallet/Gram, premium, stickers, reactions, transfer/sell, gift pause/play, sorting, and giveaway
assets. It does not expose every server-side capability or guarantee that every asset maps to an
active feature. No proprietary APK source code or assets are copied.


## Account and community screens

New screens:
- Profile editor with demo avatar selector, display name, username and bio.
- Privacy and security settings (visibility, read receipts, local passcode toggle).
- Language selection preview.
- Help/FAQ page.
- Group and channel creation forms with public/private and comments settings.

These settings/forms are currently local UI prototypes. They do not yet create server-side
groups/channels, enforce privacy, or change the app's actual localization.


## Chat workflow additions

- Chat folders: All, Personal, Groups, Channels, Archive.
- Long-press chat actions: pin/unpin, archive/unarchive, mark read demo.
- Pinned message banner in an open chat; long-press a message to pin it.
- Composer microphone action creates a clearly labeled sample voice-message item.
- Attachment menu adds demo placeholders for photo, file and location.

These are local UI demonstrations. Voice recording/playback, media picker, real geolocation,
message persistence, cloud sync and server-side archive/folder behavior are not implemented.


## Version 0.7.0–0.12.0 feature tranche

This source bundle advances the UI prototype with:
- 0.7.0: chat media/files/links gallery tabs.
- 0.8.0: call history rows and a demo audio/video call screen with local controls.
- 0.9.0: group member list, add-member form and role selector.
- 0.10.0: message search, reply, edit, delete and pin actions.
- 0.11.0: notification preference screen for messages, groups, calls, gifts, previews and sounds.
- 0.12.0: appearance preview with accent palette and text scaling.

All these additions are UI prototypes. Real media selection, file transfer, voice/video transport,
server-managed groups and roles, push notifications, persisted preferences, and live theme
application require platform permissions and backend integration.


## Stories media update

Stories UI now offers text or media publication, audience selection (everyone / only me), and file picking for PNG/JPG/JPEG/WebP/MP4. Uploads use the authenticated Stories media API. The current story dialog displays media metadata but is not yet a full media player.

## Version 0.13.0–0.15.0

- **0.13.0 — Message tools:** local scheduled-message list, create/delete demo entries, and a drafts preview.
- **0.14.0 — Profile sharing and safety UI:** profile QR presentation, profile-link placeholder, and a local blocked-users list.
- **0.15.0 — Devices and data:** active-session overview, sign-in notification and draft-sync switches, and an export-preview flow.

These screens are prototype UI only. The QR pattern is decorative and is not a scannable account code. Scheduled delivery, draft sync, account blocking, real device/session management, and data export require authenticated backend services and persistent storage.


## Home screen profile avatar update

The main Chats screen now has a circular profile avatar button in the header. Tapping it opens the profile editor. It uses a built-in person icon as the default avatar; selecting and saving a real photo still needs image-picker and persistence integration.


## Version 0.16.0 — Animated gifts and chat gifting

- Expanded the original Plyrgram gift catalog to 25 original gift designs.
- Added procedural collectible artwork with 12 gradient NFT-style backgrounds and 30 selectable patterns.
- Added a customization screen for each owned collectible, with live preview and save.
- Added animated collectible cards and reveal scaling.
- Added gift sending from inside a chat, priced in the shared local demo Plyr Stars balance.
- Added animated message entry and quick message reactions.

**Limitations:** the catalog artwork and UI are original Plyrgram designs, not copied Mechagram/Telegram assets. Purchases, gifts, chats, reactions, and collection changes remain local demo state; they are not delivered to another account, are not persisted to a server, and do not mint blockchain NFTs. Real multi-device messaging and gifting require authenticated backend APIs, persistent database transactions, and push/realtime delivery.


## Version 0.17.0 — expanded original gift catalogue and reveal animations

- Expanded the catalogue to 35 original Plyrgram gift designs.
- Expanded collectible customization to 20 gradient backgrounds and 30 original image patterns.
- Added a continuously floating/tilting collectible presentation and a tap-to-open gift reveal dialog.
- Made chat gift cards interactive; a gift chosen in the chat composer appears as a gift message.
- Retained message sending, reply/edit/delete/pin, reactions and chat gift composer.
- Updated the Android build workflow to use `flutter analyze --no-fatal-infos lib`.

The inspected Mechagram APK contains a number of gift/Stars-related resource families and a small set of local model assets, but its complete server-delivered gift catalogue is not embedded as a simple list in the APK. Plyrgram's 35 designs, backgrounds, patterns and animations are independently authored approximations; no Mechagram/Telegram proprietary artwork or source code is copied.

All chat, message, wallet, gift, collection, send, transfer, sale and customization behavior remains local demo state. Messages and gifts do not reach other users. These screens do not create real blockchain NFTs, tokens or monetary balances. Actual multi-user delivery requires a backend, authenticated accounts, database persistence and realtime messaging.


## Historical milestone — early PlyrGram 1.0.0 prototype (superseded by current v25)

- Set app/package version to `1.0.0+100`.
- Added a gift-send confirmation dialog with collectible preview, rarity and virtual Stars price before a local gift is added to the open chat.
- Preserved the 35 original gift designs, 20 NFT-style gradient backgrounds, 30 original image patterns, animated gift artwork/reveal, chat messaging UI, reactions, replies, edit/delete/pin controls, profile, contacts, calls and settings.
- Cleaned up the GitHub Actions analyzer command so it runs once with `--no-fatal-infos`.

**Release scope:** 1.0.0 is a first public-prototype milestone, not a production multi-user messenger. Messages, gifts, wallet balance, collection, groups, calls and settings are local/demo state. There is no connected account service, realtime delivery, push notification service, real calling transport, payment processing, blockchain/NFT minting or cloud persistence. Do not treat demo Plyr Stars as money or transferable tokens. The app must be built and tested on Android before distribution.


# Plyrgram 1.0.1 — server connection milestone

This update adds a deployable FastAPI service and a new **cloud icon** on the Chats screen. Open that icon to enter the online area, set the API URL, register or sign in, search for another username, open a direct conversation, exchange persisted messages in real time, send server-accounted gifts, browse your received collection, customize its background/pattern, and transfer an item to another account.

## What the backend now does

- Registration/login by app-only PlyrGram ID and one-time five-digit code delivered by the PlyrGram Telegram bot; signed 14-day bearer tokens. There is no email/password login endpoint.
- Profile read/update and username search.
- Direct conversations and group-conversation API creation, group administrators/member roles, member management and pinned messages.
- Public channels with unique usernames, search, subscribe/unsubscribe and server-enforced admin-only publishing.
- Persistent messages, edit/delete API routes and reactions.
- Securely stored chat attachments: PNG, JPEG, WebP, PDF and UTF-8 text up to 15 MiB, with authenticated membership-only downloads.
- WebSocket live message and reaction events. The WebSocket authenticates with its first frame, not a token in the URL.
- Server-side catalogue of 35 original PlyrGram gifts.
- Transactional test-Star purchases, gift transfer history and receiver collectible records.
- Server-owned collection, atomic 1–4 gift crafting, serial numbers, crafting audit history, background/pattern customization and internal transfer between accounts.
- Wear/profile showcase, removal from profile, and server marketplace listings/buy/cancel with 0% fee.
- Authenticated data-export JSON endpoint.
- Docker + PostgreSQL + Caddy HTTPS reverse-proxy deployment files, including a persistent Docker volume for attachments.

## Deployment (requires your own server and domain)

1. Copy `.env.example` to `.env` on the server. Do not upload `.env` to GitHub.
2. Set `POSTGRES_PASSWORD` to a unique database password.
3. Set `JWT_SECRET` to a random secret of at least 32 characters (for example, generate one on the server with `openssl rand -hex 32`). Never paste this secret into a chat or commit it to the repository.
4. Set `API_DOMAIN` to a domain whose DNS A/AAAA record points to the server. Allow inbound ports 80 and 443.
5. Run `docker compose up -d --build` from the repository root.
6. Check `https://YOUR_DOMAIN/health`; it should return `ok: true`.
7. In Plyrgram open Chats → cloud icon → set the API URL to `https://YOUR_DOMAIN` → Save address → register an account.
8. Create a second test account on another device to test messaging and gift delivery between users.

Caddy automatically handles TLS certificates when the domain resolves to the server and ports 80/443 are reachable. WebSocket connections are proxied automatically.

## What is connected vs. what is not

**Connected when the API is deployed:** app-ID/OTP accounts, profile name/bio updates, direct and group chat history, group roles and member management, pinned messages, public channel discovery/subscriptions/admin-only publishing, live text/reaction events, server-side attachment upload/download, test-Star deductions, gifts, gift history, collection ownership records, collectible styles, internal collectible transfers, and account data export.

**Not implemented or not externally verified:** actual blockchain minting, crypto wallets, real-money payments/top-ups, public external NFT auctions, confirmed Firebase push delivery, client-side E2E encryption and key verification, bot/mini-app runtime, password reset/recovery, complete moderation tooling, and production abuse/rate-limit operations. Audio/video calls are explicitly excluded from the 1.0.0 scope; voice messages remain. Stories and channel comments are implemented in the online backend/UI. The internal PlyrGram marketplace is implemented but uses test Stars and is not an external marketplace. The word “collectible” is intentional: these objects are server database records, not on-chain NFTs. Plyr Stars are non-monetary test points only and cannot be purchased or withdrawn.

## Test status

The backend suite currently contains 48 API tests covering OTP, chats, realtime events, gift purchases/crafting/ownership and marketplace, group roles/pins, channels, stories, attachment authorization and security checks. Android preparation tests: 3 passed. Python source compilation and asset validation passed. Flutter/Dart SDK is unavailable in this preparation environment, so `flutter analyze`, `flutter test` and APK compilation have not been run here; execute the GitHub Actions workflow before installing an APK.


## Asset library update — 1.0.0

The app now bundles 487 image assets across icons, gifts, stickers, avatars, illustrations, emoji/reactions, chat wallpapers and collectible patterns. Settings includes an asset library page that previews every bundled image. The chat emoji picker exposes the bundled categories; the library is still a local asset browser and does not imply every image is used by a production feature.


## 1.0.0 pre-release development — group administration and channels

The authenticated online area now includes server-side group management:
- The creator of a group becomes its first administrator.
- Administrators can rename a group, add members, remove members, and promote or demote other members.
- Members can view the member list and leave a group.
- A group must retain an administrator when an admin tries to leave while other members remain.
- Group administrators can pin messages; members can view and unpin pinned messages only when the server authorizes them.
- Pin records are persisted in the database and returned through `/chats/{id}/pins`.

Public channels are now separate server entities:
- Create a channel with a unique public `@username`, title and description.
- Find public channels by title or username.
- Subscribe and unsubscribe.
- Only channel administrators can publish; subscribers can read the message history.
- Channel metadata and subscriber information appear in the online chat list.

The Online area exposes create/search channel actions and group-management controls. These capabilities are available when the FastAPI service is deployed and the user is signed in.

**Current limitations:** channel comments, broadcast scheduling, paid subscriptions, posts with media, channel analytics and moderation tools remain unimplemented. This tranche is API-backed; it does not turn the entire main demo chat list into cloud chats.


## 1.0.0 pre-release development — file attachments and synced profile

The API now supports chat attachments:
- Upload endpoint: `POST /chats/{id}/attachments` (multipart field `upload`).
- Supported types are detected from file contents: PNG, JPEG, WebP, PDF and UTF-8 plain text.
- Maximum file size is 15 MiB.
- Stored files use random server-side names; user-provided filenames are sanitized.
- Attachments are recorded as chat messages and broadcast through WebSocket.
- Download endpoint: `GET /attachments/{attachment_id}`; the requester must still be a member of the original conversation.
- Upload storage is persisted in the `plyrgram_uploads` Docker volume across container restarts.
- Channel uploads are restricted to channel administrators.

The Online profile card now opens an editor for display name and bio. Changes are persisted through the authenticated `/me` endpoint.

The Online chat composer now has a file-picker button. It filters to supported extensions, enforces the 15 MiB client limit, uploads the selected file and renders a downloadable attachment card. Tapping the card retrieves the file with the authenticated API and opens the platform save-file dialog. Flutter build verification is still pending.


## Stories API (1.0.0 development)

The backend now includes persistent text-based Stories:
- `GET /stories` — active story feed (24-hour expiry).
- `POST /stories` — publish a story with caption and one of 8 background styles.
- `POST /stories/{story_id}/view` — record a viewer once.
- `GET /stories/{story_id}/views` — owner-only viewer list.
- `DELETE /stories/{story_id}` — owner-only deletion.

This is a backend milestone, not a finished Stories screen. Photo/video upload, audience/privacy controls, replies, reactions, and archive are still outstanding.


## 1.0.0 pre-release development — chat organization and forwarding

- Per-user chat preferences are stored server-side: pin, mute, archive and custom folder name.
- `/chats?folder=...` filters All, Personal, Groups, Channels, Pinned, Archive and custom folder names. Archived chats are excluded from All.
- `/chats/{id}/settings` reads and updates an individual user's preferences without affecting other members.
- `/chats/{id}/read` records the latest message ID seen by the current user. `/chats` calculates unread counters independently for each member and excludes that member's own messages.
- The Online chat list now exposes folder filters and per-chat actions for pin/mute/archive/custom folder. Unread count appears beside chat title.
- Opening an Online chat marks its history read; new live messages trigger a read update while that chat is open.
- `POST /messages/{id}/forward` forwards text messages between chats only if the user can read both the source and target. The original sender is recorded in payload metadata; forwarded messages are broadcast to the target chat in real time. Target channels still require admin role.
- The Online message action sheet includes a Forward action and labels forwarded messages.

**Current forwarding limitation:** only text messages can be forwarded. Attachments, stickers and gifts cannot yet be forwarded as native message types.


## 1.0.0 pre-release development — media stories

- Stories can now be text-only or include one image/video file.
- Upload accepts PNG, JPEG, WebP images up to 15 MiB and MP4 video up to 50 MiB.
- Media is stored with randomized server-side names in the persistent Docker upload volume.
- Stories expire after 24 hours, appear in the authenticated feed, can be marked viewed and deleted by their owner.
- The Online dashboard supports text and photo/video story creation. Image stories open in a full-screen viewer; MP4 stories use the native Flutter video-player plugin with play/pause and scrub controls.
- Media routes require an authenticated account and return no file for expired/deleted stories.

**Current story limitations:** each story contains one media file; no multi-segment stories, music overlays, stickers-on-video, reactions/replies, audience privacy lists, or story archive. The feed is currently visible to all authenticated users.


## 1.0.0 pre-release — этапы 1–7, дополнительная интеграция

- Добавлены серверные пользовательские настройки чатов: закрепление, беззвучный режим, архив и папки; Online UI показывает фильтры и действия.
- Добавлены непрочитанные счётчики и отметка о прочтении для Online чатов.
- Добавлена пересылка текстовых сообщений между доступными чатами.
- Добавлены жалобы пользователей и защищённая панель создателя: просмотр жалоб, проверка, отклонение, блокировка/разблокировка и выдача/снятие синей галочки. Доступ определяется серверной переменной `CREATOR_USERNAME`.
- Добавлено личное «Избранное» на сервере.
- Добавлены фиксированные объявления маркетплейса: минимум 125 тестовых Plyr Stars, 0% комиссия, покупка атомарно списывает Stars у покупателя, начисляет продавцу полную сумму и меняет владельца; отмена и повторная публикация поддерживаются.
- Добавлено случайное улучшение коллекционного предмета за 50 тестовых Stars с записью истории.
- В Online-композере подключены вложения PNG/JPEG/WebP/PDF/TXT и сохранение скачанного файла.
- Последняя проверка backend: 26 тестов пройдены; Python compileall, YAML и проверка ресурсов пройдены.
- Flutter SDK отсутствует в среде подготовки: анализ Dart и сборка APK не подтверждены.


## Решение по звонкам (18.12.2026)

Звонки и видеозвонки исключены из PlyrGram по решению владельца проекта. Удалены экран звонков, кнопки аудио-/видеовызова, демонстрационный экран, Flutter WebRTC-зависимость и серверный WebSocket-сигналинг. Звонки не входят в критерии первого релиза. Голосовые сообщения (запись/воспроизведение) остаются отдельной функцией и не удаляются.

## Последнее продолжение проекта

Текущий архив продолжения: **v26**. В v26 добавлен приватный API истории улучшений подарков `GET /collectibles/craft-history`. Номер приложения остаётся `1.0.0+100`: внутренний номер пакета продолжения не меняет публичную версию APK автоматически.

Проверки текущего архива: backend + Android preparation — 52 passed; Python compileall — passed; asset validation — 231/231. Flutter SDK в среде отсутствует, поэтому Android APK не собран и ручная проверка устройства не подтверждена.


## v27 — аудит загруженного ShuzaGram APK

- Проанализирован файл `ShuzaGram-12-9-1(2).apk` как бинарный APK-пакет.
- Добавлен `REFERENCE_APK_AUDIT_RU.md`: структура, количество файлов, типы ресурсов и назначение основных групп.
- APK используется как функциональный/архитектурный ориентир. Его DEX-библиотеки и графические ресурсы не переносятся в PlyrGram; клиент продолжает использовать собственный код и оригинальные PlyrGram-ресурсы.
- Проверки после обновления: backend 49/49, Android preparation 3/3, compileall и assets 231/231. Flutter analyzer/APK и проверка на реальном устройстве всё ещё требуют GitHub Actions/Android.
