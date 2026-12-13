"""Writes test/fixtures/telethon_chats.rb: what Telethon's dialog and chat methods send and answer.

Each case calls one client method (iter_dialogs, get_participants, get_admin_log, edit_admin and the
rest) with Telethon's _call replaced: the answers Telegram gives are scripted here, in order, and the
case records the requests Telethon sent (and to which data center) and what the method answered.
test/chats_parity_test.rb gives the port the same answers and must send the same requests and answer
the same. PERMISSIONS is ParticipantPermissions on its own.

Run with `rake oracle`, which pins Telethon to the commit data/api.tl was copied from.
"""
import asyncio
import datetime
import os
import sys

COMMIT = sys.argv[1]
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "test", "fixtures", "telethon_chats.rb")

import telethon  # noqa: E402
from telethon import TelegramClient, utils, errors  # noqa: E402
from telethon.extensions import BinaryReader  # noqa: E402
from telethon.tl import types as t, functions as f  # noqa: E402
from telethon.tl.custom import Message, ParticipantPermissions, AdminLogEvent, Draft, Dialog  # noqa: E402

D = datetime.datetime(2026, 11, 29, 12, 0, tzinfo=datetime.timezone.utc)
SELF_ID = 419363983

client = TelegramClient(None, 1, "1")
client._mb_entity_cache.set_self_user(SELF_ID, False, 8)

ALICE = t.User(id=11, access_hash=5, first_name="Alice", last_name="K", username="alice")
BOB = t.User(id=12, access_hash=6, first_name="Bob")
ME = t.User(id=SELF_ID, access_hash=8, first_name="Me", is_self=True)
CHAN = t.Channel(id=500, title="Chan", photo=t.ChatPhotoEmpty(), date=D, access_hash=77, broadcast=True)
GROUP = t.Channel(id=600, title="Group", photo=t.ChatPhotoEmpty(), date=D, access_hash=88, megagroup=True,
                  default_banned_rights=t.ChatBannedRights(until_date=None, send_media=True))
BASIC = t.Chat(id=42, title="Basic", photo=t.ChatPhotoEmpty(), participants_count=3, date=D, version=1)
OLD = t.Chat(id=43, title="Old", photo=t.ChatPhotoEmpty(), participants_count=0, date=D, version=1, deactivated=True,
             migrated_to=t.InputChannel(600, 88))
# Layer 234's community, which Telethon addresses as a channel.
COMMUNITY = t.Community(id=800, access_hash=111, title="Comm", photo=t.ChatPhotoEmpty(), date=D)
USERS = [ALICE, BOB, ME]
CHATS = [CHAN, GROUP, BASIC, OLD, COMMUNITY]

chan = t.PeerChannel(channel_id=500)
group = t.PeerChannel(channel_id=600)
basic = t.PeerChat(chat_id=42)
old = t.PeerChat(chat_id=43)

CHAN_PEER = t.InputPeerChannel(channel_id=500, access_hash=77)
GROUP_PEER = t.InputPeerChannel(channel_id=600, access_hash=88)
BASIC_PEER = t.InputPeerChat(chat_id=42)
ALICE_PEER = t.InputPeerUser(user_id=11, access_hash=5)
BOB_PEER = t.InputPeerUser(user_id=12, access_hash=6)

PHOTO = t.Photo(id=3, access_hash=4, file_reference=b"r", date=D, dc_id=2, sizes=[t.PhotoSize(type="m", w=320, h=240, size=9000)])
PHOTO2 = t.Photo(id=5, access_hash=6, file_reference=b"s", date=D, dc_id=2, sizes=[t.PhotoSize(type="m", w=160, h=120, size=900)])
ADMIN = t.ChatAdminRights(change_info=True, ban_users=True, pin_messages=True, add_admins=False)


def user(uid):
    return t.PeerUser(user_id=uid)


def ts(value):
    return int(value.timestamp()) if isinstance(value, datetime.datetime) else value


