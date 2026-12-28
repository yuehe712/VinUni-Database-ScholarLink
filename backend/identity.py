"""The admission UI only exposes the final four digits of a synthetic ID."""

import hmac, secrets, re
from .db import call, need, one, write
from .auth import audit


def tag(config, aid, iv, cipher):
    return hmac.digest(
        bytes.fromhex(config["mac"]), aid.to_bytes(8, "big") + iv + cipher, "sha256"
    )


def save_identity(db, config, user, aid, value):
    need(
        isinstance(value, str) and re.fullmatch("[0-9]{12}", value),
        "Enter 12 synthetic ID digits.",
    )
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
        "CALL sec_save_identity(%s,%s,%s,%s,%s)",
        (user["id"], aid, cipher, iv, tag(config, aid, iv, cipher)),
    )
    audit(db, user["id"], "IDENTITY_WRITE", True, "application/" + str(aid))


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
            tag(config, aid, iv, cipher), bytes(row["IdentityNumberMAC"])
        ),
        "Identity integrity check failed.",
    )
    write(db, "SET SESSION block_encryption_mode='aes-256-cbc'")
    result = one(
        db,
        "SELECT RIGHT(AES_DECRYPT(%s,UNHEX(%s),%s),4) AS tail",
        (cipher, config["aes"], iv),
    )
    need(result["tail"], "Could not verify identity.")
    audit(db, user["id"], "IDENTITY_READ", True, "application/" + str(aid))
    return "••••••••" + bytes(result["tail"]).decode("ascii")
