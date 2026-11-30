"""Writes test/fixtures/telethon_files.rb: what Telethon's file methods send, save and answer.

Each case is data: a client method, its arguments (TL objects as hex, messages with the users and
chats they came with, a directory, `bytes`, a progress callback) and the answers Telegram gives,
scripted in order. Telethon runs it with _call replaced, in a fresh directory, and the case records the
requests it sent (and to which data center), what it answered, the files it wrote (path relative to
the directory, sha256 of the content) and the progress it reported. test/files_parity_test.rb runs
the same data through the port.

Run with `rake oracle`, which pins Telethon to the commit data/api.tl was copied from.
"""
import asyncio
import datetime
import hashlib
import mimetypes
import os
import sys
import tempfile

COMMIT = sys.argv[1]
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "test", "fixtures", "telethon_files.rb")

# As lib/telethon/mime.rb: Python's own table, not this machine's mime.types files.
mimetypes.init(files=[])

import telethon  # noqa: E402
from telethon import TelegramClient, utils, errors  # noqa: E402
from telethon.extensions import BinaryReader  # noqa: E402
from telethon.tl import types as t  # noqa: E402
from telethon.tl.custom import Message  # noqa: E402

D = datetime.datetime(2026, 11, 29, 12, 0, tzinfo=datetime.timezone.utc)
SELF_ID = 419363983
HOME_DC = 2

client = TelegramClient(None, 1, "1")
client._mb_entity_cache.set_self_user(SELF_ID, False, 8)
client.session.set_dc(HOME_DC, "149.154.167.51", 443)


def decoded(obj):
    """The object as Telethon reads it off the wire (flags False rather than None)."""
    return BinaryReader(bytes(obj)).tgread_object()


# ---- what the cases download ----

ALICE = t.User(id=11, access_hash=5, first_name="Alice", username="alice",
               photo=t.UserProfilePhoto(photo_id=9, dc_id=4))
BOB = t.User(id=12, access_hash=6, first_name="Bob")
CAROL = t.User(id=13, access_hash=7, first_name="", photo=t.UserProfilePhoto(photo_id=10, dc_id=2))
CHAN = t.Channel(id=500, title="Chan", photo=t.ChatPhoto(photo_id=20, dc_id=2), date=D, access_hash=77,
                 broadcast=True)
ME = t.User(id=SELF_ID, access_hash=8, first_name="Me", is_self=True,
            photo=t.UserProfilePhoto(photo_id=30, dc_id=2))
alice = t.PeerUser(user_id=11)

STRIPPED = bytes([1, 40, 30]) + b"stripped-body"
PHOTO = t.Photo(id=3, access_hash=4, file_reference=b"r", date=D, dc_id=2, sizes=[
    t.PhotoStrippedSize(type="i", bytes=STRIPPED),
    t.PhotoSize(type="x", w=800, h=600, size=20),
    t.PhotoSize(type="m", w=320, h=240, size=10),
    t.PhotoSizeProgressive(type="y", w=1280, h=960, sizes=[5, 30]),
    t.PhotoPathSize(type="j", bytes=b"path"),
])
PHOTO_CACHED = t.Photo(id=5, access_hash=6, file_reference=b"s", date=D, dc_id=2, sizes=[
    t.PhotoCachedSize(type="c", w=10, h=10, bytes=b"cached-jpeg")])
PHOTO_VIDEO = t.Photo(id=7, access_hash=8, file_reference=b"v", date=D, dc_id=2,
                      sizes=[t.PhotoSize(type="x", w=800, h=600, size=20)],
                      video_sizes=[t.VideoSize(type="u", w=800, h=800, size=40)])
CHAN_PHOTO = t.Photo(id=21, access_hash=22, file_reference=b"c", date=D, dc_id=2,
                     sizes=[t.PhotoSize(type="a", w=160, h=160, size=8), t.PhotoSize(type="c", w=640, h=640, size=50)])


def doc(did, mime, attrs, size=10, thumbs=None, ref=b"d"):
    return t.Document(id=did, access_hash=did * 10, file_reference=ref, date=D, mime_type=mime, size=size, dc_id=2,
                      attributes=attrs, thumbs=thumbs)


