"""Writes test/fixtures/telethon_updates.rb: what Telethon's update handling does with fixed inputs.

Two kinds of case. A scenario is a list of operations on Telethon's own MessageBox (load a state,
process an Updates value, let time pass, get and apply a difference, for the account and channels),
with a trace line after each: what it answered and the state left behind. An event case is one
update given to every event builder, with what each built event says and which filters pass.

test/updates_parity_test.rb replays the operations on the Ruby port and must produce the same lines.
Every TL value travels as Telethon's bytes, so both sides start from the same objects.

Run with `rake oracle`, which pins Telethon to the commit data/api.tl was copied from.
"""
import asyncio
import datetime
import logging
import os
import sys

COMMIT = sys.argv[1]
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "test", "fixtures", "telethon_updates.rb")

import telethon  # noqa: E402
from telethon import TelegramClient, events, utils  # noqa: E402
from telethon.tl import types as t, functions as f  # noqa: E402
from telethon._updates import messagebox as mbmod  # noqa: E402
from telethon._updates import MessageBox, GapError, PrematureEndReason, EntityCache  # noqa: E402
from telethon._updates.session import SessionState, ChannelState, Entity, EntityType  # noqa: E402


class FakeLoop:
    """The clock MessageBox reads through get_running_loop().time()."""

    def __init__(self):
        self.now = 1000.0

    def time(self):
        return self.now


LOOP = FakeLoop()
mbmod.get_running_loop = lambda: LOOP

D = datetime.datetime(2026, 11, 29, 12, 0, tzinfo=datetime.timezone.utc)
D_INT = int(D.timestamp())
SELF_ID = 419363983


def ts(value):
    if isinstance(value, datetime.datetime):
        return int(value.timestamp())
    return value


def entry_key(entry):
    if entry is mbmod.ENTRY_ACCOUNT:
        return -1
    if entry is mbmod.ENTRY_SECRET:
        return -2
    return entry


def snapshot(mb):
    entries = sorted((entry_key(e), s.pts) for e, s in mb.map.items())
    gaps = sorted((entry_key(e), len(g.updates)) for e, g in mb.possible_gaps.items())
    diff = sorted(entry_key(e) for e in mb.getting_diff_for)
    return "map=%s date=%d seq=%d gaps=%s diff=%s" % (
        ",".join("%d:%d" % e for e in entries), ts(mb.date), mb.seq,
        ",".join("%d:%d" % g for g in gaps), ",".join(str(d) for d in diff))


def updates_text(updates):
    return "[" + ",".join("%s:%s" % (type(u).__name__, bytes(u).hex()) for u in updates) + "]"


# ---- message box scenarios ----

def peer_user(uid=11):
    return t.PeerUser(user_id=uid)


def msg(mid, peer=None, out=False, text="m", **kw):
    return t.Message(id=mid, peer_id=peer or peer_user(), date=D, message=text, out=out,
                     from_id=None if out else peer_user(11), **kw)


def new_msg(mid, pts, count=1):
    return t.UpdateNewMessage(message=msg(mid), pts=pts, pts_count=count)


def chan_msg(mid, channel, pts, count=1):
    return t.UpdateNewChannelMessage(message=msg(mid, t.PeerChannel(channel_id=channel)), pts=pts, pts_count=count)


def ups(updates, seq=0, users=(), chats=()):
    return t.Updates(updates=list(updates), users=list(users), chats=list(chats), date=D, seq=seq)


def combined(updates, seq_start, seq):
    return t.UpdatesCombined(updates=list(updates), users=[], chats=[], date=D, seq_start=seq_start, seq=seq)


def state(pts, qts, seq, date=D):
    return t.updates.State(pts=pts, qts=qts, date=date, seq=seq, unread_count=0)


USER = t.User(id=11, access_hash=5, first_name="Alice")
CHANNEL = t.Channel(id=500, title="Chan", photo=t.ChatPhotoEmpty(), date=D, access_hash=77, megagroup=True)