def py(value):
    if value is None or value is True or value is False:
        return repr(value)
    if isinstance(value, datetime.datetime):
        return str(ts(value))
    if isinstance(value, str):
        return "'" + value.replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n") + "'"
    return str(value)


def notify():
    return t.PeerNotifySettings()


def dialog(peer, top, **kw):
    fields = dict(peer=peer, top_message=top, read_inbox_max_id=0, read_outbox_max_id=0, unread_count=0,
                  unread_mentions_count=0, unread_reactions_count=0, unread_poll_votes_count=0, notify_settings=notify())
    fields.update(kw)
    return t.Dialog(**fields)


def msg(mid, peer, text, date=D, **kw):
    return t.Message(id=mid, peer_id=peer, date=date, message=text, **kw)


def service(mid, peer, action, **kw):
    return t.MessageService(id=mid, peer_id=peer, date=D, action=action, **kw)


def updates(*items, users=(), chats=()):
    return t.Updates(updates=list(items), users=list(users), chats=list(chats), date=D, seq=0)


def full_chat(participants, chats=(BASIC,)):
    return t.messages.ChatFull(full_chat=t.ChatFull(id=42, about="", participants=participants,
                                                    notify_settings=notify()),
                               chats=list(chats), users=[ALICE, BOB, ME])


def full_channel(count=7, photo=None, chats=(GROUP,)):
    return t.messages.ChatFull(full_chat=t.ChannelFull(id=600, about="", read_inbox_max_id=0, read_outbox_max_id=0,
                                                       unread_count=0, chat_photo=photo or t.PhotoEmpty(id=0),
                                                       notify_settings=notify(),
                                                       exported_invite=None, bot_info=[], pts=1,
                                                       participants_count=count),
                               chats=list(chats), users=[])


def admin_log(events, users=(ALICE, BOB), chats=(GROUP,)):
    return t.channels.AdminLogResults(events=events, chats=list(chats), users=list(users))


def event(eid, action, uid=11):
    return t.ChannelAdminLogEvent(id=eid, date=D, user_id=uid, action=action)


STATS = t.stats.MessageStats(views_graph=t.StatsGraphAsync(token="v"),
                             reactions_by_emotion_graph=t.StatsGraphAsync(token="r"))

# Paging: a first page of 100 dialogs and messages, then the rest.
PAGE_USERS = [t.User(id=2000 + i, access_hash=3000 + i, first_name="U%d" % i) for i in range(103)]


def page(start, end, count):
    users = PAGE_USERS[start:end]
    return t.messages.DialogsSlice(count=count, dialogs=[dialog(user(u.id), 1) for u in users],
                                   messages=[msg(1, user(u.id), "m%d" % u.id, date=D - datetime.timedelta(minutes=u.id))
                                             for u in users], chats=[], users=users)


ALL_DIALOGS = t.messages.Dialogs(
    dialogs=[dialog(user(11), 9, pinned=True, unread_count=2,
                    draft=t.DraftMessage(message="later", date=D, entities=[t.MessageEntityBold(0, 5)])),
             dialog(chan, 6, pts=55, folder_id=1),
             dialog(group, 7),
             dialog(old, 2),
             dialog(user(99), 1),
             dialog(t.PeerChannel(channel_id=800), 0),
             dialog(basic, 30)],
    messages=[msg(9, user(11), "hi alice", from_id=user(11)), msg(6, chan, "news", post=True),
              msg(7, group, "group talk", from_id=user(12), date=D - datetime.timedelta(days=2)),
              msg(30, basic, "basic", from_id=user(12))],
    chats=CHATS, users=USERS)

SLICE = t.messages.DialogsSlice(count=10, dialogs=ALL_DIALOGS.dialogs[:3], messages=ALL_DIALOGS.messages[:3],
                                chats=CHATS, users=USERS)

