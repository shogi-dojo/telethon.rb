"""Writes test/fixtures/telethon_messages.rb: what Telethon's iter_messages/get_messages send and answer.

Each case scripts Telegram's answers once; Telethon runs the call with _call replaced, recording the
exact wire requests it sent and the resulting message ids/texts/totals. test/messages_parity_test.rb
feeds the port the same scripted answers and asserts identical requests and outputs.

Run with `rake oracle`, which pins Telethon to the commit data/api.tl was copied from.
"""
import asyncio
import datetime
import os
import sys

COMMIT = sys.argv[1]
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "test", "fixtures", "telethon_messages.rb")

import telethon  # noqa: E402
from telethon import TelegramClient, errors  # noqa: E402
from telethon.extensions import BinaryReader  # noqa: E402
from telethon.tl import types as t  # noqa: E402

D = datetime.datetime(2026, 11, 29, 12, 0, tzinfo=datetime.timezone.utc)
D2 = datetime.datetime(2026, 11, 28, 12, 0, tzinfo=datetime.timezone.utc)
SELF_ID = 419363983

client = TelegramClient(None, 1, "1")
client._mb_entity_cache.set_self_user(SELF_ID, False, 8)

ALICE = t.User(id=11, access_hash=5, first_name="Alice", username="alice")
BOB = t.User(id=12, access_hash=6, first_name="Bob")
GROUP = t.Channel(id=600, title="Group", photo=t.ChatPhotoEmpty(), date=D, access_hash=88, megagroup=True)
GROUP_PEER = t.InputPeerChannel(channel_id=600, access_hash=88)
ALICE_PEER = t.InputPeerUser(user_id=11, access_hash=5)
BOB_PEER = t.InputPeerUser(user_id=12, access_hash=6)

group_p = t.PeerChannel(channel_id=600)
alice_p = t.PeerUser(user_id=11)
bob_p = t.PeerUser(user_id=12)


def msg(mid, peer, text, from_id=None, date=D):
    return t.Message(id=mid, peer_id=peer, from_id=from_id, date=date, message=text)


def empty(mid):
    return t.MessageEmpty(id=mid, peer_id=None)


def ch_slice(messages, count=None, users=(ALICE, BOB), chats=(GROUP,)):
    return t.messages.ChannelMessages(pts=1, count=count if count is not None else len(messages),
                                      messages=messages, topics=[], chats=list(chats), users=list(users))


def m_slice(messages, count=None, next_rate=None, users=(ALICE, BOB), chats=(GROUP,)):
    return t.messages.MessagesSlice(count=count if count is not None else len(messages),
                                    messages=messages, topics=[], chats=list(chats), users=list(users),
                                    next_rate=next_rate)


def m_full(messages, users=(ALICE, BOB), chats=(GROUP,)):
    return t.messages.Messages(messages=messages, topics=[], chats=list(chats), users=list(users))


def rpc(code, message):
    return ("error", code, message)


def decoded(obj):
    return BinaryReader(bytes(obj)).tgread_object()


def wire(answer):
    if isinstance(answer, tuple) and answer[0] == "error":
        return list(answer)
    return bytes(answer).hex()


sent = []
queue = []


async def fake_call(sender, request, ordered=False, flood_sleep_threshold=None):
    await request.resolve(client, telethon.utils)
    sent.append(bytes(request).hex())
    answer = queue.pop(0)
    if isinstance(answer, tuple) and answer[0] == "error":
        raise errors.rpc_message_to_error(t.RpcError(answer[1], answer[2]), request)
    return decoded(answer)


client._call = fake_call


def describe(result):
    if result is None:
        return "None"
    if isinstance(result, t.Message):
        return "msg:%d:%s" % (result.id, result.raw_text)
    if isinstance(result, list):
        items = ["None" if x is None else "msg:%d:%s" % (x.id, x.raw_text) for x in result]
        total = getattr(result, "total", None)
        return "list:%s:%s" % (total, ",".join(items))
    return repr(result)


async def describe_coro(coro):
    return describe(await coro)


async def collect_iter(it):
    items = []
    async for m in it:
        items.append("None" if m is None else "msg:%d:%s" % (m.id, m.raw_text))
    return "iter:%s:%s" % (it.total, ",".join(items))


