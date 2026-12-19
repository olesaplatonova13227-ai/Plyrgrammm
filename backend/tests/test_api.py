"""Isolated API regression tests for the PlyrGram 1.0.0 backend starter."""
from __future__ import annotations

import os
import tempfile
import sys
from pathlib import Path
from datetime import datetime, timedelta, timezone

_BACKEND_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(_BACKEND_DIR))
_TEST_DIR = tempfile.TemporaryDirectory(prefix="plyrgram-api-tests-")
os.environ["DATABASE_URL"] = f"sqlite:///{Path(_TEST_DIR.name) / 'test.db'}"
os.environ["JWT_SECRET"] = "test-only-secret-for-plyrgram-api-tests-32-bytes-minimum"
os.environ["APP_ENV"] = "test"
os.environ["BOT_API_SECRET"] = "test-bot-api-secret-for-plyrgram-32-chars-min"

from fastapi.testclient import TestClient  # noqa: E402
from app.main import app  # noqa: E402
import app.main as api_module  # noqa: E402

client = TestClient(app)


def _register(username: str) -> dict[str, str]:
    # Seed test fixtures directly; public account creation is OTP-only.
    with api_module.SessionLocal.begin() as db:
        user = api_module.User(
            username=username.lower(),
            display_name=username.title(),
            password_hash="password-login-disabled",
        )
        db.add(user)
        db.flush()
        db.add(api_module.Wallet(user_id=user.id, test_stars=api_module.INITIAL_TEST_STARS))
        token = api_module.issue_token(user.id, db=db)
    return {"Authorization": f"Bearer {token}"}


def test_wav_voice_attachment_upload_and_download() -> None:
    alice = _register("voice_sender")
    bob = _register("voice_receiver")
    chat = client.post("/chats/direct", headers=alice, json={"username": "voice_receiver"})
    assert chat.status_code == 200
    chat_id = chat.json()["id"]

    # Minimal RIFF/WAVE header; server validates the audio container signature.
    wav = bytearray(48)
    wav[0:4] = b"RIFF"
    wav[4:8] = (40).to_bytes(4, "little")
    wav[8:12] = b"WAVE"
    wav[12:16] = b"fmt "
    wav[16:20] = (16).to_bytes(4, "little")
    wav[20:22] = (1).to_bytes(2, "little")
    wav[22:24] = (1).to_bytes(2, "little")
    wav[24:28] = (16000).to_bytes(4, "little")
    wav[28:32] = (32000).to_bytes(4, "little")
    wav[32:34] = (2).to_bytes(2, "little")
    wav[34:36] = (16).to_bytes(2, "little")
    wav[36:40] = b"data"
    wav[40:44] = (4).to_bytes(4, "little")
    upload = client.post(
        f"/chats/{chat_id}/attachments", headers=alice,
        files={"upload": ("voice_test.wav", bytes(wav), "audio/wav")},
    )
    assert upload.status_code == 200, upload.text
    payload = upload.json()["payload"]
    assert payload["content_type"] == "audio/wav"
    download = client.get(f"/attachments/{payload['attachment_id']}", headers=bob)
    assert download.status_code == 200
    assert download.content == bytes(wav)


def test_mp4_chat_attachment_upload_and_download(monkeypatch) -> None:
    sender = _register("mp4_sender")
    receiver = _register("mp4_receiver")
    chat = client.post("/chats/direct", headers=sender, json={"username": "mp4_receiver"})
    assert chat.status_code == 200
    storage = Path(_TEST_DIR.name) / "uploaded_mp4"
    monkeypatch.setattr(api_module, "UPLOAD_DIR", storage)

    # Minimal ISO-BMFF/MP4 signature. The API checks the ftyp container marker.
    mp4 = (24).to_bytes(4, "big") + b"ftyp" + b"isom" + b"\x00\x00\x02\x00" + b"isomiso2"
    upload = client.post(
        f"/chats/{chat.json()['id']}/attachments", headers=sender,
        files={"upload": ("clip.mp4", mp4, "application/octet-stream")},
    )
    assert upload.status_code == 200, upload.text
    payload = upload.json()["payload"]
    assert payload["content_type"] == "video/mp4"
    download = client.get(f"/attachments/{payload['attachment_id']}", headers=receiver)
    assert download.status_code == 200
    assert download.headers["content-type"].startswith("video/mp4")
    assert download.content == mp4


def test_health_and_auth_protection() -> None:
    health = client.get("/health")
    assert health.status_code == 200
    assert health.json()["ok"] is True
    assert client.get("/me").status_code == 401


def test_account_chat_gift_and_ownership_flow() -> None:
    alice = _register("qa_alice")
    bob = _register("qa_bob")
    carol = _register("qa_carol")

    assert client.get("/me", headers=alice).status_code == 200
    wallet = client.get("/wallet", headers=alice)
    assert wallet.status_code == 200
    assert wallet.json()["test_stars"] == 1000
    assert wallet.json()["currency"] == "TEST_ONLY"

    catalog = client.get("/gifts")
    assert catalog.status_code == 200
    assert len(catalog.json()["gifts"]) >= 30

    direct = client.post("/chats/direct", headers=alice, json={"username": "qa_bob"})
    assert direct.status_code == 200
    chat_id = direct.json()["id"]

    message = client.post(
        f"/chats/{chat_id}/messages", headers=alice,
        json={"content": "PlyrGram API smoke test"},
    )
    assert message.status_code == 200
    message_id = message.json()["id"]
    sticker_asset = "assets/plyrgram/stickers/sticker_40.png"
    sticker = client.post(
        f"/chats/{chat_id}/messages", headers=alice,
        json={"content": "Стикер", "message_type": "sticker", "payload": {"asset_path": sticker_asset}},
    )
    assert sticker.status_code == 200, sticker.text
    assert sticker.json()["type"] == "sticker"
    assert sticker.json()["payload"]["asset_path"] == sticker_asset
    newest_sticker = client.post(
        f"/chats/{chat_id}/messages", headers=alice,
        json={"content": "Новый стикер", "message_type": "sticker",
              "payload": {"asset_path": "assets/plyrgram/stickers/sticker_80.png"}},
    )
    assert newest_sticker.status_code == 200, newest_sticker.text
    invalid_sticker = client.post(
        f"/chats/{chat_id}/messages", headers=alice,
        json={"content": "Стикер", "message_type": "sticker", "payload": {"asset_path": "../../secrets.png"}},
    )
    assert invalid_sticker.status_code == 400
    emoji_asset = "assets/plyrgram/emoji/emoji_30_hug.png"
    emoji_message = client.post(
        f"/chats/{chat_id}/messages", headers=alice,
        json={"content": "Эмодзи", "message_type": "emoji", "payload": {"asset_path": emoji_asset}},
    )
    assert emoji_message.status_code == 200, emoji_message.text
    assert emoji_message.json()["type"] == "emoji"
    newest_emoji = client.post(
        f"/chats/{chat_id}/messages", headers=alice,
        json={"content": "Новое эмодзи", "message_type": "emoji",
              "payload": {"asset_path": "assets/plyrgram/emoji/emoji_246_microphone.png"}},
    )
    assert newest_emoji.status_code == 200, newest_emoji.text
    invalid_emoji = client.post(
        f"/chats/{chat_id}/messages", headers=alice,
        json={"content": "Эмодзи", "message_type": "emoji", "payload": {"asset_path": "../../secrets.png"}},
    )
    assert invalid_emoji.status_code == 400
    received = client.get(f"/chats/{chat_id}/messages", headers=bob)
    assert received.status_code == 200
    assert any(item["type"] == "sticker" for item in received.json()["messages"])
    # WebSocket requires a token in the first frame and receives live REST message events.
    token = alice["Authorization"].removeprefix("Bearer ")
    with client.websocket_connect(f"/ws/chats/{chat_id}") as socket:
        socket.send_json({"token": token})
        connected = socket.receive_json()
        assert connected["event"] == "connected"
        realtime = client.post(
            f"/chats/{chat_id}/messages", headers=alice,
            json={"content": "Realtime websocket check"},
        )
        assert realtime.status_code == 200
        event = socket.receive_json()
        assert event["event"] == "message"
        assert event["data"]["content"] == "Realtime websocket check"

    assert client.post(f"/messages/{message_id}/reactions", headers=bob,
                       json={"emoji": "❤️"}).status_code == 200
    assert client.patch(f"/messages/{message_id}", headers=alice,
                        json={"content": "Edited smoke test"}).status_code == 200

    # A member can send a server-owned collectible with test-only Stars.
    sent = client.post(
        f"/chats/{chat_id}/gifts", headers=alice,
        json={"gift_id": "rose", "background_index": 1, "pattern_index": 29},
    )
    assert sent.status_code == 200, sent.text
    collectible_id = sent.json()["collectible"]["id"]
    assert sent.json()["wallet_test_stars"] == 975

    # Ownership and access control are checked server-side.
    assert client.patch(f"/collectibles/{collectible_id}/style", headers=alice,
                        json={"background_index": 3, "pattern_index": 29}).status_code == 404
    styled = client.patch(f"/collectibles/{collectible_id}/style", headers=bob,
                          json={"background_index": 3, "pattern_index": 29})
    assert styled.status_code == 200
    transferred = client.post(f"/collectibles/{collectible_id}/transfer", headers=bob,
                              json={"receiver_username": "qa_carol"})
    assert transferred.status_code == 200
    history = client.get(f"/collectibles/{collectible_id}/history", headers=carol)
    assert history.status_code == 200
    assert len(history.json()["ownership_history"]) == 1

    # Non-members and unauthenticated callers cannot read a private chat.
    assert client.get(f"/chats/{chat_id}/messages", headers=carol).status_code == 404
    assert client.get(f"/chats/{chat_id}/messages").status_code == 401


def test_duplicate_username_is_rejected(monkeypatch) -> None:
    delivered: dict[str, str] = {}
    monkeypatch.setattr(api_module, "send_telegram_code", lambda chat_id, code: delivered.update(code=code))
    bot_header = {"X-Bot-Secret": os.environ["BOT_API_SECRET"]}

    first_id = client.post("/bot/identities", headers=bot_header,
                           json={"telegram_chat_id": 70010001}).json()["internal_id"]
    client.post("/auth/code/request", json={"internal_id": first_id})
    first = client.post("/auth/register/complete", json={
        "internal_id": first_id, "code": delivered["code"],
        "username": "qa_duplicate", "display_name": "First User",
    })
    assert first.status_code == 200, first.text

    second_id = client.post("/bot/identities", headers=bot_header,
                            json={"telegram_chat_id": 70010002}).json()["internal_id"]
    client.post("/auth/code/request", json={"internal_id": second_id})
    duplicate = client.post("/auth/register/complete", json={
        "internal_id": second_id, "code": delivered["code"],
        "username": "qa_duplicate", "display_name": "Second User",
    })
    assert duplicate.status_code == 409


def test_password_auth_endpoints_are_not_available() -> None:
    assert client.post("/auth/register", json={}).status_code == 404
    assert client.post("/auth/login", json={}).status_code == 404