def run_scenario(name, ops):
    mb = MessageBox(logging.getLogger("mb"))
    hashes = EntityCache()
    LOOP.now = 1000.0
    trace = []
    wire = []
    for op in ops:
        kind = op[0]
        if kind == "load":
            _, pts, qts, date, seq, channels = op
            mb.load(SessionState(0, 0, 0, pts, qts, date, seq, 0),
                    [ChannelState(cid, cpts) for cid, cpts in sorted(channels.items())])
            wire.append(["load", pts, qts, date, seq, channels])
            trace.append("load " + snapshot(mb))
        elif kind == "set_state":
            mb.set_state(op[1])
            wire.append(["set_state", bytes(op[1]).hex()])
            trace.append("set_state " + snapshot(mb))
        elif kind == "process":
            updates, outgoing = op[1], op[2]
            if outgoing:
                updates._self_outgoing = True
            result = []
            try:
                users, chats = mb.process_updates(updates, hashes, result)
                line = "process %s users=%d chats=%d" % (updates_text(result), len(users), len(chats))
            except GapError:
                line = "process gap"
            wire.append(["process", bytes(updates).hex(), outgoing])
            trace.append(line + " " + snapshot(mb))
        elif kind == "tick":
            LOOP.now += op[1]
            wire.append(["tick", op[1]])
            trace.append("tick " + snapshot(mb))
        elif kind == "check_deadlines":
            mb.check_deadlines()
            wire.append(["check_deadlines"])
            trace.append("check_deadlines " + snapshot(mb))
        elif kind == "get_difference":
            request = mb.get_difference()
            wire.append(["get_difference"])
            trace.append("get_difference %s %s" % (bytes(request).hex() if request else "none", snapshot(mb)))
        elif kind == "apply_difference":
            updates, users, chats = mb.apply_difference(op[1], hashes)
            wire.append(["apply_difference", bytes(op[1]).hex()])
            trace.append("apply_difference %s users=%d chats=%d %s" % (updates_text(updates), len(users), len(chats), snapshot(mb)))
        elif kind == "end_difference":
            mb.end_difference()
            wire.append(["end_difference"])
            trace.append("end_difference " + snapshot(mb))
        elif kind == "channel_difference":
            known = op[1]  # {channel_id: access_hash}
            for cid, h in known.items():
                hashes.put(Entity(EntityType.MEGAGROUP, cid, h))
            request = mb.get_channel_difference(hashes)
            wire.append(["channel_difference", known])
            trace.append("channel_difference %s %s" % (bytes(request).hex() if request else "none", snapshot(mb)))
        elif kind == "apply_channel_difference":
            cid, diff = op[1], op[2]
            request = f.updates.GetChannelDifferenceRequest(
                channel=t.InputChannel(cid, 0), filter=t.ChannelMessagesFilterEmpty(), pts=0, limit=0)
            updates, users, chats = mb.apply_channel_difference(request, diff, hashes)
            wire.append(["apply_channel_difference", cid, bytes(diff).hex()])
            trace.append("apply_channel_difference %s users=%d chats=%d %s" % (updates_text(updates), len(users), len(chats), snapshot(mb)))
        elif kind == "end_channel_difference":
            cid, reason = op[1], op[2]
            request = f.updates.GetChannelDifferenceRequest(
                channel=t.InputChannel(cid, 0), filter=t.ChannelMessagesFilterEmpty(), pts=0, limit=0)
            mb.end_channel_difference(request, PrematureEndReason.BANNED if reason == "banned"
                                      else PrematureEndReason.TEMPORARY_SERVER_ISSUES, hashes)
            wire.append(["end_channel_difference", cid, reason])
            trace.append("end_channel_difference " + snapshot(mb))
        else:
            raise ValueError(kind)
    return [name, wire, trace]


def difference(new_messages, other, st, users=(), slice_=False):
    if slice_:
        return t.updates.DifferenceSlice(new_messages=list(new_messages), new_encrypted_messages=[],
                                         other_updates=list(other), chats=[], users=list(users), intermediate_state=st)
    return t.updates.Difference(new_messages=list(new_messages), new_encrypted_messages=[],
                                other_updates=list(other), chats=[], users=list(users), state=st)