NAMED = doc(40, "application/pdf", [t.DocumentAttributeFilename(file_name="report.pdf")])
NO_EXT = doc(41, "application/pdf", [t.DocumentAttributeFilename(file_name="notes")])
SONG = doc(42, "audio/mpeg", [t.DocumentAttributeAudio(duration=1, performer="P", title="T")])
TITLED = doc(43, "audio/mpeg", [t.DocumentAttributeAudio(duration=1, title="Only Title"),
                                t.DocumentAttributeFilename(file_name="file.mp3")])
VOICE = doc(44, "audio/ogg", [t.DocumentAttributeAudio(duration=1, voice=True)])
OCTET = doc(45, "application/octet-stream", [])
VIDEO = doc(46, "video/mp4", [t.DocumentAttributeVideo(duration=1, w=1, h=1),
                              t.DocumentAttributeFilename(file_name="../clip")])
STICKER = doc(47, "application/x-tgsticker", [t.DocumentAttributeSticker(alt="x", stickerset=t.InputStickerSetEmpty())])
THUMBED = doc(48, "image/png", [t.DocumentAttributeFilename(file_name="pic.png")],
              thumbs=[t.PhotoSize(type="m", w=90, h=90, size=7), t.PhotoStrippedSize(type="i", bytes=STRIPPED)])
BIG = doc(49, "application/zip", [t.DocumentAttributeFilename(file_name="big.zip")], size=9000)
EMPTY_DOC = doc(50, "text/plain", [t.DocumentAttributeFilename(file_name="empty.txt")], size=0)
DOTS = doc(51, "text/plain", [t.DocumentAttributeFilename(file_name=".."), t.DocumentAttributeFilename(file_name="b.txt")])


def msg(mid, media, peer=alice, **kw):
    return t.Message(id=mid, peer_id=peer, date=D, message="", media=media, **kw)


def file_part(data):
    return t.upload.File(type=t.storage.FilePartial(), mtime=0, bytes=data)


def rpc(code, message):
    return ("error", code, message)


def chunk(n, fill):
    return bytes([fill]) * n


# Arguments: ("tl", obj), ("msg", message, entities), "DIR" (the case's directory), "DIR/<name>" (a path
# in it), "BYTES" (Python's bytes, the port's :bytes), "PROGRESS" (a callback that records), and plain
# values.
def m(message, *entities):
    return ("msg", message, list(entities))


def tl(obj):
    return ("tl", obj)


MESSAGES = t.messages.Messages(messages=[msg(7, t.MessageMediaDocument(document=doc(
    40, "application/pdf", [t.DocumentAttributeFilename(file_name="report.pdf")], ref=b"fresh")))], chats=[],
                               users=[ALICE], topics=[])
FULL_CHAN = t.messages.ChatFull(full_chat=t.ChannelFull(
    id=500, about="", read_inbox_max_id=0, read_outbox_max_id=0, unread_count=0, chat_photo=CHAN_PHOTO,
    notify_settings=t.PeerNotifySettings(), exported_invite=None, bot_info=[], pts=1), chats=[CHAN], users=[])