def test_bot_id_and_five_digit_code_registration_and_login(monkeypatch) -> None:
    delivered: dict[str, object] = {}

    def fake_send(chat_id: int, code: str) -> None:
        delivered["chat_id"] = chat_id
        delivered["code"] = code

    monkeypatch.setattr(api_module, "send_telegram_code", fake_send)
    bot_header = {"X-Bot-Secret": os.environ["BOT_API_SECRET"]}
    provisioned = client.post(
        "/bot/identities", headers=bot_header,
        json={"telegram_chat_id": 99887766, "telegram_username": "qa_user"},
    )
    assert provisioned.status_code == 200, provisioned.text
    internal_id = provisioned.json()["internal_id"]
    assert internal_id.startswith("+7 000 ")
    again = client.post(
        "/bot/identities", headers=bot_header,
        json={"telegram_chat_id": 99887766, "telegram_username": "qa_user"},
    )
    assert again.status_code == 200
    assert again.json()["internal_id"] == internal_id

    request = client.post("/auth/code/request", json={"internal_id": internal_id})
    assert request.status_code == 200, request.text
    assert request.json()["sent"] is True
    assert "code" not in request.json()
    assert delivered["chat_id"] == 99887766
    code = str(delivered["code"])
    with api_module.SessionLocal() as db:
        challenge = db.query(api_module.AuthCode).order_by(api_module.AuthCode.created_at.desc()).first()
        assert challenge is not None and challenge.code_hash != code
    assert len(code) == 5 and code.isdigit()

    completed = client.post(
        "/auth/register/complete",
        json={"internal_id": internal_id, "code": code,
              "username": "qa_phone_user", "display_name": "Phone User"},
    )
    assert completed.status_code == 200, completed.text
    assert completed.json()["phone_id"] == internal_id
    assert client.get("/me", headers={
        "Authorization": "Bearer " + completed.json()["access_token"]
    }).status_code == 200

    # Exercise the existing-account login path after the one-minute resend cooldown.
    with api_module.SessionLocal.begin() as db:
        identity = db.get(api_module.BotIdentity, 99887766)
        identity.last_code_sent_at = datetime.now(timezone.utc) - timedelta(seconds=61)
    delivered.clear()
    second_request = client.post("/auth/code/request", json={"internal_id": internal_id})
    assert second_request.status_code == 200, second_request.text
    verified = client.post(
        "/auth/code/verify",
        json={"internal_id": internal_id, "code": str(delivered["code"])},
    )
    assert verified.status_code == 200, verified.text
    assert verified.json()["user"]["username"] == "qa_phone_user"



def test_code_cooldown_wrong_attempt_limit_and_expiry(monkeypatch) -> None:
    delivered: dict[str, str] = {}
    monkeypatch.setattr(api_module, "send_telegram_code", lambda chat_id, code: delivered.update(code=code))
    bot_header = {"X-Bot-Secret": os.environ["BOT_API_SECRET"]}

    internal_id = client.post(
        "/bot/identities", headers=bot_header,
        json={"telegram_chat_id": 44556677},
    ).json()["internal_id"]
    first = client.post("/auth/code/request", json={"internal_id": internal_id})
    assert first.status_code == 200
    assert client.post("/auth/code/request", json={"internal_id": internal_id}).status_code == 429

    for _ in range(5):
        wrong = client.post("/auth/register/complete", json={
            "internal_id": internal_id, "code": "00000",
            "username": "qa_wrong_code", "display_name": "Wrong Code",
        })
        assert wrong.status_code == 400
    correct_after_lock = client.post("/auth/register/complete", json={
        "internal_id": internal_id, "code": delivered["code"],
        "username": "qa_wrong_code", "display_name": "Wrong Code",
    })
    assert correct_after_lock.status_code == 400

    expired_id = client.post(
        "/bot/identities", headers=bot_header,
        json={"telegram_chat_id": 44556678},
    ).json()["internal_id"]
    assert client.post("/auth/code/request", json={"internal_id": expired_id}).status_code == 200
    with api_module.SessionLocal.begin() as db:
        identity = db.query(api_module.BotIdentity).filter_by(internal_id=expired_id).one()
        challenge = db.query(api_module.AuthCode).filter_by(telegram_chat_id=identity.telegram_chat_id).one()
        challenge.expires_at = datetime.now(timezone.utc) - timedelta(seconds=1)
    expired = client.post("/auth/register/complete", json={
        "internal_id": expired_id, "code": delivered["code"],
        "username": "qa_expired_code", "display_name": "Expired Code",
    })
    assert expired.status_code == 400


def test_bot_api_rejects_missing_or_wrong_secret() -> None:
    response = client.post(
        "/bot/identities",
        json={"telegram_chat_id": 88776655, "telegram_username": "bad_actor"},
    )
    assert response.status_code == 401



def test_group_membership_message_edit_delete_and_isolation() -> None:
    owner = _register("qa_group_owner")
    member = _register("qa_group_member")
    outsider = _register("qa_group_outsider")

    created = client.post(
        "/chats/group", headers=owner,
        json={"title": "QA группа", "usernames": ["qa_group_member"]},
    )
    assert created.status_code == 200, created.text
    group_id = created.json()["id"]
    assert created.json()["is_group"] is True
    assert len(created.json()["members"]) == 2

    members = client.get(f"/chats/{group_id}/members", headers=member)
    assert members.status_code == 200
    assert {u["username"] for u in members.json()["members"]} == {
        "qa_group_owner", "qa_group_member"
    }
    assert client.get(f"/chats/{group_id}/members", headers=outsider).status_code == 404

    posted = client.post(
        f"/chats/{group_id}/messages", headers=owner,
        json={"content": "Первое сообщение"},
    )
    assert posted.status_code == 200
    message_id = posted.json()["id"]

    edited = client.patch(
        f"/messages/{message_id}", headers=owner,
        json={"content": "Изменённое сообщение"},
    )
    assert edited.status_code == 200
    assert edited.json()["edited"] is True
    assert edited.json()["content"] == "Изменённое сообщение"

    forbidden_edit = client.patch(
        f"/messages/{message_id}", headers=member,
        json={"content": "Чужое изменение"},
    )
    assert forbidden_edit.status_code == 404

    deleted = client.delete(f"/messages/{message_id}", headers=owner)
    assert deleted.status_code == 200
    assert deleted.json()["deleted"] is True
    assert deleted.json()["content"] == "Сообщение удалено"

    assert client.post(
        f"/chats/{group_id}/messages", headers=outsider,
        json={"content": "Не участник"},
    ).status_code == 404



def test_group_admin_roles_member_management_and_pins() -> None:
    owner = _register("qa_admin_owner")
    member = _register("qa_admin_member")
    outsider = _register("qa_admin_outsider")

    group = client.post(
        "/chats/group", headers=owner,
        json={"title": "Рабочая группа", "usernames": ["qa_admin_member"]},
    )
    assert group.status_code == 200, group.text
    chat_id = group.json()["id"]

    members = client.get(f"/chats/{chat_id}/members", headers=member)
    assert members.status_code == 200
    roles = {m["username"]: m["role"] for m in members.json()["members"]}
    assert roles == {"qa_admin_owner": "admin", "qa_admin_member": "member"}

    denied = client.post(
        f"/chats/{chat_id}/members", headers=member,
        json={"usernames": ["qa_admin_outsider"]},
    )
    assert denied.status_code == 403
    denied_role_change = client.patch(
        f"/chats/{chat_id}/members/qa_admin_owner/role", headers=member,
        json={"role": "member"},
    )
    assert denied_role_change.status_code == 403
    denied_rename = client.patch(
        f"/chats/{chat_id}", headers=member,
        json={"title": "Неавторизованное переименование"},
    )
    assert denied_rename.status_code == 403

    added = client.post(
        f"/chats/{chat_id}/members", headers=owner,
        json={"usernames": ["qa_admin_outsider"]},
    )
    assert added.status_code == 200
    assert added.json()["added"] == ["qa_admin_outsider"]

    promoted = client.patch(
        f"/chats/{chat_id}/members/qa_admin_member/role", headers=owner,
        json={"role": "admin"},
    )
    assert promoted.status_code == 200
    assert promoted.json()["role"] == "admin"

    renamed = client.patch(
        f"/chats/{chat_id}", headers=member,
        json={"title": "Новое название"},
    )
    assert renamed.status_code == 200
    assert renamed.json()["title"] == "Новое название"

    message = client.post(
        f"/chats/{chat_id}/messages", headers=owner,
        json={"content": "Важное объявление"},
    )
    assert message.status_code == 200
    message_id = message.json()["id"]

    assert client.post(
        f"/chats/{chat_id}/pins/{message_id}", headers=outsider,
    ).status_code == 403
    assert client.post(
        f"/chats/{chat_id}/pins/{message_id}", headers=owner,
    ).status_code == 200
    pins = client.get(f"/chats/{chat_id}/pins", headers=member)
    assert pins.status_code == 200
    assert pins.json()["pins"][0]["message"]["id"] == message_id

    unpinned = client.delete(
        f"/chats/{chat_id}/pins/{message_id}", headers=member,
    )
    assert unpinned.status_code == 200
    assert client.get(f"/chats/{chat_id}/pins", headers=owner).json()["pins"] == []

    removed = client.delete(
        f"/chats/{chat_id}/members/qa_admin_outsider", headers=owner,
    )
    assert removed.status_code == 200
    assert client.get(f"/chats/{chat_id}/members", headers=outsider).status_code == 404



def test_public_channel_discovery_subscription_and_admin_posting() -> None:
    owner = _register("qa_channel_owner")
    subscriber = _register("qa_channel_subscriber")
    stranger = _register("qa_channel_stranger")

    created = client.post(
        "/channels", headers=owner,
        json={
            "title": "Новости PlyrGram",
            "username": "qa_plyr_news",
            "description": "Официальные новости тестового проекта",
            "is_public": True,
        },
    )
    assert created.status_code == 200, created.text
    channel_id = created.json()["id"]
    assert created.json()["is_channel"] is True

    search = client.get("/channels/search?q=news", headers=subscriber)
    assert search.status_code == 200
    assert any(item["id"] == channel_id for item in search.json()["channels"])

    # Public channels are not automatically readable; user must subscribe.
    assert client.get(f"/chats/{channel_id}/messages", headers=subscriber).status_code == 404

    joined = client.post(f"/channels/{channel_id}/subscribe", headers=subscriber)
    assert joined.status_code == 200
    assert client.post(f"/channels/{channel_id}/subscribe", headers=subscriber).status_code == 200

    denied_post = client.post(
        f"/chats/{channel_id}/messages", headers=subscriber,
        json={"content": "Пост подписчика"},
    )
    assert denied_post.status_code == 403

    published = client.post(
        f"/chats/{channel_id}/messages", headers=owner,
        json={"content": "Первый пост канала"},
    )
    assert published.status_code == 200
    history = client.get(f"/chats/{channel_id}/messages", headers=subscriber)
    assert history.status_code == 200
    assert history.json()["messages"][0]["content"] == "Первый пост канала"

    left = client.delete(f"/channels/{channel_id}/subscribe", headers=subscriber)
    assert left.status_code == 200
    assert client.get(f"/chats/{channel_id}/messages", headers=subscriber).status_code == 404

    duplicate_slug = client.post(
        "/channels", headers=stranger,
        json={"title": "Другой канал", "username": "qa_plyr_news", "is_public": True},
    )
    assert duplicate_slug.status_code == 409



def test_chat_attachments_validate_store_and_enforce_membership(monkeypatch) -> None:
    owner = _register("qa_file_owner")
    member = _register("qa_file_member")
    outsider = _register("qa_file_outsider")
    chat = client.post("/chats/direct", headers=owner, json={"username": "qa_file_member"})
    assert chat.status_code == 200
    chat_id = chat.json()["id"]

    storage = Path(_TEST_DIR.name) / "uploaded"
    monkeypatch.setattr(api_module, "UPLOAD_DIR", storage)

    png = b"\x89PNG\r\n\x1a\n" + b"\x00" * 24
    upload = client.post(
        f"/chats/{chat_id}/attachments", headers=owner,
        files={"upload": ("hello.png", png, "application/octet-stream")},
    )
    assert upload.status_code == 200, upload.text
    assert upload.json()["type"] == "attachment"
    payload = upload.json()["payload"]
    assert payload["file_name"] == "hello.png"
    assert payload["content_type"] == "image/png"
    attachment_id = payload["attachment_id"]

    download = client.get(f"/attachments/{attachment_id}", headers=member)
    assert download.status_code == 200
    assert download.content == png
    assert download.headers["content-type"].startswith("image/png")
    assert client.get(f"/attachments/{attachment_id}", headers=outsider).status_code == 404
    assert client.get(f"/attachments/{attachment_id}").status_code == 401

    invalid = client.post(
        f"/chats/{chat_id}/attachments", headers=owner,
        files={"upload": ("program.exe", b"MZ" + b"\x00" * 40, "application/octet-stream")},
    )
    assert invalid.status_code == 415

    # Exercise the server-side byte limit with a tiny patched threshold.
    monkeypatch.setattr(api_module, "MAX_ATTACHMENT_BYTES", 32)
    too_large = client.post(
        f"/chats/{chat_id}/attachments", headers=owner,
        files={"upload": ("large.txt", b"A" * 33, "text/plain")},
    )
    assert too_large.status_code == 413
    assert "15 МБ" in too_large.json()["detail"]