scenarios = [
    run_scenario("account: apply, skip, gap, out of order, seq gap, difference", [
        ("load", 100, 0, D_INT, 10, {}),
        ("process", ups([new_msg(1, 101)], seq=11), False),
        ("process", ups([new_msg(2, 101)]), False),
        ("process", ups([new_msg(3, 104)]), False),
        ("process", ups([new_msg(5, 103), new_msg(4, 102)]), False),
        ("process", combined([new_msg(6, 105)], seq_start=13, seq=13), False),
        ("get_difference",),
        ("process", ups([new_msg(7, 106)]), False),
        ("apply_difference", difference([msg(8)], [t.UpdateUserStatus(user_id=11, status=t.UserStatusOnline(expires=D))],
                                        state(110, 0, 14), users=[USER])),
        ("get_difference",),
        ("process", t.UpdateShortSentMessage(id=9, pts=111, pts_count=1, date=D), True),
        ("process", t.UpdateShort(update=t.UpdateUserStatus(user_id=11, status=t.UserStatusOffline(was_online=D)), date=D), False),
        ("process", ups([]), False),
        ("process", t.UpdatesTooLong(), False),
        ("get_difference",),
        ("apply_difference", t.updates.DifferenceEmpty(date=D, seq=15)),
        ("process", ups([new_msg(10, 113)]), False),
        ("tick", 0.6),
        ("check_deadlines",),
        ("get_difference",),
        ("apply_difference", difference([msg(11)], [], state(112, 0, 15), slice_=True)),
        ("get_difference",),
        ("apply_difference", t.updates.DifferenceTooLong(pts=120)),
        ("process", ups([new_msg(12, 121)], seq=16), False),
        ("process", t.UpdateShortMessage(out=False, id=13, user_id=11, message="hi", pts=122, pts_count=1, date=D), False),
    ]),
    run_scenario("own updates are applied but not given back", [
        ("load", 50, 0, D_INT, 1, {}),
        ("process", ups([new_msg(1, 51)], seq=2), True),
        ("process", t.UpdateShort(update=t.UpdateDeleteMessages(messages=[], pts=52, pts_count=1),
                                  date=datetime.datetime(1970, 1, 1, tzinfo=datetime.timezone.utc)), True),
        ("process", ups([new_msg(2, 53)], seq=3), False),
    ]),
    run_scenario("channels: gap, difference in parts, unknown hash, too long, banned", [
        ("load", 10, 0, D_INT, 1, {500: 20}),
        ("process", ups([chan_msg(1, 500, 21)]), False),
        ("process", ups([chan_msg(2, 500, 23)]), False),
        ("tick", 0.6),
        ("check_deadlines",),
        ("channel_difference", {500: 77}),
        ("apply_channel_difference", 500, t.updates.ChannelDifference(
            pts=25, new_messages=[msg(3, t.PeerChannel(500))], other_updates=[],  # one with a pts: test/updates_test.rb (Telethon drops it)
            chats=[CHANNEL], users=[USER], final=False)),
        ("channel_difference", {500: 77}),
        ("apply_channel_difference", 500, t.updates.ChannelDifferenceEmpty(pts=26, final=True)),
        ("process", ups([t.UpdateReadChannelInbox(channel_id=600, max_id=1, still_unread_count=0, pts=1)]), False),
        ("process", ups([chan_msg(5, 600, 2)]), False),
        ("process", ups([t.UpdateChannelTooLong(channel_id=600)]), False),
        ("channel_difference", {}),
        ("process", ups([t.UpdateChannelTooLong(channel_id=500)]), False),
        ("channel_difference", {500: 77}),
        ("apply_channel_difference", 500, t.updates.ChannelDifferenceTooLong(
            dialog=t.Dialog(peer=t.PeerChannel(500), top_message=40, read_inbox_max_id=0, read_outbox_max_id=0,
                            unread_count=0, unread_mentions_count=0, unread_reactions_count=0, unread_poll_votes_count=0,
                            notify_settings=t.PeerNotifySettings(), pts=40),
            messages=[], chats=[], users=[], final=True, timeout=30)),
        ("channel_difference", {500: 77}),
        ("apply_channel_difference", 500, t.updates.ChannelDifferenceEmpty(pts=41, final=True)),
        ("process", ups([t.UpdateChannelTooLong(channel_id=500)]), False),
        ("end_channel_difference", 500, "banned"),
        ("process", ups([t.UpdateChannelTooLong(channel_id=700)]), False),
    ]),
    run_scenario("secret qts and a state set after login", [
        ("set_state", state(30, 7, 3)),
        ("process", ups([t.UpdateChannelParticipant(channel_id=500, date=D, actor_id=11, user_id=12, qts=8,
                                                    new_participant=t.ChannelParticipant(user_id=12, date=D))]), False),
        ("process", ups([t.UpdateChannelParticipant(channel_id=500, date=D, actor_id=11, user_id=13, qts=10,
                                                    new_participant=t.ChannelParticipant(user_id=13, date=D))]), False),
        ("tick", 0.6),
        ("check_deadlines",),
        ("get_difference",),
        ("end_difference",),
        ("set_state", state(0, 0, 0)),
    ]),
]


