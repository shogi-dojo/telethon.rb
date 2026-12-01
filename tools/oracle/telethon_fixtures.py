"""Writes test/fixtures/telethon_fixtures.rb: what Telethon itself produces for fixed inputs.

The Ruby tests (test/telethon_parity_test.rb) build the same things and compare bytes, so the port is
checked against the original rather than only against itself. Randomness is fixed: os.urandom is
replaced by a deterministic stream, and the bytes each step drew are recorded for the Ruby side.

Run with `rake oracle`, which pins Telethon to the commit data/api.tl was copied from:

    uv run --no-project --with "telethon @ git+https://codeberg.org/Lonami/Telethon@<COMMIT>" \
        --with qrcode==8.2 python -I tools/oracle/telethon_fixtures.py <COMMIT>
"""
import datetime
import hashlib
import os
import struct
import sys

COMMIT = sys.argv[1]
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "test", "fixtures", "telethon_fixtures.rb")


class Stream:
    """A deterministic os.urandom that remembers what it handed out."""

    def __init__(self, label):
        self.state = hashlib.sha256(label.encode()).digest()
        self.drawn = b""

    def __call__(self, n):
        out = b""
        while len(out) < n:
            self.state = hashlib.sha256(self.state).digest()
            out += self.state
        out = out[:n]
        self.drawn += out
        return out


def with_random(label, fn):
    stream = Stream(label)
    saved = os.urandom
    os.urandom = stream
    try:
        return fn(), stream.drawn
    finally:
        os.urandom = saved


import telethon  # noqa: E402  (after the helpers, so the patch target is the same os module)
from telethon.tl import functions as f, types as t  # noqa: E402
from telethon.tl.alltlobjects import LAYER  # noqa: E402
from telethon.crypto import AuthKey, rsa  # noqa: E402
from telethon.network.mtprotostate import MTProtoState  # noqa: E402
from telethon import helpers, password  # noqa: E402

fixtures = {}

# TL encodings. The Ruby test builds each of these with TL.make under the same name.
peer = t.InputPeerChannel(channel_id=1874396477, access_hash=-4242424242)
date = datetime.datetime(2026, 11, 29, 12, 0, tzinfo=datetime.timezone.utc)
tl = {
    "ping": f.PingRequest(ping_id=0x0123456789ABCDEF),
    "msgs_ack": t.MsgsAck(msg_ids=[1, 2, -3]),
    "init": f.InvokeWithLayerRequest(LAYER, f.InitConnectionRequest(
        api_id=12345, device_model="arm64", system_version="Darwin 24.6.0", app_version="0.1.0",
        system_lang_code="en", lang_pack="", lang_code="en", query=f.help.GetConfigRequest())),
    "get_history": f.messages.GetHistoryRequest(peer=peer, offset_id=500, offset_date=None, add_offset=0,
                                                limit=100, max_id=0, min_id=0, hash=0),
    "get_replies": f.messages.GetRepliesRequest(peer=peer, msg_id=77, offset_id=0, offset_date=None,
                                                add_offset=0, limit=100, max_id=0, min_id=0, hash=0),
    "send_message": f.messages.SendMessageRequest(
        peer=peer, message="Привіт, 道場!", random_id=-7, silent=True,
        reply_to=t.InputReplyToMessage(reply_to_msg_id=77, top_msg_id=77)),
    "forward": f.messages.ForwardMessagesRequest(from_peer=t.InputPeerSelf(), id=[10, 11], to_peer=peer,
                                                 random_id=[5, 6], drop_author=True, top_msg_id=77),
    "edit": f.messages.EditMessageRequest(peer=peer, id=10, message="edited"),
    "delete": f.channels.DeleteMessagesRequest(channel=t.InputChannel(channel_id=1874396477,
                                                                      access_hash=-4242424242), id=[1, 2]),
    "delete_private": f.messages.DeleteMessagesRequest(id=[3], revoke=True),
    "save_part": f.upload.SaveFilePartRequest(file_id=99, file_part=0, bytes=b"\x00\x01" * 300),
    "send_media": f.messages.SendMediaRequest(
        peer=peer, message="caption", random_id=8,
        media=t.InputMediaUploadedDocument(
            file=t.InputFile(id=99, parts=1, name="a.pdf", md5_checksum="abc"), mime_type="application/pdf",
            attributes=[t.DocumentAttributeFilename(file_name="a.pdf")], force_file=True)),
    "get_file": f.upload.GetFileRequest(location=t.InputDocumentFileLocation(
        id=1, access_hash=2, file_reference=b"ref", thumb_size=""), offset=524288, limit=524288, precise=True),
    "send_code": f.auth.SendCodeRequest(phone_number="+380000000000", api_id=12345, api_hash="0123abcd",
                                        settings=t.CodeSettings()),
    "log_out": f.auth.LogOutRequest(),
    "init_takeout": f.account.InitTakeoutSessionRequest(contacts=True, message_users=True, files=True,
                                                        file_max_size=1048576),
    "invoke_takeout": f.InvokeWithTakeoutRequest(takeout_id=999, query=f.PingRequest(7)),
    "finish_takeout": f.account.FinishTakeoutSessionRequest(success=True),
    "export_token": f.auth.ExportLoginTokenRequest(api_id=12345, api_hash="0123abcd", except_ids=[]),
    "forum_topics": f.messages.GetForumTopicsRequest(peer=peer, offset_date=None, offset_id=0,
                                                     offset_topic=0, limit=100),
    "resolve": f.contacts.ResolveUsernameRequest(username="japan_dojo"),
    "dialogs": f.messages.GetDialogsRequest(offset_date=None, offset_id=0, offset_peer=t.InputPeerEmpty(),
                                            limit=100, hash=0),
    "message": t.Message(
        id=99, peer_id=t.PeerChannel(channel_id=1874396477), date=date, message="hi", out=True,
        from_id=t.PeerUser(user_id=5708114400),
        reply_to=t.MessageReplyHeader(forum_topic=True, reply_to_msg_id=3, reply_to_top_id=2),
        entities=[t.MessageEntityBold(offset=0, length=2)],
        media=t.MessageMediaDocument(document=t.Document(
            id=1, access_hash=2, file_reference=b"ref", date=date, mime_type="text/plain", size=12,
            dc_id=4, attributes=[t.DocumentAttributeFilename(file_name="notes.txt")]))),
}
for name, obj in tl.items():
    fixtures["tl_" + name] = bytes(obj)

