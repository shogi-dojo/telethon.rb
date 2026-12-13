"""Writes test/fixtures/telethon_bots.rb: Telethon's bot markups, clicks, events, inline, and file IDs.

Each fixture records the exact TL bytes Telethon produces so test/bots_parity_test.rb asserts
byte-identical parity on both CRuby and Spinel.

Run with `rake oracle`, which pins Telethon to the commit data/api.tl was copied from.
"""
import asyncio
import os
import struct
import sys

COMMIT = sys.argv[1]
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "test", "fixtures", "telethon_bots.rb")

import telethon  # noqa: E402
from telethon import TelegramClient, Button, events, utils  # noqa: E402
from telethon.tl import types as t, functions as f, custom  # noqa: E402

BOT_PEER = t.InputPeerUser(user_id=99, access_hash=7)
GROUP_PEER = t.InputPeerChannel(channel_id=600, access_hash=88)

markups = {
    "inline_single": TelegramClient.build_reply_markup(Button.inline("Yes", b"yes")),
    "inline_default_data": TelegramClient.build_reply_markup(Button.inline("Click")),
    "inline_styled": TelegramClient.build_reply_markup(Button.inline("Go", b"go", style="primary", icon=42)),
    "inline_rows": TelegramClient.build_reply_markup([
        [Button.inline("A", b"a"), Button.url("Site", "https://example.com")],
        [Button.switch_inline("Search", "q", same_peer=True), Button.buy("Pay"), Button.game("Play")],
    ]),
    "inline_auth": TelegramClient.build_reply_markup(
        Button.auth("Login", "https://example.com/auth", bot=BOT_PEER, write_access=True, fwd_text="Fwd")),
    "inline_new_helpers": TelegramClient.build_reply_markup([
        [Button.copy("Copy", "secret"), Button.copy("SelfCopy"), Button.web_view("App", "https://example.com/app")],
        [Button.user_profile("ByID", 42), Button.user_profile("ByPeer", BOT_PEER, style="success", icon=7)],
        [Button.switch_inline("Pick", "q", peer_types=[t.InlineQueryPeerTypePM(), t.InlineQueryPeerTypeBroadcast()])],
    ]),
    "keyboard_rows": TelegramClient.build_reply_markup([
        [Button.text("Hi", resize=True, single_use=True, selective=True, persistent=True, placeholder="Type...")],
        [Button.request_phone("Phone"), Button.request_location("Loc"), Button.request_poll("Quiz", force_quiz=True)],
    ]),
    "keyboard_new_helpers": TelegramClient.build_reply_markup([
        [Button.request_peer("PickUser", t.RequestPeerTypeUser(bot=False, premium=True), 7, 2,
                             name_requested=True, username_requested=True, photo_requested=False,
                             resize=True, style="primary")],
        [Button.simple_web_view("MiniApp", "https://example.com/mini"), Button.simple_web_view("https://example.com/same")],
    ]),
    "clear": TelegramClient.build_reply_markup(Button.clear(selective=True)),
    "force_reply": TelegramClient.build_reply_markup(Button.force_reply(single_use=True, selective=False, placeholder="Reply")),
}

requests = {
    "click_callback": f.messages.GetBotCallbackAnswerRequest(peer=GROUP_PEER, msg_id=42, data=b"yes"),
    "click_game": f.messages.GetBotCallbackAnswerRequest(peer=GROUP_PEER, msg_id=42, game=True),
    "answer_callback": f.messages.SetBotCallbackAnswerRequest(
        query_id=12345, cache_time=5, alert=True, message="Saved!", url="https://t.me/bot?start=x"),
    "edit_inline": f.messages.EditInlineBotMessageRequest(
        id=t.InputBotInlineMessageID(dc_id=2, id=struct.unpack("<q", struct.pack("<ii", 77, -600))[0], access_hash=9),
        message="updated", entities=[], no_webpage=False,
        reply_markup=TelegramClient.build_reply_markup(Button.inline("Ok", b"ok"))),
}