CHANNEL_PARTICIPANTS = t.channels.ChannelParticipants(count=5, participants=[
    t.ChannelParticipantCreator(user_id=11, admin_rights=ADMIN, rank="boss"),
    t.ChannelParticipantAdmin(user_id=12, promoted_by=11, date=D, admin_rights=ADMIN),
    t.ChannelParticipantBanned(peer=chan, kicked_by=11, date=D, banned_rights=t.ChatBannedRights(until_date=None)),
    t.ChannelParticipantLeft(peer=user(77)),
    t.ChannelParticipantSelf(user_id=SELF_ID, inviter_id=11, date=D)], chats=[], users=[ALICE, BOB, ME])
NO_PARTICIPANTS = t.channels.ChannelParticipants(count=5, participants=[], chats=[], users=[])
CHAT_PARTICIPANTS = t.ChatParticipants(chat_id=42, version=1, participants=[
    t.ChatParticipantCreator(user_id=SELF_ID), t.ChatParticipantAdmin(user_id=11, inviter_id=SELF_ID, date=D),
    t.ChatParticipant(user_id=12, inviter_id=11, date=D)])

LOG = admin_log([
    event(90, t.ChannelAdminLogEventActionChangeTitle(prev_value="Old", new_value="Group")),
    event(80, t.ChannelAdminLogEventActionEditMessage(prev_message=msg(5, group, "before", from_id=user(12)),
                                                      new_message=msg(5, group, "after **x**", from_id=user(12),
                                                                      entities=[t.MessageEntityBold(6, 5)]))),
    event(70, t.ChannelAdminLogEventActionParticipantJoin(), uid=12),
    event(60, t.ChannelAdminLogEventActionDeleteMessage(message=msg(4, group, "gone", from_id=user(12)))),
    event(50, t.ChannelAdminLogEventActionToggleInvites(new_value=True)),
    event(40, t.ChannelAdminLogEventActionParticipantToggleAdmin(
        prev_participant=t.ChannelParticipant(user_id=12, date=D),
        new_participant=t.ChannelParticipantAdmin(user_id=12, promoted_by=11, date=D, admin_rights=ADMIN))),
    event(30, t.ChannelAdminLogEventActionChangePhoto(prev_photo=t.PhotoEmpty(id=0), new_photo=PHOTO)),
    event(20, t.ChannelAdminLogEventActionStopPoll(message=msg(3, group, "poll", from_id=user(11)))),
    event(10, t.ChannelAdminLogEventActionParticipantUnmute(
        participant=t.GroupCallParticipant(peer=user(12), date=D, source=1, volume=None))),
])

WHO = updates(t.UpdateNewMessage(message=service(500, basic, t.MessageActionChatDeleteUser(user_id=12), from_id=user(SELF_ID), out=True),
                                 pts=1, pts_count=1), users=[ME, BOB], chats=[BASIC])
KICKED = updates(t.UpdateNewChannelMessage(message=service(501, group, t.MessageActionChatDeleteUser(user_id=12), from_id=user(SELF_ID), out=True),
                                           pts=2, pts_count=1), users=[ME, BOB], chats=[GROUP])
EMPTY = updates()


def rpc(code, message):
    return ("error", code, message)