def test_channel_subscriber_cannot_upload_attachments(tmp_path, monkeypatch) -> None:
    owner = _register("qa_media_channel_owner")
    subscriber = _register("qa_media_channel_subscriber")
    created = client.post(
        "/channels", headers=owner,
        json={"title": "Media Channel", "username": "qa_media_channel", "is_public": True},
    )
    assert created.status_code == 200
    channel_id = created.json()["id"]
    assert client.post(f"/channels/{channel_id}/subscribe", headers=subscriber).status_code == 200
    monkeypatch.setattr(api_module, "UPLOAD_DIR", tmp_path / "uploads")
    png = b"\x89PNG\r\n\x1a\n" + b"\x00" * 24
    denied = client.post(
        f"/chats/{channel_id}/attachments", headers=subscriber,
        files={"upload": ("post.png", png, "image/png")},
    )
    assert denied.status_code == 403
    assert not list((tmp_path / "uploads").glob("*")) if (tmp_path / "uploads").exists() else True



def test_per_user_chat_settings_pinning_muting_archive_and_folders() -> None:
    alice = _register("qa_pref_alice")
    bob = _register("qa_pref_bob")
    carol = _register("qa_pref_carol")

    direct = client.post("/chats/direct", headers=alice, json={"username": "qa_pref_bob"})
    assert direct.status_code == 200
    direct_id = direct.json()["id"]

    group = client.post(
        "/chats/group", headers=alice,
        json={"title": "Семья", "usernames": ["qa_pref_carol"]},
    )
    assert group.status_code == 200
    group_id = group.json()["id"]

    updated = client.patch(
        f"/chats/{direct_id}/settings", headers=alice,
        json={"is_pinned": True, "is_muted": True, "folder_name": "Важные"},
    )
    assert updated.status_code == 200
    assert updated.json() == {
        "is_pinned": True, "is_muted": True, "is_archived": False, "folder_name": "Важные",
    }

    archived = client.patch(
        f"/chats/{group_id}/settings", headers=alice,
        json={"is_archived": True},
    )
    assert archived.status_code == 200
    assert archived.json()["is_archived"] is True

    settings = client.get(f"/chats/{direct_id}/settings", headers=alice)
    assert settings.status_code == 200
    assert settings.json()["folder_name"] == "Важные"

    all_chats = client.get("/chats", headers=alice).json()["chats"]
    assert {row["id"] for row in all_chats} == {direct_id}
    assert all_chats[0]["id"] == direct_id
    assert all_chats[0]["is_pinned"] is True
    assert all_chats[0]["is_muted"] is True

    pinned = client.get("/chats?folder=Pinned", headers=alice).json()["chats"]
    assert [item["id"] for item in pinned] == [direct_id]

    archive = client.get("/chats?folder=Archive", headers=alice).json()["chats"]
    assert [item["id"] for item in archive] == [group_id]

    custom_folder = client.get("/chats?folder=%D0%92%D0%B0%D0%B6%D0%BD%D1%8B%D0%B5", headers=alice).json()["chats"]
    assert [item["id"] for item in custom_folder] == [direct_id]

    # Preferences belong to each user and do not leak to another member.
    bob_settings = client.get(f"/chats/{direct_id}/settings", headers=bob)
    assert bob_settings.status_code == 200
    assert bob_settings.json()["is_pinned"] is False
    assert bob_settings.json()["folder_name"] == ""


def test_sessions_can_be_listed_revoked_and_logged_out() -> None:
    auth = _register("qa_session_user")
    with api_module.SessionLocal.begin() as db:
        user = db.query(api_module.User).filter_by(username="qa_session_user").one()
        second_token = api_module.issue_token(user.id, db=db)
    second_auth = {"Authorization": f"Bearer {second_token}"}

    listing = client.get("/me/sessions", headers=auth)
    assert listing.status_code == 200
    sessions = listing.json()["sessions"]
    assert len(sessions) == 2
    second_session = next(item for item in sessions if not item["is_current"])

    updated = client.patch("/me", headers=auth, json={
        "display_name": "Session User", "bio": "Updated", "avatar_id": "avatar_20",
    })
    assert updated.status_code == 200
    assert updated.json()["avatar_id"] == "avatar_20"
    invalid_avatar = client.patch("/me", headers=auth, json={
        "display_name": "Session User", "bio": "", "avatar_id": "../../outside",
    })
    assert invalid_avatar.status_code == 422

    revoked = client.delete(f"/me/sessions/{second_session['id']}", headers=auth)
    assert revoked.status_code == 200
    assert client.get("/me", headers=second_auth).status_code == 401
    assert client.post("/auth/logout", headers=auth).status_code == 200
    assert client.get("/me", headers=auth).status_code == 401



def test_stories_expiry_views_and_owner_permissions() -> None:
    alice = _register("qa_story_alice")
    bob = _register("qa_story_bob")
    carol = _register("qa_story_carol")

    created = client.post("/stories", headers=alice,
                          json={"caption": "Привет из PlyrGram", "background_index": 3})
    assert created.status_code == 200, created.text
    story_id = created.json()["id"]
    assert created.json()["background_index"] == 3

    feed = client.get("/stories", headers=bob)
    assert feed.status_code == 200
    assert any(item["id"] == story_id for item in feed.json()["stories"])

    viewed = client.post(f"/stories/{story_id}/view", headers=bob)
    assert viewed.status_code == 200 and viewed.json()["viewed"] is True
    viewers = client.get(f"/stories/{story_id}/views", headers=alice)
    assert viewers.status_code == 200
    assert viewers.json()["count"] == 1
    assert viewers.json()["views"][0]["username"] == "qa_story_bob"

    assert client.get(f"/stories/{story_id}/views", headers=carol).status_code == 404
    assert client.delete(f"/stories/{story_id}", headers=bob).status_code == 404
    assert client.delete(f"/stories/{story_id}", headers=alice).status_code == 200
    assert not any(item["id"] == story_id
                   for item in client.get("/stories", headers=bob).json()["stories"])


def test_forward_text_message_checks_source_and_target_access() -> None:
    alice = _register("qa_forward_alice")
    bob = _register("qa_forward_bob")
    carol = _register("qa_forward_carol")
    outsider = _register("qa_forward_outsider")

    source_chat = client.post("/chats/direct", headers=alice, json={"username": "qa_forward_bob"})
    target_chat = client.post("/chats/direct", headers=alice, json={"username": "qa_forward_carol"})
    assert source_chat.status_code == target_chat.status_code == 200
    source_id = source_chat.json()["id"]
    target_id = target_chat.json()["id"]

    sent = client.post(f"/chats/{source_id}/messages", headers=bob, json={"content": "Привет, это важное сообщение"})
    assert sent.status_code == 200
    message_id = sent.json()["id"]

    forwarded = client.post(
        f"/messages/{message_id}/forward", headers=alice,
        json={"target_chat_id": target_id},
    )
    assert forwarded.status_code == 200
    assert forwarded.json()["content"] == "Привет, это важное сообщение"
    assert forwarded.json()["payload"]["forwarded_from"]["username"] == "qa_forward_bob"
    assert forwarded.json()["sender_username"] == "qa_forward_alice"

    history = client.get(f"/chats/{target_id}/messages", headers=carol)
    assert history.status_code == 200
    assert history.json()["messages"][-1]["payload"]["forwarded_from"]["message_id"] == message_id

    assert client.post(
        f"/messages/{message_id}/forward", headers=outsider,
        json={"target_chat_id": target_id},
    ).status_code == 404

    deleted = client.delete(f"/messages/{message_id}", headers=bob)
    assert deleted.status_code == 200
    assert client.post(
        f"/messages/{message_id}/forward", headers=alice,
        json={"target_chat_id": target_id},
    ).status_code == 404


def test_message_read_receipts_follow_privacy_setting() -> None:
    alice = _register("qa_receipt_alice")
    bob = _register("qa_receipt_bob")
    chat = client.post("/chats/direct", headers=alice, json={"username": "qa_receipt_bob"})
    assert chat.status_code == 200
    chat_id = chat.json()["id"]
    sent = client.post(f"/chats/{chat_id}/messages", headers=alice, json={"content": "Проверка прочтения"})
    assert sent.status_code == 200
    message_id = sent.json()["id"]

    before = client.get(f"/chats/{chat_id}/messages", headers=alice)
    own_message = next(item for item in before.json()["messages"] if item["id"] == message_id)
    assert own_message["read_by"] == []

    marked = client.post(f"/chats/{chat_id}/read", headers=bob)
    assert marked.status_code == 200
    assert marked.json()["receipt_shared"] is True
    after = client.get(f"/chats/{chat_id}/messages", headers=alice)
    own_message = next(item for item in after.json()["messages"] if item["id"] == message_id)
    assert len(own_message["read_by"]) == 1

    settings = client.patch("/me/privacy", headers=bob, json={"read_receipts": False})
    assert settings.status_code == 200
    sent_again = client.post(f"/chats/{chat_id}/messages", headers=alice, json={"content": "Скрытое прочтение"})
    assert sent_again.status_code == 200
    hidden = client.post(f"/chats/{chat_id}/read", headers=bob)
    assert hidden.status_code == 200
    assert hidden.json()["receipt_shared"] is False
    after_hidden = client.get(f"/chats/{chat_id}/messages", headers=alice)
    second = next(item for item in after_hidden.json()["messages"] if item["id"] == sent_again.json()["id"])
    assert second["read_by"] == []


def test_unread_counters_and_read_receipts_are_per_user() -> None:
    alice = _register("qa_unread_alice")
    bob = _register("qa_unread_bob")
    outsider = _register("qa_unread_outsider")
    created = client.post("/chats/direct", headers=alice, json={"username": "qa_unread_bob"})
    assert created.status_code == 200
    chat_id = created.json()["id"]

    sent = client.post(f"/chats/{chat_id}/messages", headers=alice, json={"content": "Сообщение один"})
    assert sent.status_code == 200
    assert client.get("/chats", headers=alice).json()["chats"][0]["unread_count"] == 0
    assert client.get("/chats", headers=bob).json()["chats"][0]["unread_count"] == 1
    assert client.post(f"/chats/{chat_id}/read", headers=outsider).status_code == 404

    marked = client.post(f"/chats/{chat_id}/read", headers=bob)
    assert marked.status_code == 200
    assert marked.json()["read"] is True
    assert client.get("/chats", headers=bob).json()["chats"][0]["unread_count"] == 0

    reply = client.post(f"/chats/{chat_id}/messages", headers=bob, json={"content": "Сообщение два"})
    assert reply.status_code == 200
    assert client.get("/chats", headers=bob).json()["chats"][0]["unread_count"] == 0
    assert client.get("/chats", headers=alice).json()["chats"][0]["unread_count"] == 1

    archived_user = _register("qa_unread_archive")
    assert client.get("/chats", headers=archived_user).json()["chats"] == []


def test_story_reactions_toggle_and_reply_to_owner() -> None:
    owner = _register("qa_story_owner")
    viewer = _register("qa_story_viewer")
    created = client.post("/stories", headers=owner, json={
        "caption": "Проверяем реакции и ответы", "background_index": 2,
        "visibility": "everyone",
    })
    assert created.status_code == 200, created.text
    story_id = created.json()["id"]

    reacted = client.post(f"/stories/{story_id}/reaction", headers=viewer,
                          json={"emoji": "❤️"})
    assert reacted.status_code == 200, reacted.text
    assert reacted.json()["my_reaction"] == "❤️"
    assert reacted.json()["reaction_counts"] == {"❤️": 1}

    feed = client.get("/stories", headers=viewer)
    item = next(row for row in feed.json()["stories"] if row["id"] == story_id)
    assert item["my_reaction"] == "❤️"
    assert item["reaction_counts"] == {"❤️": 1}

    changed = client.post(f"/stories/{story_id}/reaction", headers=viewer,
                          json={"emoji": "🔥"})
    assert changed.status_code == 200
    assert changed.json()["my_reaction"] == "🔥"
    assert changed.json()["reaction_counts"] == {"🔥": 1}

    toggled_off = client.post(f"/stories/{story_id}/reaction", headers=viewer,
                              json={"emoji": "🔥"})
    assert toggled_off.status_code == 200
    assert toggled_off.json()["my_reaction"] is None
    assert toggled_off.json()["reaction_counts"] == {}
    assert client.post(f"/stories/{story_id}/reaction", headers=owner,
                       json={"emoji": "❤️"}).status_code == 400

    reply = client.post(f"/stories/{story_id}/reply", headers=viewer,
                        json={"content": "Классная история!"})
    assert reply.status_code == 200, reply.text
    assert reply.json()["message"]["content"] == "Ответ на историю: Классная история!"
    chat_id = reply.json()["conversation_id"]
    owner_history = client.get(f"/chats/{chat_id}/messages", headers=owner)
    assert owner_history.status_code == 200
    delivered = owner_history.json()["messages"][-1]
    assert delivered["content"] == "Ответ на историю: Классная история!"
    assert delivered["payload"] == {"story_id": story_id, "story_reply": True}

    own_reply = client.post(f"/stories/{story_id}/reply", headers=owner,
                            json={"content": "Ответ самому себе"})
    assert own_reply.status_code == 404


