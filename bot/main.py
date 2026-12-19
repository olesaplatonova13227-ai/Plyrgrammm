"""PlyrGram Telegram bot: issues app-only IDs via the authenticated backend."""
from __future__ import annotations

import asyncio
import os
import aiohttp
from aiogram import Bot, Dispatcher, F
from aiogram.filters import CommandStart
from aiogram.types import Message, KeyboardButton, ReplyKeyboardMarkup

TOKEN = os.environ["TELEGRAM_BOT_TOKEN"]
API_URL = os.getenv("PLYRGRAM_API_URL", "http://api:8000").rstrip("/")
BOT_API_SECRET = os.environ["PLYRGRAM_BOT_API_SECRET"]

keyboard = ReplyKeyboardMarkup(
    keyboard=[[KeyboardButton(text="Получить PlyrGram ID")]],
    resize_keyboard=True,
    input_field_placeholder="Нажми, чтобы получить ID",
)


async def provision_id(message: Message, session: aiohttp.ClientSession) -> None:
    if message.from_user is None or message.chat.type != "private":
        await message.answer("Получить личный PlyrGram ID можно в личном чате с ботом.")
        return
    payload = {
        "telegram_chat_id": message.chat.id,
        "telegram_username": message.from_user.username,
    }
    headers = {"X-Bot-Secret": BOT_API_SECRET}
    try:
        async with session.post(
            f"{API_URL}/bot/identities", json=payload, headers=headers,
            timeout=aiohttp.ClientTimeout(total=12),
        ) as response:
            data = await response.json(content_type=None)
            if response.status != 200:
                await message.answer("Не удалось получить ID. Попробуй позже.")
                return
    except (aiohttp.ClientError, asyncio.TimeoutError, ValueError):
        await message.answer("Сервер PlyrGram сейчас недоступен. Попробуй позже.")
        return

    await message.answer(
        f"Твой PlyrGram ID: {data['internal_id']}\n\n"
        "Это внутренний ID приложения, а не настоящий номер телефона. "
        "Он не принимает SMS или звонки.\n"
        "Для входа введи ID в PlyrGram и запроси код. Пятизначный код отправит этот бот. "
        "Никому не пересылай код."
    )


async def main() -> None:
    bot = Bot(TOKEN)
    dp = Dispatcher()
    timeout = aiohttp.ClientTimeout(total=15)

    @dp.message(CommandStart())
    async def start(message: Message) -> None:
        await message.answer(
            "Добро пожаловать в бот PlyrGram. Здесь можно получить внутренний ID "
            "для регистрации и входа в приложение.",
            reply_markup=keyboard,
        )

    @dp.message(F.text == "Получить PlyrGram ID")
    async def issue(message: Message) -> None:
        async with aiohttp.ClientSession(timeout=timeout) as session:
            await provision_id(message, session)

    try:
        await dp.start_polling(bot)
    finally:
        await bot.session.close()


if __name__ == "__main__":
    asyncio.run(main())