# name, call, answers in order (TL objects, lists of them, True/False, or rpc errors).
CASES = [
    ("dialogs all", lambda: client.get_dialogs(), [ALL_DIALOGS]),
    ("dialogs limit 2", lambda: client.get_dialogs(2), [SLICE]),
    ("dialogs total", lambda: client.get_dialogs(0), [SLICE]),
    ("dialogs paged", lambda: client.get_dialogs(), [page(0, 100, 103), page(100, 103, 103)]),
    ("dialogs paged limit", lambda: client.get_dialogs(101), [page(0, 100, 103), page(100, 103, 103)]),
    ("dialogs archived", lambda: client.get_dialogs(archived=True, ignore_pinned=True, ignore_migrated=True,
                                                    offset_date=D - datetime.timedelta(days=1)), [ALL_DIALOGS]),
    ("dialogs folder", lambda: client.get_dialogs(folder=0, offset_id=5, offset_peer=ALICE_PEER), [SLICE]),
    ("drafts all", lambda: client.get_drafts(), [updates(
        t.UpdateDraftMessage(peer=user(11), draft=t.DraftMessage(message="hi __x__", date=D,
                                                                 entities=[t.MessageEntityItalic(3, 1)])),
        t.UpdateDraftMessage(peer=group, draft=t.DraftMessage(message="reply", date=D, no_webpage=True,
                                                              reply_to=t.InputReplyToMessage(reply_to_msg_id=7))),
        users=[ALICE], chats=[GROUP])]),
    ("drafts one", lambda: client.get_drafts(ALICE_PEER), [t.messages.PeerDialogs(
        dialogs=[dialog(user(11), 9, draft=t.DraftMessage(message="only", date=D))], messages=[], chats=[],
        users=[ALICE], state=t.updates.State(pts=1, qts=0, date=D, seq=0, unread_count=0))]),
    ("drafts list", lambda: client.get_drafts([ALICE_PEER, GROUP_PEER]), [t.messages.PeerDialogs(
        dialogs=[dialog(user(11), 9, draft=t.DraftMessageEmpty()), dialog(group, 7)], messages=[], chats=[GROUP],
        users=[ALICE], state=t.updates.State(pts=1, qts=0, date=D, seq=0, unread_count=0))]),
    ("edit folder", lambda: client.edit_folder([ALICE_PEER, GROUP_PEER], 1), [EMPTY]),
    ("edit folder each", lambda: client.edit_folder([ALICE_PEER, GROUP_PEER], [0, 1]), [EMPTY]),
    ("edit folder one", lambda: client.edit_folder(CHAN_PEER, 0), [EMPTY]),
    ("edit folder unpack", lambda: client.edit_folder(unpack=1), [EMPTY]),
    ("delete channel", lambda: client.delete_dialog(GROUP_PEER), [EMPTY]),
    ("delete chat", lambda: client.delete_dialog(BASIC_PEER, revoke=True),
     [WHO, t.messages.AffectedHistory(pts=3, pts_count=1, offset=0)]),
    ("delete chat gone", lambda: client.delete_dialog(BASIC_PEER),
     [rpc(400, "PEER_ID_INVALID"), t.messages.AffectedHistory(pts=3, pts_count=1, offset=0)]),
    ("delete deactivated", lambda: client.delete_dialog(OLD), [t.messages.AffectedHistory(pts=3, pts_count=1, offset=0)]),
    ("delete user", lambda: client.delete_dialog(BOB_PEER, revoke=True),
     [t.messages.AffectedHistory(pts=4, pts_count=1, offset=0)]),

    ("participants channel", lambda: client.get_participants(GROUP_PEER), [CHANNEL_PARTICIPANTS, NO_PARTICIPANTS]),
    ("participants search", lambda: client.get_participants(GROUP_PEER, search="ali"),
     [t.channels.ChannelParticipants(count=40, participants=[], chats=[], users=[]),
      t.channels.ChannelParticipants(count=1, participants=CHANNEL_PARTICIPANTS.participants[:1], chats=[],
                                     users=[ALICE]),
      NO_PARTICIPANTS]),
    ("participants admins", lambda: client.get_participants(GROUP_PEER, filter=t.ChannelParticipantsAdmins),
     [t.channels.ChannelParticipants(count=40, participants=[], chats=[], users=[]), CHANNEL_PARTICIPANTS,
      NO_PARTICIPANTS]),
    ("participants kicked search", lambda: client.get_participants(GROUP_PEER, search="bo",
                                                                   filter=t.ChannelParticipantsKicked),
     [t.channels.ChannelParticipants(count=40, participants=[], chats=[], users=[]), CHANNEL_PARTICIPANTS,
      NO_PARTICIPANTS]),
    ("participants limit", lambda: client.get_participants(GROUP_PEER, limit=2), [CHANNEL_PARTICIPANTS]),
    ("participants total", lambda: client.get_participants(GROUP_PEER, limit=0), [full_channel()]),
    ("participants chat", lambda: client.get_participants(BASIC_PEER), [full_chat(CHAT_PARTICIPANTS)]),
    ("participants chat search", lambda: client.get_participants(BASIC_PEER, search="BO"), [full_chat(CHAT_PARTICIPANTS)]),
    ("participants chat forbidden", lambda: client.get_participants(BASIC_PEER),
     [full_chat(t.ChatParticipantsForbidden(chat_id=42))]),
    ("participants user", lambda: client.get_participants(BOB_PEER), [[BOB]]),

    ("admin log", lambda: client.get_admin_log(GROUP_PEER), [LOG]),
    ("admin log filtered", lambda: client.get_admin_log(GROUP_PEER, 2, search="x", admins=ALICE_PEER, join=True,
                                                        ban=True, restrict=True, max_id=100, min_id=1),
     [admin_log(LOG.events[:2])]),
    ("admin log paged", lambda: client.get_admin_log(GROUP_PEER, 101),
     [admin_log([event(1000 - i, t.ChannelAdminLogEventActionParticipantJoin()) for i in range(100)]),
      admin_log(LOG.events[:1])]),

    ("photos user", lambda: client.get_profile_photos(ALICE_PEER), [t.photos.Photos(photos=[PHOTO, PHOTO2], users=[])]),
    ("photos user slice", lambda: client.get_profile_photos(ALICE_PEER, offset=1, max_id=9),
     [t.photos.PhotosSlice(count=3, photos=[PHOTO2], users=[])]),
    ("photos user total", lambda: client.get_profile_photos(ALICE_PEER, 0),
     [t.photos.PhotosSlice(count=3, photos=[PHOTO], users=[])]),
    ("photos channel", lambda: client.get_profile_photos(GROUP_PEER), [
        t.messages.ChannelMessages(pts=1, count=2, messages=[
            service(40, group, t.MessageActionChatEditPhoto(photo=PHOTO)),
            service(39, group, t.MessageActionChatEditPhoto(photo=PHOTO2))], topics=[], chats=[GROUP], users=[]),
        full_channel(photo=PHOTO)]),
    ("photos chat", lambda: client.get_profile_photos(BASIC_PEER), [
        t.messages.Messages(messages=[service(41, basic, t.MessageActionChatEditPhoto(photo=PHOTO2)),
                                      msg(40, basic, "not a photo")], topics=[], chats=[BASIC], users=[])]),

    ("action cancel", lambda: client.action(GROUP_PEER, "cancel"), [True]),

    ("edit admin megagroup", lambda: client.edit_admin(GROUP_PEER, BOB_PEER, post_messages=True, ban_users=True),
     [t.messages.Chats(chats=[GROUP]), EMPTY]),
    ("edit admin megagroup cached", lambda: client.edit_admin(GROUP_PEER, BOB_PEER, edit_messages=True, is_admin=True),
     [EMPTY]),
    ("edit admin channel", lambda: client.edit_admin(CHAN_PEER, ALICE_PEER, is_admin=True, title="Ed",
                                                     post_messages=True, add_admins=False),
     [t.messages.Chats(chats=[CHAN]), EMPTY]),
    # Without is_admin, Telethon's basic-group branch fails on Python 3.13+ (locals() in a generator).
    ("edit admin chat", lambda: client.edit_admin(BASIC_PEER, BOB_PEER, ban_users=True, is_admin=True), [True]),
    ("edit admin chat demote", lambda: client.edit_admin(BASIC_PEER, BOB_PEER, is_admin=False), [True]),
    ("edit permissions default", lambda: client.edit_permissions(GROUP_PEER, send_messages=False, send_gifs=False),
     [EMPTY]),
    ("edit permissions user", lambda: client.edit_permissions(GROUP_PEER, BOB_PEER, D, send_media=False,
                                                              embed_link_previews=False), [EMPTY]),
    ("kick chat", lambda: client.kick_participant(BASIC_PEER, BOB_PEER), [WHO]),
    ("kick channel", lambda: client.kick_participant(GROUP_PEER, BOB_PEER), [KICKED, EMPTY]),
    ("kick self", lambda: client.kick_participant(GROUP_PEER, "me"), [EMPTY]),

    ("permissions channel", lambda: client.get_permissions(GROUP_PEER, BOB_PEER), [t.messages.Chats(chats=[GROUP]), t.channels.ChannelParticipant(
        participant=t.ChannelParticipantAdmin(user_id=12, promoted_by=11, date=D, admin_rights=ADMIN), chats=[],
        users=[BOB])]),
    ("permissions chat", lambda: client.get_permissions(BASIC_PEER, ALICE_PEER), [t.messages.Chats(chats=[BASIC]),
                                                                                  full_chat(CHAT_PARTICIPANTS)]),
    ("permissions chat self", lambda: client.get_permissions(BASIC_PEER, "me"), [t.messages.Chats(chats=[BASIC]),
                                                                                 full_chat(CHAT_PARTICIPANTS)]),
    ("permissions default", lambda: client.get_permissions(GROUP_PEER), [t.messages.Chats(chats=[GROUP]),
                                                                         full_channel()]),
    ("permissions default chat", lambda: client.get_permissions(BASIC_PEER), [
        t.messages.Chats(chats=[BASIC]), full_chat(CHAT_PARTICIPANTS, chats=[t.Chat(
            id=42, title="Basic", photo=t.ChatPhotoEmpty(), participants_count=3, date=D, version=1,
            default_banned_rights=t.ChatBannedRights(until_date=None, send_polls=True))])]),
    ("permissions user", lambda: client.get_permissions(BOB_PEER), [[BOB]]),

    ("stats message", lambda: client.get_stats(CHAN_PEER, 6), [STATS]),
    ("stats migrate", lambda: client.get_stats(CHAN_PEER), [rpc(303, "STATS_MIGRATE_4"), STATS]),
    ("stats megagroup", lambda: client.get_stats(GROUP_PEER), [rpc(400, "BROADCAST_REQUIRED"), STATS]),
    ("stats megagroup migrate", lambda: client.get_stats(GROUP_PEER, 7), [rpc(303, "STATS_MIGRATE_4"), STATS]),
]