def test_story_media_upload_read_and_delete_lifecycle(tmp_path, monkeypatch) -> None:
    owner = _register("qa_story_media_owner")
    viewer = _register("qa_story_media_viewer")
    monkeypatch.setattr(api_module, "UPLOAD_DIR", tmp_path / "uploads")
    png = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32

    created = client.post(
        "/stories/media", headers=owner,
        data={"caption": "Моя фотография", "background_index": "3"},
        files={"upload": ("photo.png", png, "application/octet-stream")},
    )
    assert created.status_code == 200, created.text
    story_id = created.json()["id"]
    assert created.json()["has_media"] is True
    assert created.json()["media_content_type"] == "image/png"

    feed = client.get("/stories", headers=viewer)
    found = next(item for item in feed.json()["stories"] if item["id"] == story_id)
    assert found["has_media"] is True
    assert found["media_size_bytes"] == len(png)

    media = client.get(f"/stories/{story_id}/media", headers=viewer)
    assert media.status_code == 200
    assert media.content == png
    assert media.headers["content-type"].startswith("image/png")

    monkeypatch.setattr(api_module, "MAX_STORY_IMAGE_BYTES", 16)
    too_large = client.post(
        "/stories/media", headers=owner,
        data={"caption": "Слишком большой файл"},
        files={"upload": ("large.png", png, "image/png")},
    )
    assert too_large.status_code == 413

    deleted = client.delete(f"/stories/{story_id}", headers=owner)
    assert deleted.status_code == 200
    assert not list((tmp_path / "uploads").glob("story_*"))
    assert client.get(f"/stories/{story_id}/media", headers=viewer).status_code == 404



def test_story_visibility_hides_private_story_and_media(tmp_path, monkeypatch) -> None:
    owner = _register("qa_private_story_owner")
    stranger = _register("qa_private_story_stranger")
    created = client.post("/stories", headers=owner, json={
        "caption": "Только для меня", "background_index": 3, "visibility": "only_me",
    })
    assert created.status_code == 200
    story_id = created.json()["id"]
    assert created.json()["visibility"] == "only_me"

    own_feed = client.get("/stories", headers=owner)
    assert any(story["id"] == story_id for story in own_feed.json()["stories"])
    stranger_feed = client.get("/stories", headers=stranger)
    assert all(story["id"] != story_id for story in stranger_feed.json()["stories"])
    assert client.post(f"/stories/{story_id}/view", headers=stranger).status_code == 404

    monkeypatch.setattr(api_module, "UPLOAD_DIR", tmp_path / "uploads")
    png = b"\x89PNG\r\n\x1a\n" + b"\x00" * 24
    media = client.post("/stories/media", headers=owner,
        data={"caption": "Моё фото", "background_index": "2", "visibility": "only_me"},
        files={"upload": ("private.png", png, "image/png")})
    assert media.status_code == 200, media.text
    private_media_id = media.json()["id"]
    assert client.get(f"/stories/{private_media_id}/media", headers=owner).status_code == 200
    assert client.get(f"/stories/{private_media_id}/media", headers=stranger).status_code == 404

    invalid = client.post("/stories", headers=owner, json={
        "caption": "Bad", "background_index": 0, "visibility": "contacts",
    })
    assert invalid.status_code == 422


def test_contacts_are_private_deduplicated_and_removable() -> None:
    owner = _register("qa_contacts_owner")
    peer = _register("qa_contacts_peer")
    stranger = _register("qa_contacts_stranger")

    empty = client.get("/contacts", headers=owner)
    assert empty.status_code == 200
    assert empty.json()["contacts"] == []

    added = client.post("/contacts", headers=owner, json={"username": "@qa_contacts_peer"})
    assert added.status_code == 200
    assert added.json()["added"] is True
    duplicate = client.post("/contacts", headers=owner, json={"username": "qa_contacts_peer"})
    assert duplicate.status_code == 200
    assert duplicate.json()["added"] is False

    contacts = client.get("/contacts", headers=owner).json()["contacts"]
    assert len(contacts) == 1
    assert contacts[0]["username"] == "qa_contacts_peer"
    assert client.get("/contacts", headers=peer).json()["contacts"] == []
    assert client.get("/contacts", headers=stranger).json()["contacts"] == []

    assert client.post("/contacts", headers=owner, json={"username": "qa_contacts_owner"}).status_code == 404
    removed = client.delete("/contacts/qa_contacts_peer", headers=owner)
    assert removed.status_code == 200
    assert client.get("/contacts", headers=owner).json()["contacts"] == []
    assert client.delete("/contacts/qa_contacts_peer", headers=owner).status_code == 404


def test_blocked_users_enforce_chat_search_contact_and_story_privacy() -> None:
    owner = _register("qa_block_owner")
    peer = _register("qa_block_peer")
    outsider = _register("qa_block_outsider")

    contact = client.post("/contacts", headers=owner, json={"username": "qa_block_peer"})
    assert contact.status_code == 200
    direct = client.post("/chats/direct", headers=owner, json={"username": "qa_block_peer"})
    assert direct.status_code == 200
    chat_id = direct.json()["id"]

    story = client.post("/stories", headers=peer, json={
        "caption": "Не показывать заблокированному", "visibility": "everyone",
    })
    assert story.status_code == 200
    story_id = story.json()["id"]

    blocked = client.post("/me/blocked", headers=owner, json={"username": "@qa_block_peer"})
    assert blocked.status_code == 200
    assert client.post("/me/blocked", headers=owner, json={"username": "qa_block_peer"}).json()["already_blocked"] is True
    assert client.get("/contacts", headers=owner).json()["contacts"] == []
    assert client.get("/me/blocked", headers=owner).json()["blocked_users"][0]["username"] == "qa_block_peer"
    assert client.get("/users/search?q=qa_block_peer", headers=owner).json()["users"] == []
    assert client.post("/chats/direct", headers=peer, json={"username": "qa_block_owner"}).status_code == 403
    assert client.get(f"/chats/{chat_id}/messages", headers=peer).status_code == 404
    assert all(row["id"] != story_id for row in client.get("/stories", headers=owner).json()["stories"])
    assert client.post(f"/stories/{story_id}/view", headers=owner).status_code == 404

    unblocked = client.delete("/me/blocked/qa_block_peer", headers=owner)
    assert unblocked.status_code == 200
    assert client.get("/me/blocked", headers=owner).json()["blocked_users"] == []
    assert client.get(f"/chats/{chat_id}/messages", headers=peer).status_code == 200
    assert client.post("/chats/direct", headers=owner, json={"username": "qa_block_peer"}).status_code == 200

    self_block = client.post("/me/blocked", headers=owner, json={"username": "qa_block_owner"})
    assert self_block.status_code == 404


def test_message_search_is_limited_to_members_and_hides_deleted_and_blocked() -> None:
    alice = _register("qa_search_alice")
    bob = _register("qa_search_bob")
    outsider = _register("qa_search_outsider")

    direct = client.post("/chats/direct", headers=alice, json={"username": "qa_search_bob"})
    assert direct.status_code == 200
    chat_id = direct.json()["id"]
    first = client.post(f"/chats/{chat_id}/messages", headers=alice, json={"content": "Найди меня в каталоге сообщений"})
    assert first.status_code == 200
    second = client.post(f"/chats/{chat_id}/messages", headers=bob, json={"content": "Удалённый секрет"})
    assert second.status_code == 200
    message_id = second.json()["id"]
    assert client.delete(f"/messages/{message_id}", headers=bob).status_code == 200

    assert client.get("/search/messages?q=каталоге", headers=alice).json()["messages"][0]["chat_id"] == chat_id
    assert client.get("/search/messages?q=каталоге", headers=outsider).json()["messages"] == []
    assert client.get("/search/messages?q=Удалённый", headers=alice).json()["messages"] == []

    assert client.post("/me/blocked", headers=alice, json={"username": "qa_search_bob"}).status_code == 200
    assert client.get("/search/messages?q=каталоге", headers=alice).json()["messages"] == []


def test_privacy_settings_persist_and_enforce_profile_visibility_and_group_invites() -> None:
    owner = _register("qa_privacy_owner")
    peer = _register("qa_privacy_peer")
    with api_module.SessionLocal.begin() as db:
        peer_user = db.scalar(api_module.select(api_module.User).where(api_module.User.username == "qa_privacy_peer"))
        peer_user.phone_id = "+7 000 123456"
        peer_user.avatar_id = "avatar_01"
    defaults = client.get("/me/privacy", headers=peer)
    assert defaults.status_code == 200
    assert defaults.json() == {
        "show_internal_id": False,
        "show_profile_photo": True,
        "allow_group_invites": True,
        "read_receipts": True,
    }

    hidden_profile = client.get("/users/search?q=qa_privacy_peer", headers=owner).json()["users"][0]
    assert hidden_profile["phone_id"] is None
    assert hidden_profile["avatar_id"] is not None

    saved = client.patch("/me/privacy", headers=peer, json={
        "show_internal_id": True,
        "show_profile_photo": False,
        "allow_group_invites": False,
        "read_receipts": False,
    })
    assert saved.status_code == 200
    assert saved.json()["show_internal_id"] is True
    assert saved.json()["show_profile_photo"] is False
    assert saved.json()["allow_group_invites"] is False
    assert saved.json()["read_receipts"] is False

    public_profile = client.get("/users/search?q=qa_privacy_peer", headers=owner).json()["users"][0]
    assert public_profile["phone_id"] is not None
    assert public_profile["avatar_id"] is None

    denied = client.post("/chats/group", headers=owner,
        json={"title": "Не добавлять", "usernames": ["qa_privacy_peer"]})
    assert denied.status_code == 403

    client.patch("/me/privacy", headers=peer, json={"allow_group_invites": True})
    allowed = client.post("/chats/group", headers=owner,
        json={"title": "Можно добавить", "usernames": ["qa_privacy_peer"]})
    assert allowed.status_code == 200

    self_profile = client.get("/me", headers=peer).json()
    assert self_profile["phone_id"] is not None
    assert self_profile["avatar_id"] == "avatar_01"



def test_creator_only_reports_verified_badges_and_bans(monkeypatch) -> None:
    monkeypatch.setattr(api_module, "CREATOR_USERNAME", "qa_creator")
    creator = _register("qa_creator")
    reporter = _register("qa_reporter")
    target = _register("qa_report_target")
    outsider = _register("qa_ordinary_user")

    own_profile = client.get("/me", headers=creator)
    assert own_profile.status_code == 200
    assert own_profile.json()["is_creator"] is True

    report = client.post(
        "/reports", headers=reporter,
        json={"username": "qa_report_target", "reason": "Спам", "details": "Повторяющиеся рекламные сообщения"},
    )
    assert report.status_code == 200, report.text
    report_id = report.json()["id"]

    duplicate = client.post(
        "/reports", headers=reporter,
        json={"username": "qa_report_target", "reason": "Спам", "details": "Повторная жалоба"},
    )
    assert duplicate.status_code == 409

    assert client.get("/creator/reports", headers=outsider).status_code == 403
    assert client.patch(
        "/creator/users/qa_report_target/verified", headers=outsider,
        json={"verified": True},
    ).status_code == 403

    queue = client.get("/creator/reports?status=pending", headers=creator)
    assert queue.status_code == 200
    assert queue.json()["reports"][0]["id"] == report_id

    verified = client.patch(
        "/creator/users/qa_report_target/verified", headers=creator,
        json={"verified": True},
    )
    assert verified.status_code == 200
    assert verified.json()["is_verified"] is True

    reviewed = client.patch(
        f"/creator/reports/{report_id}", headers=creator,
        json={"action": "review"},
    )
    assert reviewed.status_code == 200
    assert reviewed.json()["status"] == "reviewed"

    report_two = client.post(
        "/reports", headers=reporter,
        json={"username": "qa_report_target", "reason": "Повторный спам", "details": "Нарушение продолжается"},
    )
    assert report_two.status_code == 200
    banned = client.patch(
        f"/creator/reports/{report_two.json()['id']}", headers=creator,
        json={"action": "ban"},
    )
    assert banned.status_code == 200
    assert banned.json()["is_banned"] is True
    assert client.get("/me", headers=target).status_code == 403

    unbanned = client.patch(
        "/creator/users/qa_report_target/ban", headers=creator,
        json={"banned": False, "reason": ""},
    )
    assert unbanned.status_code == 200
    assert client.get("/me", headers=target).status_code == 200



