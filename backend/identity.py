"""The admission UI only exposes up to the final four characters of a synthetic ID."""

import hmac
import secrets
from flask import has_request_context
from .db import call, need, one, session_db, write
from .auth import audit


def tag(config, uid, iv, cipher):
    return hmac.digest(
        bytes.fromhex(config["mac"]), uid.to_bytes(8, "big") + iv + cipher, "sha256"
    )


def save_identity(db, config, user, aid, value):
    need(isinstance(value, str) and "\0" not in value)
    value = value.strip().upper().encode("utf-8")
    need(1 <= len(value) <= 64, "Use a synthetic ID of 1–64 bytes.")
    lookup = hmac.digest(bytes.fromhex(config["lookup"]), value, "sha256")
    iv = secrets.token_bytes(16)
    write(db, "SET SESSION block_encryption_mode='aes-256-cbc'")
    cipher = bytes(
        one(
            db,
            "SELECT AES_ENCRYPT(%s,UNHEX(%s),%s) AS encrypted",
            (value, config["aes"], iv),
        )["encrypted"]
    )
    call(
        db,
        "CALL sec_save_identity(%s,%s,%s,%s,%s,%s)",
        (user["id"], aid, cipher, iv, tag(config, user["id"], iv, cipher), lookup),
    )
    if has_request_context():
        with session_db(config, "auth") as log:
            audit(log, user["id"], "IDENTITY_WRITE", True, "Identity:" + str(aid))


def read_mask(db, config, user, aid):
    proc = (
        "sec_admin_identity"
        if user["role"] == "Administrator"
        else "sec_applicant_identity"
    )
    results = call(db, "CALL " + proc + "(%s,%s)", (user["id"], aid))
    if not results or not results[0]["IdentityNumberEncrypted"]:
        return ""
    row = results[0]
    iv = bytes(row["IdentityNumberIV"])
    cipher = bytes(row["IdentityNumberEncrypted"])
    need(
        hmac.compare_digest(
            tag(config, row["UserID"], iv, cipher), bytes(row["IdentityNumberMAC"])
        ),
        "Identity integrity check failed.",
    )
    write(db, "SET SESSION block_encryption_mode='aes-256-cbc'")
    result = one(
        db,
        "SELECT AES_DECRYPT(%s,UNHEX(%s),%s) AS tail",
        (cipher, config["aes"], iv),
    )
    need(result["tail"], "Could not verify identity.")
    if has_request_context():
        with session_db(config, "auth") as log:
            audit(log, user["id"], "IDENTITY_READ", True, "Identity:" + str(aid))
    text = bytes(result["tail"]).decode("utf-8")
    return "••••••••" + (text[-4:] if len(text) > 4 else "")
