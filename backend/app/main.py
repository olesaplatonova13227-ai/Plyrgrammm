
"""Plyrgram API: authenticated chat, catalogue gifts and server-owned collectibles.

This service uses non-monetary test Stars only. It does not mint blockchain assets,
process payments, or connect to a real crypto wallet.
"""
from __future__ import annotations

import asyncio
import base64
import hashlib
import gzip
import hmac
import json
import os
import re
import secrets
import time
from collections import defaultdict, deque
from contextlib import asynccontextmanager
from datetime import datetime, timedelta, timezone
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from pathlib import Path
from typing import Optional

from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, Query, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import (Boolean, DateTime, ForeignKey, Integer, String, Text,
                        UniqueConstraint, and_, create_engine, func, inspect, or_, select, text)
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, sessionmaker

BASE = Path(__file__).resolve().parent.parent
DATABASE_URL = os.getenv("DATABASE_URL", f"sqlite:///{BASE / 'plyrgram.db'}")
JWT_SECRET = os.getenv("JWT_SECRET", "LOCAL_DEVELOPMENT_ONLY_CHANGE_THIS_SECRET")
BOT_API_SECRET = os.getenv("BOT_API_SECRET", "")
TELEGRAM_BOT_TOKEN = os.getenv("TELEGRAM_BOT_TOKEN", "")
TELEGRAM_BOT_USERNAME = os.getenv("TELEGRAM_BOT_USERNAME", "").strip().lstrip("@")
CREATOR_USERNAME = os.getenv("CREATOR_USERNAME", "").strip().lower().lstrip("@")
TOKEN_DAYS = 14
INITIAL_TEST_STARS = 1000
COLLECTIBLE_UPGRADE_COST = 50
MARKETPLACE_MIN_PRICE = 125
UPLOAD_DIR = Path(os.getenv("UPLOAD_DIR", str(BASE / "uploads"))).resolve()
MAX_ATTACHMENT_BYTES = 15 * 1024 * 1024
MAX_VIDEO_ATTACHMENT_BYTES = 50 * 1024 * 1024
MAX_STICKER_WEBP_BYTES = 512 * 1024
MAX_STICKER_TGS_BYTES = 64 * 1024
MAX_STICKER_WEBM_BYTES = 256 * 1024
MAX_STORY_IMAGE_BYTES = 15 * 1024 * 1024
MAX_STORY_VIDEO_BYTES = 50 * 1024 * 1024
ALLOWED_STORY_MEDIA_TYPES = {
    "image/png": ".png", "image/jpeg": ".jpg", "image/webp": ".webp",
    "video/mp4": ".mp4",
}
ALLOWED_ATTACHMENT_TYPES = {
    "image/png": ".png",
    "image/jpeg": ".jpg",
    "image/webp": ".webp",
    "application/pdf": ".pdf",
    "text/plain": ".txt",
    "audio/wav": ".wav",
    "video/mp4": ".mp4",
}

if os.getenv("APP_ENV") == "production":
    if JWT_SECRET == "LOCAL_DEVELOPMENT_ONLY_CHANGE_THIS_SECRET" or len(JWT_SECRET) < 32:
        raise RuntimeError("Set a unique random JWT_SECRET (at least 32 characters) in production")
    if os.getenv("DATABASE_URL", "").startswith("sqlite"):
        raise RuntimeError("Production requires PostgreSQL; SQLite is for local development only")
    if os.getenv("CORS_ORIGINS", "*").strip() == "*":
        raise RuntimeError("Set explicit CORS_ORIGINS before production deployment")
    if (len(BOT_API_SECRET) < 32 or not TELEGRAM_BOT_TOKEN
            or not re.fullmatch(r"[A-Za-z0-9_]{5,32}", TELEGRAM_BOT_USERNAME)):
        raise RuntimeError("Set BOT_API_SECRET (32+ chars), TELEGRAM_BOT_TOKEN and a valid TELEGRAM_BOT_USERNAME in production")

connect_args = {"check_same_thread": False} if DATABASE_URL.startswith("sqlite") else {}
engine = create_engine(DATABASE_URL, connect_args=connect_args, pool_pre_ping=True)
SessionLocal = sessionmaker(bind=engine, expire_on_commit=False)


class Base(DeclarativeBase):
    pass


class User(Base):
    __tablename__ = "users"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    username: Mapped[str] = mapped_column(String(32), unique=True, index=True)
    display_name: Mapped[str] = mapped_column(String(64), default="")
    password_hash: Mapped[str] = mapped_column(String(255), default="password-login-disabled")
    phone_id: Mapped[Optional[str]] = mapped_column(String(24), unique=True, nullable=True, index=True)
    bio: Mapped[str] = mapped_column(String(160), default="")
    avatar_id: Mapped[Optional[str]] = mapped_column(String(16), nullable=True)
    avatar_storage_name: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    is_verified: Mapped[bool] = mapped_column(Boolean, default=False)
    is_banned: Mapped[bool] = mapped_column(Boolean, default=False)
    ban_reason: Mapped[str] = mapped_column(String(240), default="")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class BlockedUser(Base):
    __tablename__ = "blocked_users"
    __table_args__ = (UniqueConstraint("owner_id", "blocked_user_id", name="uq_block_owner_target"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    owner_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    blocked_user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class UserReport(Base):
    __tablename__ = "user_reports"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    reporter_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    reported_user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    reason: Mapped[str] = mapped_column(String(80))
    details: Mapped[str] = mapped_column(String(500), default="")
    status: Mapped[str] = mapped_column(String(16), default="pending", index=True)
    moderator_id: Mapped[Optional[int]] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))
    reviewed_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)


class UserPrivacySettings(Base):
    __tablename__ = "user_privacy_settings"
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    show_internal_id: Mapped[bool] = mapped_column(Boolean, default=False)
    show_profile_photo: Mapped[bool] = mapped_column(Boolean, default=True)
    allow_group_invites: Mapped[bool] = mapped_column(Boolean, default=True)
    read_receipts: Mapped[bool] = mapped_column(Boolean, default=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class Contact(Base):
    __tablename__ = "contacts"
    __table_args__ = (UniqueConstraint("owner_id", "contact_user_id", name="uq_contact_owner_target"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    owner_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    contact_user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class Wallet(Base):
    __tablename__ = "wallets"
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), primary_key=True)
    test_stars: Mapped[int] = mapped_column(Integer, default=INITIAL_TEST_STARS)


class Conversation(Base):
    __tablename__ = "conversations"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    title: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    is_group: Mapped[bool] = mapped_column(Boolean, default=False)
    is_channel: Mapped[bool] = mapped_column(Boolean, default=False)
    is_public: Mapped[bool] = mapped_column(Boolean, default=False)
    public_slug: Mapped[Optional[str]] = mapped_column(String(32), unique=True, nullable=True, index=True)
    description: Mapped[str] = mapped_column(String(240), default="")
    saved_owner_id: Mapped[Optional[int]] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), unique=True, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class ConversationMember(Base):
    __tablename__ = "conversation_members"
    __table_args__ = (UniqueConstraint("conversation_id", "user_id", name="uq_conversation_member"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    conversation_id: Mapped[int] = mapped_column(ForeignKey("conversations.id", ondelete="CASCADE"), index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    role: Mapped[str] = mapped_column(String(16), default="member")
    joined_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class ChatPreference(Base):
    __tablename__ = "chat_preferences"
    __table_args__ = (UniqueConstraint("conversation_id", "user_id", name="uq_chat_preference"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    conversation_id: Mapped[int] = mapped_column(ForeignKey("conversations.id", ondelete="CASCADE"), index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    is_pinned: Mapped[bool] = mapped_column(Boolean, default=False)
    is_muted: Mapped[bool] = mapped_column(Boolean, default=False)
    is_archived: Mapped[bool] = mapped_column(Boolean, default=False)
    folder_name: Mapped[str] = mapped_column(String(32), default="")
    last_read_message_id: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class ChatAttachment(Base):
    __tablename__ = "chat_attachments"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    conversation_id: Mapped[int] = mapped_column(ForeignKey("conversations.id", ondelete="CASCADE"), index=True)
    uploader_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    original_name: Mapped[str] = mapped_column(String(180))
    storage_name: Mapped[str] = mapped_column(String(80), unique=True)
    content_type: Mapped[str] = mapped_column(String(80))
    size_bytes: Mapped[int] = mapped_column(Integer)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class StickerPack(Base):
    __tablename__ = "sticker_packs"
    __table_args__ = (UniqueConstraint("owner_id", "source_short_name", name="uq_sticker_pack_owner_source"),)
    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    owner_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    source_short_name: Mapped[str] = mapped_column(String(64))
    title: Mapped[str] = mapped_column(String(64))
    sticker_type: Mapped[str] = mapped_column(String(16), default="regular")
    is_installed: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class StickerPackItem(Base):
    __tablename__ = "sticker_pack_items"
    __table_args__ = (UniqueConstraint("pack_id", "source_file_unique_id", name="uq_sticker_pack_item_source"),)
    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    pack_id: Mapped[str] = mapped_column(ForeignKey("sticker_packs.id", ondelete="CASCADE"), index=True)
    source_file_unique_id: Mapped[str] = mapped_column(String(128))
    storage_name: Mapped[str] = mapped_column(String(180), unique=True)
    content_type: Mapped[str] = mapped_column(String(80))
    emoji: Mapped[str] = mapped_column(String(32), default="")
    position: Mapped[int] = mapped_column(Integer, default=0)


class StickerPreference(Base):
    __tablename__ = "sticker_preferences"
    __table_args__ = (UniqueConstraint("user_id", "kind", "sticker_key", name="uq_sticker_preference_user_kind_key"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    kind: Mapped[str] = mapped_column(String(12), index=True)
    sticker_key: Mapped[str] = mapped_column(String(200))
    position: Mapped[int] = mapped_column(Integer, default=0)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class PinnedMessage(Base):
    __tablename__ = "pinned_messages"
    __table_args__ = (UniqueConstraint("conversation_id", "message_id", name="uq_pinned_message"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    conversation_id: Mapped[int] = mapped_column(ForeignKey("conversations.id", ondelete="CASCADE"), index=True)
    message_id: Mapped[int] = mapped_column(ForeignKey("messages.id", ondelete="CASCADE"), index=True)
    pinned_by: Mapped[int] = mapped_column(ForeignKey("users.id"))
    pinned_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class E2EDeviceKey(Base):
    __tablename__ = "e2e_device_keys"
    __table_args__ = (UniqueConstraint("user_id", "device_id", name="uq_e2e_user_device"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    device_id: Mapped[str] = mapped_column(String(64))
    identity_public_key: Mapped[str] = mapped_column(String(128))
    signed_prekey_public: Mapped[str] = mapped_column(String(128))
    signed_prekey_signature: Mapped[str] = mapped_column(String(160))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class Message(Base):
    __tablename__ = "messages"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    conversation_id: Mapped[int] = mapped_column(ForeignKey("conversations.id", ondelete="CASCADE"), index=True)
    sender_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    message_type: Mapped[str] = mapped_column(String(16), default="text")
    content: Mapped[str] = mapped_column(Text)
    payload_json: Mapped[str] = mapped_column(Text, default="{}")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc), index=True)
    edited_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    deleted: Mapped[bool] = mapped_column(Boolean, default=False)
    reactions_json: Mapped[str] = mapped_column(Text, default="{}")


class ScheduledMessage(Base):
    __tablename__ = "scheduled_messages"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    conversation_id: Mapped[int] = mapped_column(ForeignKey("conversations.id", ondelete="CASCADE"), index=True)
    sender_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    content: Mapped[str] = mapped_column(String(4000))
    scheduled_at: Mapped[datetime] = mapped_column(DateTime, index=True)
    status: Mapped[str] = mapped_column(String(16), default="pending", index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))
    sent_message_id: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)


class ChatDraft(Base):
    __tablename__ = "chat_drafts"
    conversation_id: Mapped[int] = mapped_column(
        ForeignKey("conversations.id", ondelete="CASCADE"), primary_key=True,
    )
    user_id: Mapped[int] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), primary_key=True,
    )
    content: Mapped[str] = mapped_column(Text, default="")
    reply_to_id: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime, default=lambda: datetime.now(timezone.utc),
    )


class Story(Base):
    __tablename__ = "stories"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    caption: Mapped[str] = mapped_column(String(500), default="")
    background_index: Mapped[int] = mapped_column(Integer, default=0)
    media_storage_name: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    media_content_type: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    media_original_name: Mapped[Optional[str]] = mapped_column(String(180), nullable=True)
    media_size_bytes: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    visibility: Mapped[str] = mapped_column(String(16), default="everyone")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc), index=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime, index=True)


class StoryView(Base):
    __tablename__ = "story_views"
    __table_args__ = (UniqueConstraint("story_id", "viewer_id", name="uq_story_viewer"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    story_id: Mapped[str] = mapped_column(ForeignKey("stories.id", ondelete="CASCADE"), index=True)
    viewer_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    viewed_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class StoryReaction(Base):
    __tablename__ = "story_reactions"
    __table_args__ = (UniqueConstraint("story_id", "user_id", name="uq_story_reaction_user"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    story_id: Mapped[str] = mapped_column(ForeignKey("stories.id", ondelete="CASCADE"), index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    emoji: Mapped[str] = mapped_column(String(16))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class ChannelComment(Base):
    __tablename__ = "channel_comments"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    conversation_id: Mapped[int] = mapped_column(ForeignKey("conversations.id", ondelete="CASCADE"), index=True)
    post_message_id: Mapped[int] = mapped_column(ForeignKey("messages.id", ondelete="CASCADE"), index=True)
    author_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    parent_comment_id: Mapped[Optional[int]] = mapped_column(ForeignKey("channel_comments.id", ondelete="CASCADE"), nullable=True, index=True)
    content: Mapped[str] = mapped_column(String(1000))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc), index=True)
    deleted: Mapped[bool] = mapped_column(Boolean, default=False)


class GiftCatalog(Base):
    __tablename__ = "gift_catalog"
    gift_id: Mapped[str] = mapped_column(String(48), primary_key=True)
    name: Mapped[str] = mapped_column(String(80))
    emoji: Mapped[str] = mapped_column(String(16))
    price: Mapped[int] = mapped_column(Integer)
    rarity: Mapped[str] = mapped_column(String(16))
    description: Mapped[str] = mapped_column(String(240), default="")
    collectible: Mapped[bool] = mapped_column(Boolean, default=True)


class GiftTransfer(Base):
    __tablename__ = "gift_transfers"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    sender_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    receiver_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    gift_id: Mapped[str] = mapped_column(ForeignKey("gift_catalog.gift_id"))
    conversation_id: Mapped[int] = mapped_column(ForeignKey("conversations.id"), index=True)
    stars_cost: Mapped[int] = mapped_column(Integer)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class Collectible(Base):
    __tablename__ = "collectibles"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    owner_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    gift_id: Mapped[str] = mapped_column(ForeignKey("gift_catalog.gift_id"))
    serial_number: Mapped[int] = mapped_column(Integer, unique=True)
    background_index: Mapped[int] = mapped_column(Integer, default=0)
    pattern_index: Mapped[int] = mapped_column(Integer, default=0)
    status: Mapped[str] = mapped_column(String(16), default="active", server_default="active", index=True)
    metadata_json: Mapped[str] = mapped_column(Text, default="{}")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))
    # This database record is a Plyrgram collectible, NOT an on-chain NFT.


class GiftCraftEvent(Base):
    __tablename__ = "gift_craft_events"
    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    owner_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    result_collectible_id: Mapped[str] = mapped_column(ForeignKey("collectibles.id"), index=True)
    input_collectible_ids_json: Mapped[str] = mapped_column(Text)
    input_serial_numbers_json: Mapped[str] = mapped_column(Text)
    input_count: Mapped[int] = mapped_column(Integer)
    from_rarity: Mapped[str] = mapped_column(String(16))
    to_rarity: Mapped[str] = mapped_column(String(16))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc), index=True)


class FeaturedCollectible(Base):
    __tablename__ = "featured_collectibles"
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), primary_key=True)
    collectible_id: Mapped[str] = mapped_column(ForeignKey("collectibles.id"), unique=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class MarketplaceListing(Base):
    __tablename__ = "marketplace_listings"
    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    collectible_id: Mapped[str] = mapped_column(ForeignKey("collectibles.id"), unique=True, index=True)
    seller_user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    price: Mapped[int] = mapped_column(Integer)
    status: Mapped[str] = mapped_column(String(16), default="active", index=True)
    buyer_user_id: Mapped[Optional[int]] = mapped_column(ForeignKey("users.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))
    sold_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)


class CollectibleOwnershipTransfer(Base):
    __tablename__ = "collectible_ownership_transfers"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    collectible_id: Mapped[str] = mapped_column(ForeignKey("collectibles.id"), index=True)
    from_user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    to_user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), index=True)
    transferred_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class BotIdentity(Base):
    __tablename__ = "bot_identities"
    telegram_chat_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    telegram_username: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)
    internal_id: Mapped[str] = mapped_column(String(24), unique=True, index=True)
    linked_user_id: Mapped[Optional[int]] = mapped_column(ForeignKey("users.id"), unique=True, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))
    last_code_sent_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)


class AuthCode(Base):
    __tablename__ = "auth_codes"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    telegram_chat_id: Mapped[int] = mapped_column(ForeignKey("bot_identities.telegram_chat_id"), index=True)
    code_hash: Mapped[str] = mapped_column(String(64))
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc), index=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime)
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    used: Mapped[bool] = mapped_column(Boolean, default=False)


class AuthSession(Base):
    __tablename__ = "auth_sessions"
    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    device_name: Mapped[str] = mapped_column(String(80), default="PlyrGram mobile")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))
    expires_at: Mapped[datetime] = mapped_column(DateTime, index=True)
    revoked_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)


class DevicePushToken(Base):
    __tablename__ = "device_push_tokens"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), index=True)
    token: Mapped[str] = mapped_column(String(4096), unique=True, index=True)
    platform: Mapped[str] = mapped_column(String(12), default="android")
    device_name: Mapped[str] = mapped_column(String(80), default="PlyrGram mobile")
    show_preview: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=lambda: datetime.now(timezone.utc))


class BotIdentityInput(BaseModel):
    telegram_chat_id: int = Field(ge=1)
    telegram_username: Optional[str] = Field(default=None, max_length=64)


class CodeRequestInput(BaseModel):
    internal_id: str = Field(min_length=8, max_length=24)