def decoded(obj):
    """The object as Telethon reads it off the wire (flags False rather than None)."""
    return BinaryReader(bytes(obj)).tgread_object()


def wire(answer):
    """An answer as the fixture holds it, for Ruby: hex, a list of hexes, a bool, or an error."""
    if answer is True or answer is False:
        return answer
    if isinstance(answer, tuple):
        return list(answer)
    if isinstance(answer, list):
        return ["list"] + [bytes(a).hex() for a in answer]
    return bytes(answer).hex()


def live(answer):
    if answer is True or answer is False:
        return answer
    if isinstance(answer, list):
        return [decoded(a) for a in answer]
    return decoded(answer)


sent = []
queue = []


async def fake_call(sender, request, ordered=False, flood_sleep_threshold=None):
    await request.resolve(client, utils)  # what Telethon's own _call does first
    sent.append("home " + bytes(request).hex())
    return answer(request)


def answer(request):
    item = queue.pop(0)
    if isinstance(item, tuple):
        raise errors.rpc_message_to_error(t.RpcError(error_code=item[1], error_message=item[2]), request)
    return live(item)


class Borrowed:
    def __init__(self, dc):
        self.dc = dc

    async def send(self, request):
        sent.append("dc%d %s" % (self.dc, bytes(request).hex()))
        return answer(request)