# ---- event builders ----

client = TelegramClient(None, 1, "1")
client._mb_entity_cache.set_self_user(SELF_ID, False, None)


def builders():
    return [
        ("NewMessage()", events.NewMessage()),
        ("NewMessage(incoming)", events.NewMessage(incoming=True)),
        ("NewMessage(outgoing)", events.NewMessage(outgoing=True)),
        ("NewMessage(pattern)", events.NewMessage(pattern=r"h(i|ello)")),
        ("NewMessage(forwards=False)", events.NewMessage(forwards=False)),
        ("NewMessage(chats=500)", events.NewMessage(chats=[500])),
        ("NewMessage(blacklist 11)", events.NewMessage(chats=[11], blacklist_chats=True)),
        ("NewMessage(from_users=11)", events.NewMessage(from_users=[11])),
        ("MessageEdited()", events.MessageEdited()),
        ("MessageDeleted()", events.MessageDeleted()),
        ("MessageRead()", events.MessageRead()),
        ("MessageRead(inbox)", events.MessageRead(inbox=True)),
        ("ChatAction()", events.ChatAction()),
        ("UserUpdate()", events.UserUpdate()),
        ("Album()", events.Album()),
    ]


def describe(label, event):
    if isinstance(event, events.NewMessage.Event):
        m = event.message
        return "%s id=%s chat=%s sender=%s out=%s text=%r private=%s group=%s channel=%s fwd=%s reply_to=%s" % (
            label, m.id, event.chat_id, m.sender_id, bool(m.out), m.message, event.is_private, event.is_group,
            event.is_channel, m.fwd_from is not None, m.reply_to_msg_id)
    if isinstance(event, events.MessageDeleted.Event):
        return "%s chat=%s ids=%s id=%s" % (label, event.chat_id, event.deleted_ids, event.deleted_id)
    if isinstance(event, events.MessageRead.Event):
        return "%s chat=%s max=%s outbox=%s contents=%s ids=%s" % (
            label, event.chat_id, event.max_id, event.outbox, event.contents, event.message_ids)
    if isinstance(event, events.ChatAction.Event):
        by = lambda v: v if isinstance(v, int) or v is None else utils.get_peer_id(v)
        return ("%s chat=%s users=%s added=%s joined=%s left=%s kicked=%s created=%s title=%r pin=%s unpin=%s "
                "photo=%s score=%s added_by=%s kicked_by=%s action_msg=%s") % (
            label, event.chat_id, event.user_ids or [], event.user_added, event.user_joined, event.user_left,
            event.user_kicked, event.created, event.new_title, event.new_pin, event.unpin, event.new_photo,
            event.new_score, by(event.added_by), by(event.kicked_by),
            event.action_message.id if event.action_message else None)
    if isinstance(event, events.UserUpdate.Event):
        return ("%s chat=%s user=%s typing=%s uploading=%s recording=%s playing=%s cancel=%s geo=%s audio=%s "
                "round=%s video=%s contact=%s document=%s sticker=%s photo=%s last_seen=%s until=%s online=%s "
                "recently=%s weeks=%s months=%s") % (
            label, event.chat_id, event.user_id, event.typing, event.uploading, event.recording, event.playing,
            event.cancel, event.geo, event.audio, event.round, event.video, event.contact, event.document,
            event.sticker, event.photo, ts(event.last_seen), ts(event.until), event.online, event.recently,
            event.within_weeks, event.within_months)
    if isinstance(event, events.Album.Event):
        return "%s chat=%s size=%d grouped=%s" % (label, event.chat_id, len(event.messages), event.grouped_id)
    return "%s %s" % (label, type(event).__name__)