# Auth-key exchange helpers.
server_nonce = hashlib.sha256(b"server_nonce").digest()[:16]
new_nonce = hashlib.sha256(b"new_nonce").digest()
key, iv = helpers.generate_key_data_from_nonce(int.from_bytes(server_nonce, "little", signed=True),
                                               int.from_bytes(new_nonce, "little", signed=True))
fixtures["nonce_key"] = key
fixtures["nonce_iv"] = iv

auth = AuthKey(hashlib.sha512(b"auth key").digest() * 4)
fixtures["auth_key"] = auth.key
fixtures["auth_key_id"] = struct.pack("<Q", auth.key_id)
fixtures["new_nonce_hash1"] = auth.calc_new_nonce_hash(int.from_bytes(new_nonce, "little", signed=True), 1) \
    .to_bytes(16, "little", signed=True)

# RSA encryption of p_q_inner_data, with the padding Telethon drew.
inner = b"\x11" * 96
fingerprint = next(fp for fp, (_k, old) in rsa._server_keys.items() if not old)
cipher, drawn = with_random("rsa", lambda: rsa.encrypt(fingerprint, inner))
fixtures["rsa_fingerprint"] = struct.pack("<q", fingerprint)
fixtures["rsa_inner"] = inner
fixtures["rsa_padding"] = drawn
fixtures["rsa_cipher"] = cipher


# MTProto 2.0 message encryption, client to server.
class Loggers(dict):
    def __missing__(self, key):
        import logging
        return logging.getLogger(key)


state = MTProtoState(auth, Loggers())
state.salt = 0x1122334455667788
state.id = 0x0102030405060708
body = bytes(tl["ping"])
plain = struct.pack("<qii", 0x6000000000000004, 1, len(body)) + body
sealed, drawn = with_random("mtproto", lambda: state.encrypt_message_data(plain))
fixtures["mtproto_body"] = body
fixtures["mtproto_padding"] = drawn
fixtures["mtproto_sealed"] = sealed

# SRP: the account.password answer of an account with a 2FA password, and the check Telethon computes.
algo = t.PasswordKdfAlgoSHA256SHA256PBKDF2HMACSHA512iter100000SHA256ModPow(
    salt1=hashlib.sha256(b"salt1").digest(), salt2=hashlib.sha256(b"salt2").digest(), g=3,
    p=bytes.fromhex(
        "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d22530f4db"
        "fa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f64"
        "2477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a695811051907e162753b56b0f6b41"
        "0dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4"
        "e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f0d8115f635b105ee2e4e15d04b2454bf"
        "6f4fadf034b10403119cd8e3b92fcc5b"))
p_int = int.from_bytes(algo.p, "big")
srp_b = pow(3, int.from_bytes(hashlib.sha512(b"server b").digest() * 4, "big"), p_int).to_bytes(256, "big")
request = t.account.Password(new_algo=algo, new_secure_algo=t.SecurePasswordKdfAlgoUnknown(),
                             secure_random=b"", has_password=True, current_algo=algo, srp_B=srp_b, srp_id=42)
