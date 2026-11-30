"""Writes test/fixtures/telethon_objects.rb: what Telethon's parse modes and custom objects make of fixed inputs.

- MARKDOWN and HTML: Telethon's extensions/markdown.py and html.py on a corpus of texts, both ways.
- MESSAGES: TL messages given to Telethon's custom Message (with _finish_init's users and chats), and
  what its properties, File, Forward and the rest say.
- DIALOGS: messages.dialogs entries given to custom Dialog and Draft.
- CALLS: client methods (send_message, edit_message, forward_messages, pin, read) with Telethon's
  _call replaced: the request each sends (and the random ids it drew), and what it answers for a
  scripted reply.

test/objects_parity_test.rb does the same with the port and must print the same lines. TL values
travel as Telethon's bytes.

Run with `rake oracle`, which pins Telethon to the commit data/api.tl was copied from.
"""
import asyncio
import datetime
import mimetypes
import os
import sys

COMMIT = sys.argv[1]
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "test", "fixtures", "telethon_objects.rb")

# Telethon's File.ext asks mimetypes; only its built-in table, not this machine's mime.types files.
mimetypes.init(files=[])

import telethon  # noqa: E402
from telethon import TelegramClient, helpers  # noqa: E402
from telethon.extensions import markdown, html, BinaryReader  # noqa: E402
from telethon.tl import types as t, functions as f  # noqa: E402
from telethon.tl.custom import Message, Dialog  # noqa: E402

D = datetime.datetime(2026, 11, 29, 12, 0, tzinfo=datetime.timezone.utc)
SELF_ID = 419363983


def ts(value):
    return int(value.timestamp()) if isinstance(value, datetime.datetime) else value


def py(value):
    """How the Ruby test prints a value: Python's repr for str, None/True/False, lists."""
    if value is None or value is True or value is False:
        return repr(value)
    if isinstance(value, datetime.datetime):
        return str(ts(value))
    if isinstance(value, (list, tuple)):
        return "[" + ", ".join(py(v) for v in value) + "]"
    if isinstance(value, str):
        return "'" + value.replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n") + "'"
    return str(value)


def hexes(objects):
    return [bytes(o).hex() for o in objects or []]


# ---- parse modes ----

MD_TEXTS = [
    "hello", "", "**bold**", "a **b** c", "**unclosed", "****", "__it__ and ~~st~~", "`co**de**`",
    "```py\ncode```", "```\npre block```", "[link](https://x.y)", "[a](tg://user?id=11)", "  spaced **b**  ",
    "\U0001F61C **emoji \U0001F61C** x", "**a __b__ c**", "[](empty)", "x [y]z (w)", "a]b(c)", "``",
    "**\U0001F61C**", "\u9053\u5834 __\u65e5\u672c__", "\n\n**x**\n", "[**bold link**](http://a)",
    "**a [b](c) d**", "~~~", "[x](y", "mixed `a` **b** `c`", "tab\t**x**\t", "\u00a0nbsp **x**\u3000",
    "**a** **b**", "__**both**__", "`a` `b` ```c```", "[a](b) [c](d)", "**x\U0001F61C y**z",
]

HTML_TEXTS = [
    "<b>b</b>", "<strong>s</strong> <em>e</em> <i>i</i> <u>u</u> <s>s</s> <del>d</del>", "<code>c</code>",
    "<pre>p</pre>", '<pre><code class="language-python">x = 1</code></pre>', '<a href="https://x">x</a>',
    '<a href="mailto:a@b.c">mail</a>', "<a href='tg://user?id=11'>u</a>", "<a>no href</a>",
    "<blockquote>q</blockquote>", "<blockquote expandable>q</blockquote>",
    '<tg-emoji emoji-id="5368324170671202286">\U0001F44D</tg-emoji>',
    "a &amp; b &lt; c &gt; d &quot;e&quot; &#39;f&#39; &#x263A; <b>x</b>", "<b>bold <i>both</i></b>",
    "<b>a<b>nested</b>b</b>", "  <b> spaced </b>  ", "\U0001F61C <b>\U0001F61C</b> x", "1 < 2 and 3 > 2",
    "<br>line<br/>", "<!-- comment -->text", "<p>para</p>", "<b>unclosed", "</b>stray close", "<B>upper</B>",
    '<a href="x" >sp</a>', '<span class="tg-spoiler">sp</span>', "&nbsp;x", "<b>\u9053\u5834</b>",
    "<b>a</b><i>b</i>", "<u><b>x</b> y</u>", "<code>a &lt;b&gt;</code>", "<pre>\n  block\n</pre>",
]


