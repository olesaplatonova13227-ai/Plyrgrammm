#!/usr/bin/env python3
"""Prepare Flutter's generated Android project for a PlyrGram release build."""
from __future__ import annotations

import json
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MOBILE = ROOT / "mobile"
ANDROID = MOBILE / "android"


def add_manifest_permissions() -> None:
    manifest = ANDROID / "app/src/main/AndroidManifest.xml"
    if not manifest.exists():
        raise SystemExit(f"Android manifest not found: {manifest}")
    source = manifest.read_text(encoding="utf-8")
    permissions = (
        "android.permission.INTERNET",
        "android.permission.RECORD_AUDIO",
        "android.permission.POST_NOTIFICATIONS",
    )
    for permission in permissions:
        tag = f'<uses-permission android:name="{permission}" />'
        if tag not in source:
            source = source.replace("<application", f"    {tag}\n    <application", 1)
    source = re.sub(r'android:label="[^"]*"', 'android:label="PlyrGram"', source, count=1)
    if "android:icon=" in source:
        source = re.sub(r'android:icon="[^"]*"', 'android:icon="@mipmap/ic_launcher"', source, count=1)
    else:
        source = source.replace("<application", '<application android:icon="@mipmap/ic_launcher"', 1)
    manifest.write_text(source, encoding="utf-8")


def configure_min_sdk() -> None:
    kts = ANDROID / "app/build.gradle.kts"
    groovy = ANDROID / "app/build.gradle"
    if kts.exists():
        source = kts.read_text(encoding="utf-8")
        source, count = re.subn(r"minSdk\s*=\s*(?:flutter\.minSdkVersion|\d+)", "minSdk = 23", source, count=1)
        if count == 0:
            raise SystemExit("Could not find minSdk setting in app/build.gradle.kts")
        kts.write_text(source, encoding="utf-8")
    elif groovy.exists():
        source = groovy.read_text(encoding="utf-8")
        source, count = re.subn(r"minSdkVersion\s+(?:flutter\.minSdkVersion|\d+)", "minSdkVersion 23", source, count=1)
        if count == 0:
            raise SystemExit("Could not find minSdkVersion setting in app/build.gradle")
        groovy.write_text(source, encoding="utf-8")
    else:
        raise SystemExit("Could not locate Android app Gradle file")


def install_launcher_icons() -> None:
    icon_root = MOBILE / "android_launcher"
    resource_root = ANDROID / "app/src/main/res"
    for density_dir in icon_root.glob("mipmap-*"):
        icon = density_dir / "ic_launcher.png"
        if not icon.is_file():
            raise SystemExit(f"Launcher icon missing: {icon}")
        target = resource_root / density_dir.name
        target.mkdir(parents=True, exist_ok=True)
        shutil.copy2(icon, target / "ic_launcher.png")


def configure_firebase_if_present() -> None:
    config = ANDROID / "app/google-services.json"
    if not config.exists():
        print("Firebase config not present; building with push delivery disabled.")
        return
    data = json.loads(config.read_text(encoding="utf-8"))
    clients = data.get("client", [])
    firebase_packages = {
        client.get("client_info", {}).get("android_client_info", {}).get("package_name")
        for client in clients
    }
    firebase_packages.discard(None)

    app_kts = ANDROID / "app/build.gradle.kts"
    app_groovy = ANDROID / "app/build.gradle"
    settings_kts = ANDROID / "settings.gradle.kts"
    settings_groovy = ANDROID / "settings.gradle"

    if app_kts.exists() and settings_kts.exists():
        app_text = app_kts.read_text(encoding="utf-8")
        settings_text = settings_kts.read_text(encoding="utf-8")
        match = re.search(r'applicationId\s*=\s*["\']([^"\']+)', app_text)
        if not match:
            raise SystemExit("Could not read applicationId from app/build.gradle.kts")
        package_name = match.group(1)
        if package_name not in firebase_packages:
            raise SystemExit(
                f"Firebase package mismatch: Android uses {package_name}, "
                f"google-services.json contains {sorted(firebase_packages)}"
            )
        if "com.google.gms.google-services" not in settings_text:
            settings_text = settings_text.replace(
                "plugins {",
                'plugins {\n    id("com.google.gms.google-services") version "4.4.2" apply false',
                1,
            )
        if "com.google.gms.google-services" not in app_text:
            app_text = app_text.replace(
                "plugins {", 'plugins {\n    id("com.google.gms.google-services")', 1
            )
        settings_kts.write_text(settings_text, encoding="utf-8")
        app_kts.write_text(app_text, encoding="utf-8")
    elif app_groovy.exists() and settings_groovy.exists():
        app_text = app_groovy.read_text(encoding="utf-8")
        settings_text = settings_groovy.read_text(encoding="utf-8")
        match = re.search(r'applicationId\s+["\']([^"\']+)', app_text)
        if not match:
            raise SystemExit("Could not read applicationId from app/build.gradle")
        package_name = match.group(1)
        if package_name not in firebase_packages:
            raise SystemExit(
                f"Firebase package mismatch: Android uses {package_name}, "
                f"google-services.json contains {sorted(firebase_packages)}"
            )
        if "com.google.gms.google-services" not in settings_text:
            settings_text = settings_text.replace(
                "plugins {",
                "plugins {\n    id 'com.google.gms.google-services' version '4.4.2' apply false",
                1,
            )
        if "com.google.gms.google-services" not in app_text:
            app_text = app_text.replace(
                "plugins {", "plugins {\n    id 'com.google.gms.google-services'", 1
            )
        settings_groovy.write_text(settings_text, encoding="utf-8")
        app_groovy.write_text(app_text, encoding="utf-8")
    else:
        raise SystemExit("Android Gradle settings/app files are missing or use an unsupported layout")
    print(f"Firebase configured for Android applicationId: {package_name}")


def main() -> None:
    if not ANDROID.exists():
        raise SystemExit("Run flutter create --platforms=android before this script")
    add_manifest_permissions()
    configure_min_sdk()
    install_launcher_icons()
    configure_firebase_if_present()
    print("Android project prepared: label, permissions, minSdk 23 and launcher icons verified.")


if __name__ == "__main__":
    main()