async def event_case(name, update):
    lines = []
    for label, builder in builders():
        event = type(builder).build(update, None, SELF_ID)
        if not event:
            continue
        if not isinstance(event, events.Album.Event):
            event._entities = {}
            event._set_client(client)
        await builder.resolve(client)
        passed = builder.filter(event)
        lines.append("%s filter=%s" % (describe(label, event), bool(passed)))
    return [name, bytes(update).hex(), lines]


PAST = datetime.datetime(2020, 1, 1, tzinfo=datetime.timezone.utc)
chan = t.PeerChannel(channel_id=500)
chat = t.PeerChat(chat_id=42)
service = lambda action, peer=chat, from_id=peer_user(11), **kw: t.MessageService(
    id=70, peer_id=peer, date=D, action=action, from_id=from_id, **kw)

event_updates = [
    ("incoming private message", t.UpdateNewMessage(message=msg(1, text="hi there"), pts=1, pts_count=1)),
    ("outgoing private message", t.UpdateNewMessage(message=msg(2, out=True, text="hello"), pts=2, pts_count=1)),
    ("channel post", t.UpdateNewChannelMessage(message=t.Message(id=3, peer_id=chan, date=D, message="post", post=True),
                                               pts=3, pts_count=1)),
    ("megagroup forward reply", t.UpdateNewChannelMessage(message=t.Message(
        id=4, peer_id=chan, date=D, message="fwd", from_id=peer_user(12),
        fwd_from=t.MessageFwdHeader(date=D, from_id=peer_user(13)), reply_to=t.MessageReplyHeader(reply_to_msg_id=3)),
        pts=4, pts_count=1)),
    ("short message in", t.UpdateShortMessage(out=False, id=5, user_id=11, message="hey", pts=5, pts_count=1, date=D)),
    ("short message out", t.UpdateShortMessage(out=True, id=6, user_id=11, message="hi", pts=6, pts_count=1, date=D)),
    ("short chat message", t.UpdateShortChatMessage(out=False, id=7, from_id=12, chat_id=42, message="yo", pts=7,
                                                    pts_count=1, date=D)),
    ("edit", t.UpdateEditMessage(message=msg(8, text="edited"), pts=8, pts_count=1)),
    ("channel edit", t.UpdateEditChannelMessage(message=t.Message(id=9, peer_id=chan, date=D, message="e"), pts=9,
                                                pts_count=1)),
    ("delete", t.UpdateDeleteMessages(messages=[1, 2], pts=10, pts_count=2)),
    ("channel delete", t.UpdateDeleteChannelMessages(channel_id=500, messages=[3], pts=11, pts_count=1)),
    ("read inbox", t.UpdateReadHistoryInbox(peer=peer_user(11), max_id=5, still_unread_count=0, pts=12, pts_count=1)),
    ("read outbox", t.UpdateReadHistoryOutbox(peer=peer_user(11), max_id=6, pts=13, pts_count=1)),
    ("channel read", t.UpdateReadChannelInbox(channel_id=500, max_id=4, still_unread_count=0, pts=14)),
    ("contents read", t.UpdateReadMessagesContents(messages=[3, 9, 4], pts=15, pts_count=1)),
    ("joined by link", t.UpdateNewMessage(message=service(t.MessageActionChatJoinedByLink(inviter_id=12)), pts=16,
                                          pts_count=1)),
    ("added self", t.UpdateNewMessage(message=service(t.MessageActionChatAddUser(users=[11])), pts=17, pts_count=1)),
    ("added others", t.UpdateNewMessage(message=service(t.MessageActionChatAddUser(users=[14, 15])), pts=18,
                                        pts_count=1)),
    ("left", t.UpdateNewMessage(message=service(t.MessageActionChatDeleteUser(user_id=11)), pts=19, pts_count=1)),
    ("kicked", t.UpdateNewMessage(message=service(t.MessageActionChatDeleteUser(user_id=14)), pts=20, pts_count=1)),
    ("created", t.UpdateNewMessage(message=service(t.MessageActionChatCreate(title="New", users=[11, 14])), pts=21,
                                   pts_count=1)),
    ("channel created", t.UpdateNewChannelMessage(message=service(t.MessageActionChannelCreate(title="C"), peer=chan),
                                                  pts=22, pts_count=1)),
    ("title", t.UpdateNewMessage(message=service(t.MessageActionChatEditTitle(title="Renamed")), pts=23, pts_count=1)),
    ("photo deleted", t.UpdateNewMessage(message=service(t.MessageActionChatDeletePhoto()), pts=24, pts_count=1)),
    ("pinned", t.UpdateNewMessage(message=service(t.MessageActionPinMessage(),
                                                  reply_to=t.MessageReplyHeader(reply_to_msg_id=3)), pts=25, pts_count=1)),
    ("unpinned", t.UpdatePinnedMessages(peer=chat, messages=[3], pts=26, pts_count=1, pinned=False)),
    ("pinned update", t.UpdatePinnedChannelMessages(channel_id=500, messages=[3], pts=27, pts_count=1, pinned=True)),
    ("score", t.UpdateNewMessage(message=service(t.MessageActionGameScore(game_id=1, score=99)), pts=28, pts_count=1)),
    ("participant add", t.UpdateChatParticipantAdd(chat_id=42, user_id=14, inviter_id=11, date=D, version=1)),
    ("participant delete", t.UpdateChatParticipantDelete(chat_id=42, user_id=14, version=2)),
    ("channel join", t.UpdateChannelParticipant(channel_id=500, date=D, actor_id=11, user_id=14, qts=1,
                                                new_participant=t.ChannelParticipant(user_id=14, date=D))),
    ("channel leave", t.UpdateChannelParticipant(channel_id=500, date=D, actor_id=14, user_id=14, qts=2,
                                                 prev_participant=t.ChannelParticipant(user_id=14, date=D))),
    ("status offline", t.UpdateUserStatus(user_id=11, status=t.UserStatusOffline(was_online=PAST))),
    ("status recently", t.UpdateUserStatus(user_id=11, status=t.UserStatusRecently())),
    ("typing", t.UpdateUserTyping(user_id=11, action=t.SendMessageTypingAction())),
    ("chat upload", t.UpdateChatUserTyping(chat_id=42, from_id=peer_user(12), action=t.SendMessageUploadPhotoAction(progress=5))),
    ("channel recording", t.UpdateChannelUserTyping(channel_id=500, from_id=peer_user(12),
                                                    action=t.SendMessageRecordRoundAction())),
    ("album part", t.UpdateNewChannelMessage(message=t.Message(id=30, peer_id=chan, date=D, message="cap",
                                                               grouped_id=777, from_id=peer_user(12)), pts=30, pts_count=1)),
]