def ent(cls, offset, length, **kw):
    return cls(offset=offset, length=length, **kw)


UNPARSE = [
    ("plain", "hello", []),
    ("bold", "hello world", [ent(t.MessageEntityBold, 6, 5)]),
    ("two", "ab cd", [ent(t.MessageEntityItalic, 0, 2), ent(t.MessageEntityCode, 3, 2)]),
    ("same span", "xyz", [ent(t.MessageEntityBold, 0, 3), ent(t.MessageEntityItalic, 0, 3)]),
    ("nested", "abcdef", [ent(t.MessageEntityBold, 0, 6), ent(t.MessageEntityItalic, 2, 2)]),
    ("emoji", "\U0001F61C hi \U0001F61C", [ent(t.MessageEntityBold, 3, 2), ent(t.MessageEntityStrike, 6, 2)]),
    ("mid surrogate", "x\U0001F61Cy", [ent(t.MessageEntityBold, 2, 2)]),
    ("text url", "go here", [ent(t.MessageEntityTextUrl, 3, 4, url="https://e.x/?a=1&b=\"2\"")]),
    ("mention", "hi Al", [ent(t.MessageEntityMentionName, 3, 2, user_id=11)]),
    ("pre", "code", [ent(t.MessageEntityPre, 0, 4, language="rb")]),
    ("url and mail", "https://a.b x@y.z", [ent(t.MessageEntityUrl, 0, 11), ent(t.MessageEntityEmail, 12, 5)]),
    ("custom emoji", "\U0001F44D!", [ent(t.MessageEntityCustomEmoji, 0, 2, document_id=5368324170671202286)]),
    ("quote", "q1 q2", [ent(t.MessageEntityBlockquote, 0, 2), ent(t.MessageEntityBlockquote, 3, 2, collapsed=True)]),
    ("underline", "<u> & 'x'", [ent(t.MessageEntityUnderline, 0, 3)]),
    ("hashtag", "#tag", [ent(t.MessageEntityHashtag, 0, 4)]),
    ("cjk", "\u9053\u5834\u65e5\u672c", [ent(t.MessageEntityBold, 1, 2)]),
]


def parse_case(mode, text):
    out, entities = mode.parse(text)
    return [text, out, hexes(entities)]


markdown_cases = [parse_case(markdown, s) for s in MD_TEXTS]
html_cases = [parse_case(html, s) for s in HTML_TEXTS]
unparse_cases = []
for name, text, entities in UNPARSE:
    unparse_cases.append([name, text, hexes(entities), markdown.unparse(text, entities), html.unparse(text, entities)])
for cases in (markdown_cases, html_cases):
    for text, out, hexed in cases:
        entities = [BinaryReader(bytes.fromhex(h)).tgread_object() for h in hexed]
        unparse_cases.append(["round trip " + repr(text), out or "", hexed, markdown.unparse(out, entities),
                              html.unparse(out, entities)])

# ---- messages ----

client = TelegramClient(None, 1, "1")
client._mb_entity_cache.set_self_user(SELF_ID, False, 8)