async def borrow(dc):
    return Borrowed(dc)


async def give_back(sender):
    pass


client._call = fake_call
client._sender = object()
client._borrow_exported_sender = borrow
client._return_exported_sender = give_back

real_sleep = asyncio.sleep


async def no_sleep(delay, result=None):
    await real_sleep(0)
    return result


# ---- what the answers say ----

def describe(value):
    if value is None or value is True or value is False or isinstance(value, (int, str)):
        return [py(value)]
    if isinstance(value, Dialog):
        d = value
        return ["dialog id=%s name=%s pinned=%s folder=%s archived=%s date=%s unread=%s message=%s input=%s draft=%s" % (
            py(d.id), py(d.name), py(d.pinned), py(d.folder_id), py(d.archived), py(ts(d.date)), py(d.unread_count),
            py(d.message.id if d.message else None), bytes(d.input_entity).hex(), py(d.draft.text))]
    if isinstance(value, Draft):
        return ["draft entity=%s text=%s raw=%s date=%s preview=%s reply_to=%s empty=%s" % (
            py(utils.get_peer_id(value.entity) if value.entity else None), py(value.text), py(value.raw_text),
            py(ts(value.date)), py(value.link_preview), py(value.reply_to_msg_id), py(value.is_empty))]
    if isinstance(value, t.User):
        p = getattr(value, "participant", "unset")
        return ["user id=%d participant=%s" % (value.id, "unset" if p == "unset" else
                                               ("None" if p is None else bytes(p).hex()))]
    if isinstance(value, AdminLogEvent):
        e = value
        flags = [n for n in ADMIN_LOG_FLAGS if getattr(e, n)]
        return ["event id=%d date=%s user=%s input_user=%s flags=%s" % (
            e.id, py(ts(e.date)), py(e.user_id), bytes(e.input_user).hex(), ",".join(flags)),
            "old=%s" % " ".join(describe(e.old)), "new=%s" % " ".join(describe(e.new))]
    if isinstance(value, (t.Message, t.MessageService)):
        return ["message id=%d chat=%s sender=%s text=%s out=%s" % (
            value.id, py(value.chat_id), py(value.sender_id), py(value.text), py(value.out))]
    if isinstance(value, ParticipantPermissions):
        return ["permissions " + " ".join("%s=%s" % (n, py(getattr(value, n))) for n in PERMISSION_NAMES)]
    if isinstance(value, dict):
        return ["dict %d" % len(value)]
    if isinstance(value, list):
        out = []
        for v in value:
            out.extend(describe(v))
        if getattr(value, "total", "none") != "none":
            out.append("total=%s" % py(value.total))
        return out
    return [type(value).__name__ + " " + bytes(value).hex()]