# CallbackQuery event traces from Telethon's CallbackQuery.build.
cb_update = t.UpdateBotCallbackQuery(
    query_id=9001, user_id=11, peer=t.PeerChannel(600), msg_id=42, chat_instance=555, data=b"act:1")
inline_msg_id = t.InputBotInlineMessageID(
    dc_id=2, id=struct.unpack("<q", struct.pack("<ii", 77, -600))[0], access_hash=9)
cb_inline_update = t.UpdateInlineBotCallbackQuery(
    query_id=9002, user_id=12, msg_id=inline_msg_id, chat_instance=666, data=b"inl:2")

ev1 = events.CallbackQuery.build(cb_update)
ev2 = events.CallbackQuery.build(cb_inline_update)
iq_update = t.UpdateBotInlineQuery(query_id=7007, user_id=11, query="hello", offset="p2")
ev3 = events.InlineQuery.build(iq_update)
event_traces = {
    "callback_normal": [bytes(cb_update).hex(), "%d|%d|%d|%d|%s|%s" % (
        ev1.id, ev1.sender_id, ev1.chat_id, ev1.message_id, ev1.data.decode(), ev1.via_inline)],
    "callback_inline": [bytes(cb_inline_update).hex(), "%d|%d|%d|%d|%s|%s" % (
        ev2.id, ev2.sender_id, ev2.chat_id, ev2.message_id, ev2.data.decode(), ev2.via_inline)],
    "inline_query": [bytes(iq_update).hex(), "%d|%d|%d|%s|%s" % (
        ev3.id, ev3.sender_id, ev3.chat_id, ev3.text, ev3.offset)],
}

# InlineBuilder results and set/get/send inline bot requests.
async def build_inline_fixtures():
    cl = TelegramClient(None, 1, "1")
    b = custom.InlineBuilder(cl)
    art = await b.article("Title", "Desc", text="**bold**", buttons=Button.inline("Go", b"go"))
    ph = await b.photo(t.InputPhoto(id=10, access_hash=20, file_reference=b"r"), text="pic")
    doc = await b.document(t.InputDocument(id=30, access_hash=40, file_reference=b"d"), "File",
                           mime_type="application/pdf", text="doc")
    gm = await b.game("chess", game=True)
    return {
        "inline_article": art,
        "inline_photo": ph,
        "inline_document": doc,
        "inline_game": gm,
        "set_inline_results": f.messages.SetInlineBotResultsRequest(
            query_id=7007, results=[art, gm], cache_time=60, gallery=True, next_offset="n2",
            private=True, switch_pm=t.InlineBotSwitchPM(text="Start", start_param="go")),
        "get_inline_results": f.messages.GetInlineBotResultsRequest(
            bot=t.InputUser(user_id=99, access_hash=7), peer=GROUP_PEER, query="hello", offset="p1"),
        "send_inline_result": f.messages.SendInlineBotResultRequest(
            peer=GROUP_PEER, query_id=7007, id="r1", random_id=123456789, silent=True, clear_draft=True,
            hide_via=True, reply_to=t.InputReplyToMessage(reply_to_msg_id=5)),
    }

requests.update(asyncio.run(build_inline_fixtures()))

# Bot API file IDs: pack_bot_file_id and resolve_bot_file_id across document types and v2/v4 photos.
def doc_with(did, ah, dc, attrs):
    return t.Document(id=did, access_hash=ah, file_reference=b"", date=None, mime_type="", size=0,
                      dc_id=dc, attributes=attrs)