ALICE = t.User(id=11, access_hash=5, first_name="Alice", last_name="K", username="alice")
BOB = t.User(id=12, access_hash=6, first_name="Bob")
BOT = t.User(id=13, access_hash=7, first_name="Helper", bot=True, bot_info_version=1, username="helperbot")
ME = t.User(id=SELF_ID, access_hash=8, first_name="Me", is_self=True)
CHAN = t.Channel(id=500, title="Chan", photo=t.ChatPhotoEmpty(), date=D, access_hash=77, broadcast=True)
GROUP = t.Channel(id=600, title="Group", photo=t.ChatPhotoEmpty(), date=D, access_hash=88, megagroup=True)
LINKED = t.Channel(id=700, title="Comments", photo=t.ChatPhotoEmpty(), date=D, access_hash=99, megagroup=True)
BASIC = t.Chat(id=42, title="Basic", photo=t.ChatPhotoEmpty(), participants_count=3, date=D, version=1)
USERS = [ALICE, BOB, BOT, ME]
CHATS = [CHAN, GROUP, LINKED, BASIC]

chan = t.PeerChannel(channel_id=500)
group = t.PeerChannel(channel_id=600)
basic = t.PeerChat(chat_id=42)


def user(uid):
    return t.PeerUser(user_id=uid)


def doc(attributes, mime="application/octet-stream", size=1234):
    return t.Document(id=1, access_hash=2, file_reference=b"r", date=D, mime_type=mime, size=size, dc_id=2,
                      attributes=attributes)


PHOTO = t.Photo(id=3, access_hash=4, file_reference=b"r", date=D, dc_id=2, sizes=[
    t.PhotoStrippedSize(type="i", bytes=b"\x01\x02\x03\x04"), t.PhotoSize(type="m", w=320, h=240, size=9000),
    t.PhotoSizeProgressive(type="y", w=1280, h=960, sizes=[1000, 5000, 40000])])

