#!/usr/bin/env python3
"""Report evidence-based release gates for PlyrGram 1.0.0.

Calls are intentionally excluded from the release scope. A server-side E2E key
relay is not counted as end-to-end encryption until the mobile cryptographic
client and key verification are implemented and reviewed.
"""
from __future__ import annotations

import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MOBILE = ROOT / "mobile"
BACKEND = ROOT / "backend"


def read(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8")
    except OSError:
        return ""


def main() -> int:
    pubspec = read(MOBILE / "pubspec.yaml")
    mobile_code = "\n".join(
        p.read_text(encoding="utf-8", errors="ignore")
        for p in (MOBILE / "lib").rglob("*.dart")
    )
    backend_code = read(BACKEND / "app" / "main.py")
    env = read(ROOT / ".env")
    firebase_android = MOBILE / "android" / "app" / "google-services.json"
    apk = MOBILE / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"
    device_evidence = ROOT / "RELEASE_DEVICE_TESTS.json"

    checks: list[tuple[str, str, str]] = []

    # Calls are deliberately not a gate: the owner explicitly removed them.
    checks.append(("Звонки", "ИСКЛЮЧЕНЫ ПО РЕШЕНИЮ ВЛАДЕЛЬЦА",
                   "Не входят в PlyrGram 1.0.0; голосовые сообщения остаются."))

    has_server_e2e = all(x in backend_code for x in (
        "E2EDeviceKey", "/e2e/keys", "/encrypted-messages", "X25519-AES256GCM-v1"
    ))
    has_client_crypto = any(x in mobile_code for x in (
        "SecretChatCrypto", "X25519", "AesGcm", "cryptography"
    ))
    e2e_status = "ГОТОВО" if has_server_e2e and has_client_crypto else (
        "СЕРВЕРНАЯ ОСНОВА ЕСТЬ, КЛИЕНТ НЕ ГОТОВ" if has_server_e2e else "НЕ ГОТОВО"
    )
    checks.append(("Секретные чаты E2E", e2e_status,
                   "Есть реестр публичных ключей и opaque relay; нет Flutter-шифрования, проверки подписей/отпечатков, защиты от MITM и независимого security review."))

    required_env = ["POSTGRES_PASSWORD", "JWT_SECRET", "BOT_API_SECRET",
                    "TELEGRAM_BOT_TOKEN", "API_DOMAIN"]
    env_values: dict[str, str] = {}
    for line in env.splitlines():
        if line.strip() and not line.lstrip().startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            env_values[key.strip()] = value.strip().strip('"').strip("'")
    env_configured = all(env_values.get(k) and "replace-with" not in env_values[k]
                         and "example.com" not in env_values[k] for k in required_env)
    compose = read(ROOT / "docker-compose.yml")
    compose_ready = all(x in compose for x in ("postgres:", "caddy:", "bot:", "redis:"))
    prod_status = "КОНФИГУРАЦИЯ ЛОКАЛЬНО НАЙДЕНА" if env_configured and compose_ready else (
        "ИНФРАСТРУКТУРА ПОДГОТОВЛЕНА, НЕ РАЗВЁРНУТА" if compose_ready else "НЕ ГОТОВО"
    )
    checks.append(("Production-сервер", prod_status,
                   "Нужны реальный VPS/домен, секреты, HTTPS, persistent volumes, мониторинг и успешная проверка backup/restore."))

    fcm_sender = "_send_fcm_to_chat_members" in backend_code and "FIREBASE_SERVICE_ACCOUNT_BASE64" in backend_code
    firebase_service_account = bool(env_values.get("FIREBASE_SERVICE_ACCOUNT_BASE64")
                                    or env_values.get("FIREBASE_SERVICE_ACCOUNT_JSON"))
    fcm_configured = firebase_android.is_file() and firebase_service_account
    checks.append(("Firebase Push", "КОНФИГУРАЦИЯ НАЙДЕНА" if fcm_sender and fcm_configured else
                   "КОД ЕСТЬ, ДОСТАВКА НЕ ПРОВЕРЕНА" if fcm_sender else "НЕ ГОТОВО",
                   "Для подтверждения нужны Firebase Android config, backend service account и реальное тестовое уведомление."))

    flutter = shutil.which("flutter")
    checks.append(("Flutter analyze / test", "SDK ДОСТУПЕН" if flutter else "НЕ ЗАПУЩЕНО",
                   f"Flutter найден: {flutter}; выполнить analyze и test." if flutter else
                   "В текущей среде Flutter SDK отсутствует; Android CI workflow подготовлен."))

    gift_backend_ready = all(x in backend_code for x in (
        "/gifts/purchase", "/collectibles/craft", "GiftCraftEvent", "FeaturedCollectible"
    ))
    gift_client_ready = all(x in mobile_code for x in (
        "collectibles/craft", "gifts/purchase", "marketplace/listings", "collectibles/"
    ))
    gift_status = "СЕРВЕРНАЯ ОСНОВА И UI ЕСТЬ" if gift_backend_ready and gift_client_ready else "НЕ ЗАКРЫТО"
    checks.append(("Подарки / NFT-инвентарь", gift_status,
                   "Есть серверная покупка, атомарный крафт 1–4, Wear, Transfer и marketplace UI; остаётся ручной Android QA."))

    checks.append(("Release APK", "APK СОБРАН" if apk.is_file() and apk.stat().st_size > 0 else "НЕ СОБРАН",
                   "Нужны успешная Release-сборка, checksum и установка APK на Android."))

    device_ok = False
    if device_evidence.is_file():
        try:
            evidence = json.loads(device_evidence.read_text(encoding="utf-8"))
            devices = evidence.get("devices", [])
            device_ok = len(devices) >= 2 and all(d.get("passed") is True for d in devices[:2])
        except (json.JSONDecodeError, AttributeError, TypeError):
            device_ok = False
    checks.append(("Два Android-устройства", "ПОДТВЕРЖДЕНО" if device_ok else "НЕТ ДОКАЗАТЕЛЬСТВ",
                   "Нужны два независимых устройства/аккаунта и фактические результаты в RELEASE_DEVICE_TESTS.json."))

    print("PLYRGRAM 1.0.0 — RELEASE PREFLIGHT")
    print("Звонки исключены из релиза; серверный E2E relay не считается готовым E2E.\n")
    for name, status, note in checks:
        print(f"• {name}: {status}\n  {note}")
    blockers = [x for x in checks if x[1] not in {
        "ИСКЛЮЧЕНЫ ПО РЕШЕНИЮ ВЛАДЕЛЬЦА", "ГОТОВО", "КОНФИГУРАЦИЯ ЛОКАЛЬНО НАЙДЕНА",
        "КОНФИГУРАЦИЯ НАЙДЕНА", "SDK ДОСТУПЕН", "APK СОБРАН", "ПОДТВЕРЖДЕНО",
        "СЕРВЕРНАЯ ОСНОВА И UI ЕСТЬ"
    }]
    print(f"\nИТОГ: {len(blockers)} релизных ворот ещё не подтверждены.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