def test_saved_messages_are_unique_private_and_sync_as_a_chat() -> None:
    alice = _register("qa_saved_alice")
    bob = _register("qa_saved_bob")

    saved_one = client.post("/chats/saved", headers=alice)
    assert saved_one.status_code == 200
    saved_id = saved_one.json()["id"]
    assert saved_one.json()["is_saved"] is True

    saved_again = client.post("/chats/saved", headers=alice)
    assert saved_again.status_code == 200
    assert saved_again.json()["id"] == saved_id

    second_user_saved = client.post("/chats/saved", headers=bob)
    assert second_user_saved.status_code == 200
    assert second_user_saved.json()["id"] != saved_id

    message = client.post(
        f"/chats/{saved_id}/messages", headers=alice,
        json={"content": "Сохранённая заметка"},
    )
    assert message.status_code == 200

    history = client.get(f"/chats/{saved_id}/messages", headers=alice)
    assert history.status_code == 200
    assert history.json()["messages"][0]["content"] == "Сохранённая заметка"

    chat_list = client.get("/chats", headers=alice)
    saved_row = next(row for row in chat_list.json()["chats"] if row["id"] == saved_id)
    assert saved_row["title"] == "Избранное"
    assert saved_row["is_saved"] is True

    assert client.get(f"/chats/{saved_id}/messages", headers=bob).status_code == 404
    assert client.get(f"/chats/{saved_id}/messages", headers=alice).status_code == 200



def test_collectible_random_upgrade_and_zero_fee_marketplace_sale() -> None:
    sender = _register("qa_market_sender")
    seller = _register("qa_market_seller")
    buyer = _register("qa_market_buyer")

    chat = client.post("/chats/direct", headers=sender, json={"username": "qa_market_seller"})
    assert chat.status_code == 200
    chat_id = chat.json()["id"]

    gifts = client.get("/gifts")
    assert gifts.status_code == 200
    gift_id = gifts.json()["gifts"][0]["id"]
    sent = client.post(
        f"/chats/{chat_id}/gifts", headers=sender,
        json={"gift_id": gift_id, "receiver_username": "qa_market_seller",
              "background_index": 0, "pattern_index": 0},
    )
    assert sent.status_code == 200
    collectible_id = sent.json()["collectible"]["id"]

    # Upgrade is owner-only and costs test Stars.
    before_upgrade = client.get("/wallet", headers=seller).json()["test_stars"]
    upgraded = client.post(f"/collectibles/{collectible_id}/upgrade", headers=seller)
    assert upgraded.status_code == 200, upgraded.text
    assert upgraded.json()["upgraded"] is True
    assert upgraded.json()["level"] == 1
    assert upgraded.json()["stars_spent"] == 50
    assert upgraded.json()["balance"] == before_upgrade - 50
    assert client.post(f"/collectibles/{collectible_id}/upgrade", headers=sender).status_code == 404

    # Minimum listing price is enforced by Pydantic.
    too_cheap = client.post(
        f"/collectibles/{collectible_id}/list", headers=seller, json={"price": 124},
    )
    assert too_cheap.status_code == 422

    listing = client.post(
        f"/collectibles/{collectible_id}/list", headers=seller, json={"price": 125},
    )
    assert listing.status_code == 200
    listing_id = listing.json()["listing_id"]
    assert listing.json()["commission_percent"] == 0
    bypass_transfer = client.post(
        f"/collectibles/{collectible_id}/transfer", headers=seller,
        json={"receiver_username": "qa_market_sender"},
    )
    assert bypass_transfer.status_code == 409

    active = client.get("/marketplace/listings", headers=buyer)
    assert active.status_code == 200
    assert any(row["id"] == listing_id for row in active.json()["listings"])
    assert active.json()["minimum_price"] == 125
    assert active.json()["commission_percent"] == 0

    own_purchase = client.post(f"/marketplace/listings/{listing_id}/buy", headers=seller)
    assert own_purchase.status_code == 400

    bought = client.post(f"/marketplace/listings/{listing_id}/buy", headers=buyer)
    assert bought.status_code == 200, bought.text
    assert bought.json()["purchased"] is True
    assert bought.json()["commission"] == 0
    assert bought.json()["seller_received"] == 125
    assert client.get("/wallet", headers=buyer).json()["test_stars"] == 875
    assert client.get("/wallet", headers=seller).json()["test_stars"] == before_upgrade - 50 + 125

    # Ownership and transfer history must be updated atomically with the sale.
    buyer_items = client.get("/me/collection", headers=buyer).json()["collectibles"]
    assert any(item["id"] == collectible_id for item in buyer_items)
    seller_items = client.get("/me/collection", headers=seller).json()["collectibles"]
    assert all(item["id"] != collectible_id for item in seller_items)
    history = client.get(f"/collectibles/{collectible_id}/history", headers=buyer)
    assert history.status_code == 200

    # A sold collectible can be listed again by its new owner without violating uniqueness.
    relisted = client.post(
        f"/collectibles/{collectible_id}/list", headers=buyer, json={"price": 200},
    )
    assert relisted.status_code == 200
    assert relisted.json()["listing_id"] == listing_id
    assert relisted.json()["price"] == 200


def test_push_device_token_registration_listing_and_removal() -> None:
    alice = _register("push_device_owner")
    bob = _register("push_other_owner")
    payload = {
        "token": "fcm_test_token_abcdefghijklmnopqrstuvwxyz_1234567890",
        "platform": "android",
        "device_name": "Samsung test device",
        "show_preview": False,
    }

    registered = client.post("/devices/push-token", headers=alice, json=payload)
    assert registered.status_code == 200, registered.text
    assert registered.json()["registered"] is True

    devices = client.get("/devices", headers=alice)
    assert devices.status_code == 200
    assert len(devices.json()["devices"]) == 1
    assert devices.json()["devices"][0]["device_name"] == "Samsung test device"
    assert devices.json()["devices"][0]["show_preview"] is False
    # The raw push token must never be exposed by the device-list API.
    assert "token" not in devices.text

    # Re-registering the same token moves it to the currently authenticated account.
    moved = client.post("/devices/push-token", headers=bob, json={**payload, "platform": "ios"})
    assert moved.status_code == 200
    assert client.get("/devices", headers=alice).json()["devices"] == []
    bob_devices = client.get("/devices", headers=bob).json()["devices"]
    assert len(bob_devices) == 1 and bob_devices[0]["platform"] == "ios"
    assert bob_devices[0]["show_preview"] is False

    # Changing the device preference updates the existing token record.
    updated = client.post("/devices/push-token", headers=bob,
                          json={**payload, "platform": "ios", "show_preview": True})
    assert updated.status_code == 200
    assert client.get("/devices", headers=bob).json()["devices"][0]["show_preview"] is True

    removed = client.request("DELETE", "/devices/push-token", headers=bob, json=payload)
    assert removed.status_code == 200
    assert client.get("/devices", headers=bob).json()["devices"] == []


def test_push_device_token_requires_auth_and_valid_platform() -> None:
    payload = {"token": "fcm_test_token_abcdefghijklmnopqrstuvwxyz_1234567890"}
    assert client.post("/devices/push-token", json=payload).status_code == 401
    owner = _register("push_invalid_platform")
    invalid = client.post("/devices/push-token", headers=owner, json={**payload, "platform": "desktop"})
    assert invalid.status_code == 422


def test_fcm_sender_is_safely_disabled_without_service_account(monkeypatch) -> None:
    monkeypatch.delenv("FIREBASE_SERVICE_ACCOUNT_JSON", raising=False)
    monkeypatch.delenv("FIREBASE_SERVICE_ACCOUNT_BASE64", raising=False)
    # Push must remain optional: missing Firebase credentials cannot break chat.
    api_module._send_fcm_to_chat_members(
        conversation_id=1, sender_id=1, message_id=1,
        sender_name="Tester", message_text="hello", message_type="text",
    )



def test_mention_push_targets_are_extracted_and_grouped_without_leaking_previews() -> None:
    mentions = {"mentions": [
        {"user_id": 12, "username": "alice"},
        {"user_id": 0, "username": "invalid"},
        {"user_id": True, "username": "bool"},
        "malformed",
        {"user_id": 12, "username": "duplicate"},
    ]}
    target_ids = api_module._mention_user_ids_from_payload(mentions)
    assert target_ids == {12}
    rows = [
        ("token-a", True, 12),
        ("token-b", False, 12),
        ("token-c", True, 13),
        ("token-d", False, 13),
    ]
    groups = api_module._push_delivery_groups(rows, target_ids)
    assert groups == {
        (True, True): ["token-a"],
        (False, True): ["token-b"],
        (True, False): ["token-c"],
        (False, False): ["token-d"],
    }
    assert api_module._mention_user_ids_from_payload({"mentions": "not-a-list"}) == set()

def test_push_preview_body_respects_privacy_preference() -> None:
    assert api_module._push_message_body("  Привет!  ", "text") == "Привет!"
    assert api_module._push_message_body("", "text") == "Новое сообщение"
    # Preview-disabled devices always receive a generic notification body.
    assert api_module._push_body_for_device("Личный текст", "text", False) == "Новое сообщение"
    assert api_module._push_body_for_device("Личный текст", "text", True) == "Личный текст"
    assert api_module._push_body_for_device("", "video", False) == "Новое сообщение"
    assert api_module._push_body_for_device("", "video", True) == "Видео"


def test_readiness_and_security_headers() -> None:
    response = client.get("/ready")
    assert response.status_code == 200, response.text
    assert response.json()["database"] == "ready"
    assert response.headers["x-content-type-options"] == "nosniff"
    assert response.headers["x-frame-options"] == "DENY"
    health = client.get("/health")
    assert health.status_code == 200
    assert "e2e_key_directory" in health.json()["features"]
    assert "encrypted_message_relay" in health.json()["features"]
    assert "voice_messages" in health.json()["features"]


def test_chat_creation_rate_limit_is_enforced(monkeypatch) -> None:
    headers = _register("rate_limit_user")
    _register("rate_limit_peer")
    api_module._rate_buckets.clear()
    monkeypatch.setitem(api_module.RATE_LIMIT_RULES, "chat_create", (1, 60))
    first = client.post("/chats/direct", headers=headers, json={"username": "rate_limit_peer"})
    assert first.status_code == 200, first.text
    second = client.post("/chats/direct", headers=headers, json={"username": "rate_limit_peer"})
    assert second.status_code == 429
    assert second.json()["code"] == "rate_limited"
    assert int(second.headers["retry-after"]) > 0