MESSAGES = [
    ("group text", t.Message(id=1, peer_id=group, date=D, message="hi bold \U0001F61C link", from_id=user(11),
                             entities=[t.MessageEntityBold(3, 4), t.MessageEntityTextUrl(11, 4, url="https://x")])),
    ("private incoming", t.Message(id=2, peer_id=user(12), date=D, message="hey")),
    ("private outgoing", t.Message(id=3, peer_id=user(12), date=D, message="yo", out=True)),
    ("saved", t.Message(id=4, peer_id=user(SELF_ID), date=D, message="note", from_id=user(SELF_ID))),
    ("saved forward", t.Message(id=5, peer_id=user(SELF_ID), date=D, message="fw", from_id=user(SELF_ID),
                                fwd_from=t.MessageFwdHeader(date=D, from_id=user(11)))),
    ("channel post", t.Message(id=6, peer_id=chan, date=D, message="news", post=True, views=10, forwards=1,
                               replies=t.MessageReplies(replies=2, replies_pts=1, comments=True, channel_id=700))),
    ("forward from channel", t.Message(id=7, peer_id=group, date=D, message="fwd", from_id=user(12),
                                       fwd_from=t.MessageFwdHeader(date=D, from_id=chan, channel_post=6,
                                                                   post_author="Ed"))),
    ("forward hidden", t.Message(id=8, peer_id=group, date=D, message="fwd", from_id=user(12),
                                 fwd_from=t.MessageFwdHeader(date=D, from_name="Hidden"))),
    ("photo", t.Message(id=9, peer_id=group, date=D, message="pic", from_id=user(11),
                        media=t.MessageMediaPhoto(photo=PHOTO))),
    ("document", t.Message(id=10, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaDocument(
        document=doc([t.DocumentAttributeFilename("report.pdf")], "application/pdf", 777)))),
    ("unknown mime", t.Message(id=11, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaDocument(
        document=doc([t.DocumentAttributeFilename("data.xyz")], "application/x-weird")))),
    ("video", t.Message(id=12, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaDocument(
        document=doc([t.DocumentAttributeVideo(duration=12.5, w=640, h=480), t.DocumentAttributeFilename("v.mp4")],
                     "video/mp4")))),
    ("round", t.Message(id=13, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaDocument(
        document=doc([t.DocumentAttributeVideo(duration=3, w=240, h=240, round_message=True)], "video/mp4")))),
    ("voice", t.Message(id=14, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaDocument(
        document=doc([t.DocumentAttributeAudio(duration=4, voice=True)], "audio/ogg")))),
    ("song", t.Message(id=15, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaDocument(
        document=doc([t.DocumentAttributeAudio(duration=200, title="Song", performer="Band")], "audio/mpeg")))),
    ("sticker", t.Message(id=16, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaDocument(
        document=doc([t.DocumentAttributeImageSize(w=512, h=512),
                      t.DocumentAttributeSticker(alt="\U0001F600", stickerset=t.InputStickerSetEmpty())],
                     "image/webp")))),
    ("gif", t.Message(id=17, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaDocument(
        document=doc([t.DocumentAttributeAnimated(), t.DocumentAttributeVideo(duration=2, w=100, h=80)],
                     "video/mp4")))),
    ("web preview", t.Message(id=18, peer_id=group, date=D, message="see https://x", from_id=user(11),
                              media=t.MessageMediaWebPage(webpage=t.WebPage(id=1, url="https://x", display_url="x",
                                                                            hash=0, photo=PHOTO)))),
    ("contact", t.Message(id=19, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaContact(
        phone_number="+1", first_name="C", last_name="", vcard="", user_id=0))),
    ("geo", t.Message(id=20, peer_id=group, date=D, message="", from_id=user(11),
                      media=t.MessageMediaGeo(geo=t.GeoPoint(long=1.5, lat=2.5, access_hash=0)))),
    ("venue", t.Message(id=21, peer_id=group, date=D, message="", from_id=user(11), media=t.MessageMediaVenue(
        geo=t.GeoPoint(long=1.5, lat=2.5, access_hash=0), title="V", address="A", provider="", venue_id="",
        venue_type=""))),
    ("dice", t.Message(id=22, peer_id=group, date=D, message="", from_id=user(11),
                       media=t.MessageMediaDice(value=4, emoticon="\U0001F3B2"))),
    ("add users", t.MessageService(id=23, peer_id=basic, date=D, from_id=user(11),
                                   action=t.MessageActionChatAddUser(users=[12, 13]))),
    ("delete user", t.MessageService(id=24, peer_id=basic, date=D, from_id=user(11),
                                     action=t.MessageActionChatDeleteUser(user_id=12))),
    ("chat photo", t.MessageService(id=25, peer_id=basic, date=D, from_id=user(11),
                                    action=t.MessageActionChatEditPhoto(photo=PHOTO))),
    ("migrate", t.MessageService(id=26, peer_id=basic, date=D, from_id=user(11),
                                 action=t.MessageActionChatMigrateTo(channel_id=600))),
    ("reply elsewhere", t.Message(id=27, peer_id=group, date=D, message="r", from_id=user(11), reply_to=t.MessageReplyHeader(
        reply_to_msg_id=5, reply_to_peer_id=chan, reply_from=t.MessageFwdHeader(date=D, from_id=user(12))))),
    ("reply", t.Message(id=28, peer_id=group, date=D, message="r", from_id=user(11),
                        reply_to=t.MessageReplyHeader(reply_to_msg_id=3))),
    ("via bot", t.Message(id=29, peer_id=group, date=D, message="inline", from_id=user(11), via_bot_id=13)),
    ("basic group", t.Message(id=30, peer_id=basic, date=D, message="plain", from_id=user(12),
                              entities=[t.MessageEntityCode(0, 5)])),
    ("unknown sender", t.Message(id=31, peer_id=group, date=D, message="who", from_id=user(99))),
    ("html chars", t.Message(id=32, peer_id=group, date=D, message="a<b> & c", from_id=user(11),
                             entities=[t.MessageEntityItalic(0, 1), t.MessageEntityMentionName(7, 1, user_id=11)])),
]


def pid(entity):
    from telethon import utils
    return None if entity is None else utils.get_peer_id(entity)