event_cases = [asyncio.run(event_case(name, update)) for name, update in event_updates]


def rb(value):
    if value is None:
        return "nil"
    if value is True:
        return "true"
    if value is False:
        return "false"
    if isinstance(value, (int, float)):
        return repr(value)
    if isinstance(value, str):
        return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("#", "\\#") + '"'
    if isinstance(value, (list, tuple)):
        return "[" + ", ".join(rb(v) for v in value) + "]"
    if isinstance(value, dict):
        return "{" + ", ".join("%s => %s" % (rb(k), rb(v)) for k, v in value.items()) + "}"
    raise TypeError(type(value))


with open(OUT, "w") as out:
    out.write("# Generated by tools/oracle/telethon_updates.py with Telethon %s, commit\n" % telethon.__version__)
    out.write("# %s of https://codeberg.org/Lonami/Telethon. Do not edit; run `rake oracle`.\n" % COMMIT)
    out.write("module TelethonUpdates\n")
    out.write("  SELF_ID = %d\n" % SELF_ID)
    out.write("  SCENARIOS = [\n")
    for name, wire, trace in scenarios:
        out.write("    [%s,\n     %s,\n     [\n" % (rb(name), rb(wire)))
        for line in trace:
            out.write("       %s,\n" % rb(line))
        out.write("     ]],\n")
    out.write("  ].freeze\n")
    out.write("  EVENTS = [\n")
    for name, hexed, lines in event_cases:
        out.write("    [%s, %s, [\n" % (rb(name), rb(hexed)))
        for line in lines:
            out.write("      %s,\n" % rb(line))
        out.write("    ]],\n")
    out.write("  ].freeze\nend\n")
print("wrote", OUT)