class PushTokenInput(BaseModel):
    token: str = Field(min_length=20, max_length=4096)
    platform: str = Field(default="android", pattern=r"^(android|ios)$")
    device_name: str = Field(default="PlyrGram mobile", min_length=1, max_length=80)
    show_preview: bool = True

    @field_validator("token")
    @classmethod
    def token_not_blank(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Push token must not be blank")
        return value

    @field_validator("device_name")
    @classmethod
    def device_name_not_blank(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Device name must not be blank")
        return value


class CodeVerifyInput(BaseModel):
    internal_id: str = Field(min_length=8, max_length=24)
    code: str = Field(pattern=r"^\d{5}$")


class CompleteRegistrationInput(CodeVerifyInput):
    username: str = Field(min_length=3, max_length=32, pattern=r"^[a-zA-Z0-9_]+$")
    display_name: str = Field(min_length=1, max_length=64)

    @field_validator("display_name")
    @classmethod
    def registration_name_not_blank(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Имя не должно быть пустым")
        return value


class ProfileUpdate(BaseModel):
    display_name: str = Field(min_length=1, max_length=64)
    bio: str = Field(default="", max_length=160)
    avatar_id: Optional[str] = Field(default=None, pattern=r"^avatar_(?:0[1-9]|1[0-9]|20)$")

    @field_validator("display_name")
    @classmethod
    def display_name_not_blank(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Имя не должно быть пустым")
        return value


class DirectChatInput(BaseModel):
    username: str = Field(min_length=3, max_length=32)


class ContactInput(BaseModel):
    username: str = Field(min_length=3, max_length=32)


class BlockUserInput(BaseModel):
    username: str = Field(min_length=3, max_length=32)


class PrivacySettingsInput(BaseModel):
    show_internal_id: bool | None = None
    show_profile_photo: bool | None = None
    allow_group_invites: bool | None = None
    read_receipts: bool | None = None


class E2EDeviceKeyInput(BaseModel):
    device_id: str = Field(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9_-]+$")
    identity_public_key: str = Field(min_length=40, max_length=64)
    signed_prekey_public: str = Field(min_length=40, max_length=64)
    signed_prekey_signature: str = Field(min_length=80, max_length=96)

    @field_validator("identity_public_key", "signed_prekey_public")
    @classmethod
    def validate_public_key(cls, value: str) -> str:
        try:
            raw = base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
        except Exception as exc:
            raise ValueError("Public key must be URL-safe base64") from exc
        if len(raw) != 32:
            raise ValueError("Public key must contain exactly 32 bytes")
        return value

    @field_validator("signed_prekey_signature")
    @classmethod
    def validate_signature(cls, value: str) -> str:
        try:
            raw = base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
        except Exception as exc:
            raise ValueError("Signature must be URL-safe base64") from exc
        if len(raw) != 64:
            raise ValueError("Signature must contain exactly 64 bytes")
        return value


class EncryptedMessageInput(BaseModel):
    sender_device_id: str = Field(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9_-]+$")
    recipient_device_id: str = Field(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9_-]+$")
    algorithm: str = Field(default="X25519-AES256GCM-v1", pattern=r"^X25519-AES256GCM-v1$")
    nonce: str = Field(min_length=16, max_length=32)
    ciphertext: str = Field(min_length=24, max_length=16000)

    @field_validator("nonce")
    @classmethod
    def validate_nonce(cls, value: str) -> str:
        try:
            raw = base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
        except Exception as exc:
            raise ValueError("Nonce must be URL-safe base64") from exc
        if len(raw) != 12:
            raise ValueError("AES-GCM nonce must contain exactly 12 bytes")
        return value

    @field_validator("ciphertext")
    @classmethod
    def validate_ciphertext(cls, value: str) -> str:
        try:
            raw = base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
        except Exception as exc:
            raise ValueError("Ciphertext must be URL-safe base64") from exc
        if len(raw) < 16 or len(raw) > 12000:
            raise ValueError("Ciphertext length is invalid")
        return value


class MessageInput(BaseModel):
    content: str = Field(min_length=1, max_length=4000)
    reply_to_id: Optional[int] = Field(default=None, ge=1)
    message_type: str = Field(default="text", pattern=r"^(text|sticker|emoji)$")
    payload: dict[str, str] = Field(default_factory=dict)


class TelegramStickerPackImportInput(BaseModel):
    pack_url: str = Field(min_length=8, max_length=300)


class StickerSendInput(BaseModel):
    reply_to_id: Optional[int] = Field(default=None, ge=1)


class StickerPreferencesInput(BaseModel):
    favorites: list[str] = Field(default_factory=list, max_length=200)
    recent: list[str] = Field(default_factory=list, max_length=50)

    @field_validator("favorites", "recent")
    @classmethod
    def validate_unique_sticker_keys(cls, values: list[str]) -> list[str]:
        cleaned = []
        seen = set()
        for value in values:
            if not isinstance(value, str) or not value or len(value) > 200:
                raise ValueError("Invalid sticker preference key")
            if value not in seen:
                cleaned.append(value)
                seen.add(value)
        return cleaned


class ScheduledMessageInput(BaseModel):
    content: str = Field(min_length=1, max_length=4000)
    scheduled_at: datetime

    @field_validator("content")
    @classmethod
    def scheduled_content_not_blank(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Сообщение не должно быть пустым")
        return value

    @field_validator("scheduled_at")
    @classmethod
    def scheduled_time_must_have_timezone(cls, value: datetime) -> datetime:
        if value.tzinfo is None or value.utcoffset() is None:
            raise ValueError("Укажите дату со смещением часового пояса")
        return value


class ChatDraftInput(BaseModel):
    content: str = Field(default="", max_length=4000)
    reply_to_id: Optional[int] = Field(default=None, ge=1)


class StoryCreateInput(BaseModel):
    caption: str = Field(default="", max_length=500)
    background_index: int = Field(default=0, ge=0, le=7)
    visibility: str = Field(default="everyone", pattern=r"^(everyone|only_me)$")


class StoryReplyInput(BaseModel):
    content: str = Field(min_length=1, max_length=500)

    @field_validator("content")
    @classmethod
    def reply_not_blank(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Ответ не должен быть пустым")
        return value


class GiftSendInput(BaseModel):
    gift_id: str
    receiver_username: Optional[str] = None
    background_index: int = Field(default=0, ge=0, le=19)
    pattern_index: int = Field(default=0, ge=0, le=29)


class GiftPurchaseInput(BaseModel):
    gift_id: str
    background_index: int = Field(default=0, ge=0, le=19)
    pattern_index: int = Field(default=0, ge=0, le=29)


class GiftCraftInput(BaseModel):
    collectible_ids: list[str] = Field(min_length=1, max_length=4)

    @field_validator("collectible_ids")
    @classmethod
    def unique_collectible_ids(cls, values: list[str]) -> list[str]:
        cleaned = [value.strip() for value in values]
        if any(not value or len(value) > 36 for value in cleaned):
            raise ValueError("Некорректный ID подарка")
        if len(set(cleaned)) != len(cleaned):
            raise ValueError("Нельзя выбрать один подарок дважды")
        return cleaned


class ReactionInput(BaseModel):
    emoji: str = Field(pattern=r"^(❤️|🔥|👍|😂|👏|✨|🎉|🥰)$")


class ForwardMessageInput(BaseModel):
    target_chat_id: int = Field(ge=1)


class GroupChatInput(BaseModel):
    title: str = Field(min_length=2, max_length=80)
    usernames: list[str] = Field(min_length=1, max_length=30)


class UserReportInput(BaseModel):
    username: str = Field(min_length=3, max_length=32)
    reason: str = Field(min_length=3, max_length=80)
    details: str = Field(default="", max_length=500)


class CreatorReportActionInput(BaseModel):
    action: str = Field(pattern=r"^(review|dismiss|ban)$")


class CreatorVerificationInput(BaseModel):
    verified: bool


class CreatorBanInput(BaseModel):
    banned: bool
    reason: str = Field(default="", max_length=240)


class ChatPreferenceInput(BaseModel):
    is_pinned: bool | None = None
    is_muted: bool | None = None
    is_archived: bool | None = None
    folder_name: str | None = Field(default=None, max_length=32)


class GroupUpdateInput(BaseModel):
    title: str = Field(min_length=2, max_length=80)


class ChannelCommentInput(BaseModel):
    content: str = Field(min_length=1, max_length=1000)
    parent_comment_id: Optional[int] = Field(default=None, ge=1)

    @field_validator("content")
    @classmethod
    def comment_not_blank(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Комментарий не должен быть пустым")
        return value


class ChannelCreateInput(BaseModel):
    title: str = Field(min_length=2, max_length=80)
    username: str = Field(min_length=3, max_length=32, pattern=r"^[a-zA-Z0-9_]+$")
    description: str = Field(default="", max_length=240)
    is_public: bool = True


class GroupMembersInput(BaseModel):
    usernames: list[str] = Field(min_length=1, max_length=30)


class GroupRoleInput(BaseModel):
    role: str = Field(pattern=r"^(admin|member)$")


class MarketplaceListInput(BaseModel):
    price: int = Field(ge=125, le=1_000_000)


class CollectibleStyleInput(BaseModel):
    background_index: int = Field(ge=0, le=19)
    pattern_index: int = Field(ge=0, le=29)


class CollectibleTransferInput(BaseModel):
    receiver_username: str = Field(min_length=3, max_length=32)


SCHEMA_MANAGED_BY_ALEMBIC = os.getenv("SCHEMA_MANAGED_BY_ALEMBIC", "false").lower() in {"1", "true", "yes"}
AUTO_CREATE_SCHEMA = os.getenv("APP_ENV") != "production" and not SCHEMA_MANAGED_BY_ALEMBIC
if AUTO_CREATE_SCHEMA:
    Base.metadata.create_all(engine)

# Small additive migration for users created by the original 1.0.0 auth-only API.
# Full schema migrations should move to Alembic before a larger production rollout.
def migrate_legacy_user_columns(connection=None) -> None:
    """Apply additive compatibility columns using the caller's transaction when supplied."""
    bind = connection or engine
    columns = {column["name"] for column in inspect(bind).get_columns("users")}
    membership_columns = {column["name"] for column in inspect(bind).get_columns("conversation_members")}
    conversation_columns = {column["name"] for column in inspect(bind).get_columns("conversations")}
    chat_preference_columns = {column["name"] for column in inspect(bind).get_columns("chat_preferences")}
    story_columns = {column["name"] for column in inspect(bind).get_columns("stories")}
    push_token_columns = {column["name"] for column in inspect(bind).get_columns("device_push_tokens")}
    additions = {
        "display_name": "VARCHAR(64) NOT NULL DEFAULT ''",
        "bio": "VARCHAR(160) NOT NULL DEFAULT ''",
        "phone_id": "VARCHAR(24)",
        "avatar_id": "VARCHAR(16)",
        "is_verified": "BOOLEAN NOT NULL DEFAULT FALSE",
        "is_banned": "BOOLEAN NOT NULL DEFAULT FALSE",
        "ban_reason": "VARCHAR(240) NOT NULL DEFAULT ''",
        "created_at": "TIMESTAMP NOT NULL DEFAULT '2026-01-01 00:00:00'",
    }
    def apply(conn) -> None:
        for name, definition in additions.items():
            if name not in columns:
                conn.execute(text(f"ALTER TABLE users ADD COLUMN {name} {definition}"))
        if "role" not in membership_columns:
            conn.execute(text("ALTER TABLE conversation_members ADD COLUMN role VARCHAR(16) NOT NULL DEFAULT 'member'"))
        conversation_additions = {
            "is_channel": "BOOLEAN NOT NULL DEFAULT FALSE",
            "is_public": "BOOLEAN NOT NULL DEFAULT FALSE",
            "public_slug": "VARCHAR(32)",
            "description": "VARCHAR(240) NOT NULL DEFAULT ''",
            "saved_owner_id": "INTEGER REFERENCES users(id) ON DELETE CASCADE",
        }
        for name, definition in conversation_additions.items():
            if name not in conversation_columns:
                conn.execute(text(f"ALTER TABLE conversations ADD COLUMN {name} {definition}"))
        conn.execute(text("CREATE UNIQUE INDEX IF NOT EXISTS uq_users_phone_id ON users(phone_id)"))
        conn.execute(text("CREATE UNIQUE INDEX IF NOT EXISTS uq_conversations_public_slug ON conversations(public_slug)"))
        conn.execute(text("CREATE UNIQUE INDEX IF NOT EXISTS uq_conversations_saved_owner ON conversations(saved_owner_id)"))
        if "last_read_message_id" not in chat_preference_columns:
            conn.execute(text("ALTER TABLE chat_preferences ADD COLUMN last_read_message_id INTEGER"))
        if "show_preview" not in push_token_columns:
            conn.execute(text("ALTER TABLE device_push_tokens ADD COLUMN show_preview BOOLEAN NOT NULL DEFAULT TRUE"))
        story_additions = {
            "media_storage_name": "VARCHAR(80)",
            "media_content_type": "VARCHAR(80)",
            "media_original_name": "VARCHAR(180)",
            "media_size_bytes": "INTEGER",
            "visibility": "VARCHAR(16) NOT NULL DEFAULT 'everyone'",
        }
        for name, definition in story_additions.items():
            if name not in story_columns:
                conn.execute(text(f"ALTER TABLE stories ADD COLUMN {name} {definition}"))

    if connection is not None:
        apply(connection)
    else:
        with engine.begin() as conn:
            apply(conn)



if AUTO_CREATE_SCHEMA:
    migrate_legacy_user_columns()

def detect_attachment_type(data: bytes) -> str | None:
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if data.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if data.startswith(b"%PDF-"):
        return "application/pdf"
    if len(data) >= 44 and data[:4] == b"RIFF" and data[8:12] == b"WAVE":
        return "audio/wav"
    if len(data) >= 12 and data[4:8] == b"ftyp":
        return "video/mp4"
    if data and b"\x00" not in data:
        try:
            data.decode("utf-8")
            return "text/plain"
        except UnicodeDecodeError:
            pass
    return None

def detect_sticker_type(data: bytes) -> str | None:
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if data.startswith(b"\x1f\x8b"):
        try:
            decoded = gzip.decompress(data)
            if len(decoded) > 1024 * 1024:
                return None
            document = json.loads(decoded.decode("utf-8"))
            if isinstance(document, dict) and isinstance(document.get("layers"), list) and all(
                key in document for key in ("w", "h", "fr", "ip", "op")
            ):
                return "application/x-tgsticker"
        except (OSError, ValueError, UnicodeDecodeError, json.JSONDecodeError):
            return None
    if data.startswith(b"\x1a\x45\xdf\xa3"):
        return "video/webm"
    return None


def _telegram_bot_json(method: str, params: dict | None = None) -> dict:
    if not TELEGRAM_BOT_TOKEN:
        raise HTTPException(503, "Импорт наборов Telegram пока не настроен: на сервере не указан TELEGRAM_BOT_TOKEN")
    url = f"https://api.telegram.org/bot{TELEGRAM_BOT_TOKEN}/{method}"
    body = json.dumps(params or {}).encode("utf-8")
    request = Request(url, data=body, headers={"Content-Type": "application/json"}, method="POST")
    try:
        with urlopen(request, timeout=20) as response:
            payload = json.loads(response.read(2 * 1024 * 1024).decode("utf-8"))
    except Exception as exc:
        raise HTTPException(502, "Не удалось связаться с каталогом стикеров Telegram") from exc
    if not payload.get("ok"):
        description = str(payload.get("description", "Telegram API error"))[:180]
        raise HTTPException(502, f"Telegram не вернул набор стикеров: {description}")
    return payload.get("result", {})


def _telegram_sticker_file(file_id: str, max_bytes: int) -> tuple[bytes, str]:
    file_info = _telegram_bot_json("getFile", {"file_id": file_id})
    file_path = file_info.get("file_path")
    if not isinstance(file_path, str) or not file_path.startswith("stickers/") or ".." in file_path:
        raise HTTPException(502, "Telegram вернул некорректный путь к стикеру")
    url = f"https://api.telegram.org/file/bot{TELEGRAM_BOT_TOKEN}/{file_path}"
    try:
        with urlopen(url, timeout=25) as response:
            data = response.read(max_bytes + 1)
    except Exception as exc:
        raise HTTPException(502, "Не удалось скачать стикер из Telegram") from exc
    if len(data) > max_bytes:
        raise HTTPException(413, "Стикер превышает допустимый размер")
    content_type = detect_sticker_type(data)
    if content_type is None:
        raise HTTPException(415, "Формат стикера не распознан или файл повреждён")
    return data, content_type


def _sticker_item_json(item: StickerPackItem) -> dict:
    return {"id": item.id, "content_type": item.content_type, "emoji": item.emoji,
            "position": item.position, "download_url": f"/stickers/items/{item.id}"}


def detect_story_media_type(data: bytes) -> str | None:
    detected = detect_attachment_type(data)
    if detected in ("image/png", "image/jpeg", "image/webp"):
        return detected
    if len(data) >= 12 and data[4:8] == b"ftyp":
        return "video/mp4"
    return None


SEED_GIFTS = [
    ("rose", "Роза", "🌹", 25, "common"), ("heart", "Сердце", "💝", 40, "common"),
    ("star", "Звезда", "⭐", 55, "common"), ("cake", "Торт", "🎂", 75, "common"),
    ("teddy", "Мишка", "🧸", 90, "common"), ("rocket", "Ракета", "🚀", 120, "rare"),
    ("crown", "Корона", "👑", 150, "rare"), ("diamond", "Алмаз", "💎", 180, "rare"),
    ("unicorn", "Единорог", "🦄", 210, "rare"), ("ring", "Кольцо", "💍", 240, "rare"),
    ("moon", "Лунный свет", "🌙", 270, "epic"), ("comet", "Лазурная комета", "☄️", 310, "epic"),
    ("phoenix", "Феникс", "🔥", 350, "epic"), ("dragon", "Дракон", "🐉", 390, "epic"),
    ("planet_saturn", "Сатурн", "🪐", 440, "epic"), ("sapphire", "Сапфировая звезда", "🌟", 600, "legendary"),
    ("aurora", "Аврора", "🌌", 720, "legendary"), ("butterfly", "Крылья бабочки", "🦋", 105, "rare"),
    ("key", "Ключ от галактики", "🗝️", 230, "rare"), ("pearl", "Жемчужина", "🦪", 175, "rare"),
    ("tulip", "Неоновый тюльпан", "🌷", 70, "common"), ("medal", "Медаль победителя", "🥇", 190, "rare"),
    ("snow_globe", "Снежный шар", "❄️", 140, "rare"), ("clover", "Четырёхлистник", "🍀", 60, "common"),
    ("gamepad", "Геймпад", "🎮", 115, "common"), ("headphones", "Наушники", "🎧", 160, "rare"),
    ("sunglasses", "Очки", "🕶️", 95, "common"), ("magic_hat", "Волшебная шляпа", "🎩", 260, "epic"),
    ("balloon", "Шар", "🎈", 35, "common"), ("fireworks", "Фейерверк", "🎆", 320, "epic"),
    ("coffee", "Кофе", "☕", 45, "common"), ("gift_box", "Сюрприз", "🎁", 130, "rare"),
    ("trophy", "Трофей", "🏆", 480, "epic"), ("crystal", "Кристалл", "🔮", 520, "legendary"),
    ("planet", "Планета", "🌍", 400, "epic"),
]
def seed_gift_catalog() -> None:
    with SessionLocal.begin() as db:
        for gift in SEED_GIFTS:
            if not db.get(GiftCatalog, gift[0]):
                db.add(GiftCatalog(gift_id=gift[0], name=gift[1], emoji=gift[2], price=gift[3], rarity=gift[4], description="Оригинальный цифровой предмет Plyrgram", collectible=True))


if AUTO_CREATE_SCHEMA:
    seed_gift_catalog()

@asynccontextmanager
async def app_lifespan(application: FastAPI):
    # In production the container runs Alembic before Uvicorn, so seed after schema migration.
    if not AUTO_CREATE_SCHEMA:
        await asyncio.to_thread(seed_gift_catalog)
    scheduler_task = asyncio.create_task(_scheduled_message_worker())
    try:
        yield
    finally:
        scheduler_task.cancel()
        try:
            await scheduler_task
        except asyncio.CancelledError:
            pass
        if _rate_limit_redis is not None:
            await _rate_limit_redis.aclose()


app = FastAPI(
    title="PlyrGram API", version="1.0.0",
    description="PlyrGram accounts, chat and non-monetary collectibles API",
    lifespan=app_lifespan,
)

# Lightweight per-process abuse protection. For multi-worker/production deployments,
# move these counters to Redis or an API gateway so all workers share one limit.
RATE_LIMIT_RULES: dict[str, tuple[int, int]] = {
    "chat_create": (20, 60),
    "message_send": (40, 60),
    "attachment_upload": (10, 60),
    "story_create": (10, 60 * 60),
    "story_reaction": (30, 60),
    "report_create": (5, 60 * 60),
    "channel_comment": (30, 60),
    "gift_craft": (8, 60),
    "gift_purchase": (15, 60),
}
_rate_buckets: dict[tuple[str, str], deque[float]] = defaultdict(deque)
_rate_limit_redis = None
_RATE_PATHS = [
    ("chat_create", "POST", re.compile(r"^/chats/(?:direct|group)$")),
    ("message_send", "POST", re.compile(r"^/chats/\d+/messages$")),
    ("attachment_upload", "POST", re.compile(r"^/chats/\d+/attachments$")),
    ("story_create", "POST", re.compile(r"^/stories(?:/media)?$")),
    ("story_reaction", "POST", re.compile(r"^/stories/[^/]+/reaction$")),
    ("report_create", "POST", re.compile(r"^/reports$")),
    ("channel_comment", "POST", re.compile(r"^/channels/\d+/posts/\d+/comments$")),
    ("gift_craft", "POST", re.compile(r"^/collectibles/craft$")),
    ("gift_purchase", "POST", re.compile(r"^/gifts/purchase$")),
]


def _rate_rule(method: str, path: str) -> str | None:
    for name, rule_method, pattern in _RATE_PATHS:
        if method == rule_method and pattern.fullmatch(path):
            return name
    return None


async def _check_rate_limit(rule_name: str, bucket_identity: str) -> tuple[bool, int]:
    """Return (allowed, retry_after). Redis is shared across workers when configured."""
    limit, window = RATE_LIMIT_RULES[rule_name]
    redis_url = os.getenv("RATE_LIMIT_REDIS_URL", "").strip()
    if redis_url:
        global _rate_limit_redis
        try:
            if _rate_limit_redis is None:
                from redis.asyncio import Redis
                _rate_limit_redis = Redis.from_url(redis_url, decode_responses=True)
            digest = hashlib.sha256(bucket_identity.encode("utf-8")).hexdigest()
            key = f"plyrgram:rate:{rule_name}:{digest}"
            script = """
                local count = redis.call('INCR', KEYS[1])
                if count == 1 then redis.call('EXPIRE', KEYS[1], ARGV[1]) end
                local ttl = redis.call('TTL', KEYS[1])
                return {count, ttl}
            """
            count, ttl = await _rate_limit_redis.eval(script, 1, key, window)
            return int(count) <= limit, max(1, int(ttl))
        except Exception as exc:
            # In production, do not silently bypass a configured distributed limiter.
            if os.getenv("APP_ENV") == "production":
                raise RuntimeError("Configured Redis rate limiter is unavailable") from exc
            # Local development can still use the in-process limiter.

    bucket_key = (rule_name, bucket_identity)
    now = time.monotonic()
    bucket = _rate_buckets[bucket_key]
    while bucket and now - bucket[0] >= window:
        bucket.popleft()
    if len(bucket) >= limit:
        return False, max(1, int(window - (now - bucket[0])))
    bucket.append(now)
    return True, max(1, window)


@app.middleware("http")
async def abuse_protection_and_security_headers(request, call_next):
    rule_name = _rate_rule(request.method, request.url.path)
    if rule_name and os.getenv("RATE_LIMIT_ENABLED", "true").lower() not in {"0", "false", "no"}:
        client_host = request.client.host if request.client else "unknown"
        # Authenticated writes are limited per account; public auth attempts remain
        # IP-scoped and also use the existing OTP identity cooldown/attempt checks.
        authorization = request.headers.get("authorization", "")
        bucket_identity = client_host
        if authorization.lower().startswith("bearer "):
            try:
                bucket_identity = "user:" + str(decode_token(authorization.split(None, 1)[1])["sub"])
            except (ValueError, KeyError, TypeError):
                pass
        try:
            allowed, retry_after = await _check_rate_limit(rule_name, bucket_identity)
        except RuntimeError:
            from fastapi.responses import JSONResponse
            response = JSONResponse(
                status_code=503,
                content={"detail": "Сервис защиты запросов временно недоступен.", "code": "rate_limit_unavailable"},
                headers={"Retry-After": "5"},
            )
        else:
            if not allowed:
                from fastapi.responses import JSONResponse
                response = JSONResponse(
                    status_code=429,
                    content={"detail": "Слишком много запросов. Попробуйте позже.", "code": "rate_limited"},
                    headers={"Retry-After": str(retry_after)},
                )
            else:
                response = await call_next(request)
    else:
        response = await call_next(request)
    response.headers.setdefault("X-Content-Type-Options", "nosniff")
    response.headers.setdefault("Referrer-Policy", "no-referrer")
    response.headers.setdefault("X-Frame-Options", "DENY")
    response.headers.setdefault("Cache-Control", "no-store" if request.url.path.startswith(("/auth", "/me", "/chats", "/stories")) else "no-cache")
    return response

origins = [x.strip() for x in os.getenv("CORS_ORIGINS", "*").split(",") if x.strip()]
app.add_middleware(CORSMiddleware, allow_origins=origins, allow_credentials=False, allow_methods=["GET", "POST", "PATCH", "DELETE"], allow_headers=["Authorization", "Content-Type"])
security = HTTPBearer(auto_error=False)


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")


def _b64url_decode(value: str) -> bytes:
    return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))


def issue_token(user_id: int, db=None) -> str:
    now_dt = datetime.now(timezone.utc)
    expires_dt = now_dt + timedelta(days=TOKEN_DAYS)
    session_id = secrets.token_hex(16)
    session = AuthSession(id=session_id, user_id=user_id, device_name="PlyrGram mobile",
                          created_at=now_dt, expires_at=expires_dt)
    if db is None:
        with SessionLocal.begin() as store:
            store.add(session)
    else:
        db.add(session)
    header = _b64url(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode())
    payload = _b64url(json.dumps({"sub": str(user_id), "sid": session_id,
        "iat": int(now_dt.timestamp()), "exp": int(expires_dt.timestamp())}, separators=(",", ":")).encode())
    unsigned = f"{header}.{payload}"
    signature = _b64url(hmac.new(JWT_SECRET.encode(), unsigned.encode(), hashlib.sha256).digest())
    return f"{unsigned}.{signature}"


def decode_token(token: str) -> dict:
    try:
        header, payload, signature = token.split(".")
        unsigned = f"{header}.{payload}"
        expected = _b64url(hmac.new(JWT_SECRET.encode(), unsigned.encode(), hashlib.sha256).digest())
        if not hmac.compare_digest(signature, expected):
            raise ValueError("Invalid signature")
        header_data = json.loads(_b64url_decode(header))
        if header_data.get("alg") != "HS256":
            raise ValueError("Unsupported token algorithm")
        claims = json.loads(_b64url_decode(payload))
        if claims.get("exp", 0) <= int(datetime.now(timezone.utc).timestamp()):
            raise ValueError("Token expired")
        if claims.get("sub") is None or claims.get("sid") is None:
            raise ValueError("Missing token subject or session")
        return claims
    except (ValueError, TypeError, json.JSONDecodeError, KeyError) as exc:
        raise ValueError("Invalid token") from exc


def current_user(credentials: HTTPAuthorizationCredentials = Depends(security)) -> User:
    if not credentials:
        raise HTTPException(401, "Bearer token required")
    try:
        payload = decode_token(credentials.credentials)
        user_id = int(payload["sub"])
        session_id = str(payload["sid"])
    except (ValueError, TypeError, KeyError):
        raise HTTPException(401, "Invalid or expired token")
    with SessionLocal() as db:
        session = db.get(AuthSession, session_id)
        now = datetime.now(timezone.utc)
        if session is None or session.user_id != user_id or session.revoked_at is not None:
            raise HTTPException(401, "Session has expired or been revoked")
        expires = session.expires_at
        if expires.tzinfo is None:
            expires = expires.replace(tzinfo=timezone.utc)
        if expires <= now:
            raise HTTPException(401, "Session has expired or been revoked")
        user = db.get(User, user_id)
        if not user:
            raise HTTPException(401, "Account not found")
        if user.is_banned:
            raise HTTPException(403, "Аккаунт заблокирован администрацией PlyrGram")
        db.expunge(user)
        return user


def require_member(db, conversation_id: int, user_id: int) -> None:
    found = db.scalar(select(ConversationMember.id).where(ConversationMember.conversation_id == conversation_id, ConversationMember.user_id == user_id))
    if not found:
        raise HTTPException(404, "Chat not found")
    chat = db.get(Conversation, conversation_id)
    if chat is not None and not chat.is_group and not chat.is_channel:
        peer_ids = db.scalars(select(ConversationMember.user_id).where(
            ConversationMember.conversation_id == conversation_id,
            ConversationMember.user_id != user_id,
        )).all()
        for peer_id in peer_ids:
            blocked = db.scalar(select(BlockedUser.id).where(or_(
                and_(BlockedUser.owner_id == user_id, BlockedUser.blocked_user_id == peer_id),
                and_(BlockedUser.owner_id == peer_id, BlockedUser.blocked_user_id == user_id),
            )))
            if blocked:
                raise HTTPException(404, "Chat not found")


def require_creator(user: User) -> None:
    if not CREATOR_USERNAME or user.username.lower() != CREATOR_USERNAME:
        raise HTTPException(403, "Доступно только создателю PlyrGram")


def require_group_admin(db, conversation_id: int, user_id: int) -> None:
    chat = db.get(Conversation, conversation_id)
    if chat is None or not chat.is_group:
        raise HTTPException(404, "Group not found")
    membership = db.scalar(select(ConversationMember).where(
        ConversationMember.conversation_id == conversation_id,
        ConversationMember.user_id == user_id,
    ))
    if membership is None:
        raise HTTPException(404, "Group not found")
    if membership.role != "admin":
        raise HTTPException(403, "Только администратор группы может выполнить это действие")


def user_json(user: User, *, include_phone_id: bool = False, include_avatar: bool = True) -> dict:
    return {"id": user.id, "username": user.username,
            "display_name": user.display_name or user.username, "bio": user.bio,
            "phone_id": user.phone_id if include_phone_id else None,
            "avatar_id": user.avatar_id if include_avatar else None,
            "avatar_url": f"/users/{user.username}/avatar" if include_avatar and user.avatar_storage_name else None,
            "is_verified": bool(user.is_verified),
            "is_creator": bool(CREATOR_USERNAME and user.username.lower() == CREATOR_USERNAME)}


def public_user_json(db, user: User) -> dict:
    privacy = db.get(UserPrivacySettings, user.id)
    return user_json(
        user,
        include_phone_id=bool(privacy and privacy.show_internal_id),
        include_avatar=True if privacy is None else privacy.show_profile_photo,
    )


def message_json(message: Message, sender: User | None = None) -> dict:
    return {"id": message.id, "conversation_id": message.conversation_id, "sender_id": message.sender_id,
            "sender_username": sender.username if sender else None, "type": message.message_type,
            "content": "Сообщение удалено" if message.deleted else message.content,
            "payload": json.loads(message.payload_json or "{}"), "created_at": message.created_at.isoformat(),
            "edited": message.edited_at is not None, "deleted": message.deleted,
            "reactions": json.loads(message.reactions_json or "{}")}


class ConnectionManager:
    def __init__(self):
        self.connections: dict[int, dict[WebSocket, tuple[int, str]]] = {}

    async def connect(self, conversation_id: int, websocket: WebSocket, user_id: int, session_id: str):
        self.connections.setdefault(conversation_id, {})[websocket] = (user_id, session_id)

    def disconnect(self, conversation_id: int, websocket: WebSocket):
        sockets = self.connections.get(conversation_id)
        if sockets is not None:
            sockets.pop(websocket, None)
            if not sockets:
                self.connections.pop(conversation_id, None)

    async def revoke_session(self, session_id: str):
        for conversation_id, sockets in list(self.connections.items()):
            for socket, (_, active_session_id) in list(sockets.items()):
                if active_session_id == session_id:
                    try:
                        await socket.close(code=4401, reason="Session revoked")
                    except Exception:
                        pass
                    self.disconnect(conversation_id, socket)

    async def broadcast(self, conversation_id: int, payload: dict):
        sockets = list(self.connections.get(conversation_id, {}).keys())
        for socket in sockets:
            try:
                await socket.send_json(payload)
            except Exception:
                self.disconnect(conversation_id, socket)



manager = ConnectionManager()


@app.get("/public/config")
def public_config():
    username = TELEGRAM_BOT_USERNAME
    bot_url = f"https://t.me/{username}" if re.fullmatch(r"[A-Za-z0-9_]{5,32}", username) else None
    return {"telegram_bot_url": bot_url}


@app.get("/ready")
def readiness():
    """Readiness probe: verifies the configured database can answer a trivial query."""
    try:
        with engine.connect() as connection:
            connection.execute(text("SELECT 1"))
        return {"ok": True, "service": "plyrgram-api", "database": "ready"}
    except Exception:
        raise HTTPException(503, "Database is not ready")


@app.get("/health")
def health():
    return {"ok": True, "service": "plyrgram-api", "version": "1.0.0",
            "features": ["telegram_otp_auth", "direct_chats", "group_chats",
                         "websocket_messages", "gift_catalog", "collectibles",
                         "group_admin_roles", "pinned_messages", "public_channels", "chat_attachments",
                         "contacts", "block_list", "message_search", "story_privacy", "story_reactions", "story_replies",
                         "story_media", "privacy_settings", "creator_moderation", "verified_badges",
                         "collectible_marketplace", "random_upgrades", "e2e_key_directory", "encrypted_message_relay", "voice_messages"]}


def _auth_code_hash(internal_id: str, code: str) -> str:
    return hmac.new(JWT_SECRET.encode(), f"{internal_id}:{code}".encode(), hashlib.sha256).hexdigest()


def send_telegram_code(chat_id: int, code: str) -> None:
    """Send a PlyrGram-generated one-time code through the configured bot."""
    if not TELEGRAM_BOT_TOKEN:
        raise RuntimeError("Telegram bot delivery is not configured")
    body = json.dumps({
        "chat_id": chat_id,
        "text": f"Код входа в PlyrGram: {code}\nКод действует 5 минут. Никому его не сообщай.",
        "disable_web_page_preview": True,
    }).encode()
    request = Request(
        f"https://api.telegram.org/bot{TELEGRAM_BOT_TOKEN}/sendMessage",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urlopen(request, timeout=10) as response:
            result = json.loads(response.read().decode())
            if not result.get("ok"):
                raise RuntimeError("Telegram rejected the code message")
    except (HTTPError, URLError, TimeoutError, json.JSONDecodeError) as exc:
        raise RuntimeError("Could not deliver the code through the PlyrGram bot") from exc


def _new_internal_id(db) -> str:
    for _ in range(100):
        internal_id = f"+7 000 {secrets.randbelow(1_000_000):06d}"
        if not db.scalar(select(BotIdentity.telegram_chat_id).where(BotIdentity.internal_id == internal_id)):
            return internal_id
    raise HTTPException(503, "Could not allocate a PlyrGram ID; try again")


def _consume_code(db, identity: BotIdentity, code: str) -> None:
    challenge = db.scalar(
        select(AuthCode).where(
            AuthCode.telegram_chat_id == identity.telegram_chat_id,
            AuthCode.used.is_(False),
        ).order_by(AuthCode.created_at.desc()).limit(1).with_for_update()
    )
    if challenge is None:
        raise HTTPException(400, "Сначала запроси новый код в приложении")
    now = datetime.now(timezone.utc)
    expires = challenge.expires_at
    if expires.tzinfo is None:
        expires = expires.replace(tzinfo=timezone.utc)
    if expires <= now or challenge.attempts >= 5:
        challenge.used = True
        db.commit()
        raise HTTPException(400, "Код истёк. Запроси новый код")
    expected = _auth_code_hash(identity.internal_id, code)
    if not hmac.compare_digest(challenge.code_hash, expected):
        challenge.attempts += 1
        if challenge.attempts >= 5:
            challenge.used = True
        db.commit()
        raise HTTPException(400, "Неверный код")
    challenge.used = True


@app.post("/bot/identities")
def provision_bot_identity(
    data: BotIdentityInput,
    x_bot_secret: str = Header(default="", alias="X-Bot-Secret"),
):
    if not BOT_API_SECRET or not hmac.compare_digest(x_bot_secret, BOT_API_SECRET):
        raise HTTPException(401, "Bot authentication failed")
    with SessionLocal.begin() as db:
        identity = db.get(BotIdentity, data.telegram_chat_id)
        if identity is None:
            identity = BotIdentity(
                telegram_chat_id=data.telegram_chat_id,
                telegram_username=data.telegram_username,
                internal_id=_new_internal_id(db),
            )
            db.add(identity)
        elif data.telegram_username and identity.telegram_username != data.telegram_username:
            identity.telegram_username = data.telegram_username
        return {"internal_id": identity.internal_id, "linked": identity.linked_user_id is not None}


@app.post("/auth/code/request")
def request_login_code(data: CodeRequestInput):
    now = datetime.now(timezone.utc)
    with SessionLocal.begin() as db:
        identity = db.scalar(select(BotIdentity).where(BotIdentity.internal_id == data.internal_id))
        if identity is None:
            raise HTTPException(404, "PlyrGram ID не найден. Сначала получи ID у бота")
        last_sent = identity.last_code_sent_at
        if last_sent is not None:
            if last_sent.tzinfo is None:
                last_sent = last_sent.replace(tzinfo=timezone.utc)
            if now - last_sent < timedelta(seconds=60):
                raise HTTPException(429, "Подожди минуту перед повторным запросом кода")
        recent_codes = db.scalars(select(AuthCode.id).where(
            AuthCode.telegram_chat_id == identity.telegram_chat_id,
            AuthCode.created_at >= now - timedelta(hours=1),
        ).limit(5)).all()
        if len(recent_codes) >= 5:
            raise HTTPException(429, "Слишком много запросов. Попробуй позже")
        code = f"{secrets.randbelow(100000):05d}"
        challenge = AuthCode(
            id=secrets.token_hex(16),
            telegram_chat_id=identity.telegram_chat_id,
            code_hash=_auth_code_hash(identity.internal_id, code),
            created_at=now,
            expires_at=now + timedelta(minutes=5),
            attempts=0,
            used=False,
        )
        db.add(challenge)
        identity.last_code_sent_at = now
        chat_id = identity.telegram_chat_id
        challenge_id = challenge.id
    try:
        send_telegram_code(chat_id, code)
    except Exception as exc:
        with SessionLocal.begin() as db:
            failed = db.get(AuthCode, challenge_id)
            if failed:
                failed.used = True
            identity = db.get(BotIdentity, chat_id)
            if identity:
                identity.last_code_sent_at = None
        raise HTTPException(503, "Не удалось отправить код через бота. Попробуй позже") from exc
    return {"sent": True, "expires_in_seconds": 300, "delivery": "PlyrGram Telegram bot"}


@app.post("/auth/code/verify")
def verify_login_code(data: CodeVerifyInput):
    with SessionLocal() as db:
        identity = db.scalar(select(BotIdentity).where(BotIdentity.internal_id == data.internal_id))
        if identity is None:
            raise HTTPException(404, "PlyrGram ID не найден")
        if identity.linked_user_id is None:
            raise HTTPException(409, "Сначала заверши создание профиля")
        _consume_code(db, identity, data.code)
        user = db.get(User, identity.linked_user_id)
        if user is None:
            raise HTTPException(401, "Аккаунт не найден")
        token = issue_token(user.id, db=db)
        db.commit()
        return {"access_token": token, "token_type": "bearer", "user": user_json(user, include_phone_id=True)}


@app.post("/auth/register/complete")
def complete_code_registration(data: CompleteRegistrationInput):
    with SessionLocal() as db:
        identity = db.scalar(select(BotIdentity).where(BotIdentity.internal_id == data.internal_id))
        if identity is None:
            raise HTTPException(404, "PlyrGram ID не найден")
        if identity.linked_user_id is not None:
            raise HTTPException(409, "Этот PlyrGram ID уже зарегистрирован. Выполни вход")
        if db.scalar(select(User.id).where(User.username == data.username.lower())):
            raise HTTPException(409, "Это имя пользователя уже занято")
        _consume_code(db, identity, data.code)
        user = User(
            username=data.username.lower(),
            display_name=data.display_name.strip(),
            password_hash="password-login-disabled",
            phone_id=identity.internal_id,
        )
        db.add(user)
        db.flush()
        db.add(Wallet(user_id=user.id, test_stars=INITIAL_TEST_STARS))
        identity.linked_user_id = user.id
        token = issue_token(user.id, db=db)
        result = {"access_token": token, "token_type": "bearer", "user": user_json(user, include_phone_id=True),
                  "test_stars": INITIAL_TEST_STARS, "phone_id": identity.internal_id}
        db.commit()
        return result


# Legacy username/password registration and login routes are intentionally absent.
# All user account creation and sign-in use a bot-issued PlyrGram ID and one-time code.


@app.post("/devices/push-token")
def register_push_token(data: PushTokenInput, user: User = Depends(current_user)):
    """Store a device token and its lock-screen preview preference."""
    now = datetime.now(timezone.utc)
    with SessionLocal.begin() as db:
        row = db.scalar(select(DevicePushToken).where(DevicePushToken.token == data.token))
        if row is None:
            row = DevicePushToken(
                user_id=user.id, token=data.token, platform=data.platform,
                device_name=data.device_name, show_preview=data.show_preview,
                created_at=now, updated_at=now,
            )
            db.add(row)
        else:
            # A device token belongs to one account at a time (e.g. after logout/login).
            row.user_id = user.id
            row.platform = data.platform
            row.device_name = data.device_name
            row.show_preview = data.show_preview
            row.updated_at = now
        db.flush()
        token_id = row.id
    return {"ok": True, "registered": True, "device_id": token_id}


@app.delete("/devices/push-token")
def unregister_push_token(data: PushTokenInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        row = db.scalar(select(DevicePushToken).where(
            DevicePushToken.user_id == user.id,
            DevicePushToken.token == data.token,
        ))
        if row is not None:
            db.delete(row)
    return {"ok": True, "unregistered": True}


@app.get("/devices")
def list_registered_devices(user: User = Depends(current_user)):
    with SessionLocal() as db:
        rows = db.scalars(select(DevicePushToken).where(
            DevicePushToken.user_id == user.id
        ).order_by(DevicePushToken.updated_at.desc())).all()
        return {"devices": [{
            "id": row.id, "platform": row.platform,
            "device_name": row.device_name,
            "show_preview": row.show_preview,
            "created_at": row.created_at.isoformat(),
            "updated_at": row.updated_at.isoformat(),
        } for row in rows]}


@app.get("/me")
def me(user: User = Depends(current_user)):
    with SessionLocal() as db:
        wallet = db.get(Wallet, user.id)
        return {**user_json(user, include_phone_id=True), "test_stars": wallet.test_stars if wallet else 0}


@app.post("/auth/logout")
async def logout(credentials: HTTPAuthorizationCredentials = Depends(security), user: User = Depends(current_user)):
    payload = decode_token(credentials.credentials)
    session_id = str(payload["sid"])
    with SessionLocal.begin() as db:
        session = db.get(AuthSession, session_id)
        if session and session.user_id == user.id and session.revoked_at is None:
            session.revoked_at = datetime.now(timezone.utc)
    await manager.revoke_session(session_id)
    return {"logged_out": True}


@app.get("/me/sessions")
def list_sessions(credentials: HTTPAuthorizationCredentials = Depends(security), user: User = Depends(current_user)):
    payload = decode_token(credentials.credentials)
    current_id = str(payload["sid"])
    with SessionLocal() as db:
        rows = db.scalars(select(AuthSession).where(
            AuthSession.user_id == user.id,
            AuthSession.revoked_at.is_(None),
            AuthSession.expires_at > datetime.now(timezone.utc),
        ).order_by(AuthSession.created_at.desc())).all()
        return {"sessions": [{"id": row.id, "device_name": row.device_name,
            "created_at": row.created_at.isoformat(), "expires_at": row.expires_at.isoformat(),
            "is_current": row.id == current_id} for row in rows]}


@app.delete("/me/sessions/{session_id}")
async def revoke_session(session_id: str, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        session = db.get(AuthSession, session_id)
        if not session or session.user_id != user.id or session.revoked_at is not None:
            raise HTTPException(404, "Session not found")
        session.revoked_at = datetime.now(timezone.utc)
    await manager.revoke_session(session_id)
    return {"revoked": True, "session_id": session_id}


@app.patch("/me")
def update_me(data: ProfileUpdate, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        saved = db.get(User, user.id)
        saved.display_name = data.display_name.strip()
        saved.bio = data.bio
        if data.avatar_id is not None:
            saved.avatar_id = data.avatar_id
            saved.avatar_storage_name = None
        return user_json(saved, include_phone_id=True)


@app.post("/me/avatar")
async def upload_profile_avatar(upload: UploadFile = File(...), user: User = Depends(current_user)):
    data = await upload.read(5 * 1024 * 1024 + 1)
    if not data:
        raise HTTPException(400, "Файл пустой")
    if len(data) > 5 * 1024 * 1024:
        raise HTTPException(413, "Аватар не должен превышать 5 МБ")
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        suffix, content_type = ".png", "image/png"
    elif data.startswith(b"\xff\xd8\xff"):
        suffix, content_type = ".jpg", "image/jpeg"
    elif len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        suffix, content_type = ".webp", "image/webp"
    else:
        raise HTTPException(415, "Поддерживаются только PNG, JPEG и WebP")
    UPLOAD_DIR.mkdir(parents=True, exist_ok=True)
    storage_name = f"avatar_{secrets.token_hex(24)}{suffix}"
    target = (UPLOAD_DIR / storage_name).resolve()
    if target.parent != UPLOAD_DIR:
        raise HTTPException(400, "Invalid file path")
    target.write_bytes(data)
    old_name = None
    try:
        with SessionLocal.begin() as db:
            saved = db.get(User, user.id)
            if saved is None:
                raise HTTPException(404, "Пользователь не найден")
            old_name = saved.avatar_storage_name
            saved.avatar_storage_name = storage_name
            saved.avatar_id = None
            result = user_json(saved, include_phone_id=True)
    except Exception:
        target.unlink(missing_ok=True)
        raise
    if old_name:
        old_target = (UPLOAD_DIR / old_name).resolve()
        if old_target.parent == UPLOAD_DIR:
            old_target.unlink(missing_ok=True)
    return {"avatar_url": result["avatar_url"], "avatar_id": None}


@app.get("/users/{username}/avatar")
def get_profile_avatar(username: str, user: User = Depends(current_user)):
    with SessionLocal() as db:
        target_user = db.scalar(select(User).where(User.username == username.lower()))
        if target_user is None or not target_user.avatar_storage_name:
            raise HTTPException(404, "Аватар не найден")
        privacy = db.get(UserPrivacySettings, target_user.id)
        if target_user.id != user.id and privacy is not None and not privacy.show_profile_photo:
            raise HTTPException(404, "Аватар недоступен")
        storage_name = target_user.avatar_storage_name
        suffix = Path(storage_name).suffix.lower()
        media_type = {".png": "image/png", ".jpg": "image/jpeg", ".webp": "image/webp"}.get(suffix)
        target = (UPLOAD_DIR / storage_name).resolve()
        if media_type is None or target.parent != UPLOAD_DIR or not target.is_file():
            raise HTTPException(404, "Файл аватара отсутствует")
        return FileResponse(target, media_type=media_type, headers={
            "Cache-Control": "private, max-age=300", "X-Content-Type-Options": "nosniff"})


@app.get("/me/privacy")
def get_privacy_settings(user: User = Depends(current_user)):
    with SessionLocal() as db:
        settings = db.get(UserPrivacySettings, user.id)
        if settings is None:
            return {"show_internal_id": False, "show_profile_photo": True,
                    "allow_group_invites": True, "read_receipts": True}
        return {"show_internal_id": settings.show_internal_id,
                "show_profile_photo": settings.show_profile_photo,
                "allow_group_invites": settings.allow_group_invites,
                "read_receipts": settings.read_receipts}


@app.patch("/me/privacy")
def update_privacy_settings(data: PrivacySettingsInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        settings = db.get(UserPrivacySettings, user.id)
        if settings is None:
            settings = UserPrivacySettings(
                user_id=user.id, show_internal_id=False, show_profile_photo=True,
                allow_group_invites=True, read_receipts=True,
                updated_at=datetime.now(timezone.utc),
            )
            db.add(settings)
        for key, value in data.model_dump(exclude_unset=True).items():
            if value is not None:
                setattr(settings, key, value)
        settings.updated_at = datetime.now(timezone.utc)
        return {"show_internal_id": settings.show_internal_id,
                "show_profile_photo": settings.show_profile_photo,
                "allow_group_invites": settings.allow_group_invites,
                "read_receipts": settings.read_receipts}


@app.get("/me/blocked")
def list_blocked_users(user: User = Depends(current_user)):
    with SessionLocal() as db:
        rows = db.execute(select(User, BlockedUser.created_at).join(
            BlockedUser, BlockedUser.blocked_user_id == User.id
        ).where(BlockedUser.owner_id == user.id).order_by(BlockedUser.created_at.desc())).all()
        return {"blocked_users": [{**public_user_json(db, target), "blocked_at": created_at.isoformat()}
                                  for target, created_at in rows]}


@app.post("/me/blocked")
def block_user(data: BlockUserInput, user: User = Depends(current_user)):
    username = data.username.strip().lower().lstrip("@")
    with SessionLocal.begin() as db:
        target = db.scalar(select(User).where(User.username == username))
        if target is None or target.id == user.id:
            raise HTTPException(404, "Пользователь не найден")
        exists = db.scalar(select(BlockedUser.id).where(
            BlockedUser.owner_id == user.id, BlockedUser.blocked_user_id == target.id
        ))
        if exists is None:
            db.add(BlockedUser(owner_id=user.id, blocked_user_id=target.id))
        # Remove contact relationship from both lists to avoid accidental resurfacing.
        contact_rows = db.scalars(select(Contact).where(
            or_(
                and_(Contact.owner_id == user.id, Contact.contact_user_id == target.id),
                and_(Contact.owner_id == target.id, Contact.contact_user_id == user.id),
            )
        )).all()
        for row in contact_rows:
            db.delete(row)
        return {"blocked": True, "username": target.username, "already_blocked": exists is not None}


@app.delete("/me/blocked/{username}")
def unblock_user(username: str, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        target = db.scalar(select(User).where(User.username == username.lower()))
        if target is None:
            raise HTTPException(404, "Пользователь не найден")
        row = db.scalar(select(BlockedUser).where(
            BlockedUser.owner_id == user.id, BlockedUser.blocked_user_id == target.id
        ))
        if row is None:
            raise HTTPException(404, "Пользователь не найден в чёрном списке")
        db.delete(row)
        return {"unblocked": True, "username": target.username}


@app.get("/contacts")
def list_contacts(user: User = Depends(current_user)):
    with SessionLocal() as db:
        rows = db.execute(select(User, Contact.created_at).join(
            Contact, Contact.contact_user_id == User.id
        ).where(Contact.owner_id == user.id).order_by(User.display_name, User.username)).all()
        return {"contacts": [{**public_user_json(db, contact), "added_at": created_at.isoformat()}
                              for contact, created_at in rows]}


@app.post("/contacts")
def add_contact(data: ContactInput, user: User = Depends(current_user)):
    username = data.username.strip().lower().lstrip("@")
    with SessionLocal.begin() as db:
        target = db.scalar(select(User).where(User.username == username))
        if target is None or target.id == user.id:
            raise HTTPException(404, "Пользователь не найден")
        exists = db.scalar(select(Contact.id).where(
            Contact.owner_id == user.id, Contact.contact_user_id == target.id
        ))
        if exists is None:
            db.add(Contact(owner_id=user.id, contact_user_id=target.id))
        return {"contact": public_user_json(db, target), "added": exists is None}


@app.delete("/contacts/{username}")
def delete_contact(username: str, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        target = db.scalar(select(User).where(User.username == username.lower()))
        if target is None:
            raise HTTPException(404, "Контакт не найден")
        row = db.scalar(select(Contact).where(
            Contact.owner_id == user.id, Contact.contact_user_id == target.id
        ))
        if row is None:
            raise HTTPException(404, "Контакт не найден")
        db.delete(row)
        return {"removed": username.lower()}


@app.get("/search/messages")
def search_messages(q: str = Query(min_length=2, max_length=120), user: User = Depends(current_user)):
    term = q.strip()
    if len(term) < 2:
        raise HTTPException(422, "Введи минимум два символа")
    with SessionLocal() as db:
        chat_ids = db.scalars(select(ConversationMember.conversation_id).where(
            ConversationMember.user_id == user.id
        )).all()
        if not chat_ids:
            return {"messages": []}
        rows = db.execute(select(Message, Conversation).join(
            Conversation, Conversation.id == Message.conversation_id
        ).where(
            Message.conversation_id.in_(chat_ids),
            Message.deleted.is_(False),
            Message.content.ilike(f"%{term}%"),
        ).order_by(Message.created_at.desc()).limit(50)).all()
        result = []
        for message, chat in rows:
            try:
                require_member(db, chat.id, user.id)
            except HTTPException:
                continue
            sender = db.get(User, message.sender_id)
            members = db.scalars(select(User).join(
                ConversationMember, ConversationMember.user_id == User.id
            ).where(ConversationMember.conversation_id == chat.id)).all()
            peer = next((member for member in members if member.id != user.id), None)
            result.append({
                "chat_id": chat.id,
                "chat_title": chat.title or (peer.display_name if peer else "Избранное"),
                "peer_username": peer.username if peer and not chat.is_group else None,
                "is_group": chat.is_group,
                "is_channel": chat.is_channel,
                "message": message_json(message, sender),
            })
        return {"messages": result}


@app.get("/users/search")
def search_users(q: str = Query(min_length=2, max_length=32), user: User = Depends(current_user)):
    with SessionLocal() as db:
        blocked_ids = select(BlockedUser.blocked_user_id).where(BlockedUser.owner_id == user.id).union(
            select(BlockedUser.owner_id).where(BlockedUser.blocked_user_id == user.id)
        )
        rows = db.scalars(select(User).where(
            User.id != user.id,
            User.username.like(f"%{q.lower()}%"),
            ~User.id.in_(blocked_ids),
        ).limit(20)).all()
        return {"users": [public_user_json(db, u) for u in rows]}


@app.get("/users/{username}")
def get_public_user_profile(username: str, user: User = Depends(current_user)):
    """Return a privacy-filtered profile; never expose phone identifiers by default."""
    normalized = username.strip().lower().lstrip("@")
    with SessionLocal() as db:
        target = db.scalar(select(User).where(User.username == normalized))
        if target is None or target.is_banned:
            raise HTTPException(404, "Пользователь не найден")
        blocked = db.scalar(select(BlockedUser.id).where(or_(
            and_(BlockedUser.owner_id == user.id, BlockedUser.blocked_user_id == target.id),
            and_(BlockedUser.owner_id == target.id, BlockedUser.blocked_user_id == user.id),
        )))
        if blocked:
            raise HTTPException(404, "Пользователь не найден")
        profile = public_user_json(db, target)
        profile["is_contact"] = db.scalar(select(Contact.id).where(
            Contact.owner_id == user.id, Contact.contact_user_id == target.id
        )) is not None
        profile["is_self"] = target.id == user.id
        if target.id == user.id:
            profile["phone_id"] = target.phone_id
        # Only reveal mutual groups, never private group membership lists.
        my_chats = select(ConversationMember.conversation_id).where(ConversationMember.user_id == user.id)
        mutual = db.scalars(select(Conversation).join(
            ConversationMember, ConversationMember.conversation_id == Conversation.id
        ).where(
            ConversationMember.user_id == target.id,
            Conversation.id.in_(my_chats),
            Conversation.is_group.is_(True),
        )).all()
        profile["common_groups"] = [{"id": chat.id, "title": chat.title or "Группа"} for chat in mutual[:20]]
        return profile


@app.post("/chats/direct")
def open_direct_chat(data: DirectChatInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        peer = db.scalar(select(User).where(User.username == data.username.lower()))
        if not peer or peer.id == user.id:
            raise HTTPException(404, "User not found")
        blocked = db.scalar(select(BlockedUser.id).where(or_(
            and_(BlockedUser.owner_id == user.id, BlockedUser.blocked_user_id == peer.id),
            and_(BlockedUser.owner_id == peer.id, BlockedUser.blocked_user_id == user.id),
        )))
        if blocked:
            raise HTTPException(403, "Нельзя открыть чат: один из пользователей добавил другого в чёрный список")
        candidates = db.scalars(select(Conversation).where(Conversation.is_group.is_(False))).all()
        for chat in candidates:
            ids = set(db.scalars(select(ConversationMember.user_id).where(ConversationMember.conversation_id == chat.id)).all())
            if ids == {user.id, peer.id}:
                return {"id": chat.id, "is_group": False, "members": [user_json(user, include_phone_id=True), public_user_json(db, peer)]}
        chat = Conversation(is_group=False)
        db.add(chat)
        db.flush()
        db.add_all([ConversationMember(conversation_id=chat.id, user_id=user.id), ConversationMember(conversation_id=chat.id, user_id=peer.id)])
        return {"id": chat.id, "is_group": False, "members": [user_json(user, include_phone_id=True), public_user_json(db, peer)]}


@app.post("/chats/group")
def create_group(data: GroupChatInput, user: User = Depends(current_user)):
    names = {name.lower() for name in data.usernames if name.lower() != user.username}
    if not names:
        raise HTTPException(400, "Add at least one other member")
    with SessionLocal.begin() as db:
        peers = db.scalars(select(User).where(User.username.in_(names))).all()
        found = {peer.username for peer in peers}
        missing = names - found
        if missing:
            raise HTTPException(404, "Unknown users: " + ", ".join(sorted(missing)))
        for peer in peers:
            privacy = db.get(UserPrivacySettings, peer.id)
            if privacy is not None and not privacy.allow_group_invites:
                raise HTTPException(403, f"@{peer.username} запретил приглашения в группы")
        chat = Conversation(title=data.title.strip(), is_group=True)
        db.add(chat)
        db.flush()
        db.add(ConversationMember(conversation_id=chat.id, user_id=user.id, role="admin"))
        db.add_all([ConversationMember(conversation_id=chat.id, user_id=peer.id, role="member") for peer in peers])
        return {"id": chat.id, "title": chat.title, "is_group": True,
                "members": [user_json(user, include_phone_id=True)] + [public_user_json(db, peer) for peer in peers]}


@app.post("/chats/saved")
def get_or_create_saved_chat(user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        chat = db.scalar(select(Conversation).where(Conversation.saved_owner_id == user.id))
        if chat is None:
            chat = Conversation(
                title="Избранное", is_group=False, is_channel=False, is_public=False,
                saved_owner_id=user.id,
            )
            db.add(chat)
            db.flush()
            db.add(ConversationMember(conversation_id=chat.id, user_id=user.id, role="member"))
        return {"id": chat.id, "title": "Избранное", "is_saved": True}


@app.post("/channels")
def create_channel(data: ChannelCreateInput, user: User = Depends(current_user)):
    slug = data.username.lower()
    with SessionLocal.begin() as db:
        if db.scalar(select(Conversation.id).where(Conversation.public_slug == slug)):
            raise HTTPException(409, "Это имя канала уже занято")
        channel = Conversation(
            title=data.title.strip(),
            is_group=True,
            is_channel=True,
            is_public=data.is_public,
            public_slug=slug,
            description=data.description.strip(),
        )
        db.add(channel)
        db.flush()
        db.add(ConversationMember(conversation_id=channel.id, user_id=user.id, role="admin"))
        return {"id": channel.id, "title": channel.title, "username": slug,
                "description": channel.description, "is_public": channel.is_public,
                "is_channel": True, "subscribers": 1}


@app.get("/channels/search")
def search_channels(q: str = Query(min_length=2, max_length=32), user: User = Depends(current_user)):
    term = q.strip().lower()
    with SessionLocal() as db:
        rows = db.scalars(select(Conversation).where(
            Conversation.is_channel.is_(True),
            Conversation.is_public.is_(True),
            or_(Conversation.title.ilike(f"%{term}%"), Conversation.public_slug.ilike(f"%{term}%")),
        ).order_by(Conversation.created_at.desc()).limit(30)).all()
        own_ids = set(db.scalars(select(ConversationMember.conversation_id).where(
            ConversationMember.user_id == user.id
        )).all())
        result = []
        for channel in rows:
            count = db.scalar(select(func.count()).select_from(ConversationMember).where(
                ConversationMember.conversation_id == channel.id
            )) or 0
            result.append({"id": channel.id, "title": channel.title, "username": channel.public_slug,
                           "description": channel.description, "subscribers": count,
                           "joined": channel.id in own_ids})
        return {"channels": result}


@app.post("/channels/{channel_id}/subscribe")
def subscribe_channel(channel_id: int, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        channel = db.get(Conversation, channel_id)
        if channel is None or not channel.is_channel or not channel.is_public:
            raise HTTPException(404, "Public channel not found")
        membership = db.scalar(select(ConversationMember).where(
            ConversationMember.conversation_id == channel_id,
            ConversationMember.user_id == user.id,
        ))
        if membership is None:
            db.add(ConversationMember(conversation_id=channel_id, user_id=user.id, role="member"))
        return {"subscribed": True, "channel_id": channel_id}


@app.delete("/channels/{channel_id}/subscribe")
def unsubscribe_channel(channel_id: int, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        channel = db.get(Conversation, channel_id)
        if channel is None or not channel.is_channel:
            raise HTTPException(404, "Channel not found")
        membership = db.scalar(select(ConversationMember).where(
            ConversationMember.conversation_id == channel_id,
            ConversationMember.user_id == user.id,
        ))
        if membership is None:
            raise HTTPException(404, "Subscription not found")
        if membership.role == "admin":
            raise HTTPException(409, "Передай права администратора перед удалением канала из списка")
        db.delete(membership)
        return {"subscribed": False, "channel_id": channel_id}


@app.get("/channels/{channel_id}/posts/{post_id}/comments")
def list_channel_comments(channel_id: int, post_id: int, user: User = Depends(current_user)):
    with SessionLocal() as db:
        channel = db.get(Conversation, channel_id)
        if channel is None or not channel.is_channel:
            raise HTTPException(404, "Channel not found")
        require_member(db, channel_id, user.id)
        post = db.get(Message, post_id)
        if post is None or post.conversation_id != channel_id or post.deleted:
            raise HTTPException(404, "Публикация не найдена")
        rows = db.scalars(select(ChannelComment).where(
            ChannelComment.conversation_id == channel_id,
            ChannelComment.post_message_id == post_id,
        ).order_by(ChannelComment.created_at.asc()).limit(500)).all()
        authors = {a.id: a for a in db.scalars(select(User).where(
            User.id.in_({row.author_id for row in rows})
        )).all()} if rows else {}
        return {"comments": [{
            "id": row.id, "post_id": row.post_message_id,
            "parent_comment_id": row.parent_comment_id,
            "author_username": authors[row.author_id].username if row.author_id in authors else "",
            "author_display_name": authors[row.author_id].display_name if row.author_id in authors else "",
            "content": "Комментарий удалён" if row.deleted else row.content,
            "created_at": row.created_at.isoformat(),
            "is_mine": row.author_id == user.id, "deleted": row.deleted,
        } for row in rows]}


@app.post("/channels/{channel_id}/posts/{post_id}/comments")
def create_channel_comment(channel_id: int, post_id: int, data: ChannelCommentInput,
                           user: User = Depends(current_user)):
    now = datetime.now(timezone.utc)
    with SessionLocal.begin() as db:
        channel = db.get(Conversation, channel_id)
        if channel is None or not channel.is_channel:
            raise HTTPException(404, "Channel not found")
        require_member(db, channel_id, user.id)
        post = db.get(Message, post_id)
        if post is None or post.conversation_id != channel_id or post.deleted:
            raise HTTPException(404, "Публикация не найдена")
        if data.parent_comment_id is not None:
            parent = db.get(ChannelComment, data.parent_comment_id)
            if (parent is None or parent.conversation_id != channel_id
                    or parent.post_message_id != post_id or parent.deleted):
                raise HTTPException(400, "Комментарий для ответа не найден")
        row = ChannelComment(conversation_id=channel_id, post_message_id=post_id,
                             author_id=user.id, parent_comment_id=data.parent_comment_id,
                             content=data.content, created_at=now)
        db.add(row)
        db.flush()
        return {"id": row.id, "post_id": post_id, "parent_comment_id": row.parent_comment_id,
                "author_username": user.username, "author_display_name": user.display_name,
                "content": row.content, "created_at": row.created_at.isoformat(),
                "is_mine": True, "deleted": False}


@app.delete("/channels/{channel_id}/posts/{post_id}/comments/{comment_id}")
def delete_channel_comment(channel_id: int, post_id: int, comment_id: int,
                           user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        channel = db.get(Conversation, channel_id)
        if channel is None or not channel.is_channel:
            raise HTTPException(404, "Channel not found")
        require_member(db, channel_id, user.id)
        row = db.get(ChannelComment, comment_id)
        if row is None or row.conversation_id != channel_id or row.post_message_id != post_id:
            raise HTTPException(404, "Комментарий не найден")
        membership = db.scalar(select(ConversationMember).where(
            ConversationMember.conversation_id == channel_id, ConversationMember.user_id == user.id))
        if row.author_id != user.id and (membership is None or membership.role != "admin"):
            raise HTTPException(403, "Удалить комментарий может автор или администратор канала")
        row.deleted = True
        row.content = ""
        return {"deleted": True, "comment_id": comment_id}


@app.get("/chats")
def list_chats(folder: str | None = Query(default=None, max_length=32), user: User = Depends(current_user)):
    with SessionLocal() as db:
        memberships = db.scalars(select(ConversationMember).where(ConversationMember.user_id == user.id)).all()
        result = []
        for membership in memberships:
            chat = db.get(Conversation, membership.conversation_id)
            if chat is None:
                continue
            members = db.scalars(select(User).join(ConversationMember, ConversationMember.user_id == User.id)
                                 .where(ConversationMember.conversation_id == chat.id)).all()
            peer = next((m for m in members if m.id != user.id), None)
            last = db.scalar(select(Message).where(Message.conversation_id == chat.id)
                             .order_by(Message.id.desc()).limit(1))
            preference = db.scalar(select(ChatPreference).where(
                ChatPreference.conversation_id == chat.id,
                ChatPreference.user_id == user.id,
            ))
            last_read_id = preference.last_read_message_id if preference else None
            unread_query = select(func.count()).select_from(Message).where(
                Message.conversation_id == chat.id,
                Message.sender_id != user.id,
                Message.deleted.is_(False),
            )
            if last_read_id is not None:
                unread_query = unread_query.where(Message.id > last_read_id)
            unread_count = db.scalar(unread_query) or 0
            record = {
                "id": chat.id,
                "is_group": chat.is_group,
                "is_channel": chat.is_channel,
                "is_saved": chat.saved_owner_id == user.id,
                "public_slug": chat.public_slug,
                "description": chat.description,
                "title": chat.title or (peer.display_name if peer else "Группа"),
                "peer_username": peer.username if peer else None,
                "last_message": last.content if last and not last.deleted else "",
                "updated_at": last.created_at.isoformat() if last else chat.created_at.isoformat(),
                "is_pinned": preference.is_pinned if preference else False,
                "is_muted": preference.is_muted if preference else False,
                "is_archived": preference.is_archived if preference else False,
                "folder_name": preference.folder_name if preference else "",
                "unread_count": unread_count,
            }
            selected = (folder or "Все").strip()
            selected_key = selected.casefold()
            if selected_key in ("all", "все", ""):
                if record["is_archived"]:
                    continue
            elif selected_key in ("archive", "архив"):
                if not record["is_archived"]:
                    continue
            elif selected_key in ("personal", "личные"):
                if chat.is_group or chat.is_channel or record["is_archived"]:
                    continue
            elif selected_key in ("groups", "группы"):
                if not chat.is_group or chat.is_channel or record["is_archived"]:
                    continue
            elif selected_key in ("channels", "каналы"):
                if not chat.is_channel or record["is_archived"]:
                    continue
            elif selected_key in ("pinned", "закреплённые", "закрепленные"):
                if not record["is_pinned"] or record["is_archived"]:
                    continue
            elif record["folder_name"].casefold() != selected_key or record["is_archived"]:
                continue
            result.append(record)
        result.sort(key=lambda item: item["updated_at"], reverse=True)
        result.sort(key=lambda item: item["is_pinned"], reverse=True)
        return {"chats": result}


@app.post("/chats/{conversation_id}/read")
async def mark_chat_read(conversation_id: int, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        last_id = db.scalar(select(func.max(Message.id)).where(Message.conversation_id == conversation_id))
        preference = db.scalar(select(ChatPreference).where(
            ChatPreference.conversation_id == conversation_id,
            ChatPreference.user_id == user.id,
        ))
        if preference is None:
            preference = ChatPreference(
                conversation_id=conversation_id, user_id=user.id,
                is_pinned=False, is_muted=False, is_archived=False, folder_name="",
            )
            db.add(preference)
        preference.last_read_message_id = last_id
        preference.updated_at = datetime.now(timezone.utc)
        privacy = db.get(UserPrivacySettings, user.id)
        share_receipt = privacy is None or privacy.read_receipts
        receipt = {
            "event": "read_receipt",
            "data": {
                "reader_id": user.id,
                "reader_username": user.username,
                "last_read_message_id": last_id,
            },
        }
    # The read position is always stored for unread counters. Sharing it with
    # other members is optional and follows the reader's privacy preference.
    if share_receipt and last_id is not None:
        await manager.broadcast(conversation_id, receipt)
    return {"read": True, "last_read_message_id": last_id, "receipt_shared": share_receipt}


@app.get("/chats/{conversation_id}/scheduled-messages")
def list_scheduled_messages(conversation_id: int, user: User = Depends(current_user)):
    with SessionLocal() as db:
        require_member(db, conversation_id, user.id)
        rows = db.scalars(select(ScheduledMessage).where(
            ScheduledMessage.conversation_id == conversation_id,
            ScheduledMessage.sender_id == user.id,
            ScheduledMessage.status == "pending",
        ).order_by(ScheduledMessage.scheduled_at.asc())).all()
        return {"scheduled_messages": [{
            "id": row.id, "conversation_id": row.conversation_id,
            "content": row.content, "scheduled_at": row.scheduled_at.replace(tzinfo=timezone.utc).isoformat(),
            "status": row.status,
        } for row in rows]}


@app.post("/chats/{conversation_id}/scheduled-messages")
def create_scheduled_message(
    conversation_id: int, data: ScheduledMessageInput, user: User = Depends(current_user),
):
    scheduled_at = data.scheduled_at.astimezone(timezone.utc)
    now = datetime.now(timezone.utc)
    if scheduled_at < now + timedelta(minutes=1):
        raise HTTPException(400, "Запланируйте сообщение минимум за одну минуту")
    if scheduled_at > now + timedelta(days=365):
        raise HTTPException(400, "Нельзя запланировать сообщение более чем на год вперёд")
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        chat = db.get(Conversation, conversation_id)
        if chat and chat.is_channel:
            membership = db.scalar(select(ConversationMember).where(
                ConversationMember.conversation_id == conversation_id,
                ConversationMember.user_id == user.id,
            ))
            if membership is None or membership.role != "admin":
                raise HTTPException(403, "Публиковать в канале могут только администраторы")
        row = ScheduledMessage(
            conversation_id=conversation_id, sender_id=user.id,
            content=data.content, scheduled_at=scheduled_at, status="pending",
        )
        db.add(row)
        db.flush()
        return {"id": row.id, "conversation_id": conversation_id,
                "content": row.content, "scheduled_at": scheduled_at.isoformat(),
                "status": row.status}


@app.delete("/scheduled-messages/{scheduled_message_id}")
def cancel_scheduled_message(scheduled_message_id: int, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        row = db.get(ScheduledMessage, scheduled_message_id)
        if row is None or row.sender_id != user.id:
            raise HTTPException(404, "Запланированное сообщение не найдено")
        if row.status != "pending":
            raise HTTPException(409, "Сообщение уже обработано и не может быть отменено")
        row.status = "cancelled"
        return {"cancelled": True, "id": row.id}


async def _dispatch_due_scheduled_messages_once() -> int:
    due: list[dict] = []
    now = datetime.now(timezone.utc)
    with SessionLocal.begin() as db:
        rows = db.scalars(select(ScheduledMessage).where(
            ScheduledMessage.status == "pending",
            ScheduledMessage.scheduled_at <= now.replace(tzinfo=None),
        ).order_by(ScheduledMessage.scheduled_at.asc()).limit(50)).all()
        for row in rows:
            chat = db.get(Conversation, row.conversation_id)
            member = db.scalar(select(ConversationMember.id).where(
                ConversationMember.conversation_id == row.conversation_id,
                ConversationMember.user_id == row.sender_id,
            ))
            if not member or not chat:
                row.status = "cancelled"
                continue
            if chat.is_channel:
                membership = db.scalar(select(ConversationMember).where(
                    ConversationMember.conversation_id == row.conversation_id,
                    ConversationMember.user_id == row.sender_id,
                ))
                if membership is None or membership.role != "admin":
                    row.status = "cancelled"
                    continue
            message = Message(
                conversation_id=row.conversation_id, sender_id=row.sender_id,
                content=row.content, message_type="text", payload_json="{}",
            )
            db.add(message)
            db.flush()
            row.status = "sent"
            row.sent_message_id = message.id
            sender = db.get(User, row.sender_id)
            due.append({
                "conversation_id": row.conversation_id,
                "message": message_json(message, sender),
                "sender_name": (sender.display_name or sender.username) if sender else "PlyrGram",
                "content": row.content,
            })
    for item in due:
        await manager.broadcast(item["conversation_id"], {"event": "message", "data": item["message"]})
        await asyncio.to_thread(
            _send_fcm_to_chat_members, item["conversation_id"],
            item["message"]["sender_id"], item["message"]["id"],
            item["sender_name"], item["content"], "text",
        )
    return len(due)


async def _scheduled_message_worker():
    """Single-process dispatcher; production container intentionally runs one Uvicorn worker."""
    while True:
        try:
            await _dispatch_due_scheduled_messages_once()
        except asyncio.CancelledError:
            raise
        except Exception:
            # A temporary database or push error must not terminate the dispatcher.
            pass
        await asyncio.sleep(5)


@app.get("/chats/{conversation_id}/draft")
def get_chat_draft(conversation_id: int, user: User = Depends(current_user)):
    """Return the authenticated member's cross-device draft for this conversation."""
    with SessionLocal() as db:
        require_member(db, conversation_id, user.id)
        draft = db.get(ChatDraft, (conversation_id, user.id))
        return {
            "content": draft.content if draft else "",
            "reply_to_id": draft.reply_to_id if draft else None,
            "updated_at": draft.updated_at.isoformat() if draft else None,
        }


@app.post("/chats/{conversation_id}/draft")
def save_chat_draft(
    conversation_id: int,
    data: ChatDraftInput,
    user: User = Depends(current_user),
):
    """Upsert a per-user draft; empty content and no reply clears it."""
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        reply_to_id = data.reply_to_id
        if reply_to_id is not None:
            parent = db.get(Message, reply_to_id)
            if parent is None or parent.conversation_id != conversation_id or parent.deleted:
                raise HTTPException(404, "Сообщение для ответа не найдено")

        draft = db.get(ChatDraft, (conversation_id, user.id))
        content = data.content
        if not content.strip() and reply_to_id is None:
            if draft is not None:
                db.delete(draft)
            return {"content": "", "reply_to_id": None, "updated_at": None, "cleared": True}

        now = datetime.now(timezone.utc)
        if draft is None:
            draft = ChatDraft(
                conversation_id=conversation_id,
                user_id=user.id,
                content=content,
                reply_to_id=reply_to_id,
                updated_at=now,
            )
            db.add(draft)
        else:
            draft.content = content
            draft.reply_to_id = reply_to_id
            draft.updated_at = now
        db.flush()
        return {
            "content": draft.content,
            "reply_to_id": draft.reply_to_id,
            "updated_at": draft.updated_at.isoformat(),
            "cleared": False,
        }


@app.get("/chats/{conversation_id}/settings")
def get_chat_settings(conversation_id: int, user: User = Depends(current_user)):
    with SessionLocal() as db:
        require_member(db, conversation_id, user.id)
        preference = db.scalar(select(ChatPreference).where(
            ChatPreference.conversation_id == conversation_id,
            ChatPreference.user_id == user.id,
        ))
        return {
            "is_pinned": preference.is_pinned if preference else False,
            "is_muted": preference.is_muted if preference else False,
            "is_archived": preference.is_archived if preference else False,
            "folder_name": preference.folder_name if preference else "",
        }


@app.patch("/chats/{conversation_id}/settings")
def update_chat_settings(conversation_id: int, data: ChatPreferenceInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        preference = db.scalar(select(ChatPreference).where(
            ChatPreference.conversation_id == conversation_id,
            ChatPreference.user_id == user.id,
        ))
        if preference is None:
            preference = ChatPreference(conversation_id=conversation_id, user_id=user.id,
                                        is_pinned=False, is_muted=False, is_archived=False, folder_name="")
            db.add(preference)
        changes = data.model_dump(exclude_unset=True)
        for key, value in changes.items():
            if key == "folder_name" and value is not None:
                value = value.strip()
            setattr(preference, key, value)
        preference.updated_at = datetime.now(timezone.utc)
        return {
            "is_pinned": preference.is_pinned,
            "is_muted": preference.is_muted,
            "is_archived": preference.is_archived,
            "folder_name": preference.folder_name,
        }


@app.get("/chats/{conversation_id}/members")
def get_chat_members(conversation_id: int, user: User = Depends(current_user)):
    with SessionLocal() as db:
        require_member(db, conversation_id, user.id)
        rows = db.execute(select(User, ConversationMember.role).join(
            ConversationMember, ConversationMember.user_id == User.id
        ).where(ConversationMember.conversation_id == conversation_id)).all()
        return {"members": [{**public_user_json(db, member), "role": role} for member, role in rows]}


@app.patch("/chats/{conversation_id}")
def update_group(conversation_id: int, data: GroupUpdateInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_group_admin(db, conversation_id, user.id)
        chat = db.get(Conversation, conversation_id)
        chat.title = data.title.strip()
        return {"id": chat.id, "title": chat.title, "updated": True}


@app.post("/chats/{conversation_id}/members")
def add_group_members(conversation_id: int, data: GroupMembersInput, user: User = Depends(current_user)):
    names = {name.strip().lower().lstrip("@") for name in data.usernames if name.strip()}
    if not names:
        raise HTTPException(400, "Укажи хотя бы одного пользователя")
    with SessionLocal.begin() as db:
        require_group_admin(db, conversation_id, user.id)
        existing_ids = set(db.scalars(select(ConversationMember.user_id).where(
            ConversationMember.conversation_id == conversation_id
        )).all())
        peers = db.scalars(select(User).where(User.username.in_(names))).all()
        found = {peer.username for peer in peers}
        missing = names - found
        if missing:
            raise HTTPException(404, "Пользователи не найдены: " + ", ".join(sorted(missing)))
        for peer in peers:
            privacy = db.get(UserPrivacySettings, peer.id)
            if privacy is not None and not privacy.allow_group_invites:
                raise HTTPException(403, f"@{peer.username} запретил приглашения в группы")
        added = []
        for peer in peers:
            if peer.id not in existing_ids:
                db.add(ConversationMember(conversation_id=conversation_id, user_id=peer.id, role="member"))
                added.append(peer.username)
        return {"added": added, "count": len(added)}


@app.delete("/chats/{conversation_id}/members/{username}")
def remove_group_member(conversation_id: int, username: str, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        chat = db.get(Conversation, conversation_id)
        if chat is None or not chat.is_group:
            raise HTTPException(404, "Group not found")
        target = db.scalar(select(User).where(User.username == username.lower()))
        if target is None:
            raise HTTPException(404, "Участник не найден")
        actor_membership = db.scalar(select(ConversationMember).where(
            ConversationMember.conversation_id == conversation_id,
            ConversationMember.user_id == user.id,
        ))
        target_membership = db.scalar(select(ConversationMember).where(
            ConversationMember.conversation_id == conversation_id,
            ConversationMember.user_id == target.id,
        ))
        if target_membership is None:
            raise HTTPException(404, "Участник не найден")
        if target.id != user.id and actor_membership.role != "admin":
            raise HTTPException(403, "Удалять других участников может только администратор")
        if target.id == user.id and actor_membership.role == "admin":
            other_admins = db.scalar(select(ConversationMember.id).where(
                ConversationMember.conversation_id == conversation_id,
                ConversationMember.role == "admin",
                ConversationMember.user_id != user.id,
            ))
            remaining = db.scalar(select(ConversationMember.id).where(
                ConversationMember.conversation_id == conversation_id,
                ConversationMember.user_id != user.id,
            ))
            if remaining and not other_admins:
                raise HTTPException(409, "Перед выходом назначь другого администратора")
        db.delete(target_membership)
        return {"removed": target.username, "left": target.id == user.id}


@app.patch("/chats/{conversation_id}/members/{username}/role")
def set_group_member_role(conversation_id: int, username: str, data: GroupRoleInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_group_admin(db, conversation_id, user.id)
        target = db.scalar(select(User).where(User.username == username.lower()))
        if target is None:
            raise HTTPException(404, "Участник не найден")
        membership = db.scalar(select(ConversationMember).where(
            ConversationMember.conversation_id == conversation_id,
            ConversationMember.user_id == target.id,
        ))
        if membership is None:
            raise HTTPException(404, "Участник не найден")
        if target.id == user.id and data.role != "admin":
            admins = db.scalar(select(ConversationMember.id).where(
                ConversationMember.conversation_id == conversation_id,
                ConversationMember.role == "admin",
                ConversationMember.user_id != user.id,
            ))
            if admins is None:
                raise HTTPException(409, "В группе должен остаться хотя бы один администратор")
        membership.role = data.role
        return {"username": target.username, "role": membership.role}


@app.get("/chats/{conversation_id}/pins")
def get_pinned_messages(conversation_id: int, user: User = Depends(current_user)):
    with SessionLocal() as db:
        require_member(db, conversation_id, user.id)
        rows = db.scalars(select(PinnedMessage).where(
            PinnedMessage.conversation_id == conversation_id
        ).order_by(PinnedMessage.pinned_at.desc())).all()
        result = []
        for pin in rows:
            message = db.get(Message, pin.message_id)
            sender = db.get(User, message.sender_id) if message else None
            if message and not message.deleted:
                result.append({"pinned_at": pin.pinned_at.isoformat(), "pinned_by": pin.pinned_by,
                               "message": message_json(message, sender)})
        return {"pins": result}


@app.post("/chats/{conversation_id}/pins/{message_id}")
def pin_message(conversation_id: int, message_id: int, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_group_admin(db, conversation_id, user.id)
        message = db.get(Message, message_id)
        if not message or message.conversation_id != conversation_id or message.deleted:
            raise HTTPException(404, "Message not found")
        existing = db.scalar(select(PinnedMessage.id).where(
            PinnedMessage.conversation_id == conversation_id,
            PinnedMessage.message_id == message_id,
        ))
        if existing:
            return {"pinned": True, "message_id": message_id, "already_pinned": True}
        db.add(PinnedMessage(conversation_id=conversation_id, message_id=message_id, pinned_by=user.id))
        return {"pinned": True, "message_id": message_id}


@app.delete("/chats/{conversation_id}/pins/{message_id}")
def unpin_message(conversation_id: int, message_id: int, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_group_admin(db, conversation_id, user.id)
        pin = db.scalar(select(PinnedMessage).where(
            PinnedMessage.conversation_id == conversation_id,
            PinnedMessage.message_id == message_id,
        ))
        if pin is None:
            raise HTTPException(404, "Pinned message not found")
        db.delete(pin)
        return {"unpinned": True, "message_id": message_id}


@app.post("/chats/{conversation_id}/attachments")
async def upload_chat_attachment(
    conversation_id: int,
    upload: UploadFile = File(...),
    user: User = Depends(current_user),
):
    with SessionLocal() as db:
        require_member(db, conversation_id, user.id)
        chat = db.get(Conversation, conversation_id)
        if chat and chat.is_channel:
            membership = db.scalar(select(ConversationMember).where(
                ConversationMember.conversation_id == conversation_id,
                ConversationMember.user_id == user.id,
            ))
            if membership is None or membership.role != "admin":
                raise HTTPException(403, "Загружать файлы в канал могут только администраторы")
    data = await upload.read(MAX_VIDEO_ATTACHMENT_BYTES + 1)
    if not data:
        raise HTTPException(400, "Файл пустой")
    detected_type = detect_attachment_type(data)
    if detected_type == "video/mp4":
        if len(data) > MAX_VIDEO_ATTACHMENT_BYTES:
            raise HTTPException(413, "Максимальный размер видео — 50 МБ")
    elif len(data) > MAX_ATTACHMENT_BYTES:
        raise HTTPException(413, "Максимальный размер файла — 15 МБ")
    if detected_type not in ALLOWED_ATTACHMENT_TYPES:
        raise HTTPException(415, "Этот тип файла не поддерживается")
    suffix = ALLOWED_ATTACHMENT_TYPES[detected_type]
    storage_name = f"{secrets.token_hex(24)}{suffix}"
    attachment_id = secrets.token_hex(16)
    safe_name = Path(upload.filename or "file").name
    safe_name = re.sub(r"[\\/\x00-\x1f\x7f]", "_", safe_name)[:180] or "file"
    UPLOAD_DIR.mkdir(parents=True, exist_ok=True)
    target = (UPLOAD_DIR / storage_name).resolve()
    if target.parent != UPLOAD_DIR:
        raise HTTPException(400, "Invalid file path")
    target.write_bytes(data)
    try:
        with SessionLocal.begin() as db:
            require_member(db, conversation_id, user.id)
            attachment = ChatAttachment(
                id=attachment_id, conversation_id=conversation_id, uploader_id=user.id,
                original_name=safe_name, storage_name=storage_name,
                content_type=detected_type, size_bytes=len(data),
            )
            db.add(attachment)
            message = Message(
                conversation_id=conversation_id, sender_id=user.id,
                message_type="attachment", content=safe_name,
                payload_json=json.dumps({
                    "attachment_id": attachment_id,
                    "file_name": safe_name,
                    "content_type": detected_type,
                    "size_bytes": len(data),
                }, ensure_ascii=False),
            )
            db.add(message)
            db.flush()
            result = message_json(message, user)
    except Exception:
        target.unlink(missing_ok=True)
        raise
    await manager.broadcast(conversation_id, {"event": "message", "data": result})
    # FCM is optional and best-effort; do not delay or fail the chat send if unavailable.
    await asyncio.to_thread(
        _send_fcm_to_chat_members, conversation_id, user.id, result["id"],
        user.display_name or user.username, safe_name, "attachment")
    return result


@app.get("/attachments/{attachment_id}")
def download_chat_attachment(attachment_id: str, user: User = Depends(current_user)):
    with SessionLocal() as db:
        attachment = db.get(ChatAttachment, attachment_id)
        if attachment is None:
            raise HTTPException(404, "Attachment not found")
        require_member(db, attachment.conversation_id, user.id)
        target = (UPLOAD_DIR / attachment.storage_name).resolve()
        if target.parent != UPLOAD_DIR or not target.is_file():
            raise HTTPException(404, "Attachment file is missing")
        return FileResponse(
            path=target,
            media_type=attachment.content_type,
            filename=attachment.original_name,
            content_disposition_type="attachment",
            headers={"X-Content-Type-Options": "nosniff"},
        )


def _validate_sticker_preference_key(db, user_id: int, key: str) -> bool:
    if re.fullmatch(r"assets/plyrgram/stickers/sticker_(\d{2})\.png", key):
        match = re.search(r"(\d{2})\.png$", key)
        return bool(match and 1 <= int(match.group(1)) <= 80)
    remote = re.fullmatch(r"remote:([a-f0-9]{32})", key)
    if not remote:
        return False
    item = db.get(StickerPackItem, remote.group(1))
    pack = db.get(StickerPack, item.pack_id) if item else None
    return bool(item and pack and pack.owner_id == user_id and pack.is_installed)


@app.get("/stickers/preferences")
def get_sticker_preferences(user: User = Depends(current_user)):
    with SessionLocal() as db:
        rows = db.scalars(select(StickerPreference).where(
            StickerPreference.user_id == user.id
        ).order_by(StickerPreference.kind, StickerPreference.position)).all()
        return {
            "favorites": [row.sticker_key for row in rows if row.kind == "favorite"],
            "recent": [row.sticker_key for row in rows if row.kind == "recent"],
        }


@app.put("/stickers/preferences")
def save_sticker_preferences(data: StickerPreferencesInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        requested = [("favorite", key) for key in data.favorites] + [("recent", key) for key in data.recent]
        for _, key in requested:
            if not _validate_sticker_preference_key(db, user.id, key):
                raise HTTPException(422, f"Недопустимый или недоступный стикер: {key}")
        db.query(StickerPreference).filter(StickerPreference.user_id == user.id).delete(synchronize_session=False)
        db.add_all([
            StickerPreference(user_id=user.id, kind=kind, sticker_key=key, position=position)
            for kind, values in (("favorite", data.favorites), ("recent", data.recent))
            for position, key in enumerate(values)
        ])
        return {"favorites": data.favorites, "recent": data.recent, "saved": True}


@app.post("/stickers/import-telegram")
def import_telegram_sticker_pack(data: TelegramStickerPackImportInput, user: User = Depends(current_user)):
    match = re.fullmatch(r"https?://(?:www\.)?(?:t\.me|telegram\.me)/(addstickers|addemoji)/([A-Za-z0-9_]{1,64})/?", data.pack_url.strip())
    if not match:
        raise HTTPException(422, "Вставь ссылку вида https://t.me/addstickers/НазваниеНабора или https://t.me/addemoji/НазваниеНабора")
    link_kind, short_name = match.groups()
    with SessionLocal() as db:
        existing = db.scalar(select(StickerPack).where(
            StickerPack.owner_id == user.id, StickerPack.source_short_name == short_name))
        if existing:
            existing_id = existing.id
            with SessionLocal.begin() as update_db:
                current = update_db.get(StickerPack, existing_id)
                if current is not None:
                    current.is_installed = True
            items = db.scalars(select(StickerPackItem).where(StickerPackItem.pack_id == existing_id).order_by(StickerPackItem.position)).all()
            return {"id": existing_id, "title": existing.title, "source_short_name": short_name,
                    "sticker_type": existing.sticker_type,
                    "items": [_sticker_item_json(item) for item in items], "already_installed": True}
    telegram_set = _telegram_bot_json("getStickerSet", {"name": short_name})
    stickers = telegram_set.get("stickers")
    if not isinstance(stickers, list) or not stickers:
        raise HTTPException(404, "В наборе нет доступных стикеров")
    if len(stickers) > 120:
        raise HTTPException(413, "Набор слишком большой для импорта за один раз (максимум 120 стикеров)")
    pack_id = secrets.token_hex(16)
    pack_title = str(telegram_set.get("title") or short_name)[:64]
    sticker_type = str(telegram_set.get("sticker_type") or ("custom_emoji" if link_kind == "addemoji" else "regular"))
    if sticker_type not in {"regular", "mask", "custom_emoji"}:
        sticker_type = "regular"
    pack_dir = (UPLOAD_DIR / "sticker_packs" / str(user.id) / pack_id).resolve()
    root = (UPLOAD_DIR / "sticker_packs").resolve()
    if root not in pack_dir.parents:
        raise HTTPException(400, "Invalid sticker storage path")
    pack_dir.mkdir(parents=True, exist_ok=True)
    prepared: list[StickerPackItem] = []
    total_bytes = 0
    try:
        for position, sticker in enumerate(stickers):
            file_id = sticker.get("file_id")
            unique_id = sticker.get("file_unique_id")
            if not isinstance(file_id, str) or not isinstance(unique_id, str):
                continue
            if sticker.get("is_video"):
                max_size, suffix = MAX_STICKER_WEBM_BYTES, ".webm"
            elif sticker.get("is_animated"):
                max_size, suffix = MAX_STICKER_TGS_BYTES, ".tgs"
            else:
                max_size, suffix = MAX_STICKER_WEBP_BYTES, ".webp"
            file_data, content_type = _telegram_sticker_file(file_id, max_size)
            expected = {".webp": "image/webp", ".tgs": "application/x-tgsticker", ".webm": "video/webm"}[suffix]
            if content_type != expected:
                raise HTTPException(415, "Формат стикера не совпадает с метаданными Telegram")
            total_bytes += len(file_data)
            if total_bytes > 20 * 1024 * 1024:
                raise HTTPException(413, "Общий размер набора превышает 20 МБ")
            item_id = secrets.token_hex(16)
            storage_name = f"{item_id}{suffix}"
            target = (pack_dir / storage_name).resolve()
            if target.parent != pack_dir:
                raise HTTPException(400, "Invalid sticker file path")
            target.write_bytes(file_data)
            emoji = str((sticker.get("emoji") or "")[:32])
            prepared.append(StickerPackItem(id=item_id, pack_id=pack_id,
                source_file_unique_id=unique_id, storage_name=str(target.relative_to(UPLOAD_DIR)),
                content_type=content_type, emoji=emoji, position=position))
        if not prepared:
            raise HTTPException(422, "Не удалось импортировать стикеры из набора")
        with SessionLocal.begin() as db:
            db.add(StickerPack(id=pack_id, owner_id=user.id, source_short_name=short_name,
                               title=pack_title, sticker_type=sticker_type))
            db.add_all(prepared)
        return {"id": pack_id, "title": pack_title, "source_short_name": short_name,
                "sticker_type": sticker_type,
                "items": [_sticker_item_json(item) for item in prepared], "already_installed": False}
    except Exception:
        for item in prepared:
            (UPLOAD_DIR / item.storage_name).unlink(missing_ok=True)
        try:
            for path in pack_dir.glob("*"):
                path.unlink(missing_ok=True)
            pack_dir.rmdir()
        except OSError:
            pass
        raise


@app.get("/stickers/packs")
def list_sticker_packs(user: User = Depends(current_user)):
    with SessionLocal() as db:
        packs = db.scalars(select(StickerPack).where(
            StickerPack.owner_id == user.id, StickerPack.is_installed.is_(True)
        ).order_by(StickerPack.created_at.desc())).all()
        result = []
        for pack in packs:
            items = db.scalars(select(StickerPackItem).where(StickerPackItem.pack_id == pack.id).order_by(StickerPackItem.position)).all()
            result.append({"id": pack.id, "title": pack.title, "source_short_name": pack.source_short_name,
                           "sticker_type": pack.sticker_type,
                           "items": [_sticker_item_json(item) for item in items]})
        return {"packs": result}


@app.delete("/stickers/packs/{pack_id}")
def remove_sticker_pack(pack_id: str, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        pack = db.get(StickerPack, pack_id)
        if pack is None or pack.owner_id != user.id or not pack.is_installed:
            raise HTTPException(404, "Набор не найден")
        # Uninstall from the owner's picker but retain media already sent to chats.
        pack.is_installed = False
        return {"removed": True, "id": pack_id}


@app.post("/chats/{conversation_id}/stickers/{item_id}")
async def send_imported_sticker(conversation_id: int, item_id: str, data: StickerSendInput | None = None,
                                user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        item = db.get(StickerPackItem, item_id)
        pack = db.get(StickerPack, item.pack_id) if item else None
        if item is None or pack is None or pack.owner_id != user.id or not pack.is_installed:
            raise HTTPException(404, "Стикер не найден в ваших наборах")
        payload = {"sticker_item_id": item.id, "sticker_content_type": item.content_type,
                   "sticker_emoji": item.emoji, "sticker_pack_title": pack.title}
        if data and data.reply_to_id is not None:
            parent = db.get(Message, data.reply_to_id)
            if parent is None or parent.conversation_id != conversation_id or parent.deleted:
                raise HTTPException(400, "Reply target is not in this chat")
            payload["reply_to_id"] = data.reply_to_id
        message = Message(conversation_id=conversation_id, sender_id=user.id, message_type="sticker",
            content="Стикер", payload_json=json.dumps(payload, ensure_ascii=False))
        db.add(message)
        db.flush()
        result = message_json(message, user)
    await manager.broadcast(conversation_id, {"event": "message", "data": result})
    return result


@app.get("/stickers/items/{item_id}")
def get_imported_sticker(item_id: str, user: User = Depends(current_user)):
    with SessionLocal() as db:
        item = db.get(StickerPackItem, item_id)
        pack = db.get(StickerPack, item.pack_id) if item else None
        if item is None or pack is None:
            raise HTTPException(404, "Стикер не найден")
        allowed = pack.owner_id == user.id
        if not allowed:
            messages = db.scalars(select(Message).where(
                Message.message_type == "sticker", Message.payload_json.contains(item_id))).all()
            for message in messages:
                try:
                    payload = json.loads(message.payload_json or "{}")
                except ValueError:
                    continue
                if payload.get("sticker_item_id") == item_id:
                    try:
                        require_member(db, message.conversation_id, user.id)
                        allowed = True
                        break
                    except HTTPException:
                        continue
        if not allowed:
            raise HTTPException(404, "Стикер недоступен")
        target = (UPLOAD_DIR / item.storage_name).resolve()
        if UPLOAD_DIR not in target.parents or not target.is_file():
            raise HTTPException(404, "Файл стикера отсутствует")
        return FileResponse(target, media_type=item.content_type,
                            headers={"X-Content-Type-Options": "nosniff", "Cache-Control": "private, max-age=3600"})


@app.post("/chats/{conversation_id}/e2e/keys")
def register_e2e_device_key(conversation_id: int, data: E2EDeviceKeyInput,
                            user: User = Depends(current_user)):
    """Register a public device identity and signed prekey for a direct chat.

    Private keys never leave the client. This directory is only key distribution;
    clients must verify signatures and compare fingerprints out-of-band.
    """
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        chat = db.get(Conversation, conversation_id)
        if chat is None or chat.is_group or chat.is_channel:
            raise HTTPException(400, "E2E v1 is available only in direct chats")
        existing = db.scalar(select(E2EDeviceKey).where(
            E2EDeviceKey.user_id == user.id,
            E2EDeviceKey.device_id == data.device_id,
        ))
        if existing:
            if existing.identity_public_key != data.identity_public_key:
                raise HTTPException(409, "Identity key is immutable for this device; register a new device ID")
            existing.signed_prekey_public = data.signed_prekey_public
            existing.signed_prekey_signature = data.signed_prekey_signature
            existing.updated_at = datetime.now(timezone.utc)
            row = existing
        else:
            row = E2EDeviceKey(user_id=user.id, device_id=data.device_id,
                identity_public_key=data.identity_public_key,
                signed_prekey_public=data.signed_prekey_public,
                signed_prekey_signature=data.signed_prekey_signature)
            db.add(row)
            db.flush()
        return {"device_id": row.device_id, "identity_public_key": row.identity_public_key,
                "signed_prekey_public": row.signed_prekey_public,
                "signed_prekey_signature": row.signed_prekey_signature,
                "created_at": row.created_at.isoformat(), "updated_at": row.updated_at.isoformat()}


@app.get("/chats/{conversation_id}/e2e/keys")
def list_e2e_device_keys(conversation_id: int, user: User = Depends(current_user)):
    with SessionLocal() as db:
        require_member(db, conversation_id, user.id)
        chat = db.get(Conversation, conversation_id)
        if chat is None or chat.is_group or chat.is_channel:
            raise HTTPException(400, "E2E v1 is available only in direct chats")
        rows = db.scalars(select(E2EDeviceKey).join(
            ConversationMember, ConversationMember.user_id == E2EDeviceKey.user_id
        ).where(ConversationMember.conversation_id == conversation_id)
          .order_by(E2EDeviceKey.user_id, E2EDeviceKey.device_id)).all()
        return {"keys": [{"user_id": row.user_id, "device_id": row.device_id,
            "identity_public_key": row.identity_public_key,
            "signed_prekey_public": row.signed_prekey_public,
            "signed_prekey_signature": row.signed_prekey_signature,
            "updated_at": row.updated_at.isoformat()} for row in rows]}


@app.post("/chats/{conversation_id}/encrypted-messages")
async def post_encrypted_message(conversation_id: int, data: EncryptedMessageInput,
                                 user: User = Depends(current_user)):
    """Store and relay an opaque E2E envelope. The server cannot decrypt it."""
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        chat = db.get(Conversation, conversation_id)
        if chat is None or chat.is_group or chat.is_channel:
            raise HTTPException(400, "E2E v1 is available only in direct chats")
        sender_key = db.scalar(select(E2EDeviceKey).where(
            E2EDeviceKey.user_id == user.id,
            E2EDeviceKey.device_id == data.sender_device_id))
        if sender_key is None:
            raise HTTPException(400, "Sender device has no registered E2E key")
        peer_ids = db.scalars(select(ConversationMember.user_id).where(
            ConversationMember.conversation_id == conversation_id,
            ConversationMember.user_id != user.id)).all()
        if len(peer_ids) != 1:
            raise HTTPException(400, "Direct chat must have exactly one peer")
        recipient_key = db.scalar(select(E2EDeviceKey).where(
            E2EDeviceKey.user_id == peer_ids[0],
            E2EDeviceKey.device_id == data.recipient_device_id))
        if recipient_key is None:
            raise HTTPException(400, "Recipient device key is not registered in this chat")
        envelope = {"v": 1, "algorithm": data.algorithm,
            "sender_device_id": data.sender_device_id,
            "recipient_device_id": data.recipient_device_id,
            "nonce": data.nonce, "ciphertext": data.ciphertext}
        message = Message(conversation_id=conversation_id, sender_id=user.id,
            message_type="encrypted", content=json.dumps(envelope, separators=(",", ":")),
            payload_json="{}")
        db.add(message)
        db.flush()
        sender_preference = db.scalar(select(ChatPreference).where(
            ChatPreference.conversation_id == conversation_id,
            ChatPreference.user_id == user.id))
        if sender_preference is None:
            sender_preference = ChatPreference(conversation_id=conversation_id,
                user_id=user.id, is_pinned=False, is_muted=False,
                is_archived=False, folder_name="")
            db.add(sender_preference)
        sender_preference.last_read_message_id = message.id
        result = message_json(message, user)
    await manager.broadcast(conversation_id, {"event": "message", "data": result})
    await asyncio.to_thread(_send_fcm_to_chat_members, conversation_id, user.id,
        result["id"], user.display_name or user.username, "", "encrypted")
    return result


@app.get("/chats/{conversation_id}/messages")
def get_messages(conversation_id: int, before_id: int | None = None, limit: int = Query(default=50, ge=1, le=100), user: User = Depends(current_user)):
    with SessionLocal() as db:
        require_member(db, conversation_id, user.id)
        query = select(Message).where(Message.conversation_id == conversation_id)
        if before_id:
            query = query.where(Message.id < before_id)
        rows = db.scalars(query.order_by(Message.id.desc()).limit(limit)).all()
        sender_ids = {row.sender_id for row in rows}
        senders = {u.id: u for u in db.scalars(select(User).where(User.id.in_(sender_ids))).all()} if sender_ids else {}
        members = db.scalars(select(ConversationMember).where(
            ConversationMember.conversation_id == conversation_id,
            ConversationMember.user_id != user.id,
        )).all()
        member_ids = [member.user_id for member in members]
        preferences = db.scalars(select(ChatPreference).where(
            ChatPreference.conversation_id == conversation_id,
            ChatPreference.user_id.in_(member_ids),
        )).all() if member_ids else []
        read_positions = {item.user_id: item.last_read_message_id for item in preferences
                          if item.last_read_message_id is not None}
        privacy_rows = db.scalars(select(UserPrivacySettings).where(
            UserPrivacySettings.user_id.in_(member_ids),
        )).all() if member_ids else []
        hidden_receipts = {item.user_id for item in privacy_rows if not item.read_receipts}
        result = []
        for message in reversed(rows):
            item = message_json(message, senders.get(message.sender_id))
            if message.sender_id == user.id:
                item["read_by"] = [member_id for member_id, last_read in read_positions.items()
                                    if member_id not in hidden_receipts and last_read >= message.id]
            else:
                item["read_by"] = []
            result.append(item)
        return {"messages": result}


def _push_message_body(message_text: str, message_type: str) -> str:
    if message_type == "text":
        return (message_text.strip() or "Новое сообщение")[:180]
    return {"image": "Фото", "video": "Видео", "audio": "Голосовое сообщение",
            "file": "Файл", "sticker": "Стикер", "emoji": "Эмодзи"}.get(
                message_type, "Новое сообщение")


def _push_body_for_device(message_text: str, message_type: str, show_preview: bool) -> str:
    return _push_message_body(message_text, message_type) if show_preview else "Новое сообщение"


def _mention_user_ids_from_payload(payload: dict) -> set[int]:
    """Return validated positive user IDs from a message's resolved mention payload."""
    mentions = payload.get("mentions", []) if isinstance(payload, dict) else []
    if not isinstance(mentions, list):
        return set()
    result: set[int] = set()
    for mention in mentions:
        if not isinstance(mention, dict):
            continue
        user_id = mention.get("user_id")
        if isinstance(user_id, int) and not isinstance(user_id, bool) and user_id > 0:
            result.add(user_id)
    return result


def _push_delivery_groups(token_rows, mention_user_ids: set[int]):
    """Group device tokens by preview privacy and whether their owner was mentioned."""
    groups: dict[tuple[bool, bool], list[str]] = {}
    for row in token_rows:
        token, show_preview, user_id = row
        key = (bool(show_preview), int(user_id) in mention_user_ids)
        groups.setdefault(key, []).append(token)
    return groups


def _send_fcm_to_chat_members(conversation_id: int, sender_id: int, message_id: int,
                              sender_name: str, message_text: str, message_type: str,
                              mention_user_ids: set[int] | None = None) -> None:
    """Best-effort FCM delivery. No-op until FIREBASE_SERVICE_ACCOUNT_JSON is configured."""
    service_json = os.getenv("FIREBASE_SERVICE_ACCOUNT_JSON", "").strip()
    service_b64 = os.getenv("FIREBASE_SERVICE_ACCOUNT_BASE64", "").strip()
    if not service_json and not service_b64:
        return
    try:
        if service_b64:
            service_json = base64.b64decode(service_b64).decode("utf-8")
        service_info = json.loads(service_json)
        import firebase_admin
        from firebase_admin import credentials, messaging
        try:
            app = firebase_admin.get_app("plyrgram")
        except ValueError:
            app = firebase_admin.initialize_app(
                credentials.Certificate(service_info), name="plyrgram")
    except Exception:
        # Push delivery must never make sending a chat message fail.
        return

    with SessionLocal() as db:
        members = db.scalars(select(ConversationMember.user_id).where(
            ConversationMember.conversation_id == conversation_id,
            ConversationMember.user_id != sender_id,
        )).all()
        if not members:
            return
        muted = set(db.scalars(select(ChatPreference.user_id).where(
            ChatPreference.conversation_id == conversation_id,
            ChatPreference.user_id.in_(members),
            ChatPreference.is_muted.is_(True),
        )).all())
        recipients = [member_id for member_id in members if member_id not in muted]
        if not recipients:
            return
        token_rows = db.execute(select(
            DevicePushToken.token, DevicePushToken.show_preview, DevicePushToken.user_id
        ).where(DevicePushToken.user_id.in_(recipients))).all()
        chat = db.get(Conversation, conversation_id)
        title = (chat.title if chat and chat.title else sender_name)[:80]
    if not token_rows:
        return
    # Group by preview privacy and mention status. A mentioned user receives one
    # targeted notification instead of a duplicate general + mention notification.
    token_groups = _push_delivery_groups(token_rows, mention_user_ids or set())
    for (show_preview, is_mentioned), tokens in token_groups.items():
        if not tokens:
            continue
        body = _push_body_for_device(message_text, message_type, show_preview)
        notification_title = "Вас упомянули" if is_mentioned else title
        for start in range(0, len(tokens), 500):
            batch = tokens[start:start + 500]
            try:
                response = messaging.send_each_for_multicast(
                    messaging.MulticastMessage(
                        tokens=batch,
                        notification=messaging.Notification(title=notification_title, body=body),
                        data={"type": "chat_mention" if is_mentioned else "chat_message",
                              "chat_id": str(conversation_id), "message_id": str(message_id)},
                    ), app=app)
                invalid_codes = ("registration-token-not-registered", "invalid-registration-token")
                invalid = [batch[index] for index, result in enumerate(response.responses)
                           if not result.success and any(
                               getattr(result.exception, "code", "").endswith(code)
                               for code in invalid_codes)]
                if invalid:
                    with SessionLocal.begin() as db:
                        db.query(DevicePushToken).filter(DevicePushToken.token.in_(invalid)).delete(
                            synchronize_session=False)
            except Exception:
                # Keep message delivery independent from FCM availability.
                continue

@app.post("/chats/{conversation_id}/messages")
async def post_message(conversation_id: int, data: MessageInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        chat = db.get(Conversation, conversation_id)
        if chat and chat.is_channel:
            membership = db.scalar(select(ConversationMember).where(
                ConversationMember.conversation_id == conversation_id,
                ConversationMember.user_id == user.id,
            ))
            if membership is None or membership.role != "admin":
                raise HTTPException(403, "Публиковать в канале могут только администраторы")
        if data.reply_to_id is not None:
            parent = db.get(Message, data.reply_to_id)
            if not parent or parent.conversation_id != conversation_id or parent.deleted:
                raise HTTPException(400, "Reply target is not in this chat")
        payload: dict[str, str | int] = dict(data.payload)
        if data.reply_to_id is not None:
            payload["reply_to_id"] = data.reply_to_id
        # Resolve @mentions against this conversation only. Unknown usernames and
        # users outside the chat remain plain text and cannot be pinged.
        mention_names = {name.lower() for name in re.findall(
            r"(?<![A-Za-z0-9_])@([A-Za-z0-9_]{3,32})\b", data.content
        )}
        if mention_names:
            mentioned_users = db.scalars(
                select(User).join(ConversationMember, ConversationMember.user_id == User.id)
                .where(
                    ConversationMember.conversation_id == conversation_id,
                    User.username.in_(mention_names),
                    User.id != user.id,
                )
            ).all()
            if mentioned_users:
                payload["mentions"] = [
                    {"user_id": target.id, "username": target.username,
                     "display_name": target.display_name or target.username}
                    for target in sorted(mentioned_users, key=lambda item: item.username)
                ]
        if data.message_type == "sticker":
            asset_path = data.payload.get("asset_path", "")
            sticker_match = re.fullmatch(r"assets/plyrgram/stickers/sticker_(\d{2})\.png", asset_path)
            if not sticker_match or not 1 <= int(sticker_match.group(1)) <= 80:
                raise HTTPException(400, "Unknown PlyrGram sticker asset")
        elif data.message_type == "emoji":
            asset_path = data.payload.get("asset_path", "")
            emoji_match = re.fullmatch(r"assets/plyrgram/emoji/emoji_(\d{2,3})_[a-z0-9_]+\.png", asset_path)
            if not emoji_match or not 1 <= int(emoji_match.group(1)) <= 246:
                raise HTTPException(400, "Unknown PlyrGram emoji asset")
            # Numeric bounds and a strict filename alphabet prevent path traversal.
        elif data.payload:
            raise HTTPException(400, "Text messages do not accept custom payloads")
        message = Message(conversation_id=conversation_id, sender_id=user.id, content=data.content.strip(),
                          message_type=data.message_type, payload_json=json.dumps(payload))
        db.add(message)
        db.flush()
        sender_preference = db.scalar(select(ChatPreference).where(
            ChatPreference.conversation_id == conversation_id,
            ChatPreference.user_id == user.id,
        ))
        if sender_preference is None:
            sender_preference = ChatPreference(
                conversation_id=conversation_id, user_id=user.id,
                is_pinned=False, is_muted=False, is_archived=False, folder_name="",
            )
            db.add(sender_preference)
        sender_preference.last_read_message_id = message.id
        result = message_json(message, user)
    await manager.broadcast(conversation_id, {"event": "message", "data": result})
    await asyncio.to_thread(
        _send_fcm_to_chat_members, conversation_id, user.id, result["id"],
        user.display_name or user.username, data.content, data.message_type,
        _mention_user_ids_from_payload(result.get("payload", {})))
    return result


@app.post("/messages/{message_id}/forward")
async def forward_message(message_id: int, data: ForwardMessageInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        source = db.get(Message, message_id)
        if source is None or source.deleted:
            raise HTTPException(404, "Message not found")
        require_member(db, source.conversation_id, user.id)
        if source.message_type != "text":
            raise HTTPException(400, "Пока можно пересылать только текстовые сообщения")
        target = db.get(Conversation, data.target_chat_id)
        if target is None:
            raise HTTPException(404, "Target chat not found")
        require_member(db, target.id, user.id)
        if target.is_channel:
            membership = db.scalar(select(ConversationMember).where(
                ConversationMember.conversation_id == target.id,
                ConversationMember.user_id == user.id,
            ))
            if membership is None or membership.role != "admin":
                raise HTTPException(403, "Публиковать в канале могут только администраторы")
        source_sender = db.get(User, source.sender_id)
        payload = {
            "forwarded_from": {
                "username": source_sender.username if source_sender else "unknown",
                "display_name": (source_sender.display_name or source_sender.username) if source_sender else "Пользователь",
                "message_id": source.id,
            }
        }
        forwarded = Message(
            conversation_id=target.id,
            sender_id=user.id,
            message_type="text",
            content=source.content,
            payload_json=json.dumps(payload, ensure_ascii=False),
        )
        db.add(forwarded)
        db.flush()
        result = message_json(forwarded, user)
    await manager.broadcast(data.target_chat_id, {"event": "message", "data": result})
    return result


@app.patch("/messages/{message_id}")
async def edit_message(message_id: int, data: MessageInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        message = db.get(Message, message_id)
        if not message or message.sender_id != user.id or message.deleted:
            raise HTTPException(404, "Message not found")
        require_member(db, message.conversation_id, user.id)
        if message.message_type != "text" or data.message_type != "text":
            raise HTTPException(400, "Only text messages can be edited")
        message.content = data.content.strip()
        message.edited_at = datetime.now(timezone.utc)
        result = message_json(message, user)
        conversation_id = message.conversation_id
    await manager.broadcast(conversation_id, {"event": "message_edited", "data": result})
    return result


@app.delete("/messages/{message_id}")
async def delete_message(message_id: int, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        message = db.get(Message, message_id)
        if not message or message.sender_id != user.id:
            raise HTTPException(404, "Message not found")
        require_member(db, message.conversation_id, user.id)
        message.deleted = True
        message.content = ""
        result = message_json(message, user)
        conversation_id = message.conversation_id
    await manager.broadcast(conversation_id, {"event": "message_deleted", "data": result})
    return result


@app.post("/messages/{message_id}/reactions")
async def react_to_message(message_id: int, data: ReactionInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        message = db.get(Message, message_id)
        if not message or message.deleted:
            raise HTTPException(404, "Message not found")
        require_member(db, message.conversation_id, user.id)
        reactions = json.loads(message.reactions_json or "{}")
        reactions[str(user.id)] = data.emoji
        message.reactions_json = json.dumps(reactions, ensure_ascii=False)
        result = message_json(message, user)
        conversation_id = message.conversation_id
    await manager.broadcast(conversation_id, {"event": "reaction", "data": result})
    return result


@app.post("/chats/{conversation_id}/gifts")
async def send_gift(conversation_id: int, data: GiftSendInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        require_member(db, conversation_id, user.id)
        gift = db.get(GiftCatalog, data.gift_id)
        if not gift:
            raise HTTPException(404, "Gift not found")
        members = db.scalars(select(User).join(ConversationMember, ConversationMember.user_id == User.id).where(ConversationMember.conversation_id == conversation_id)).all()
        if data.receiver_username:
            receiver = next((m for m in members if m.username == data.receiver_username.lower()), None)
        else:
            receiver = next((m for m in members if m.id != user.id), None)
        if not receiver:
            raise HTTPException(400, "Recipient must be another member of this chat")
        wallet = db.get(Wallet, user.id)
        if not wallet or wallet.test_stars < gift.price:
            raise HTTPException(402, "Not enough test Plyr Stars")
        wallet.test_stars -= gift.price
        transfer = GiftTransfer(sender_id=user.id, receiver_id=receiver.id, gift_id=gift.gift_id, conversation_id=conversation_id, stars_cost=gift.price)
        db.add(transfer)
        serial = _next_collectible_serial(db)
        collectible = Collectible(id=secrets.token_hex(16), owner_id=receiver.id, gift_id=gift.gift_id,
            serial_number=serial, background_index=data.background_index, pattern_index=data.pattern_index,
            metadata_json=json.dumps({"collection": "Plyrgram Originals", "gift_name": gift.name, "rarity": gift.rarity,
                                      "serial_number": serial, "created_by": user.username, "chain": None, "token_id": None}))
        db.add(collectible)
        payload = {"gift_id": gift.gift_id, "name": gift.name, "emoji": gift.emoji, "rarity": gift.rarity,
                   "serial_number": serial, "collectible_id": collectible.id, "receiver": receiver.username,
                   "background_index": data.background_index, "pattern_index": data.pattern_index,
                   "stars_cost": gift.price, "asset_type": "off_chain_collectible"}
        message = Message(conversation_id=conversation_id, sender_id=user.id, message_type="gift",
                          content=f"Подарок: {gift.name}", payload_json=json.dumps(payload, ensure_ascii=False))
        db.add(message)
        db.flush()
        result = {"transfer_id": transfer.id, "wallet_test_stars": wallet.test_stars,
                  "collectible": {"id": collectible.id, "serial_number": serial, "owner": receiver.username},
                  "message": message_json(message, user)}
    await manager.broadcast(conversation_id, {"event": "message", "data": result["message"]})
    return result


@app.get("/gifts")
def gifts():
    with SessionLocal() as db:
        rows = db.scalars(select(GiftCatalog).order_by(GiftCatalog.price)).all()
        return {"gifts": [{"id": g.gift_id, "name": g.name, "emoji": g.emoji, "price": g.price,
                           "rarity": g.rarity, "description": g.description, "collectible": g.collectible} for g in rows]}


def _next_collectible_serial(db) -> int:
    """Return a unique next serial while serializing collectible issuance.

    Locking one stable catalogue row avoids two concurrent transactions reading
    the same MAX(serial_number) value on PostgreSQL. SQLite ignores FOR UPDATE,
    but remains suitable for deterministic unit tests.
    """
    db.scalar(select(GiftCatalog.gift_id).order_by(GiftCatalog.gift_id).limit(1).with_for_update())
    return int(db.scalar(select(func.max(Collectible.serial_number))) or 1000) + 1


def _clear_featured_collectible(db, collectible_id: str) -> None:
    """Remove a profile showcase pointer before its collectible leaves the owner."""
    featured = db.scalar(select(FeaturedCollectible).where(
        FeaturedCollectible.collectible_id == collectible_id
    ).with_for_update())
    if featured is not None:
        db.delete(featured)


@app.post("/gifts/purchase")
def purchase_gift(data: GiftPurchaseInput, user: User = Depends(current_user)):
    """Buy a collectible for the authenticated user's own server inventory."""
    with SessionLocal.begin() as db:
        gift = db.get(GiftCatalog, data.gift_id)
        if gift is None or not gift.collectible:
            raise HTTPException(404, "Коллекционный подарок не найден")
        wallet = db.scalar(select(Wallet).where(Wallet.user_id == user.id).with_for_update())
        if wallet is None:
            wallet = Wallet(user_id=user.id, test_stars=INITIAL_TEST_STARS)
            db.add(wallet)
            db.flush()
        if wallet.test_stars < gift.price:
            raise HTTPException(402, "Недостаточно тестовых Plyr Stars")
        wallet.test_stars -= gift.price
        serial = _next_collectible_serial(db)
        collectible = Collectible(
            id=secrets.token_hex(16), owner_id=user.id, gift_id=gift.gift_id,
            serial_number=serial, background_index=data.background_index,
            pattern_index=data.pattern_index,
            metadata_json=json.dumps({
                "collection": "Plyrgram Originals", "gift_name": gift.name,
                "rarity": gift.rarity, "serial_number": serial,
                "created_by": user.username, "chain": None, "token_id": None,
                "source": "store_purchase",
            }, ensure_ascii=False),
        )
        db.add(collectible)
        db.flush()
        result = {
            "purchased": True, "balance": wallet.test_stars,
            "collectible": {
                "id": collectible.id, "gift_id": gift.gift_id, "name": gift.name,
                "emoji": gift.emoji, "rarity": gift.rarity,
                "serial_number": serial, "background_index": collectible.background_index,
                "pattern_index": collectible.pattern_index,
                "created_at": collectible.created_at.isoformat(),
                "on_chain": False,
            },
        }
    return result


@app.post("/collectibles/craft")
def craft_collectibles(data: GiftCraftInput, user: User = Depends(current_user)):
    """Guaranteed, server-authoritative upgrade using one to four owned gifts.

    Selection can contain 1..4 collectibles. The lowest input rarity determines
    the next tier; a random gift model of that tier is awarded. Inputs are marked
    consumed atomically and never deleted, preserving marketplace/history links.
    No money or Stars are charged and no failure/loss roll is performed.
    """
    rarity_order = ["common", "rare", "epic", "legendary"]
    with SessionLocal.begin() as db:
        rows = db.scalars(select(Collectible).where(
            Collectible.id.in_(data.collectible_ids),
        ).order_by(Collectible.id).with_for_update()).all()
        if len(rows) != len(data.collectible_ids):
            raise HTTPException(404, "Один или несколько подарков не найдены")
        by_id = {row.id: row for row in rows}
        inputs = [by_id[item_id] for item_id in data.collectible_ids]
        if any(item.owner_id != user.id for item in inputs):
            raise HTTPException(404, "Можно улучшать только свои подарки")
        if any(item.status != "active" for item in inputs):
            raise HTTPException(409, "Один из подарков уже использован или недоступен")
        listed_ids = set(db.scalars(select(MarketplaceListing.collectible_id).where(
            MarketplaceListing.collectible_id.in_(data.collectible_ids),
            MarketplaceListing.status == "active",
        )).all())
        if listed_ids:
            raise HTTPException(409, "Сними выбранные подарки с продажи перед улучшением")
        input_gifts = [db.get(GiftCatalog, item.gift_id) for item in inputs]
        if any(gift is None for gift in input_gifts):
            raise HTTPException(409, "Каталог подарков изменился")
        input_rarities = [gift.rarity for gift in input_gifts if gift is not None]
        if any(rarity not in rarity_order for rarity in input_rarities):
            raise HTTPException(409, "У одного из подарков неизвестная редкость")
        from_rarity = min(input_rarities, key=rarity_order.index)
        target_index = rarity_order.index(from_rarity) + 1
        if target_index >= len(rarity_order):
            raise HTTPException(409, "Легендарные подарки уже максимальной редкости")
        to_rarity = rarity_order[target_index]
        candidates = db.scalars(select(GiftCatalog).where(
            GiftCatalog.rarity == to_rarity, GiftCatalog.collectible.is_(True),
        ).order_by(GiftCatalog.gift_id)).all()
        if not candidates:
            raise HTTPException(409, "Для следующей редкости пока нет подарков")
        result_gift = secrets.choice(candidates)
        result_id = secrets.token_hex(16)
        result_serial = _next_collectible_serial(db)
        background_index = secrets.randbelow(20)
        pattern_index = secrets.randbelow(30)
        input_ids = [item.id for item in inputs]
        input_serials = [item.serial_number for item in inputs]
        created_at = datetime.now(timezone.utc)
        for item in inputs:
            item.status = "consumed"
            meta = json.loads(item.metadata_json or "{}")
            meta["consumed_into"] = result_id
            meta["consumed_at"] = created_at.isoformat()
            item.metadata_json = json.dumps(meta, ensure_ascii=False)
        craft_level = max([
            int(json.loads(item.metadata_json or "{}").get("craft_level", 0))
            for item in inputs
        ] or [0]) + 1
        result_meta = {
            "collection": "Plyrgram Originals", "gift_name": result_gift.name,
            "rarity": result_gift.rarity, "serial_number": result_serial,
            "chain": None, "token_id": None, "source": "craft",
            "craft_level": craft_level, "craft_input_count": len(inputs),
            "craft_input_serials": input_serials,
            "crafted_at": created_at.isoformat(),
        }
        result_item = Collectible(
            id=result_id, owner_id=user.id, gift_id=result_gift.gift_id,
            serial_number=result_serial, background_index=background_index,
            pattern_index=pattern_index,
            metadata_json=json.dumps(result_meta, ensure_ascii=False),
        )
        db.add(result_item)
        featured = db.get(FeaturedCollectible, user.id)
        if featured is not None and featured.collectible_id in input_ids:
            featured.collectible_id = result_id
            featured.updated_at = created_at
        db.add(GiftCraftEvent(
            id=secrets.token_hex(16), owner_id=user.id,
            result_collectible_id=result_id,
            input_collectible_ids_json=json.dumps(input_ids),
            input_serial_numbers_json=json.dumps(input_serials),
            input_count=len(inputs), from_rarity=from_rarity,
            to_rarity=to_rarity, created_at=created_at,
        ))
        db.flush()
        result = {
            "crafted": True, "success": True, "guaranteed": True,
            "inputs_consumed": len(inputs), "input_serial_numbers": input_serials,
            "from_rarity": from_rarity, "to_rarity": to_rarity,
            "result": {
                "id": result_item.id, "gift_id": result_gift.gift_id,
                "name": result_gift.name, "emoji": result_gift.emoji,
                "rarity": result_gift.rarity, "serial_number": result_serial,
                "background_index": background_index, "pattern_index": pattern_index,
                "created_at": result_item.created_at.isoformat(),
                "metadata": result_meta, "ownership": "server_record", "on_chain": False,
            },
        }
    return result


@app.get("/collectibles/craft-history")
def collectible_craft_history(limit: int = 50, user: User = Depends(current_user)):
    """Return the authenticated owner's recent craft events and their resulting items."""
    limit = max(1, min(limit, 100))
    with SessionLocal() as db:
        events = db.scalars(select(GiftCraftEvent).where(
            GiftCraftEvent.owner_id == user.id
        ).order_by(GiftCraftEvent.created_at.desc(), GiftCraftEvent.id.desc()).limit(limit)).all()
        history = []
        for event in events:
            result_item = db.get(Collectible, event.result_collectible_id)
            result_gift = db.get(GiftCatalog, result_item.gift_id) if result_item else None
            history.append({
                "id": event.id,
                "created_at": event.created_at.isoformat(),
                "input_count": event.input_count,
                "input_collectible_ids": json.loads(event.input_collectible_ids_json),
                "input_serial_numbers": json.loads(event.input_serial_numbers_json),
                "from_rarity": event.from_rarity,
                "to_rarity": event.to_rarity,
                "result": ({
                    "id": result_item.id,
                    "gift_id": result_gift.gift_id,
                    "name": result_gift.name,
                    "emoji": result_gift.emoji,
                    "rarity": result_gift.rarity,
                    "serial_number": result_item.serial_number,
                    "active": result_item.status == "active",
                } if result_item is not None and result_gift is not None else None),
            })
        return {"history": history, "limit": limit}


@app.get("/wallet")
def wallet(user: User = Depends(current_user)):
    with SessionLocal() as db:
        row = db.get(Wallet, user.id)
        return {"test_stars": row.test_stars if row else 0, "currency": "TEST_ONLY", "cash_value": None,
                "note": "Немонетарные тестовые баллы Plyrgram. Не продаются и не выводятся."}


@app.get("/gifts/transfers")
def gift_transfers(user: User = Depends(current_user)):
    with SessionLocal() as db:
        rows = db.scalars(select(GiftTransfer).where(
            or_(GiftTransfer.sender_id == user.id, GiftTransfer.receiver_id == user.id)
        ).order_by(GiftTransfer.created_at.desc()).limit(100)).all()
        result = []
        for row in rows:
            gift = db.get(GiftCatalog, row.gift_id)
            sender = db.get(User, row.sender_id)
            receiver = db.get(User, row.receiver_id)
            result.append({"id": row.id, "gift_id": row.gift_id, "gift_name": gift.name,
                           "sender": sender.username, "receiver": receiver.username,
                           "stars_cost": row.stars_cost, "created_at": row.created_at.isoformat()})
        return {"transfers": result}


@app.get("/me/collection")
def collection(user: User = Depends(current_user)):
    with SessionLocal() as db:
        rows = db.scalars(select(Collectible).where(
            Collectible.owner_id == user.id, Collectible.status == "active"
        ).order_by(Collectible.created_at.desc())).all()
        result = []
        for item in rows:
            gift = db.get(GiftCatalog, item.gift_id)
            result.append({"id": item.id, "gift_id": gift.gift_id, "name": gift.name, "emoji": gift.emoji,
                           "rarity": gift.rarity, "serial_number": item.serial_number,
                           "background_index": item.background_index, "pattern_index": item.pattern_index,
                           "metadata": json.loads(item.metadata_json), "created_at": item.created_at.isoformat(),
                           "ownership": "server_record", "on_chain": False})
        return {"collectibles": result}


@app.get("/marketplace/listings")
def marketplace_listings(user: User = Depends(current_user)):
    with SessionLocal() as db:
        rows = db.scalars(select(MarketplaceListing).where(
            MarketplaceListing.status == "active"
        ).order_by(MarketplaceListing.created_at.desc()).limit(100)).all()
        listings = []
        for listing in rows:
            item = db.get(Collectible, listing.collectible_id)
            gift = db.get(GiftCatalog, item.gift_id) if item else None
            seller = db.get(User, listing.seller_user_id)
            if item is None or gift is None or seller is None or item.owner_id != seller.id or item.status != "active":
                continue
            listings.append({
                "id": listing.id, "collectible_id": item.id, "gift_id": gift.gift_id,
                "name": gift.name, "emoji": gift.emoji, "rarity": gift.rarity,
                "serial_number": item.serial_number, "background_index": item.background_index,
                "pattern_index": item.pattern_index, "price": listing.price,
                "seller_username": seller.username, "is_mine": seller.id == user.id,
                "created_at": listing.created_at.isoformat(),
                "commission_percent": 0,
            })
        return {"listings": listings, "minimum_price": MARKETPLACE_MIN_PRICE, "commission_percent": 0,
                "currency": "Plyr Stars", "wallet_is_test_only": True}


@app.post("/collectibles/{collectible_id}/list")
def list_collectible(collectible_id: str, data: MarketplaceListInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        item = db.scalar(select(Collectible).where(
            Collectible.id == collectible_id
        ).with_for_update())
        if item is None or item.owner_id != user.id or item.status != "active":
            raise HTTPException(404, "Collectible not found")
        listing = db.scalar(select(MarketplaceListing).where(
            MarketplaceListing.collectible_id == collectible_id
        ).with_for_update())
        if listing and listing.status == "active":
            raise HTTPException(409, "Предмет уже выставлен на продажу")
        _clear_featured_collectible(db, item.id)
        if listing is None:
            listing = MarketplaceListing(
                id=secrets.token_hex(16), collectible_id=item.id,
                seller_user_id=user.id, price=data.price, status="active",
            )
            db.add(listing)
        else:
            # Reuse the unique listing row after cancellation or a previous sale.
            listing.seller_user_id = user.id
            listing.price = data.price
            listing.status = "active"
            listing.buyer_user_id = None
            listing.created_at = datetime.now(timezone.utc)
            listing.sold_at = None
        return {"listing_id": listing.id, "price": listing.price,
                "minimum_price": MARKETPLACE_MIN_PRICE, "commission_percent": 0}


@app.delete("/marketplace/listings/{listing_id}")
def cancel_marketplace_listing(listing_id: str, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        listing = db.get(MarketplaceListing, listing_id)
        if listing is None or listing.seller_user_id != user.id or listing.status != "active":
            raise HTTPException(404, "Активное объявление не найдено")
        listing.status = "cancelled"
        return {"cancelled": True, "listing_id": listing_id}


@app.post("/marketplace/listings/{listing_id}/buy")
def buy_marketplace_listing(listing_id: str, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        # Lock order is collectible -> listing, matching list/transfer/craft flows.
        listing_snapshot = db.get(MarketplaceListing, listing_id)
        if listing_snapshot is None:
            raise HTTPException(404, "Объявление недоступно")
        item = db.scalar(select(Collectible).where(
            Collectible.id == listing_snapshot.collectible_id
        ).with_for_update())
        listing = db.scalar(select(MarketplaceListing).where(
            MarketplaceListing.id == listing_id
        ).with_for_update())
        if listing is None or listing.status != "active":
            raise HTTPException(404, "Объявление недоступно")
        if listing.seller_user_id == user.id:
            raise HTTPException(400, "Нельзя купить собственный предмет")
        if item is None or item.id != listing.collectible_id or item.owner_id != listing.seller_user_id or item.status != "active":
            raise HTTPException(409, "Владелец предмета изменился")
        wallet_rows = db.scalars(select(Wallet).where(
            Wallet.user_id.in_([user.id, listing.seller_user_id])
        ).order_by(Wallet.user_id).with_for_update()).all()
        wallets_by_user = {wallet.user_id: wallet for wallet in wallet_rows}
        buyer_wallet = wallets_by_user.get(user.id)
        seller_wallet = wallets_by_user.get(listing.seller_user_id)
        if buyer_wallet is None:
            buyer_wallet = Wallet(user_id=user.id, test_stars=0)
            db.add(buyer_wallet)
            db.flush()
        if seller_wallet is None:
            seller_wallet = Wallet(user_id=listing.seller_user_id, test_stars=0)
            db.add(seller_wallet)
            db.flush()
        if buyer_wallet.test_stars < listing.price:
            raise HTTPException(402, "Недостаточно Plyr Stars")
        seller_id = listing.seller_user_id
        previous_owner = db.get(User, seller_id)
        buyer_wallet.test_stars -= listing.price
        seller_wallet.test_stars += listing.price  # 0% marketplace commission
        listing.status = "sold"
        listing.buyer_user_id = user.id
        listing.sold_at = datetime.now(timezone.utc)
        _clear_featured_collectible(db, item.id)
        db.add(CollectibleOwnershipTransfer(
            collectible_id=item.id, from_user_id=seller_id, to_user_id=user.id,
        ))
        item.owner_id = user.id
        meta = json.loads(item.metadata_json or "{}")
        meta["last_marketplace_sale"] = {
            "price": listing.price, "currency": "Plyr Stars", "commission_percent": 0,
            "seller": previous_owner.username if previous_owner else str(seller_id),
            "buyer": user.username, "sold_at": listing.sold_at.isoformat(),
        }
        item.metadata_json = json.dumps(meta, ensure_ascii=False)
        return {"purchased": True, "collectible_id": item.id, "price": listing.price,
                "commission": 0, "seller_received": listing.price,
                "buyer_balance": buyer_wallet.test_stars,
                "seller_username": previous_owner.username if previous_owner else None}


@app.post("/collectibles/{collectible_id}/upgrade")
def upgrade_collectible(collectible_id: str, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        item = db.scalar(select(Collectible).where(
            Collectible.id == collectible_id
        ).with_for_update())
        if item is None or item.owner_id != user.id or item.status != "active":
            raise HTTPException(404, "Collectible not found")
        active_listing = db.scalar(select(MarketplaceListing.id).where(
            MarketplaceListing.collectible_id == item.id,
            MarketplaceListing.status == "active",
        ))
        if active_listing:
            raise HTTPException(409, "Сними предмет с продажи перед улучшением")
        wallet = db.scalar(select(Wallet).where(Wallet.user_id == user.id).with_for_update())
        if wallet is None or wallet.test_stars < COLLECTIBLE_UPGRADE_COST:
            raise HTTPException(402, f"Для улучшения нужно {COLLECTIBLE_UPGRADE_COST} Plyr Stars")
        previous_background = item.background_index
        previous_pattern = item.pattern_index
        wallet.test_stars -= COLLECTIBLE_UPGRADE_COST
        roll = secrets.randbelow(100)
        # Each successful upgrade increments the collectible's level; the attribute roll is random.
        item.background_index = secrets.randbelow(20)
        if roll < 10:
            item.pattern_index = secrets.randbelow(5)
            quality = "Редкий узор"
        elif roll < 35:
            item.pattern_index = 5 + secrets.randbelow(10)
            quality = "Необычный узор"
        else:
            item.pattern_index = 15 + secrets.randbelow(15)
            quality = "Новый узор"
        meta = json.loads(item.metadata_json or "{}")
        level = int(meta.get("upgrade_level", 0)) + 1
        meta["upgrade_level"] = level
        meta["upgrade_history"] = list(meta.get("upgrade_history", []))[-19:] + [{
            "level": level, "quality": quality, "stars_cost": COLLECTIBLE_UPGRADE_COST,
            "from": {"background_index": previous_background, "pattern_index": previous_pattern},
            "to": {"background_index": item.background_index, "pattern_index": item.pattern_index},
            "created_at": datetime.now(timezone.utc).isoformat(),
        }]
        item.metadata_json = json.dumps(meta, ensure_ascii=False)
        return {"upgraded": True, "level": level, "quality": quality,
                "background_index": item.background_index, "pattern_index": item.pattern_index,
                "stars_spent": COLLECTIBLE_UPGRADE_COST, "balance": wallet.test_stars}


@app.patch("/collectibles/{collectible_id}/style")
def style_collectible(collectible_id: str, data: CollectibleStyleInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        item = db.scalar(select(Collectible).where(
            Collectible.id == collectible_id
        ).with_for_update())
        if not item or item.owner_id != user.id or item.status != "active":
            raise HTTPException(404, "Collectible not found")
        item.background_index = data.background_index
        item.pattern_index = data.pattern_index
        meta = json.loads(item.metadata_json or "{}")
        meta["background_index"] = data.background_index
        meta["pattern_index"] = data.pattern_index
        item.metadata_json = json.dumps(meta, ensure_ascii=False)
        return {"id": item.id, "background_index": item.background_index, "pattern_index": item.pattern_index}


@app.post("/collectibles/{collectible_id}/transfer")
def transfer_collectible(collectible_id: str, data: CollectibleTransferInput, user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        item = db.scalar(select(Collectible).where(
            Collectible.id == collectible_id
        ).with_for_update())
        if not item or item.owner_id != user.id or item.status != "active":
            raise HTTPException(404, "Collectible not found")
        active_listing = db.scalar(select(MarketplaceListing.id).where(
            MarketplaceListing.collectible_id == item.id,
            MarketplaceListing.status == "active",
        ))
        if active_listing:
            raise HTTPException(409, "Сними предмет с продажи перед передачей")
        receiver = db.scalar(select(User).where(User.username == data.receiver_username.lower()))
        if not receiver or receiver.id == user.id:
            raise HTTPException(404, "Recipient not found")
        previous_owner_id = item.owner_id
        _clear_featured_collectible(db, item.id)
        db.add(CollectibleOwnershipTransfer(collectible_id=item.id, from_user_id=previous_owner_id,
                                            to_user_id=receiver.id))
        item.owner_id = receiver.id
        meta = json.loads(item.metadata_json or "{}")
        meta["last_transfer_from"] = user.username
        meta["last_transfer_to"] = receiver.username
        meta["last_transfer_at"] = datetime.now(timezone.utc).isoformat()
        item.metadata_json = json.dumps(meta, ensure_ascii=False)
        return {"transferred": True, "collectible_id": item.id, "new_owner": receiver.username,
                "note": "Внутренняя передача Plyrgram; не блокчейн-транзакция."}


@app.post("/collectibles/{collectible_id}/wear")
def wear_collectible(collectible_id: str, user: User = Depends(current_user)):
    """Set one owned collectible as the user's featured profile gift."""
    with SessionLocal.begin() as db:
        item = db.scalar(select(Collectible).where(
            Collectible.id == collectible_id
        ).with_for_update())
        if item is None or item.owner_id != user.id or item.status != "active":
            raise HTTPException(404, "Collectible not found")
        listing = db.scalar(select(MarketplaceListing.id).where(
            MarketplaceListing.collectible_id == collectible_id,
            MarketplaceListing.status == "active",
        ))
        if listing:
            raise HTTPException(409, "Сними подарок с продажи перед размещением в профиле")
        featured = db.get(FeaturedCollectible, user.id)
        if featured is None:
            featured = FeaturedCollectible(user_id=user.id, collectible_id=item.id)
            db.add(featured)
        else:
            featured.collectible_id = item.id
            featured.updated_at = datetime.now(timezone.utc)
        gift = db.get(GiftCatalog, item.gift_id)
        return {"worn": True, "collectible_id": item.id, "serial_number": item.serial_number,
                "gift_name": gift.name if gift else "Подарок"}


@app.get("/me/featured-gift")
def get_featured_gift(user: User = Depends(current_user)):
    with SessionLocal() as db:
        featured = db.get(FeaturedCollectible, user.id)
        if featured is None:
            return {"featured": None}
        item = db.get(Collectible, featured.collectible_id)
        if item is None or item.owner_id != user.id or item.status != "active":
            return {"featured": None}
        gift = db.get(GiftCatalog, item.gift_id)
        return {"featured": {
            "id": item.id, "gift_id": item.gift_id, "name": gift.name if gift else "Подарок",
            "emoji": gift.emoji if gift else "🎁", "rarity": gift.rarity if gift else "common",
            "serial_number": item.serial_number, "background_index": item.background_index,
            "pattern_index": item.pattern_index, "updated_at": featured.updated_at.isoformat(),
        }}


@app.delete("/me/featured-gift")
def remove_featured_gift(user: User = Depends(current_user)):
    with SessionLocal.begin() as db:
        featured = db.get(FeaturedCollectible, user.id)
        if featured is not None:
            db.delete(featured)
        return {"removed": featured is not None}


@app.get("/collectibles/{collectible_id}/history")
def collectible_history(collectible_id: str, user: User = Depends(current_user)):
    with SessionLocal() as db:
        item = db.get(Collectible, collectible_id)
        if not item or item.owner_id != user.id or item.status != "active":
            raise HTTPException(404, "Collectible not found")
        rows = db.scalars(select(CollectibleOwnershipTransfer).where(
            CollectibleOwnershipTransfer.collectible_id == collectible_id
        ).order_by(CollectibleOwnershipTransfer.transferred_at)).all()
        result = []
        for row in rows:
            source = db.get(User, row.from_user_id)
            target = db.get(User, row.to_user_id)
            result.append({"from": source.username, "to": target.username,
                           "transferred_at": row.transferred_at.isoformat()})
        return {"collectible_id": collectible_id, "ownership_history": result}


@app.get("/stories")
def list_stories(user: User = Depends(current_user)):
    now = datetime.now(timezone.utc)
    with SessionLocal() as db:
        # Only active stories are returned; each user's newest story is grouped by owner.
        blocked_ids = select(BlockedUser.blocked_user_id).where(BlockedUser.owner_id == user.id).union(
            select(BlockedUser.owner_id).where(BlockedUser.blocked_user_id == user.id)
        )
        rows = db.scalars(select(Story).where(
            Story.expires_at > now,
            or_(Story.visibility == "everyone", Story.user_id == user.id),
            ~Story.user_id.in_(blocked_ids),
        ).order_by(Story.created_at.desc())).all()
        owner_ids = list(dict.fromkeys(row.user_id for row in rows))
        owners = {u.id: u for u in db.scalars(select(User).where(User.id.in_(owner_ids))).all()} if owner_ids else {}
        views = db.scalars(select(StoryView).where(StoryView.viewer_id == user.id)).all()
        viewed = {v.story_id for v in views}
        story_ids = [row.id for row in rows]
        reactions = db.scalars(select(StoryReaction).where(StoryReaction.story_id.in_(story_ids))).all() if story_ids else []
        reaction_counts: dict[str, dict[str, int]] = {}
        own_reactions: dict[str, str] = {}
        for reaction in reactions:
            counts = reaction_counts.setdefault(reaction.story_id, {})
            counts[reaction.emoji] = counts.get(reaction.emoji, 0) + 1
            if reaction.user_id == user.id:
                own_reactions[reaction.story_id] = reaction.emoji
        result = []
        for row in rows:
            owner = owners.get(row.user_id)
            if owner is None:
                continue
            result.append({
                "id": row.id, "user_id": row.user_id, "username": owner.username,
                "display_name": owner.display_name, "caption": row.caption,
                "background_index": row.background_index,
                "created_at": row.created_at.isoformat(), "expires_at": row.expires_at.isoformat(),
                "is_mine": row.user_id == user.id, "is_viewed": row.id in viewed,
                "has_media": row.media_storage_name is not None,
                "media_content_type": row.media_content_type,
                "media_original_name": row.media_original_name,
                "media_size_bytes": row.media_size_bytes,
                "visibility": row.visibility,
                "reaction_counts": reaction_counts.get(row.id, {}),
                "my_reaction": own_reactions.get(row.id),
            })
        return {"stories": result}


@app.get("/stories/archive")
def list_story_archive(user: User = Depends(current_user)):
    """Private archive of the authenticated user's expired stories."""
    now = datetime.now(timezone.utc)
    with SessionLocal() as db:
        rows = db.scalars(select(Story).where(
            Story.user_id == user.id, Story.expires_at <= now,
        ).order_by(Story.created_at.desc()).limit(500)).all()
        ids = [row.id for row in rows]
        views = db.scalars(select(StoryView).where(StoryView.story_id.in_(ids))).all() if ids else []
        counts: dict[str, int] = {}
        for view in views:
            counts[view.story_id] = counts.get(view.story_id, 0) + 1
        return {"stories": [{
            "id": row.id, "caption": row.caption, "background_index": row.background_index,
            "created_at": row.created_at.isoformat(), "expires_at": row.expires_at.isoformat(),
            "has_media": row.media_storage_name is not None,
            "media_content_type": row.media_content_type,
            "media_original_name": row.media_original_name,
            "media_size_bytes": row.media_size_bytes,
            "views_count": counts.get(row.id, 0), "visibility": row.visibility,
        } for row in rows]}


@app.post("/stories")
def create_story(data: StoryCreateInput, user: User = Depends(current_user)):
    now = datetime.now(timezone.utc)
    story_id = secrets.token_hex(16)
    with SessionLocal.begin() as db:
        row = Story(id=story_id, user_id=user.id, caption=data.caption.strip(),
                    background_index=data.background_index, visibility=data.visibility,
                    created_at=now, expires_at=now + timedelta(hours=24))
        db.add(row)
        db.flush()
        return {"id": row.id, "caption": row.caption, "background_index": row.background_index,
                "visibility": row.visibility, "created_at": row.created_at.isoformat(),
                "expires_at": row.expires_at.isoformat()}


@app.post("/stories/media")
async def create_story_media(
    upload: UploadFile = File(...),
    caption: str = Form(default=""),
    background_index: int = Form(default=0),
    visibility: str = Form(default="everyone"),
    user: User = Depends(current_user),
):
    if len(caption) > 500:
        raise HTTPException(422, "Подпись не должна превышать 500 символов")
    if not 0 <= background_index <= 7:
        raise HTTPException(422, "Недопустимый фон истории")
    if visibility not in ("everyone", "only_me"):
        raise HTTPException(422, "Недопустимая приватность истории")
    data = await upload.read(MAX_STORY_VIDEO_BYTES + 1)
    if not data:
        raise HTTPException(400, "Файл пустой")
    content_type = detect_story_media_type(data)
    if content_type not in ALLOWED_STORY_MEDIA_TYPES:
        raise HTTPException(415, "Истории поддерживают PNG, JPEG, WebP и MP4")
    limit = MAX_STORY_VIDEO_BYTES if content_type == "video/mp4" else MAX_STORY_IMAGE_BYTES
    if len(data) > limit:
        size_label = "50 МБ" if content_type == "video/mp4" else "15 МБ"
        raise HTTPException(413, f"Максимальный размер файла — {size_label}")
    suffix = ALLOWED_STORY_MEDIA_TYPES[content_type]
    storage_name = f"story_{secrets.token_hex(24)}{suffix}"
    story_id = secrets.token_hex(16)
    safe_name = Path(upload.filename or f"story{suffix}").name
    safe_name = re.sub(r"[\\/\x00-\x1f\x7f]", "_", safe_name)[:180] or f"story{suffix}"
    UPLOAD_DIR.mkdir(parents=True, exist_ok=True)
    target = (UPLOAD_DIR / storage_name).resolve()
    if target.parent != UPLOAD_DIR:
        raise HTTPException(400, "Invalid file path")
    target.write_bytes(data)
    now = datetime.now(timezone.utc)
    try:
        with SessionLocal.begin() as db:
            story = Story(
                id=story_id, user_id=user.id, caption=caption.strip(), background_index=background_index,
                media_storage_name=storage_name, media_content_type=content_type,
                media_original_name=safe_name, media_size_bytes=len(data),
                visibility=visibility, created_at=now, expires_at=now + timedelta(hours=24),
            )
            db.add(story)
        return {"id": story_id, "caption": caption.strip(), "has_media": True,
                "visibility": visibility, "media_content_type": content_type, "media_original_name": safe_name,
                "media_size_bytes": len(data), "expires_at": (now + timedelta(hours=24)).isoformat()}
    except Exception:
        target.unlink(missing_ok=True)
        raise


@app.get("/stories/{story_id}/media")
def get_story_media(story_id: str, user: User = Depends(current_user)):
    now = datetime.now(timezone.utc)
    with SessionLocal() as db:
        story = db.get(Story, story_id)
        if story is None:
            raise HTTPException(404, "Story not found")
        expires_at = story.expires_at
        if expires_at is not None and expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        if not story.media_storage_name:
            raise HTTPException(404, "Story media not found")
        if expires_at is not None and expires_at <= now and story.user_id != user.id:
            raise HTTPException(404, "Story media not found")
        if story.visibility == "only_me" and story.user_id != user.id:
            raise HTTPException(404, "Story media not found")
        blocked = db.scalar(select(BlockedUser.id).where(or_(
            and_(BlockedUser.owner_id == user.id, BlockedUser.blocked_user_id == story.user_id),
            and_(BlockedUser.owner_id == story.user_id, BlockedUser.blocked_user_id == user.id),
        )))
        if blocked:
            raise HTTPException(404, "Story media not found")
        target = (UPLOAD_DIR / story.media_storage_name).resolve()
        if target.parent != UPLOAD_DIR or not target.is_file():
            raise HTTPException(404, "Story media file is missing")
        return FileResponse(
            path=target, media_type=story.media_content_type or "application/octet-stream",
            filename=story.media_original_name or "story-media",
            content_disposition_type="inline",
            headers={"X-Content-Type-Options": "nosniff"},
        )


@app.post("/stories/{story_id}/view")
def view_story(story_id: str, user: User = Depends(current_user)):
    now = datetime.now(timezone.utc)
    with SessionLocal.begin() as db:
        story = db.get(Story, story_id)
        if story is None:
            raise HTTPException(404, "Story not found")
        expires_at = story.expires_at
        if expires_at is not None and expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        if expires_at is not None and expires_at <= now:
            raise HTTPException(404, "Story not found")
        if story.visibility == "only_me" and story.user_id != user.id:
            raise HTTPException(404, "Story not found")
        blocked = db.scalar(select(BlockedUser.id).where(or_(
            and_(BlockedUser.owner_id == user.id, BlockedUser.blocked_user_id == story.user_id),
            and_(BlockedUser.owner_id == story.user_id, BlockedUser.blocked_user_id == user.id),
        )))
        if blocked:
            raise HTTPException(404, "Story not found")
        if story.user_id == user.id:
            return {"viewed": False, "reason": "own_story"}
        existing = db.scalar(select(StoryView).where(
            StoryView.story_id == story_id, StoryView.viewer_id == user.id))
        if existing is None:
            db.add(StoryView(story_id=story_id, viewer_id=user.id, viewed_at=now))
        return {"viewed": True, "story_id": story_id}


@app.get("/stories/{story_id}/views")
def story_views(story_id: str, user: User = Depends(current_user)):
    with SessionLocal() as db:
        story = db.get(Story, story_id)
        if story is None or story.user_id != user.id:
            raise HTTPException(404, "Story not found")
        rows = db.scalars(select(StoryView).where(StoryView.story_id == story_id)
                          .order_by(StoryView.viewed_at.desc())).all()
        viewers = {u.id: u for u in db.scalars(select(User).where(
            User.id.in_({r.viewer_id for r in rows}))).all()} if rows else {}
        return {"views": [{"username": viewers[r.viewer_id].username,
                           "display_name": viewers[r.viewer_id].display_name,
                           "viewed_at": r.viewed_at.isoformat()}
                          for r in rows if r.viewer_id in viewers], "count": len(rows)}


@app.post("/stories/{story_id}/reaction")
def react_to_story(story_id: str, data: ReactionInput, user: User = Depends(current_user)):
    now = datetime.now(timezone.utc)
    with SessionLocal.begin() as db:
        story = db.get(Story, story_id)
        if story is None:
            raise HTTPException(404, "Story not found")
        expires_at = story.expires_at
        if expires_at is not None and expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        if expires_at is not None and expires_at <= now:
            raise HTTPException(404, "Story not found")
        if story.visibility == "only_me" and story.user_id != user.id:
            raise HTTPException(404, "Story not found")
        blocked = db.scalar(select(BlockedUser.id).where(or_(
            and_(BlockedUser.owner_id == user.id, BlockedUser.blocked_user_id == story.user_id),
            and_(BlockedUser.owner_id == story.user_id, BlockedUser.blocked_user_id == user.id),
        )))
        if blocked:
            raise HTTPException(404, "Story not found")
        if story.user_id == user.id:
            raise HTTPException(400, "Нельзя реагировать на собственную историю")
        existing = db.scalar(select(StoryReaction).where(
            StoryReaction.story_id == story_id, StoryReaction.user_id == user.id,
        ))
        if existing is not None and existing.emoji == data.emoji:
            db.delete(existing)
            my_reaction = None
        elif existing is not None:
            existing.emoji = data.emoji
            existing.created_at = now
            my_reaction = data.emoji
        else:
            db.add(StoryReaction(story_id=story_id, user_id=user.id, emoji=data.emoji, created_at=now))
            my_reaction = data.emoji
        db.flush()
        rows = db.scalars(select(StoryReaction).where(StoryReaction.story_id == story_id)).all()
        counts: dict[str, int] = {}
        for row in rows:
            counts[row.emoji] = counts.get(row.emoji, 0) + 1
        return {"story_id": story_id, "my_reaction": my_reaction, "reaction_counts": counts}


@app.post("/stories/{story_id}/reply")
async def reply_to_story(story_id: str, data: StoryReplyInput, user: User = Depends(current_user)):
    now = datetime.now(timezone.utc)
    with SessionLocal.begin() as db:
        story = db.get(Story, story_id)
        if story is None:
            raise HTTPException(404, "Story not found")
        expires_at = story.expires_at
        if expires_at is not None and expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        if expires_at is not None and expires_at <= now:
            raise HTTPException(404, "Story not found")
        if story.visibility == "only_me" or story.user_id == user.id:
            raise HTTPException(404, "Story not found")
        blocked = db.scalar(select(BlockedUser.id).where(or_(
            and_(BlockedUser.owner_id == user.id, BlockedUser.blocked_user_id == story.user_id),
            and_(BlockedUser.owner_id == story.user_id, BlockedUser.blocked_user_id == user.id),
        )))
        if blocked:
            raise HTTPException(404, "Story not found")
        owner = db.get(User, story.user_id)
        if owner is None:
            raise HTTPException(404, "Story not found")

        chat = None
        candidates = db.scalars(select(Conversation).where(Conversation.is_group.is_(False))).all()
        for candidate in candidates:
            members = set(db.scalars(select(ConversationMember.user_id).where(
                ConversationMember.conversation_id == candidate.id,
            )).all())
            if members == {user.id, owner.id}:
                chat = candidate
                break
        if chat is None:
            chat = Conversation(is_group=False)
            db.add(chat)
            db.flush()
            db.add_all([
                ConversationMember(conversation_id=chat.id, user_id=user.id),
                ConversationMember(conversation_id=chat.id, user_id=owner.id),
            ])
            db.flush()

        message = Message(
            conversation_id=chat.id,
            sender_id=user.id,
            content=f"Ответ на историю: {data.content}",
            message_type="text",
            payload_json=json.dumps({"story_id": story_id, "story_reply": True}),
            created_at=now,
        )
        db.add(message)
        db.flush()
        chat.updated_at = now
        result = message_json(message, user)
        conversation_id = chat.id
    await manager.broadcast(conversation_id, {"event": "message", "data": result})
    return {"conversation_id": conversation_id, "message": result}


@app.delete("/stories/{story_id}")
def delete_story(story_id: str, user: User = Depends(current_user)):
    storage_name = None
    with SessionLocal.begin() as db:
        story = db.get(Story, story_id)
        if story is None or story.user_id != user.id:
            raise HTTPException(404, "Story not found")
        storage_name = story.media_storage_name
        db.delete(story)
    if storage_name:
        target = (UPLOAD_DIR / storage_name).resolve()
        if target.parent == UPLOAD_DIR:
            target.unlink(missing_ok=True)
    return {"deleted": True, "story_id": story_id}


@app.websocket("/ws/chats/{conversation_id}")
async def chat_socket(websocket: WebSocket, conversation_id: int):
    # Authenticate with the first WebSocket frame so bearer tokens do not land in URL logs.
    await websocket.accept()
    try:
        auth_frame = await websocket.receive_json()
        token = auth_frame.get("token") if isinstance(auth_frame, dict) else None
        payload = decode_token(token or "")
        user_id = int(payload["sub"])
        session_id = str(payload["sid"])
    except (ValueError, TypeError, KeyError):
        await websocket.close(code=4401)
        return
    with SessionLocal() as db:
        session = db.get(AuthSession, session_id)
        expires = session.expires_at if session else None
        if expires is not None and expires.tzinfo is None:
            expires = expires.replace(tzinfo=timezone.utc)
        session_ok = bool(session and session.user_id == user_id and session.revoked_at is None
                          and expires is not None and expires > datetime.now(timezone.utc))
        member = db.scalar(select(ConversationMember.id).where(
            ConversationMember.conversation_id == conversation_id,
            ConversationMember.user_id == user_id)) if session_ok else None
    if not member:
        await websocket.close(code=4404)
        return
    await manager.connect(conversation_id, websocket, user_id, session_id)
    try:
        await websocket.send_json({"event": "connected", "conversation_id": conversation_id})
        while True:
            # Chat sockets are server-to-client event streams. Client-originated
            # control frames are not supported; messages use authenticated REST APIs.
            await websocket.receive_text()
            await websocket.send_json({"event": "error", "code": "unsupported_event"})
    except WebSocketDisconnect:
        manager.disconnect(conversation_id, websocket)
    except Exception:
        manager.disconnect(conversation_id, websocket)
        try:
            await websocket.close()
        except Exception:
            pass


@app.post("/reports")
def create_user_report(data: UserReportInput, user: User = Depends(current_user)):
    target_name = data.username.strip().lower().lstrip("@")
    with SessionLocal.begin() as db:
        target = db.scalar(select(User).where(User.username == target_name))
        if target is None or target.id == user.id:
            raise HTTPException(404, "Пользователь не найден")
        duplicate = db.scalar(select(UserReport.id).where(
            UserReport.reporter_id == user.id,
            UserReport.reported_user_id == target.id,
            UserReport.status == "pending",
        ).limit(1))
        if duplicate:
            raise HTTPException(409, "Жалоба на этого пользователя уже отправлена и ожидает проверки")
        report = UserReport(
            reporter_id=user.id, reported_user_id=target.id,
            reason=data.reason.strip(), details=data.details.strip(),
            status="pending",
        )
        db.add(report)
        db.flush()
        return {"id": report.id, "status": report.status, "created": True}


@app.get("/creator/reports")
def creator_list_reports(status: str = Query(default="pending", pattern=r"^(pending|reviewed|dismissed|all)$"),
                         user: User = Depends(current_user)):
    require_creator(user)
    with SessionLocal() as db:
        stmt = select(UserReport).order_by(UserReport.created_at.desc()).limit(200)
        if status != "all":
            stmt = stmt.where(UserReport.status == status)
        rows = db.scalars(stmt).all()
        result = []
        for report in rows:
            reporter = db.get(User, report.reporter_id)
            target = db.get(User, report.reported_user_id)
            result.append({
                "id": report.id, "reporter_username": reporter.username if reporter else "",
                "reported_username": target.username if target else "",
                "reason": report.reason, "details": report.details,
                "status": report.status, "created_at": report.created_at.isoformat(),
                "is_banned": bool(target.is_banned) if target else False,
                "is_verified": bool(target.is_verified) if target else False,
            })
        return {"reports": result}


@app.patch("/creator/reports/{report_id}")
def creator_review_report(report_id: int, data: CreatorReportActionInput,
                          user: User = Depends(current_user)):
    require_creator(user)
    with SessionLocal.begin() as db:
        report = db.get(UserReport, report_id)
        if report is None:
            raise HTTPException(404, "Жалоба не найдена")
        target = db.get(User, report.reported_user_id)
        if data.action == "ban":
            if target.id == user.id:
                raise HTTPException(400, "Нельзя заблокировать аккаунт создателя")
            target.is_banned = True
            target.ban_reason = report.details or report.reason
            report.status = "reviewed"
        elif data.action == "review":
            report.status = "reviewed"
        else:
            report.status = "dismissed"
        report.moderator_id = user.id
        report.reviewed_at = datetime.now(timezone.utc)
        return {"id": report.id, "status": report.status,
                "reported_username": target.username, "is_banned": target.is_banned}


@app.patch("/creator/users/{username}/verified")
def creator_set_verified(username: str, data: CreatorVerificationInput,
                         user: User = Depends(current_user)):
    require_creator(user)
    target_name = username.strip().lower().lstrip("@")
    with SessionLocal.begin() as db:
        target = db.scalar(select(User).where(User.username == target_name))
        if target is None:
            raise HTTPException(404, "Пользователь не найден")
        target.is_verified = data.verified
        return {"username": target.username, "is_verified": target.is_verified}


@app.patch("/creator/users/{username}/ban")
def creator_set_banned(username: str, data: CreatorBanInput,
                        user: User = Depends(current_user)):
    require_creator(user)
    target_name = username.strip().lower().lstrip("@")
    with SessionLocal.begin() as db:
        target = db.scalar(select(User).where(User.username == target_name))
        if target is None:
            raise HTTPException(404, "Пользователь не найден")
        if target.id == user.id:
            raise HTTPException(400, "Нельзя изменить блокировку собственного аккаунта")
        target.is_banned = data.banned
        target.ban_reason = data.reason.strip() if data.banned else ""
        return {"username": target.username, "is_banned": target.is_banned}


@app.get("/privacy/data-export")
def export_data(user: User = Depends(current_user)):
    with SessionLocal() as db:
        chats = db.scalars(select(ConversationMember.conversation_id).where(ConversationMember.user_id == user.id)).all()
        messages = db.scalars(select(Message).where(Message.conversation_id.in_(chats))).all() if chats else []
        senders = {u.id: u for u in db.scalars(select(User).where(User.id.in_({m.sender_id for m in messages}))).all()} if messages else {}
        collectibles = db.scalars(select(Collectible).where(Collectible.owner_id == user.id)).all()
        return {"account": user_json(user, include_phone_id=True), "chat_messages": [message_json(m, senders.get(m.sender_id)) for m in messages],
                "owned_collectibles": [{"id": c.id, "gift_id": c.gift_id, "serial_number": c.serial_number} for c in collectibles],
                "chat_ids": chats, "format": "json", "note": "This endpoint returns your own account data only."}