ADMIN_LOG_FLAGS = [
    "changed_about", "changed_title", "changed_username", "changed_photo", "changed_sticker_set", "changed_message",
    "deleted_message", "changed_admin", "changed_restrictions", "changed_invites", "changed_location", "joined",
    "joined_invite", "left", "changed_hide_history", "changed_signatures", "changed_pin",
    "changed_default_banned_rights", "stopped_poll", "started_group_call", "discarded_group_call", "user_muted",
    "user_unmutted", "changed_call_settings", "changed_history_ttl", "deleted_exported_invite",
    "edited_exported_invite", "revoked_exported_invite", "joined_by_invite", "changed_user_volume"]
PERMISSION_NAMES = ["is_admin", "is_creator", "has_default_permissions", "is_banned", "has_left", "add_admins",
                    "ban_users", "pin_messages", "invite_users", "delete_messages", "edit_messages", "post_messages",
                    "change_info", "anonymous", "manage_call"]


async def run_cases():
    cases = []
    for name, fn, answers in CASES:
        del sent[:]
        queue[:] = list(answers)
        asyncio.sleep = no_sleep if name.startswith("kick") else real_sleep
        try:
            result = fn()
            if asyncio.iscoroutine(result):
                result = await result
        finally:
            asyncio.sleep = real_sleep
        assert not queue, (name, queue)
        cases.append([name, [wire(a) for a in answers], list(sent), describe(result)])
    return cases