CASES = [
    # name, method, args, kwargs, answers
    ("photo largest", "download_media", [m(msg(1, t.MessageMediaPhoto(photo=PHOTO)), ALICE), "DIR"],
     {"progress_callback": "PROGRESS"}, [file_part(b"progressive-photo")]),
    ("photo stripped thumb", "download_media", [m(msg(1, t.MessageMediaPhoto(photo=PHOTO)), ALICE), "BYTES"],
     {"thumb": "i"}, []),
    ("photo thumb first", "download_media", [m(msg(1, t.MessageMediaPhoto(photo=PHOTO)), ALICE), "BYTES"],
     {"thumb": 0}, [file_part(b"smallest")]),
    ("photo thumb by type", "download_media", [m(msg(1, t.MessageMediaPhoto(photo=PHOTO)), ALICE), "BYTES"],
     {"thumb": "m"}, [file_part(b"medium")]),
    ("photo thumb negative", "download_media", [m(msg(1, t.MessageMediaPhoto(photo=PHOTO)), ALICE), "DIR"],
     {"thumb": -2}, [file_part(b"x-size")]),
    ("photo thumb unknown type", "download_media", [m(msg(1, t.MessageMediaPhoto(photo=PHOTO)), ALICE), "DIR"],
     {"thumb": "zz"}, []),
    ("photo cached", "download_media", [tl(t.MessageMediaPhoto(photo=PHOTO_CACHED)), "DIR/cached"], {}, []),
    ("photo video size", "download_media", [m(msg(1, t.MessageMediaPhoto(photo=PHOTO_VIDEO)), ALICE), "DIR"], {},
     [file_part(b"video-avatar")]),
    ("photo empty", "download_media", [m(msg(1, t.MessageMediaPhoto(photo=t.PhotoEmpty(id=1))), ALICE), "DIR"], {},
     []),
    ("photo itself", "download_media", [tl(PHOTO), "BYTES"], {}, [file_part(b"progressive-photo")]),
    ("document named twice", "download_media", [m(msg(2, t.MessageMediaDocument(document=NAMED)), ALICE), "DIR"],
     {"repeat": 2}, [file_part(b"pdf-one"), file_part(b"pdf-two")]),
    ("document name without extension", "download_media",
     [m(msg(2, t.MessageMediaDocument(document=NO_EXT)), ALICE), "DIR"], {}, [file_part(b"notes")]),
    ("document performer and title", "download_media",
     [m(msg(2, t.MessageMediaDocument(document=SONG)), ALICE), "DIR"], {}, [file_part(b"song")]),
    ("document file name before title", "download_media",
     [m(msg(2, t.MessageMediaDocument(document=TITLED)), ALICE), "DIR"], {}, [file_part(b"song")]),
    ("document voice", "download_media", [m(msg(2, t.MessageMediaDocument(document=VOICE)), ALICE), "DIR"], {},
     [file_part(b"voice")]),
    ("document octet stream", "download_media", [m(msg(2, t.MessageMediaDocument(document=OCTET)), ALICE), "DIR"],
     {}, [file_part(b"bin")]),
    ("document name outside", "download_media", [m(msg(2, t.MessageMediaDocument(document=VIDEO)), ALICE), "DIR"],
     {}, [file_part(b"clip")]),
    ("document sticker", "download_media", [m(msg(2, t.MessageMediaDocument(document=STICKER)), ALICE), "DIR"],
     {}, [file_part(b"tgs")]),
    ("document to a path", "download_media",
     [m(msg(2, t.MessageMediaDocument(document=NAMED)), ALICE), "DIR/sub/out"], {}, [file_part(b"pdf")]),
    ("document thumb", "download_media", [m(msg(2, t.MessageMediaDocument(document=THUMBED)), ALICE), "DIR"],
     {"thumb": "m"}, [file_part(b"thumb")]),
    ("document stripped thumb", "download_media",
     [m(msg(2, t.MessageMediaDocument(document=THUMBED)), ALICE), "BYTES"], {"thumb": "i"}, []),
    ("document no thumbs", "download_media", [m(msg(2, t.MessageMediaDocument(document=NAMED)), ALICE), "DIR"],
     {"thumb": 0}, []),
    ("document big in chunks", "download_media",
     [m(msg(2, t.MessageMediaDocument(document=BIG)), ALICE), "BYTES"], {"progress_callback": "PROGRESS"},
     [file_part(b"zip" * 3000)]),
    ("document migrates", "download_media", [m(msg(2, t.MessageMediaDocument(document=NAMED)), ALICE), "BYTES"], {},
     [rpc(303, "FILE_MIGRATE_4"), file_part(b"from four")]),
    ("document reference expired", "download_media",
     [m(msg(7, t.MessageMediaDocument(document=NAMED)), ALICE), "BYTES"], {},
     [rpc(400, "FILE_REFERENCE_EXPIRED"), MESSAGES, file_part(b"refreshed")]),
    ("document reference expired, no chat", "download_media", [tl(t.MessageMediaDocument(document=NAMED)), "BYTES"],
     {}, [rpc(400, "FILE_REFERENCE_EXPIRED")]),
    ("document times out once", "download_media",
     [m(msg(2, t.MessageMediaDocument(document=NAMED)), ALICE), "BYTES"], {},
     [rpc(-503, "Timeout"), file_part(b"after")]),
    ("document times out twice", "download_media",
     [m(msg(2, t.MessageMediaDocument(document=NAMED)), ALICE), "BYTES"], {},
     [rpc(-503, "Timeout"), rpc(-503, "Timeout")]),
    ("document dots name", "download_media", [m(msg(2, t.MessageMediaDocument(document=DOTS)), ALICE), "DIR"], {},
     [file_part(b"dots")]),
    ("document itself", "download_media", [tl(NAMED), "BYTES"], {}, [file_part(b"pdf")]),
    ("web page document", "download_media", [m(msg(3, t.MessageMediaWebPage(webpage=t.WebPage(
        id=1, url="https://e.x", display_url="e.x", hash=0, document=NAMED, photo=PHOTO))), ALICE), "DIR"], {},
     [file_part(b"page-doc")]),
    ("web page photo", "download_media", [m(msg(3, t.MessageMediaWebPage(webpage=t.WebPage(
        id=1, url="https://e.x", display_url="e.x", hash=0, photo=PHOTO))), ALICE), "BYTES"], {},
     [file_part(b"page-photo")]),
    ("web page empty", "download_media", [m(msg(3, t.MessageMediaWebPage(webpage=t.WebPageEmpty(id=1))), ALICE),
                                          "DIR"], {}, []),
    ("contact", "download_media", [m(msg(4, t.MessageMediaContact(
        phone_number="380001", first_name="An;n", last_name="Lee", vcard="", user_id=0)), ALICE), "DIR"], {}, []),
    ("contact bytes", "download_media", [m(msg(4, t.MessageMediaContact(
        phone_number="380001", first_name="Ann", last_name="", vcard="", user_id=0)), ALICE), "BYTES"], {}, []),
    ("contact thumb", "download_media", [m(msg(4, t.MessageMediaContact(
        phone_number="380001", first_name="Ann", last_name="", vcard="", user_id=0)), ALICE), "BYTES"],
     {"thumb": 0}, []),
    ("no media", "download_media", [m(msg(5, None), ALICE), "DIR"], {}, []),
    ("geo media", "download_media", [m(msg(5, t.MessageMediaGeo(geo=t.GeoPointEmpty())), ALICE), "DIR"], {}, []),
    ("service chat photo", "download_media", [m(t.MessageService(
        id=6, peer_id=alice, date=D, action=t.MessageActionChatEditPhoto(photo=PHOTO_CACHED)), ALICE), "BYTES"],
     {}, []),
    ("service other", "download_media", [m(t.MessageService(
        id=6, peer_id=alice, date=D, action=t.MessageActionChatDeletePhoto()), ALICE), "BYTES"], {}, []),

    ("download file in parts", "download_file", [tl(t.InputDocumentFileLocation(
        id=40, access_hash=400, file_reference=b"d", thumb_size="")), "BYTES"],
     {"part_size_kb": 4, "file_size": 8292, "progress_callback": "PROGRESS"},
     [file_part(chunk(4096, 1)), file_part(chunk(4096, 2)), file_part(chunk(100, 3))]),
    ("download file exact parts", "download_file", [tl(t.InputDocumentFileLocation(
        id=40, access_hash=400, file_reference=b"d", thumb_size="")), "DIR/exact.bin"],
     {"part_size_kb": 4}, [file_part(chunk(4096, 1)), file_part(b"")]),
    ("download file sized", "download_file", [tl(t.InputDocumentFileLocation(
        id=40, access_hash=400, file_reference=b"d", thumb_size="")), None],
     {"file_size": 200_000_000}, [file_part(b"sized")]),
    ("download file on a dc", "download_file", [tl(t.InputDocumentFileLocation(
        id=40, access_hash=400, file_reference=b"d", thumb_size="")), "BYTES"], {"dc_id": 4},
     [file_part(b"four")]),
    ("download file on the home dc", "download_file", [tl(t.InputDocumentFileLocation(
        id=40, access_hash=400, file_reference=b"d", thumb_size="")), "BYTES"], {"dc_id": 2},
     [file_part(b"home")]),
    ("download file uneven part", "download_file", [tl(t.InputDocumentFileLocation(
        id=40, access_hash=400, file_reference=b"d", thumb_size="")), "BYTES"], {"part_size_kb": 3}, []),
    ("download file of a document", "download_file", [tl(BIG), "BYTES"], {}, [file_part(b"big")]),

    ("iter download direct", "iter_download", [tl(BIG)], {"request_size": 4096},
     [file_part(chunk(4096, 1)), file_part(chunk(4096, 2)), file_part(chunk(808, 3))]),
    ("iter download stride", "iter_download", [tl(BIG)], {"request_size": 4096, "stride": 8192, "limit": 2},
     [file_part(chunk(4096, 1)), file_part(chunk(4096, 2))]),
    ("iter download generic", "iter_download", [tl(BIG)],
     {"offset": 100, "chunk_size": 1000, "request_size": 4096, "limit": 3}, [file_part(chunk(4096, 7))]),
    ("iter download generic across", "iter_download", [tl(BIG)],
     {"offset": 4000, "chunk_size": 1000, "request_size": 4096},
     [file_part(chunk(4096, 1)), file_part(chunk(4096, 2)), file_part(chunk(808, 3))]),
    ("iter download offset", "iter_download", [tl(BIG)], {"offset": 8192, "request_size": 4096, "limit": 1},
     [file_part(chunk(808, 3))]),
    ("iter download photo", "iter_download", [m(msg(1, t.MessageMediaPhoto(photo=CHAN_PHOTO)), ALICE)], {},
     [file_part(b"chan-photo")]),
    ("iter download bad stride", "iter_download", [tl(BIG)], {"chunk_size": 4096, "stride": 1024}, []),
    ("iter download empty", "iter_download", [tl(EMPTY_DOC)], {}, []),

    ("profile photo", "download_profile_photo", [tl(ALICE), "DIR"], {}, [file_part(b"alice-big")]),
    ("profile photo small", "download_profile_photo", [tl(ALICE), "BYTES"], {"download_big": False},
     [file_part(b"alice-small")]),
    ("profile photo no name", "download_profile_photo", [tl(CAROL), "DIR/carol"], {}, [file_part(b"carol")]),
    ("profile photo self", "download_profile_photo", [tl(ME), "BYTES"], {}, [file_part(b"me")]),
    ("profile photo none", "download_profile_photo", [tl(BOB), "DIR"], {}, []),
    ("profile photo input peer", "download_profile_photo", [tl(t.InputPeerUser(user_id=11, access_hash=5)), "BYTES"],
     {}, [[ALICE], file_part(b"alice")]),
    ("profile photo channel", "download_profile_photo", [tl(CHAN), "DIR"], {}, [file_part(b"chan")]),
    ("profile photo channel invalid", "download_profile_photo", [tl(CHAN), "DIR"], {},
     [rpc(400, "LOCATION_INVALID"), FULL_CHAN, file_part(b"full-chan")]),
    ("profile photo user invalid", "download_profile_photo", [tl(ALICE), "DIR"], {},
     [rpc(400, "LOCATION_INVALID")]),
    ("profile photo of a photo", "download_profile_photo", [tl(t.UserProfilePhoto(photo_id=9, dc_id=4)), "BYTES"],
     {}, []),
    ("profile photo chat full", "download_profile_photo", [tl(FULL_CHAN.full_chat), "BYTES"], {},
     [file_part(b"full")]),
]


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
raised = []