def describe_message(m):
    file = m.file
    files = "none" if file is None else "name=%s ext=%s mime=%s size=%s w=%s h=%s dur=%s title=%s perf=%s emoji=%s" % (
        py(file.name), py(file.ext), py(file.mime_type), py(file.size), py(file.width), py(file.height),
        py(file.duration), py(file.title), py(file.performer), py(file.emoji))
    fwd = m.forward
    fwds = "none" if fwd is None else "sender=%s chat=%s from_name=%s post=%s author=%s" % (
        py(fwd.sender_id), py(fwd.chat_id), py(fwd.from_name), py(fwd.channel_post), py(fwd.post_author))
    kinds = [k for k in ("photo", "document", "web_preview", "audio", "voice", "video", "video_note", "gif",
                         "sticker", "contact", "game", "geo", "invoice", "poll", "venue", "dice")
             if getattr(m, k) is not None]
    actions = None if m.action_entities is None else [pid(e) for e in m.action_entities]
    texts = [[type(e).__name__, s] for e, s in m.get_entities_text()]
    return [
        "id=%d chat=%s sender=%s out=%s private=%s group=%s channel=%s" % (
            m.id, py(m.chat_id), py(m.sender_id), py(m.out), py(m.is_private), py(m.is_group), py(m.is_channel)),
        "text=%s raw=%s reply=%s reply_to=%s" % (py(m.text), py(m.raw_text), py(m.is_reply), py(m.reply_to_msg_id)),
        "sender=%s chat=%s via=%s reply_chat=%s reply_sender=%s linked=%s actions=%s" % (
            py(pid(m.sender)), py(pid(m.chat)), py(pid(m.via_bot)), py(pid(m.reply_to_chat)),
            py(pid(m.reply_to_sender)), py(pid(getattr(m, "_linked_chat", None))), py(actions)),
        "kinds=%s" % ",".join(kinds),
        "file %s" % files,
        "forward %s" % fwds,
        "to_id=%s input_sender=%s input_chat=%s" % (
            bytes(m.to_id).hex(), bytes(m.input_sender).hex() if m.input_sender else "None",
            bytes(m.input_chat).hex() if m.input_chat else "None"),
        "entities_text=%s" % py(texts),
    ]


message_cases = []
def decoded(obj):
    """The object as Telethon reads it off the wire (flags False rather than None), as it meets them."""
    return BinaryReader(bytes(obj)).tgread_object()


entities_by_id = {pid(e): decoded(e) for e in USERS + CHATS}
for name, raw in MESSAGES:
    hexed = bytes(raw).hex()
    m = decoded(raw)
    m._finish_init(client, entities_by_id, None)
    message_cases.append([name, hexed, describe_message(m)])

# ---- dialogs ----

DIALOGS = [
    ("user with draft", t.Dialog(peer=user(11), top_message=1, read_inbox_max_id=0, read_outbox_max_id=0,
                                 unread_count=3, unread_mentions_count=1, unread_reactions_count=0, unread_poll_votes_count=0,
                                 notify_settings=t.PeerNotifySettings(), pinned=True,
                                 draft=t.DraftMessage(message="draft bold", date=D, no_webpage=True,
                                                      entities=[t.MessageEntityBold(6, 4)],
                                                      reply_to=t.InputReplyToMessage(reply_to_msg_id=9))),
     t.Message(id=1, peer_id=user(11), date=D, message="last")),
    ("archived channel", t.Dialog(peer=chan, top_message=6, read_inbox_max_id=0, read_outbox_max_id=0,
                                  unread_count=0, unread_mentions_count=0, unread_reactions_count=0, unread_poll_votes_count=0,
                                  notify_settings=t.PeerNotifySettings(), folder_id=1,
                                  draft=t.DraftMessageEmpty()),
     t.Message(id=6, peer_id=chan, date=D, message="news", post=True)),
    ("megagroup", t.Dialog(peer=group, top_message=7, read_inbox_max_id=0, read_outbox_max_id=0, unread_count=5,
                           unread_mentions_count=0, unread_reactions_count=2, unread_poll_votes_count=1, notify_settings=t.PeerNotifySettings()),
     None),
    ("basic", t.Dialog(peer=basic, top_message=30, read_inbox_max_id=0, read_outbox_max_id=0, unread_count=0,
                       unread_mentions_count=0, unread_reactions_count=0, unread_poll_votes_count=0, notify_settings=t.PeerNotifySettings()),
     t.Message(id=30, peer_id=basic, date=D, message="plain")),
    ("saved", t.Dialog(peer=user(SELF_ID), top_message=4, read_inbox_max_id=0, read_outbox_max_id=0, unread_count=0,
                       unread_mentions_count=0, unread_reactions_count=0, unread_poll_votes_count=0, notify_settings=t.PeerNotifySettings()),
     t.Message(id=4, peer_id=user(SELF_ID), date=D, message="note")),
]