def test_channel_comments_thread_permissions_and_soft_delete() -> None:
    owner = _register("channel_comment_owner")
    subscriber = _register("channel_comment_subscriber")
    outsider = _register("channel_comment_outsider")
    channel = client.post("/channels", headers=owner, json={
        "title": "Комментарии PlyrGram", "username": "comments_channel",
        "description": "Тест комментариев", "is_public": True,
    })
    assert channel.status_code == 200, channel.text
    channel_id = channel.json()["id"]
    assert client.post(f"/channels/{channel_id}/subscribe", headers=subscriber).status_code == 200
    post = client.post(f"/chats/{channel_id}/messages", headers=owner,
                       json={"content": "Новая публикация"})
    assert post.status_code == 200, post.text
    post_id = post.json()["id"]
    denied = client.post(f"/channels/{channel_id}/posts/{post_id}/comments", headers=outsider,
                         json={"content": "Не подписан"})
    assert denied.status_code == 404
    first = client.post(f"/channels/{channel_id}/posts/{post_id}/comments", headers=subscriber,
                        json={"content": "Первый комментарий"})
    assert first.status_code == 200, first.text
    first_id = first.json()["id"]
    reply = client.post(f"/channels/{channel_id}/posts/{post_id}/comments", headers=owner,
                        json={"content": "Ответ автора", "parent_comment_id": first_id})
    assert reply.status_code == 200, reply.text
    comments = client.get(f"/channels/{channel_id}/posts/{post_id}/comments", headers=subscriber)
    assert comments.status_code == 200
    assert len(comments.json()["comments"]) == 2
    assert comments.json()["comments"][1]["parent_comment_id"] == first_id
    forbidden = client.delete(
        f"/channels/{channel_id}/posts/{post_id}/comments/{reply.json()['id']}",
        headers=subscriber,
    )
    assert forbidden.status_code == 403
    removed = client.delete(
        f"/channels/{channel_id}/posts/{post_id}/comments/{first_id}", headers=subscriber,
    )
    assert removed.status_code == 200


def test_story_archive_is_private_and_owner_can_retrieve_expired_media(tmp_path, monkeypatch) -> None:
    owner = _register("story_archive_owner")
    stranger = _register("story_archive_stranger")
    monkeypatch.setattr(api_module, "UPLOAD_DIR", tmp_path / "uploads")
    png = b"\x89PNG\r\n\x1a\n" + b"archive-test-image"
    upload = client.post("/stories/media", headers=owner,
                         files={"upload": ("archive.png", png, "image/png")},
                         data={"caption": "В архиве", "background_index": "0", "visibility": "everyone"})
    assert upload.status_code == 200, upload.text
    story_id = upload.json()["id"]
    with api_module.SessionLocal.begin() as db:
        story = db.get(api_module.Story, story_id)
        story.expires_at = datetime.now(timezone.utc) - timedelta(minutes=1)
    own_archive = client.get("/stories/archive", headers=owner)
    assert own_archive.status_code == 200
    assert any(item["id"] == story_id for item in own_archive.json()["stories"])
    stranger_archive = client.get("/stories/archive", headers=stranger)
    assert all(item["id"] != story_id for item in stranger_archive.json()["stories"])
    assert client.get(f"/stories/{story_id}/media", headers=owner).content == png
    assert client.get(f"/stories/{story_id}/media", headers=stranger).status_code == 404


def test_redis_rate_limiter_uses_shared_counter(monkeypatch) -> None:
    class FakeRedis:
        def __init__(self):
            self.calls = []

        async def eval(self, script, key_count, key, window):
            self.calls.append((key_count, key, window))
            return [1, window]

    fake = FakeRedis()
    monkeypatch.setenv("RATE_LIMIT_REDIS_URL", "redis://test/0")
    monkeypatch.setattr(api_module, "_rate_limit_redis", fake)
    allowed, retry_after = __import__("asyncio").run(
        api_module._check_rate_limit("chat_create", "user:42")
    )
    assert allowed is True
    assert retry_after == 60
    assert fake.calls and fake.calls[0][0] == 1
    assert "user:42" not in fake.calls[0][1]  # account identifiers are hashed in Redis keys


def test_redis_rate_limiter_fails_closed_in_production(monkeypatch) -> None:
    class BrokenRedis:
        async def eval(self, *args, **kwargs):
            raise ConnectionError("redis unavailable")

    monkeypatch.setenv("RATE_LIMIT_REDIS_URL", "redis://test/0")
    monkeypatch.setenv("APP_ENV", "production")
    monkeypatch.setattr(api_module, "_rate_limit_redis", BrokenRedis())
    with __import__("pytest").raises(RuntimeError, match="Redis rate limiter"):
        __import__("asyncio").run(
            api_module._check_rate_limit("chat_create", "user:42")
        )


def test_call_signaling_is_disabled() -> None:
    alice = _register("call_disabled_alice")
    bob = _register("call_disabled_bob")
    chat = client.post("/chats/direct", headers=alice, json={"username": "call_disabled_bob"})
    assert chat.status_code == 200
    chat_id = chat.json()["id"]
    token = alice["Authorization"].removeprefix("Bearer ")
    with client.websocket_connect(f"/ws/chats/{chat_id}") as socket:
        socket.send_json({"token": token})
        assert socket.receive_json()["event"] == "connected"
        socket.send_json({"event": "call_invite", "call_id": "call_disabled_123", "data": {"video": True}})
        response = socket.receive_json()
        assert response == {"event": "error", "code": "unsupported_event"}


def _b64url(raw: bytes) -> str:
    import base64
    return base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")


def test_e2e_device_key_directory_and_encrypted_message_relay() -> None:
    alice = _register("e2e_alice")
    bob = _register("e2e_bob")
    chat = client.post("/chats/direct", headers=alice, json={"username": "e2e_bob"})
    assert chat.status_code == 200, chat.text
    chat_id = chat.json()["id"]

    alice_key = {
        "device_id": "alice-device-0001",
        "identity_public_key": _b64url(b"A" * 32),
        "signed_prekey_public": _b64url(b"B" * 32),
        "signed_prekey_signature": _b64url(b"S" * 64),
    }
    bob_key = {
        "device_id": "bob-device-000001",
        "identity_public_key": _b64url(b"C" * 32),
        "signed_prekey_public": _b64url(b"D" * 32),
        "signed_prekey_signature": _b64url(b"T" * 64),
    }
    assert client.post(f"/chats/{chat_id}/e2e/keys", headers=alice, json=alice_key).status_code == 200
    assert client.post(f"/chats/{chat_id}/e2e/keys", headers=bob, json=bob_key).status_code == 200

    directory = client.get(f"/chats/{chat_id}/e2e/keys", headers=alice)
    assert directory.status_code == 200
    assert {item["device_id"] for item in directory.json()["keys"]} == {
        "alice-device-0001", "bob-device-000001"
    }

    envelope = {
        "sender_device_id": "alice-device-0001",
        "recipient_device_id": "bob-device-000001",
        "algorithm": "X25519-AES256GCM-v1",
        "nonce": _b64url(b"N" * 12),
        "ciphertext": _b64url(b"C" * 32),
    }
    sent = client.post(f"/chats/{chat_id}/encrypted-messages", headers=alice, json=envelope)
    assert sent.status_code == 200, sent.text
    assert sent.json()["type"] == "encrypted"
    assert "plaintext" not in sent.json()["content"]

    history = client.get(f"/chats/{chat_id}/messages", headers=bob)
    assert history.status_code == 200
    stored = history.json()["messages"][-1]
    assert stored["type"] == "encrypted"
    assert '"ciphertext"' in stored["content"]


def test_e2e_key_identity_is_immutable_and_bad_envelope_is_rejected() -> None:
    alice = _register("e2e_immutable")
    bob = _register("e2e_peer")
    chat = client.post("/chats/direct", headers=alice, json={"username": "e2e_peer"})
    chat_id = chat.json()["id"]
    key = {
        "device_id": "immutable-device-01",
        "identity_public_key": _b64url(b"A" * 32),
        "signed_prekey_public": _b64url(b"B" * 32),
        "signed_prekey_signature": _b64url(b"S" * 64),
    }
    assert client.post(f"/chats/{chat_id}/e2e/keys", headers=alice, json=key).status_code == 200
    rotated_identity = dict(key, identity_public_key=_b64url(b"Z" * 32))
    conflict = client.post(f"/chats/{chat_id}/e2e/keys", headers=alice, json=rotated_identity)
    assert conflict.status_code == 409
    malformed = client.post(f"/chats/{chat_id}/e2e/keys", headers=bob, json=dict(key, device_id="short"))
    assert malformed.status_code == 422


def test_server_gift_purchase_and_single_item_craft_are_authoritative() -> None:
    owner = _register("gift_crafter_one")
    catalog = client.get("/gifts").json()["gifts"]
    common = next(gift for gift in catalog if gift["rarity"] == "common")
    before = client.get("/wallet", headers=owner).json()["test_stars"]

    purchased = client.post("/gifts/purchase", headers=owner, json={
        "gift_id": common["id"], "background_index": 2, "pattern_index": 4,
    })
    assert purchased.status_code == 200, purchased.text
    bought = purchased.json()["collectible"]
    assert purchased.json()["balance"] == before - common["price"]

    crafted = client.post("/collectibles/craft", headers=owner, json={
        "collectible_ids": [bought["id"]],
    })
    assert crafted.status_code == 200, crafted.text
    payload = crafted.json()
    assert payload["crafted"] is True
    assert payload["success"] is True and payload["guaranteed"] is True
    assert payload["inputs_consumed"] == 1
    assert payload["from_rarity"] == "common"
    assert payload["to_rarity"] == "rare"
    assert payload["result"]["rarity"] == "rare"

    inventory = client.get("/me/collection", headers=owner).json()["collectibles"]
    assert len(inventory) == 1
    assert inventory[0]["id"] == payload["result"]["id"]
    assert all(item["id"] != bought["id"] for item in inventory)
    # Crafting itself does not spend Stars; only the original store purchase did.
    assert client.get("/wallet", headers=owner).json()["test_stars"] == before - common["price"]
    # Consumed items cannot be upgraded or listed again.
    assert client.post(f"/collectibles/{bought['id']}/upgrade", headers=owner).status_code == 404
    assert client.post(f"/collectibles/{bought['id']}/list", headers=owner, json={"price": 125}).status_code == 404


def test_server_craft_accepts_up_to_four_and_checks_ownership() -> None:
    sender = _register("gift_crafter_sender")
    owner = _register("gift_crafter_four")
    outsider = _register("gift_crafter_outsider")
    chat = client.post("/chats/direct", headers=sender, json={"username": "gift_crafter_four"})
    assert chat.status_code == 200
    gifts = client.get("/gifts").json()["gifts"]
    common = next(gift for gift in gifts if gift["rarity"] == "common")
    owned_ids = []
    for _ in range(4):
        sent = client.post(f"/chats/{chat.json()['id']}/gifts", headers=sender, json={
            "gift_id": common["id"], "receiver_username": "gift_crafter_four",
        })
        assert sent.status_code == 200, sent.text
        owned_ids.append(sent.json()["collectible"]["id"])

    too_many = client.post("/collectibles/craft", headers=owner, json={
        "collectible_ids": owned_ids + ["extra"],
    })
    assert too_many.status_code == 422
    duplicate = client.post("/collectibles/craft", headers=owner, json={
        "collectible_ids": [owned_ids[0], owned_ids[0]],
    })
    assert duplicate.status_code == 422
    forbidden = client.post("/collectibles/craft", headers=outsider, json={
        "collectible_ids": [owned_ids[0]],
    })
    assert forbidden.status_code == 404

    crafted = client.post("/collectibles/craft", headers=owner, json={
        "collectible_ids": owned_ids,
    })
    assert crafted.status_code == 200, crafted.text
    assert crafted.json()["inputs_consumed"] == 4
    assert crafted.json()["input_serial_numbers"] and len(crafted.json()["input_serial_numbers"]) == 4
    assert len(client.get("/me/collection", headers=owner).json()["collectibles"]) == 1


def test_collectible_wear_and_style_are_server_persisted() -> None:
    owner = _register("gift_profile_owner")
    stranger = _register("gift_profile_stranger")
    common = next(gift for gift in client.get("/gifts").json()["gifts"] if gift["rarity"] == "common")
    bought = client.post("/gifts/purchase", headers=owner, json={"gift_id": common["id"]})
    assert bought.status_code == 200, bought.text
    item_id = bought.json()["collectible"]["id"]

    styled = client.patch(f"/collectibles/{item_id}/style", headers=owner, json={
        "background_index": 7, "pattern_index": 12,
    })
    assert styled.status_code == 200
    assert styled.json()["background_index"] == 7
    worn = client.post(f"/collectibles/{item_id}/wear", headers=owner)
    assert worn.status_code == 200, worn.text
    assert worn.json()["worn"] is True
    featured = client.get("/me/featured-gift", headers=owner)
    assert featured.status_code == 200
    assert featured.json()["featured"]["id"] == item_id
    assert featured.json()["featured"]["background_index"] == 7
    assert client.post(f"/collectibles/{item_id}/wear", headers=stranger).status_code == 404
    removed = client.delete("/me/featured-gift", headers=owner)
    assert removed.status_code == 200 and removed.json()["removed"] is True
    assert client.get("/me/featured-gift", headers=owner).json()["featured"] is None