class Borrowed:
    def __init__(self, dc):
        self.dc = dc


async def fake_call(sender, request, ordered=False, flood_sleep_threshold=None):
    await request.resolve(client, utils)  # what Telethon's own _call does first
    tag = "dc%d" % sender.dc if isinstance(sender, Borrowed) else "home"
    sent.append(tag + " " + bytes(request).hex())
    item = queue.pop(0)
    if isinstance(item, tuple):
        raised.append(item[2])
        raise errors.rpc_message_to_error(t.RpcError(error_code=item[1], error_message=item[2]), request)
    return live(item)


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


def sha(data):
    return hashlib.sha256(data).hexdigest()


def argument(value, directory, progress):
    if isinstance(value, tuple) and value[0] == "tl":
        return decoded(value[1])
    if isinstance(value, tuple) and value[0] == "msg":
        message = decoded(value[1])
        entities = {utils.get_peer_id(e): decoded(e) for e in value[2]}
        message._finish_init(client, entities, None)
        return message
    if value == "DIR":
        return directory
    if isinstance(value, str) and value.startswith("DIR/"):
        return os.path.join(directory, value[4:])
    if value == "BYTES":
        return bytes
    if value == "PROGRESS":
        return lambda done, total: progress.append("progress %s/%s" % (done, total))
    return value