dialog_cases = []
for name, raw, message in DIALOGS:
    message_hex = bytes(message).hex() if message else None
    if message is not None:
        message = decoded(message)
        message._finish_init(client, entities_by_id, None)
    d = Dialog(client, decoded(raw), entities_by_id, message)
    line = "id=%s name=%s pinned=%s folder=%s archived=%s date=%s unread=%s/%s/%s user=%s group=%s channel=%s input=%s" % (
        py(d.id), py(d.name), py(d.pinned), py(d.folder_id), py(d.archived), py(d.date), py(d.unread_count),
        py(d.unread_mentions_count), py(d.unread_reactions_count), py(d.is_user), py(d.is_group), py(d.is_channel),
        bytes(d.input_entity).hex())
    draft = "draft text=%s raw=%s date=%s preview=%s reply_to=%s empty=%s" % (
        py(d.draft.text), py(d.draft.raw_text), py(d.draft.date), py(d.draft.link_preview),
        py(d.draft.reply_to_msg_id), py(d.draft.is_empty))
    dialog_cases.append([name, bytes(raw).hex(), message_hex, [line, draft]])

# ---- client calls ----

client.session.process_entities(t.contacts.ResolvedPeer(peer=user(11), chats=[], users=[ALICE, BOB]))

answers = []


def answer_for(request):
    """The reply the Ruby test scripts as well (objects_parity_test.rb's answer_for)."""
    name = type(request).__name__
    if name == "SendMessageRequest" and isinstance(request.peer, t.InputPeerUser):
        return t.UpdateShortSentMessage(id=2000, pts=1, pts_count=1, date=D, out=True, entities=request.entities)
    if name in ("SendMessageRequest", "ForwardMessagesRequest", "SendMediaRequest"):
        rnds = request.random_id if isinstance(request.random_id, list) else [request.random_id]
        peer = t.PeerChannel(channel_id=request.peer.channel_id) if name != "ForwardMessagesRequest" else \
            t.PeerChannel(channel_id=request.to_peer.channel_id)
        updates = []
        for i, rnd in enumerate(rnds):
            mid = 1000 + i
            updates.append(t.UpdateMessageID(id=mid, random_id=rnd))
            text = getattr(request, "message", None) or "fwd %d" % i
            updates.append(t.UpdateNewChannelMessage(message=t.Message(
                id=mid, peer_id=peer, date=D, message=text, out=True, entities=getattr(request, "entities", None),
                from_id=user(SELF_ID)), pts=10 + i, pts_count=1))
        return t.Updates(updates=updates, users=[ME], chats=[GROUP], date=D, seq=0)
    if name == "EditMessageRequest":
        return t.Updates(updates=[t.UpdateEditChannelMessage(message=t.Message(
            id=request.id, peer_id=t.PeerChannel(channel_id=request.peer.channel_id), date=D, message=request.message,
            out=True, entities=request.entities, edit_date=D), pts=20, pts_count=1)], users=[], chats=[GROUP], date=D,
            seq=0)
    if name == "UpdatePinnedMessageRequest":
        if request.unpin:
            return t.Updates(updates=[], users=[], chats=[], date=D, seq=0)
        return t.Updates(updates=[t.UpdateNewChannelMessage(message=t.MessageService(
            id=3000, peer_id=t.PeerChannel(channel_id=request.peer.channel_id), date=D, out=True,
            from_id=user(SELF_ID), action=t.MessageActionPinMessage(),
            reply_to=t.MessageReplyHeader(reply_to_msg_id=request.id)), pts=30, pts_count=1)],
            users=[], chats=[GROUP], date=D, seq=0)
    if name in ("UnpinAllMessagesRequest", "ReadMentionsRequest"):
        return t.messages.AffectedHistory(pts=40, pts_count=1, offset=0)
    if name == "ReadHistoryRequest" and isinstance(request, f.channels.ReadHistoryRequest):
        return True
    if name == "ReadHistoryRequest":
        return t.messages.AffectedMessages(pts=41, pts_count=1)
    raise ValueError(name)