def test_crafting_replaces_featured_gift_with_result() -> None:
    sender = _register("gift_feature_sender")
    owner = _register("gift_feature_owner")
    chat = client.post("/chats/direct", headers=sender, json={"username": "gift_feature_owner"})
    assert chat.status_code == 200
    common = next(gift for gift in client.get("/gifts").json()["gifts"] if gift["rarity"] == "common")
    sent = client.post(f"/chats/{chat.json()['id']}/gifts", headers=sender, json={
        "gift_id": common["id"], "receiver_username": "gift_feature_owner",
    })
    assert sent.status_code == 200
    input_id = sent.json()["collectible"]["id"]
    assert client.post(f"/collectibles/{input_id}/wear", headers=owner).status_code == 200
    result = client.post("/collectibles/craft", headers=owner, json={"collectible_ids": [input_id]})
    assert result.status_code == 200, result.text
    featured = client.get("/me/featured-gift", headers=owner).json()["featured"]
    assert featured["id"] == result.json()["result"]["id"]


def test_featured_gift_is_removed_when_listed_or_transferred() -> None:
    owner = _register("gift_feature_lifecycle")
    recipient = _register("gift_feature_target")
    common = next(gift for gift in client.get("/gifts").json()["gifts"] if gift["rarity"] == "common")

    purchased = client.post("/gifts/purchase", headers=owner, json={"gift_id": common["id"]})
    assert purchased.status_code == 200, purchased.text
    item_id = purchased.json()["collectible"]["id"]
    assert client.post(f"/collectibles/{item_id}/wear", headers=owner).status_code == 200
    listed = client.post(f"/collectibles/{item_id}/list", headers=owner, json={"price": 125})
    assert listed.status_code == 200, listed.text
    assert client.get("/me/featured-gift", headers=owner).json()["featured"] is None

    cancelled = client.delete(f"/marketplace/listings/{listed.json()['listing_id']}", headers=owner)
    assert cancelled.status_code == 200
    assert client.post(f"/collectibles/{item_id}/wear", headers=owner).status_code == 200
    transferred = client.post(f"/collectibles/{item_id}/transfer", headers=owner,
                              json={"receiver_username": "gift_feature_target"})
    assert transferred.status_code == 200, transferred.text
    assert client.get("/me/featured-gift", headers=owner).json()["featured"] is None
    assert client.get("/me/featured-gift", headers=recipient).json()["featured"] is None
    recipient_collection = client.get("/me/collection", headers=recipient).json()["collectibles"]
    assert any(item["id"] == item_id for item in recipient_collection)


def test_listed_gift_cannot_be_crafted_worn_or_transferred() -> None:
    owner = _register("gift_listing_guard")
    receiver = _register("gift_listing_target")
    common = next(gift for gift in client.get("/gifts").json()["gifts"] if gift["rarity"] == "common")
    bought = client.post("/gifts/purchase", headers=owner, json={"gift_id": common["id"]})
    assert bought.status_code == 200, bought.text
    item_id = bought.json()["collectible"]["id"]
    listing = client.post(f"/collectibles/{item_id}/list", headers=owner, json={"price": 125})
    assert listing.status_code == 200, listing.text

    assert client.post("/collectibles/craft", headers=owner, json={"collectible_ids": [item_id]}).status_code == 409
    assert client.post(f"/collectibles/{item_id}/wear", headers=owner).status_code == 409
    assert client.post(f"/collectibles/{item_id}/transfer", headers=owner,
                       json={"receiver_username": "gift_listing_target"}).status_code == 409
    assert len(client.get("/me/collection", headers=owner).json()["collectibles"]) == 1
    assert client.get("/me/collection", headers=receiver).json()["collectibles"] == []


def test_craft_history_is_private_ordered_and_reports_result_lifecycle() -> None:
    owner = _register("craft_history_owner")
    stranger = _register("craft_history_stranger")
    common = next(gift for gift in client.get("/gifts").json()["gifts"] if gift["rarity"] == "common")
    purchased = client.post("/gifts/purchase", headers=owner, json={"gift_id": common["id"]})
    assert purchased.status_code == 200, purchased.text
    input_id = purchased.json()["collectible"]["id"]
    crafted = client.post("/collectibles/craft", headers=owner, json={"collectible_ids": [input_id]})
    assert crafted.status_code == 200, crafted.text

    history = client.get("/collectibles/craft-history", headers=owner)
    assert history.status_code == 200
    payload = history.json()["history"]
    assert len(payload) == 1
    assert payload[0]["input_count"] == 1
    assert payload[0]["input_collectible_ids"] == [input_id]
    assert payload[0]["from_rarity"] == "common"
    assert payload[0]["to_rarity"] == "rare"
    assert payload[0]["result"]["id"] == crafted.json()["result"]["id"]
    assert payload[0]["result"]["active"] is True

    assert client.get("/collectibles/craft-history", headers=stranger).json()["history"] == []
    assert client.get("/collectibles/craft-history?limit=0", headers=owner).json()["limit"] == 1
    assert client.get("/collectibles/craft-history?limit=999", headers=owner).json()["limit"] == 100


def test_scheduled_messages_are_private_and_can_be_cancelled() -> None:
    alice = _register("schedule_alice")
    bob = _register("schedule_bob")
    chat = client.post("/chats/direct", headers=alice, json={"username": "schedule_bob"})
    assert chat.status_code == 200
    chat_id = chat.json()["id"]
    due = (datetime.now(timezone.utc) + timedelta(minutes=5)).isoformat()
    created = client.post(
        f"/chats/{chat_id}/scheduled-messages", headers=alice,
        json={"content": "Напомнить о встрече", "scheduled_at": due},
    )
    assert created.status_code == 200, created.text
    item = created.json()
    assert item["status"] == "pending"
    assert item["content"] == "Напомнить о встрече"

    own = client.get(f"/chats/{chat_id}/scheduled-messages", headers=alice)
    assert own.status_code == 200
    assert [row["id"] for row in own.json()["scheduled_messages"]] == [item["id"]]
    peer = client.get(f"/chats/{chat_id}/scheduled-messages", headers=bob)
    assert peer.status_code == 200
    assert peer.json()["scheduled_messages"] == []

    forbidden_cancel = client.delete(f"/scheduled-messages/{item['id']}", headers=bob)
    assert forbidden_cancel.status_code == 404
    cancelled = client.delete(f"/scheduled-messages/{item['id']}", headers=alice)
    assert cancelled.status_code == 200
    assert cancelled.json()["cancelled"] is True
    assert client.get(f"/chats/{chat_id}/scheduled-messages", headers=alice).json()["scheduled_messages"] == []


def test_due_scheduled_message_becomes_a_regular_chat_message() -> None:
    import asyncio

    alice = _register("schedule_dispatcher")
    bob = _register("schedule_dispatch_peer")
    chat = client.post("/chats/direct", headers=alice, json={"username": "schedule_dispatch_peer"})
    chat_id = chat.json()["id"]
    due = (datetime.now(timezone.utc) + timedelta(minutes=5)).isoformat()
    created = client.post(
        f"/chats/{chat_id}/scheduled-messages", headers=alice,
        json={"content": "Отправить автоматически", "scheduled_at": due},
    )
    assert created.status_code == 200, created.text
    scheduled_id = created.json()["id"]
    with api_module.SessionLocal.begin() as db:
        row = db.get(api_module.ScheduledMessage, scheduled_id)
        row.scheduled_at = datetime.now(timezone.utc).replace(tzinfo=None) - timedelta(seconds=1)

    dispatched = asyncio.run(api_module._dispatch_due_scheduled_messages_once())
    assert dispatched == 1
    history = client.get(f"/chats/{chat_id}/messages", headers=bob)
    assert history.status_code == 200
    sent = [item for item in history.json()["messages"] if item["content"] == "Отправить автоматически"]
    assert len(sent) == 1
    with api_module.SessionLocal() as db:
        row = db.get(api_module.ScheduledMessage, scheduled_id)
        assert row.status == "sent"
        assert row.sent_message_id == sent[0]["id"]


def test_scheduled_message_rejects_near_past_or_blank_content() -> None:
    alice = _register("schedule_validation")
    chat = client.post("/chats/direct", headers=alice, json={"username": "schedule_validation_peer"})
    # The peer account is seeded separately because direct chat requires an existing recipient.
    if chat.status_code != 200:
        _register("schedule_validation_peer")
        chat = client.post("/chats/direct", headers=alice, json={"username": "schedule_validation_peer"})
    chat_id = chat.json()["id"]
    too_soon = client.post(
        f"/chats/{chat_id}/scheduled-messages", headers=alice,
        json={"content": "Поздно", "scheduled_at": (datetime.now(timezone.utc) + timedelta(seconds=10)).isoformat()},
    )
    assert too_soon.status_code == 400
    blank = client.post(
        f"/chats/{chat_id}/scheduled-messages", headers=alice,
        json={"content": "   ", "scheduled_at": (datetime.now(timezone.utc) + timedelta(minutes=5)).isoformat()},
    )
    assert blank.status_code == 422


def test_chat_draft_is_private_to_each_member_and_syncs_with_reply_context() -> None:
    alice = _register("draft_alice")
    bob = _register("draft_bob")
    outsider = _register("draft_outsider")
    chat = client.post("/chats/direct", headers=alice, json={"username": "draft_bob"})
    assert chat.status_code == 200
    chat_id = chat.json()["id"]

    original = client.post(
        f"/chats/{chat_id}/messages", headers=alice, json={"content": "Исходное сообщение"},
    )
    assert original.status_code == 200
    original_id = original.json()["id"]

    saved = client.post(
        f"/chats/{chat_id}/draft", headers=alice,
        json={"content": "Черновик ответа", "reply_to_id": original_id},
    )
    assert saved.status_code == 200, saved.text
    assert saved.json()["content"] == "Черновик ответа"
    assert saved.json()["reply_to_id"] == original_id

    restored = client.get(f"/chats/{chat_id}/draft", headers=alice)
    assert restored.status_code == 200
    assert restored.json()["content"] == "Черновик ответа"
    assert restored.json()["reply_to_id"] == original_id

    # Drafts are per-user: another member does not see Alice's text.
    bobs_draft = client.get(f"/chats/{chat_id}/draft", headers=bob)
    assert bobs_draft.status_code == 200
    assert bobs_draft.json()["content"] == ""
    assert bobs_draft.json()["reply_to_id"] is None

    # Non-members must not be able to read or alter a conversation draft.
    forbidden_read = client.get(f"/chats/{chat_id}/draft", headers=outsider)
    assert forbidden_read.status_code == 404
    forbidden_write = client.post(
        f"/chats/{chat_id}/draft", headers=outsider, json={"content": "private"},
    )
    assert forbidden_write.status_code == 404

    cleared = client.post(f"/chats/{chat_id}/draft", headers=alice, json={"content": ""})
    assert cleared.status_code == 200
    assert cleared.json()["cleared"] is True
    after_clear = client.get(f"/chats/{chat_id}/draft", headers=alice)
    assert after_clear.status_code == 200
    assert after_clear.json()["content"] == ""


def test_group_mentions_resolve_only_current_chat_members() -> None:
    sender = _register("mention_sender")
    _register("mention_member")
    outsider = _register("mention_outsider")
    created = client.post("/chats/group", headers=sender, json={
        "title": "Mentions QA", "usernames": ["mention_member"],
    })
    assert created.status_code == 200, created.text
    chat_id = created.json()["id"]

    members = client.get(f"/chats/{chat_id}/members", headers=sender)
    assert members.status_code == 200
    assert {row["username"] for row in members.json()["members"]} == {
        "mention_sender", "mention_member",
    }

    sent = client.post(f"/chats/{chat_id}/messages", headers=sender, json={
        "content": "Привет @mention_member и @mention_outsider, а также @unknown_user",
    })
    assert sent.status_code == 200, sent.text
    mentions = sent.json()["payload"].get("mentions", [])
    assert [row["username"] for row in mentions] == ["mention_member"]
    assert mentions[0]["user_id"] > 0

    # An outsider cannot inspect the member list or receive mention resolution.
    denied = client.get(f"/chats/{chat_id}/members", headers=outsider)
    assert denied.status_code == 404