def spec(value):
    """An argument as the fixture holds it."""
    if isinstance(value, tuple) and value[0] == "tl":
        return ["tl", bytes(value[1]).hex()]
    if isinstance(value, tuple) and value[0] == "msg":
        return ["msg", bytes(value[1]).hex(), [bytes(e).hex() for e in value[2]]]
    return value


def describe(value, directory):
    if value is None:
        return ["None"]
    if isinstance(value, (bytes, memoryview)):
        data = bytes(value)
        return ["bytes %d %s" % (len(data), sha(data))]
    if isinstance(value, str):
        rel = os.path.relpath(value, directory)
        with open(value, "rb") as f:
            data = f.read()
        return ["path %s %d %s" % (rel, len(data), sha(data))]
    if isinstance(value, list):
        out = []
        for v in value:
            out.extend(describe(v, directory))
        return out
    raise TypeError(type(value))


def listing(directory):
    """Every file the case left in its directory."""
    out = []
    for root, _dirs, files in os.walk(directory):
        for name in sorted(files):
            path = os.path.join(root, name)
            with open(path, "rb") as f:
                data = f.read()
            out.append("file %s %d %s" % (os.path.relpath(path, directory), len(data), sha(data)))
    return sorted(out)


async def run(name, method, args, kwargs, directory, progress):
    kwargs = dict(kwargs)
    repeat = kwargs.pop("repeat", 1)
    call_args = [argument(a, directory, progress) for a in args]
    call_kwargs = {k: argument(v, directory, progress) for k, v in kwargs.items()}
    results = []
    for _ in range(repeat):
        if method == "iter_download":
            chunks = []
            async for c in client.iter_download(*call_args, **call_kwargs):
                chunks.append(bytes(c))
            results.append(chunks)
        else:
            results.append(await getattr(client, method)(*call_args, **call_kwargs))
    return results[0] if repeat == 1 else results