sent = []


async def fake_call(sender, request, ordered=False, flood_sleep_threshold=None):
    sent.append(request)
    return answer_for(request)


client._call = fake_call
client._sender = object()

GROUP_PEER = t.InputPeerChannel(channel_id=600, access_hash=88)
BOB_PEER = t.InputPeerUser(user_id=12, access_hash=6)


def describe_result(value):
    if value is None or value is True or value is False:
        return [py(value)]
    if isinstance(value, list):
        out = []
        for v in value:
            out.extend(describe_result(v))
        return out
    if isinstance(value, (t.Message, t.MessageService)):
        return describe_message(value)[:2]
    return [type(value).__name__]


CALLS = [
    ("send markdown", lambda: client.send_message(GROUP_PEER, "**hi** __there__ [x](https://e.x)")),
    ("send mention", lambda: client.send_message(GROUP_PEER, "hey [Alice](tg://user?id=11) and [nobody](tg://user?id=77)")),
    ("send html", lambda: client.send_message(GROUP_PEER, "<b>hi</b> <code>x</code>", parse_mode="html",
                                              link_preview=False, silent=True, reply_to=5)),
    ("send plain", lambda: client.send_message(GROUP_PEER, "**raw**", parse_mode=None)),
    ("send entities", lambda: client.send_message(GROUP_PEER, "given", formatting_entities=[t.MessageEntityItalic(0, 5)])),
    ("send private", lambda: client.send_message(BOB_PEER, "dm **b**")),
    ("edit", lambda: client.edit_message(GROUP_PEER, 10, "__new__ text")),
    ("edit html", lambda: client.edit_message(GROUP_PEER, 10, "<i>new</i>", parse_mode="html", link_preview=False)),
    ("forward", lambda: client.forward_messages(GROUP_PEER, [10, 11], t.InputPeerSelf())),
    ("pin", lambda: client.pin_message(GROUP_PEER, 10)),
    ("pin notify", lambda: client.pin_message(GROUP_PEER, 10, notify=True)),
    ("unpin", lambda: client.unpin_message(GROUP_PEER, 10)),
    ("unpin all", lambda: client.unpin_message(GROUP_PEER)),
    ("read channel", lambda: client.send_read_acknowledge(GROUP_PEER, max_id=10)),
    ("read user", lambda: client.send_read_acknowledge(BOB_PEER, max_id=10, clear_mentions=True)),
]


async def run_calls():
    cases = []
    for name, fn in CALLS:
        del sent[:]
        result = await fn()
        drawn = []
        for r in sent:
            rnd = getattr(r, "random_id", None)
            drawn.append(rnd if isinstance(rnd, list) else ([rnd] if rnd is not None else []))
        cases.append([name, [bytes(r).hex() for r in sent], drawn, describe_result(result)])
    return cases


call_cases = asyncio.run(run_calls())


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
    out.write("# Generated by tools/oracle/telethon_objects.py with Telethon %s, commit\n" % telethon.__version__)
    out.write("# %s of https://codeberg.org/Lonami/Telethon. Do not edit; run `rake oracle`.\n" % COMMIT)
    out.write("module TelethonObjects\n")
    out.write("  SELF_ID = %d\n" % SELF_ID)
    for const, cases in (("MARKDOWN", markdown_cases), ("HTML", html_cases), ("UNPARSE", unparse_cases),
                         ("MESSAGES", message_cases), ("DIALOGS", dialog_cases), ("CALLS", call_cases)):
        out.write("  %s = [\n" % const)
        for case in cases:
            out.write("    %s,\n" % rb(case))
        out.write("  ].freeze\n")
    out.write("  USERS = %s.freeze\n" % rb(hexes(USERS)))
    out.write("  CHATS = %s.freeze\n" % rb(hexes(CHATS)))
    out.write("end\n")
print("wrote", OUT)