check, drawn = with_random("srp", lambda: password.compute_check(request, "hunter2 пароль"))
fixtures["srp_salt1"] = algo.salt1
fixtures["srp_salt2"] = algo.salt2
fixtures["srp_b"] = srp_b
fixtures["srp_random_a"] = drawn[-256:]  # Telethon may draw again if a candidate fails; the last one won
fixtures["srp_a"] = check.A
fixtures["srp_m1"] = check.M1
fixtures["tl_check_password"] = bytes(f.auth.CheckPasswordRequest(password=check))
digest = password.compute_digest(algo, "new пароль")
fixtures["srp_digest"] = digest
fixtures["tl_edit_2fa_set"] = bytes(f.account.UpdatePasswordSettingsRequest(
    password=t.InputCheckPasswordEmpty(),
    new_settings=t.account.PasswordInputSettings(
        new_algo=algo, new_password_hash=digest, hint="my hint", email=None, new_secure_settings=None)))
fixtures["tl_edit_2fa_remove"] = bytes(f.account.UpdatePasswordSettingsRequest(
    password=check,
    new_settings=t.account.PasswordInputSettings(
        new_algo=algo, new_password_hash=b"", hint="", email=None, new_secure_settings=None)))

# QR codes for the login URL, as qrcode (the library tg.py drew them with) makes them.
import io  # noqa: E402
import qrcode  # noqa: E402

QR_URL = "tg://login?token=AQJxk3Vb9pZ0sT4mQwErTyUi8OpAsDfGhJkLzXcVbNm-_0aZ"
for mask in range(8):
    code = qrcode.QRCode(border=0, mask_pattern=mask)
    code.add_data(QR_URL, optimize=0)  # byte mode, as Telethon::QR always encodes
    code.make(fit=True)
    fixtures["qr_mask%d" % mask] = "".join("1" if m else "0" for row in code.modules for m in row).encode()
code = qrcode.QRCode(border=1)
code.add_data(QR_URL, optimize=0)
code.make(fit=True)
drawn = io.StringIO()
code.print_ascii(out=drawn, invert=True)
fixtures["qr_version"] = str(code.version).encode()
fixtures["qr_best_mask"] = str(code.mask_pattern if code.mask_pattern is not None else code.best_mask_pattern()).encode()
fixtures["qr_terminal"] = drawn.getvalue().encode()

# RPC error mapping: what Telethon maps each (code, message) to (class name and base class name).
from telethon.errors import rpc_message_to_error  # noqa: E402

ERROR_CASES = [
    ("flood_wait", 420, "FLOOD_WAIT_7"),
    ("flood_premium", 420, "FLOOD_PREMIUM_WAIT_15"),
    ("slowmode", 420, "SLOWMODE_WAIT_30"),
    ("takeout_delay", 420, "TAKEOUT_INIT_DELAY_120"),
    ("user_migrate", 303, "USER_MIGRATE_4"),
    ("file_migrate", 303, "FILE_MIGRATE_5"),
    ("email_unconfirmed", 400, "EMAIL_UNCONFIRMED_6"),
    ("file_part_missing", 400, "FILE_PART_3_MISSING"),
    ("session_password", 401, "SESSION_PASSWORD_NEEDED"),
    ("phone_code_invalid", 400, "PHONE_CODE_INVALID"),
    ("channel_private", 400, "CHANNEL_PRIVATE"),
    ("chat_write_forbidden", 403, "CHAT_WRITE_FORBIDDEN"),
    ("auth_key_duplicated", 406, "AUTH_KEY_DUPLICATED"),
    ("not_found", 404, "METHOD_INVALID"),
    ("server_error", -500, "NO_WORKERS_RUNNING"),
    ("timed_out", -503, "Timeout"),
    ("unknown_400", 400, "ABOUT_TOO_LONG"),
]
for label, code, msg in ERROR_CASES:
    err = rpc_message_to_error(t.RpcError(code, msg), f.PingRequest(0))
    cls = type(err)
    base = cls.__bases__[0]
    desc = str(err).removesuffix(" (caused by PingRequest)")
    fixtures["err_" + label] = ("%s|%s|%s" % (cls.__name__, base.__name__, desc)).encode()

with open(OUT, "w") as out:
    out.write("# Generated by tools/oracle/telethon_fixtures.py with Telethon %s (layer %d), commit\n"
              % (telethon.__version__, LAYER))
    out.write("# %s of https://codeberg.org/Lonami/Telethon. Do not edit; run `rake oracle`.\n" % COMMIT)
    out.write("module TelethonFixtures\n")
    out.write('  COMMIT = "%s"\n' % COMMIT)
    out.write("  LAYER = %d\n" % LAYER)
    out.write("  HEX = {\n")
    for name in sorted(fixtures):
        out.write('    "%s" => "%s",\n' % (name, fixtures[name].hex()))
    out.write("  }.freeze\nend\n")
print("%d fixtures -> %s" % (len(fixtures), os.path.normpath(OUT)))