async def run_action():
    """client.action as a context manager: one typing request, then a cancel on the way out."""
    del sent[:]
    queue[:] = [True, True]
    async with client.action(GROUP_PEER, "typing", delay=100):
        await real_sleep(0.05)
    await real_sleep(0.05)
    return ["action typing", [True, True], list(sent), ["None"]]


async def main():
    cases = await run_cases()
    cases.append(await run_action())
    return cases


call_cases = asyncio.run(main())

PARTICIPANTS = [
    ("channel creator", t.ChannelParticipantCreator(user_id=11, admin_rights=t.ChatAdminRights(), rank=""), False),
    ("channel admin", t.ChannelParticipantAdmin(user_id=12, promoted_by=11, date=D, admin_rights=ADMIN), False),
    ("channel admin all", t.ChannelParticipantAdmin(user_id=12, promoted_by=11, date=D, admin_rights=t.ChatAdminRights(
        change_info=True, post_messages=True, edit_messages=True, delete_messages=True, ban_users=True,
        invite_users=True, pin_messages=True, add_admins=True, anonymous=True, manage_call=True)), False),
    ("channel member", t.ChannelParticipant(user_id=12, date=D), False),
    ("channel self", t.ChannelParticipantSelf(user_id=SELF_ID, inviter_id=11, date=D), False),
    ("channel banned", t.ChannelParticipantBanned(peer=user(12), kicked_by=11, date=D,
                                                  banned_rights=t.ChatBannedRights(until_date=None, view_messages=True)), False),
    ("channel left", t.ChannelParticipantLeft(peer=user(12)), False),
    ("chat creator", t.ChatParticipantCreator(user_id=11), True),
    ("chat admin", t.ChatParticipantAdmin(user_id=12, inviter_id=11, date=D), True),
    ("chat member", t.ChatParticipant(user_id=12, inviter_id=11, date=D), True),
]
permission_cases = []
for name, participant, chat in PARTICIPANTS:
    p = ParticipantPermissions(decoded(participant), chat)
    permission_cases.append([name, bytes(participant).hex(), chat, describe(p)])


def rb(value):
    if value is None:
        return "nil"
    if value is True:
        return "true"
    if value is False:
        return "false"
    if isinstance(value, int):
        return repr(value)
    if isinstance(value, str):
        out = value.replace("\\", "\\\\").replace('"', '\\"').replace("#", "\\#").replace("\n", "\\n") \
                   .replace("\t", "\\t")
        return '"' + out + '"'
    if isinstance(value, (list, tuple)):
        return "[" + ", ".join(rb(v) for v in value) + "]"
    raise TypeError(type(value))


with open(OUT, "w") as out:
    out.write("# Generated by tools/oracle/telethon_chats.py with Telethon %s, commit\n" % telethon.__version__)
    out.write("# %s of https://codeberg.org/Lonami/Telethon. Do not edit; run `rake oracle`.\n" % COMMIT)
    out.write("module TelethonChats\n")
    out.write("  SELF_ID = %d\n" % SELF_ID)
    for const, cases in (("CALLS", call_cases), ("PERMISSIONS", permission_cases)):
        out.write("  %s = [\n" % const)
        for case in cases:
            out.write("    %s,\n" % rb(case))
        out.write("  ].freeze\n")
    out.write("  ENTITIES = {\n")
    for name, entity in (("alice", ALICE), ("bob", BOB), ("me", ME), ("chan", CHAN), ("group", GROUP),
                         ("basic", BASIC), ("old", OLD)):
        out.write("    %s => %s,\n" % (rb(name), rb(bytes(entity).hex())))
    out.write("  }.freeze\n")
    out.write("end\n")
print("wrote", OUT)