async def run_cases():
    cases = []
    for name, method, args, kwargs, answers in CASES:
        del sent[:]
        del raised[:]
        queue[:] = list(answers)
        progress = []
        asyncio.sleep = no_sleep
        with tempfile.TemporaryDirectory() as directory:
            try:
                result = await run(name, method, args, kwargs, directory, progress)
                got = describe(result, directory)
            except Exception as e:  # what Telethon raised: its class and, for an RPC error, the message
                got = ["raised %s" % (raised[-1] if isinstance(e, errors.RPCError) else type(e).__name__)]
            finally:
                asyncio.sleep = real_sleep
            got = got + progress + listing(directory)
        assert not queue, (name, queue)
        cases.append([name, method, [spec(a) for a in args], kwargs, [wire(a) for a in answers], list(sent), got])
    return cases


call_cases = asyncio.run(run_cases())

STRIPPED_CASES = [bytes([1, 40, 30]) + b"body", bytes([1, 255, 0]), bytes([2, 1, 1, 9]), bytes([1, 2])]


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
    if isinstance(value, dict):
        return "{ " + ", ".join("%s => %s" % (rb(k), rb(v)) for k, v in value.items()) + " }" if value else "{}"
    raise TypeError(type(value))


with open(OUT, "w") as out:
    out.write("# Generated by tools/oracle/telethon_files.py with Telethon %s, commit\n" % telethon.__version__)
    out.write("# %s of https://codeberg.org/Lonami/Telethon. Do not edit; run `rake oracle`.\n" % COMMIT)
    out.write("module TelethonFiles\n")
    out.write("  SELF_ID = %d\n" % SELF_ID)
    out.write("  HOME_DC = %d\n" % HOME_DC)
    out.write("  CALLS = [\n")
    for case in call_cases:
        out.write("    %s,\n" % rb(case))
    out.write("  ].freeze\n")
    out.write("  STRIPPED = [\n")
    for s in STRIPPED_CASES:
        out.write("    %s,\n" % rb([s.hex(), utils.stripped_photo_to_jpg(s).hex()]))
    out.write("  ].freeze\n")
    out.write("end\n")
print("wrote", OUT)
