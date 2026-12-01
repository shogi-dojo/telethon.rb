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
from telethon import TelegramClient, Button, events  # noqa: E402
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
    "keyboard_rows": TelegramClient.build_reply_markup([
        [Button.text("Hi", resize=True, single_use=True, selective=True, persistent=True, placeholder="Type...")],
        [Button.request_phone("Phone"), Button.request_location("Loc"), Button.request_poll("Quiz", force_quiz=True)],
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
    out.write("end\n")
print("wrote %d markups, %d requests, %d event traces -> %s" % (len(markups), len(requests), len(event_traces), os.path.normpath(OUT)))