file_id_pack_cases = {
    "doc_plain": doc_with(1234567890123, -9876543210987, 2, []),
    "doc_voice": doc_with(555, 666, 4, [t.DocumentAttributeAudio(duration=5, voice=True)]),
    "doc_audio": doc_with(556, 667, 1, [t.DocumentAttributeAudio(duration=10, voice=False)]),
    "doc_video": doc_with(557, 668, 3, [t.DocumentAttributeVideo(duration=2, w=640, h=480)]),
    "doc_round": doc_with(558, 669, 5, [t.DocumentAttributeVideo(duration=2, w=240, h=240, round_message=True)]),
    "doc_sticker": doc_with(559, 670, 2, [t.DocumentAttributeSticker(alt="x", stickerset=t.InputStickerSetEmpty())]),
    "doc_animated": doc_with(560, 671, 2, [t.DocumentAttributeAnimated()]),
}
bot_file_ids = {}
for label, obj in file_id_pack_cases.items():
    fid = utils.pack_bot_file_id(obj)
    res = utils.resolve_bot_file_id(fid)
    bot_file_ids[label] = [fid, bytes(res).hex()]

# Also resolve v4 doc, v2 photo, v4-49 photo, v4-77 photo (as Telegram Bot API returns).
extra_fids = {
    "v4_doc": utils._encode_telegram_base64(utils._rle_encode(struct.pack("<iiqqbb", 3, 4, 555, 666, 0, 4))),
    "v2_photo": utils._encode_telegram_base64(utils._rle_encode(struct.pack("<iiqqqqib", 2, 2, 777, 888, 100, 0, 1, 2))),
    "v4_photo49": utils._encode_telegram_base64(utils._rle_encode(struct.pack("<iiqqqqi5sb", 2, 3, 888, -999, 50, 0, 2, b"\x00"*5, 4))),
    "v4_photo77": utils._encode_telegram_base64(utils._rle_encode(struct.pack("<ii28sqqq12sibb", 2, 4, b"\x00"*28, 999, -111, 222, b"\x00"*12, 3, 0, 4))),
}
for label, fid in extra_fids.items():
    res = utils.resolve_bot_file_id(fid)
    bot_file_ids[label] = [fid, bytes(res).hex()]


def rb(value):
    if value is None:
        return "nil"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return repr(value)
    if isinstance(value, str):
        out = value.replace("\\", "\\\\").replace('"', '\\"').replace("#", "\\#").replace("\n", "\\n")
        return '"' + out + '"'
    if isinstance(value, (list, tuple)):
        return "[" + ", ".join(rb(v) for v in value) + "]"
    raise TypeError(type(value))


with open(OUT, "w") as out:
    out.write("# frozen_string_literal: true\n\n")
    out.write("# Generated by tools/oracle/telethon_bots.py with Telethon %s, commit\n" % telethon.__version__)
    out.write("# %s of https://codeberg.org/Lonami/Telethon. Do not edit; run `rake oracle`.\n" % COMMIT)
    out.write("module TelethonBots\n")
    out.write("  MARKUPS = {\n")
    items = sorted(markups.items())
    for i, (k, obj) in enumerate(items):
        out.write("    %s => %s%s\n" % (rb(k), rb(bytes(obj).hex()), "," if i < len(items) - 1 else ""))
    out.write("  }.freeze\n")
    out.write("  REQUESTS = {\n")
    ritems = sorted(requests.items())
    for i, (k, obj) in enumerate(ritems):
        out.write("    %s => %s%s\n" % (rb(k), rb(bytes(obj).hex()), "," if i < len(ritems) - 1 else ""))
    out.write("  }.freeze\n")
    out.write("  EVENT_TRACES = {\n")
    eitems = sorted(event_traces.items())
    for i, (k, pair) in enumerate(eitems):
        out.write("    %s => %s%s\n" % (rb(k), rb(pair), "," if i < len(eitems) - 1 else ""))
    out.write("  }.freeze\n")
    out.write("  BOT_FILE_IDS = {\n")
    fitems = sorted(bot_file_ids.items())
    for i, (k, pair) in enumerate(fitems):
        out.write("    %s => %s%s\n" % (rb(k), rb(pair), "," if i < len(fitems) - 1 else ""))
    out.write("  }.freeze\n")
    out.write("end\n")
print("wrote %d markups, %d requests, %d event traces, %d file ids -> %s" % (
    len(markups), len(requests), len(event_traces), len(bot_file_ids), os.path.normpath(OUT)))