CASES = [
    ("history paged",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, limit=102)),
     [ch_slice([msg(200 - i, group_p, "m%d" % (200 - i), date=D) for i in range(100)], count=200),
      ch_slice([msg(100, group_p, "m100", date=D2), msg(99, group_p, "m99", date=D2)], count=200)]),
    ("history limit 0",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, limit=0)),
     [ch_slice([], count=42)]),
    ("history offset_date",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, limit=2, offset_date=D)),
     [m_full([msg(50, group_p, "a"), msg(49, group_p, "b")])]),
    ("history min_id max_id",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, max_id=20, min_id=17)),
     [ch_slice([msg(19, group_p, "a"), msg(18, group_p, "b"), msg(17, group_p, "c")], count=10)]),
    ("history empty range",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, max_id=10, min_id=9)),
     []),
    ("history add_offset",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, limit=2, offset_id=50, add_offset=5)),
     [m_full([msg(44, group_p, "x"), msg(43, group_p, "y")])]),
    ("history reverse paged",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, limit=102, reverse=True)),
     [ch_slice([msg(100 - i, group_p, "r%d" % (100 - i)) for i in range(100)], count=200),
      ch_slice([msg(102, group_p, "r102"), msg(101, group_p, "r101")], count=200)]),
    ("history reverse limit 2",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, limit=2, reverse=True, offset_id=10)),
     [m_full([msg(12, group_p, "b"), msg(11, group_p, "a")])]),
    ("history reverse min_id max_id",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, reverse=True, min_id=5, max_id=8)),
     [ch_slice([msg(8, group_p, "stop"), msg(7, group_p, "ok2"), msg(6, group_p, "ok1")], count=10)]),
    ("search text paged",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, search="dojo", offset_date=D, limit=101)),
     [ch_slice([msg(200 - i, group_p, "dojo%d" % (200 - i)) for i in range(100)], count=150),
      ch_slice([msg(100, group_p, "dojo100")], count=150)]),
    ("search filter photos",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, limit=2, filter=t.InputMessagesFilterPhotos)),
     [m_full([msg(5, group_p, "p1")])]),
    ("search filter offset_date",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, limit=2, filter=t.InputMessagesFilterPhotos, offset_date=D)),
     [m_full([msg(80, group_p, "anchor")]), m_full([msg(79, group_p, "p2")])]),
    ("search from_user group",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, limit=2, from_user=ALICE_PEER)),
     [m_full([msg(10, group_p, "from alice", from_id=alice_p)])]),
    ("search from_user pm",
     lambda: collect_iter(client.iter_messages(ALICE_PEER, limit=3, from_user=BOB_PEER)),
     [m_full([msg(10, alice_p, "keep", from_id=bob_p), msg(9, alice_p, "drop", from_id=alice_p)])]),
    ("search global paged",
     lambda: collect_iter(client.iter_messages(None, search="hi", limit=101)),
     [m_slice([msg(200 - i, group_p, "g%d" % (200 - i)) for i in range(100)], count=120, next_rate=777),
      m_slice([msg(50, alice_p, "g50")], count=120, next_rate=0)]),
    ("replies",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, reply_to=77, limit=2)),
     [m_full([msg(79, group_p, "r2"), msg(78, group_p, "r1")])]),
    ("scheduled",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, scheduled=True)),
     [m_full([msg(3, group_p, "later")])]),
    ("ids channel",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, ids=[10, 11, 12])),
     [ch_slice([msg(10, group_p, "a"), empty(11), msg(12, group_p, "c")], count=3)]),
    ("ids channel empty error",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, ids=[99, 100])),
     [rpc(400, "MESSAGE_IDS_EMPTY")]),
    ("ids user peer filter",
     lambda: collect_iter(client.iter_messages(ALICE_PEER, ids=[10, 11])),
     [m_full([msg(10, alice_p, "ok"), msg(11, bob_p, "wrong")])]),
    ("ids reverse",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, ids=[10, 11], reverse=True)),
     [ch_slice([msg(11, group_p, "b"), msg(10, group_p, "a")], count=2)]),
    ("ids single",
     lambda: collect_iter(client.iter_messages(GROUP_PEER, ids=10)),
     [ch_slice([msg(10, group_p, "only")], count=1)]),
    ("get_messages default limit 1",
     lambda: describe_coro(client.get_messages(GROUP_PEER)),
     [ch_slice([msg(50, group_p, "latest")], count=99)]),
    ("get_messages limit 0 total",
     lambda: describe_coro(client.get_messages(GROUP_PEER, 0, filter=t.InputMessagesFilterPhotos)),
     [ch_slice([], count=17)]),
    ("get_messages single id",
     lambda: describe_coro(client.get_messages(GROUP_PEER, ids=10)),
     [ch_slice([msg(10, group_p, "one")], count=1)]),
    ("get_messages single id missing",
     lambda: describe_coro(client.get_messages(GROUP_PEER, ids=99)),
     [ch_slice([empty(99)], count=1)]),
    ("get_messages ids list",
     lambda: describe_coro(client.get_messages(GROUP_PEER, ids=[10, 11])),
     [ch_slice([msg(10, group_p, "a"), msg(11, group_p, "b")], count=2)]),
    ("get_messages min_id max_id range",
     lambda: describe_coro(client.get_messages(GROUP_PEER, min_id=5, max_id=8)),
     [ch_slice([msg(7, group_p, "x"), msg(6, group_p, "y")], count=10)]),
]


async def main():
    real_sleep = asyncio.sleep

    async def no_sleep(_):
        pass

    out_cases = []
    for name, fn, answers in CASES:
        del sent[:]
        queue[:] = list(answers)
        asyncio.sleep = no_sleep
        try:
            result = await fn()
        finally:
            asyncio.sleep = real_sleep
        assert not queue, (name, queue)
        out_cases.append([name, [wire(a) for a in answers], list(sent), result])
    return out_cases


cases = asyncio.run(main())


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
    out.write("# Generated by tools/oracle/telethon_messages.py with Telethon %s, commit\n" % telethon.__version__)
    out.write("# %s of https://codeberg.org/Lonami/Telethon. Do not edit; run `rake oracle`.\n" % COMMIT)
    out.write("module TelethonMessages\n")
    out.write("  SELF_ID = %d\n" % SELF_ID)
    out.write("  CASES = [\n")
    for case in cases:
        out.write("    %s,\n" % rb(case))
    out.write("  ].freeze\n")
    out.write("end\n")
print("wrote %d cases -> %s" % (len(cases), os.path.normpath(OUT)))