def test_public_user_profile_respects_privacy_and_exposes_contact_state() -> None:
    viewer = _register("profile_viewer")
    owner = _register("profile_owner")
    with api_module.SessionLocal.begin() as db:
        target = db.scalar(api_module.select(api_module.User).where(api_module.User.username == "profile_owner"))
        target.phone_id = "internal-123456"
        target.bio = "Привет! Это мой профиль."
        target.avatar_id = "avatar_03"
    response = client.get("/users/profile_owner", headers=viewer)
    assert response.status_code == 200, response.text
    profile = response.json()
    assert profile["username"] == "profile_owner"
    assert profile["bio"] == "Привет! Это мой профиль."
    assert profile["avatar_id"] == "avatar_03"
    assert profile["phone_id"] is None
    assert profile["is_contact"] is False
    assert profile["is_self"] is False
    assert profile["common_groups"] == []

    added = client.post("/contacts", headers=viewer, json={"username": "profile_owner"})
    assert added.status_code == 200
    refreshed = client.get("/users/profile_owner", headers=viewer)
    assert refreshed.status_code == 200
    assert refreshed.json()["is_contact"] is True


def test_public_user_profile_hides_blocked_accounts() -> None:
    viewer = _register("profile_blocker")
    target = _register("profile_blocked")
    blocked = client.post("/me/blocked", headers=viewer, json={"username": "profile_blocked"})
    assert blocked.status_code == 200
    response = client.get("/users/profile_blocked", headers=viewer)
    assert response.status_code == 404


def test_public_user_profile_honors_explicit_photo_and_id_privacy_flags() -> None:
    viewer = _register("profile_privacy_viewer")
    owner = _register("profile_privacy_owner")
    with api_module.SessionLocal.begin() as db:
        target = db.scalar(api_module.select(api_module.User).where(
            api_module.User.username == "profile_privacy_owner"))
        target.phone_id = "visible-id-12345"
        target.avatar_id = "avatar_07"
        db.add(api_module.UserPrivacySettings(
            user_id=target.id, show_internal_id=True, show_profile_photo=False,
            allow_group_invites=True, read_receipts=True,
        ))
    response = client.get("/users/profile_privacy_owner", headers=viewer)
    assert response.status_code == 200, response.text
    assert response.json()["phone_id"] == "visible-id-12345"
    assert response.json()["avatar_id"] is None


def test_profile_avatar_upload_download_and_privacy(monkeypatch) -> None:
    alice = _register("avatar_owner")
    bob = _register("avatar_viewer")
    storage = Path(_TEST_DIR.name) / "profile_avatars"
    monkeypatch.setattr(api_module, "UPLOAD_DIR", storage)
    png = b"\x89PNG\r\n\x1a\n" + b"test-avatar-payload"

    upload = client.post("/me/avatar", headers=alice,
        files={"upload": ("profile.png", png, "image/png")})
    assert upload.status_code == 200, upload.text
    assert upload.json()["avatar_url"] == "/users/avatar_owner/avatar"

    visible = client.get("/users/avatar_owner/avatar", headers=bob)
    assert visible.status_code == 200
    assert visible.content == png
    assert visible.headers["content-type"].startswith("image/png")

    hidden = client.patch("/me/privacy", headers=alice, json={
        "show_internal_id": False, "show_profile_photo": False,
        "allow_group_invites": True, "read_receipts": True,
    })
    assert hidden.status_code == 200, hidden.text
    assert client.get("/users/avatar_owner/avatar", headers=bob).status_code == 404
    assert client.get("/users/avatar_owner/avatar", headers=alice).status_code == 200


def test_profile_avatar_rejects_unsupported_and_oversized_files() -> None:
    auth = _register("avatar_validation")
    unsupported = client.post("/me/avatar", headers=auth,
        files={"upload": ("not-image.txt", b"plain text", "text/plain")})
    assert unsupported.status_code == 415
    oversized = client.post("/me/avatar", headers=auth,
        files={"upload": ("huge.png", b"\x89PNG\r\n\x1a\n" + b"x" * (5 * 1024 * 1024), "image/png")})
    assert oversized.status_code == 413


def test_telegram_sticker_pack_import_and_chat_delivery(monkeypatch, tmp_path) -> None:
    owner = _register("sticker_pack_owner")
    receiver = _register("sticker_pack_receiver")
    monkeypatch.setattr(api_module, "TELEGRAM_BOT_TOKEN", "test-telegram-bot-token")
    monkeypatch.setattr(api_module, "UPLOAD_DIR", tmp_path / "uploads")
    webp = b"RIFF" + (4).to_bytes(4, "little") + b"WEBP" + b"test"

    def fake_bot_json(method: str, params=None):
        if method == "getStickerSet":
            assert params["name"] == "PlyrgramTestPack"
            return {"title": "Test Sticker Pack", "stickers": [{
                "file_id": "tg-file-1", "file_unique_id": "tg-unique-1", "emoji": "😀",
            }]}
        raise AssertionError(method)

    monkeypatch.setattr(api_module, "_telegram_bot_json", fake_bot_json)
    monkeypatch.setattr(api_module, "_telegram_sticker_file", lambda file_id, max_bytes: (webp, "image/webp"))

    imported = client.post("/stickers/import-telegram", headers=owner,
        json={"pack_url": "https://t.me/addstickers/PlyrgramTestPack"})
    assert imported.status_code == 200, imported.text
    pack = imported.json()
    assert pack["title"] == "Test Sticker Pack"
    assert len(pack["items"]) == 1
    item_id = pack["items"][0]["id"]

    listed = client.get("/stickers/packs", headers=owner)
    assert listed.status_code == 200
    assert listed.json()["packs"][0]["id"] == pack["id"]

    chat = client.post("/chats/direct", headers=owner, json={"username": "sticker_pack_receiver"})
    assert chat.status_code == 200
    chat_id = chat.json()["id"]
    sent = client.post(f"/chats/{chat_id}/stickers/{item_id}", headers=owner)
    assert sent.status_code == 200, sent.text
    assert sent.json()["type"] == "sticker"
    assert sent.json()["payload"]["sticker_item_id"] == item_id

    downloaded = client.get(f"/stickers/items/{item_id}", headers=receiver)
    assert downloaded.status_code == 200
    assert downloaded.content == webp

    removed = client.delete(f"/stickers/packs/{pack['id']}", headers=owner)
    assert removed.status_code == 200
    assert client.get(f"/stickers/packs", headers=owner).json()["packs"] == []
    # Uninstalling a pack must not break sticker media already sent to a chat.
    assert client.get(f"/stickers/items/{item_id}", headers=receiver).status_code == 200


def test_telegram_sticker_import_rejects_non_pack_urls() -> None:
    owner = _register("sticker_bad_link")
    response = client.post("/stickers/import-telegram", headers=owner,
        json={"pack_url": "https://example.com/not-a-sticker-pack"})
    assert response.status_code == 422


def test_sticker_format_detection_validates_tgs_and_webm() -> None:
    import gzip
    import json
    tgs = gzip.compress(json.dumps({"w": 512, "h": 512, "fr": 30, "ip": 0, "op": 60, "layers": []}).encode())
    assert api_module.detect_sticker_type(tgs) == "application/x-tgsticker"
    assert api_module.detect_sticker_type(b"\x1a\x45\xdf\xa3" + b"webm") == "video/webm"
    assert api_module.detect_sticker_type(gzip.compress(b"not-json")) is None


def test_telegram_sticker_pack_import_requires_server_bot_token(monkeypatch) -> None:
    owner = _register("sticker_token_missing")
    monkeypatch.setattr(api_module, "TELEGRAM_BOT_TOKEN", "")
    response = client.post("/stickers/import-telegram", headers=owner,
        json={"pack_url": "https://t.me/addstickers/SomePublicPack"})
    assert response.status_code == 503
    assert "TELEGRAM_BOT_TOKEN" in response.json()["detail"]


def test_imported_sticker_media_is_not_visible_to_unrelated_users(monkeypatch, tmp_path) -> None:
    owner = _register("sticker_privacy_owner")
    receiver = _register("sticker_privacy_receiver")
    outsider = _register("sticker_privacy_outsider")
    monkeypatch.setattr(api_module, "TELEGRAM_BOT_TOKEN", "test-telegram-bot-token")
    monkeypatch.setattr(api_module, "UPLOAD_DIR", tmp_path / "uploads")
    webp = b"RIFF" + (4).to_bytes(4, "little") + b"WEBP" + b"private-test"
    monkeypatch.setattr(api_module, "_telegram_bot_json", lambda method, params=None: {
        "title": "Private Test Pack", "stickers": [{
            "file_id": "tg-private-file", "file_unique_id": "tg-private-unique", "emoji": "⭐",
        }],
    })
    monkeypatch.setattr(api_module, "_telegram_sticker_file", lambda file_id, max_bytes: (webp, "image/webp"))
    imported = client.post("/stickers/import-telegram", headers=owner,
        json={"pack_url": "https://t.me/addstickers/PrivateTestPack"})
    assert imported.status_code == 200
    item_id = imported.json()["items"][0]["id"]
    chat = client.post("/chats/direct", headers=owner, json={"username": "sticker_privacy_receiver"})
    assert chat.status_code == 200
    sent = client.post(f"/chats/{chat.json()['id']}/stickers/{item_id}", headers=owner)
    assert sent.status_code == 200
    assert client.get(f"/stickers/items/{item_id}", headers=receiver).status_code == 200
    assert client.get(f"/stickers/items/{item_id}", headers=outsider).status_code == 404


def test_sticker_preferences_sync_favorites_and_recent() -> None:
    owner = _register("sticker_sync_owner")
    initial = client.get("/stickers/preferences", headers=owner)
    assert initial.status_code == 200
    assert initial.json() == {"favorites": [], "recent": []}

    saved = client.put("/stickers/preferences", headers=owner, json={
        "favorites": [
            "assets/plyrgram/stickers/sticker_01.png",
            "assets/plyrgram/stickers/sticker_80.png",
        ],
        "recent": [
            "assets/plyrgram/stickers/sticker_80.png",
            "assets/plyrgram/stickers/sticker_02.png",
        ],
    })
    assert saved.status_code == 200, saved.text
    assert saved.json()["saved"] is True

    # A second device using the same account receives the same server-side state.
    restored = client.get("/stickers/preferences", headers=owner)
    assert restored.status_code == 200
    assert restored.json()["favorites"] == [
        "assets/plyrgram/stickers/sticker_01.png",
        "assets/plyrgram/stickers/sticker_80.png",
    ]
    assert restored.json()["recent"] == [
        "assets/plyrgram/stickers/sticker_80.png",
        "assets/plyrgram/stickers/sticker_02.png",
    ]


def test_sticker_preferences_reject_unknown_or_traversal_paths() -> None:
    owner = _register("sticker_sync_invalid")
    for key in ("../../secrets.png", "assets/plyrgram/stickers/sticker_81.png", "remote:" + "a" * 32):
        response = client.put("/stickers/preferences", headers=owner,
                              json={"favorites": [key], "recent": []})
        assert response.status_code == 422, (key, response.text)
    # Failed replacement is atomic; the empty preference list remains intact.
    restored = client.get("/stickers/preferences", headers=owner)
    assert restored.status_code == 200
    assert restored.json() == {"favorites": [], "recent": []}


def test_sticker_preferences_require_auth_and_enforce_limits() -> None:
    assert client.get("/stickers/preferences").status_code == 401
    owner = _register("sticker_sync_limits")
    too_many = [f"assets/plyrgram/stickers/sticker_{i:02d}.png" for i in range(1, 202)]
    response = client.put("/stickers/preferences", headers=owner,
                          json={"favorites": too_many, "recent": []})
    assert response.status_code == 422
