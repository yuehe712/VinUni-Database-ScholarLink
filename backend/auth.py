"""Server-side session, recovery and audit service."""

from email.message import EmailMessage
import hashlib, re, secrets, os, ssl, smtplib, logging
from concurrent.futures import ThreadPoolExecutor
from argon2 import PasswordHasher, Type
from argon2.exceptions import VerificationError
from flask import session, request
from backend.portal import UserError
from .db import session_db, call, one, write, need, string

HASHER = PasswordHasher(type=Type.ID)
DUMMY = HASHER.hash(secrets.token_hex(32))
MAILER = ThreadPoolExecutor(max_workers=1)
USER = "u.UserID AS id,u.FullName AS name,u.Email AS email,u.Role AS role,u.AccountStatus AS status"


def digest(s):
    return hashlib.sha256(s.encode("utf-8")).digest()


def email_address(value):
    addr = string(value, 255).lower()
    need(
        re.fullmatch(r"[^@\s<>]+@[^@\s<>]+\.[^@\s<>]+", addr),
        "Use a valid email address.",
    )
    return addr


def password(value, minimum=8):
    need(
        isinstance(value, str) and minimum <= len(value) <= 128,
        "Check your password length (up to 128 characters).",
    )
    return value


def audit(db, uid, event, success=True, resource=None):
    call(
        db,
        "CALL sec_log_event(%s,%s,%s,%s,%s)",
        (
            uid,
            event,
            "Success" if success else "Failure",
            resource,
            request.remote_addr,
        ),
    )


def bucket(db, key, limit):
    h = digest(key)
    write(
        db,
        """INSERT INTO web_attempt(Bucket,StartedAt,Attempts) VALUES(%s,UTC_TIMESTAMP(),1)
      ON DUPLICATE KEY UPDATE Attempts=IF(StartedAt<=UTC_TIMESTAMP()-INTERVAL 15 MINUTE,1,Attempts+1),
      StartedAt=IF(Attempts=1,UTC_TIMESTAMP(),StartedAt)""",
        (h,),
    )
    return (
        one(db, "SELECT Attempts FROM web_attempt WHERE Bucket=%s FOR UPDATE", (h,))[
            "Attempts"
        ]
        <= limit
    )


def verify(stored, value):
    try:
        return HASHER.verify(stored, value)
    except (VerificationError, ValueError):
        return False


def mail_link(address, token):
    host = os.getenv("SMTP_HOST")
    if not host:
        return
    try:
        m = EmailMessage()
        m["From"] = os.environ["SMTP_FROM"]
        m["To"] = address
        m["Subject"] = "ScholarLink password reset"
        base = os.getenv("SCHOLARLINK_ORIGIN", "http://127.0.0.1:5080").rstrip("/")
        m.set_content(
            "Open this single-use link within 15 minutes to set a new password.\n"
            + base
            + "/#reset="
            + token
        )
        with smtplib.SMTP(
            host, int(os.getenv("SMTP_PORT", "587")), timeout=10
        ) as server:
            server.starttls(context=ssl.create_default_context())
            if os.getenv("SMTP_USER"):
                server.login(os.environ["SMTP_USER"], os.environ["SMTP_PASSWORD"])
            server.send_message(m)
    except Exception:
        logging.warning("Could not deliver recovery email. Check SMTP configuration.")


def replace_password(db, uid, pw):
    write(db, "UPDATE user SET PasswordHash=%s WHERE UserID=%s", (HASHER.hash(pw), uid))
    write(db, "DELETE FROM web_session WHERE UserID=%s", (uid,))
    write(
        db,
        "DELETE FROM password_reset_token WHERE UserID=%s AND UsedAt IS NULL",
        (uid,),
    )


class Auth:
    def __init__(self, config):
        self.config = config

    def current_user(self):
        token = session.get("sid")
        if not token:
            return None
        with session_db(self.config, "auth") as db:
            h = digest(token)
            user = one(
                db,
                "SELECT "
                + USER
                + ",s.LastSeen<=UTC_TIMESTAMP()-INTERVAL 30 MINUTE AS timedout FROM web_session s JOIN user u USING(UserID) WHERE s.SessionHash=%s FOR UPDATE",
                (h,),
            )
            if user and not user["timedout"] and user["status"] == "Active":
                write(
                    db,
                    "UPDATE web_session SET LastSeen=UTC_TIMESTAMP() WHERE SessionHash=%s",
                    (h,),
                )
                user.pop("timedout")
                return user
            if user:
                write(db, "DELETE FROM web_session WHERE SessionHash=%s", (h,))
                audit(
                    db,
                    user["id"],
                    "SESSION_TIMEOUT" if user["timedout"] else "SESSION_REVOKED",
                )
            session.clear()
            return None

    def deny(self):
        with session_db(self.config, "auth") as db:
            audit(
                db,
                session.get("uid"),
                "UNAUTHORIZED_ACCESS",
                False,
                request.endpoint or "portal",
            )

    def auth(self, operation, data):
        with session_db(self.config, "auth") as db:
            if operation == "logout":
                write(
                    db,
                    "DELETE FROM web_session WHERE SessionHash=%s",
                    (digest(session.get("sid", "")),),
                )
                audit(db, session.get("uid"), "LOGOUT")
                session.clear()
                return False
            if operation == "reset":
                token = string(data.get("token"), 128)
                pw = password(data.get("password"))
                row = one(
                    db,
                    """SELECT t.UserID,t.ResetTokenID FROM password_reset_token t JOIN user u USING(UserID)
                      WHERE t.TokenHash=%s AND t.UsedAt IS NULL AND t.ExpiresAt>UTC_TIMESTAMP()
                       AND u.AccountStatus='Active' FOR UPDATE""",
                    (digest(token),),
                )
                need(row, "This link has expired or was already used.")
                uid = row["UserID"]
                write(
                    db,
                    "UPDATE password_reset_token SET UsedAt=UTC_TIMESTAMP() WHERE ResetTokenID=%s",
                    (row["ResetTokenID"],),
                )
                replace_password(db, uid, pw)
                audit(db, uid, "PASSWORD_RESET_SUCCESS")
                audit(db, uid, "PASSWORD_CHANGE")
                session.clear()
                return False
            email = email_address(data.get("email"))
            if operation == "register":
                name = string(data.get("name"))
                pw = password(data.get("password"))
                call(db, "CALL sec_register(%s,%s,%s)", (name, email, HASHER.hash(pw)))
                return False
            if operation == "forgot":
                allowed = bucket(db, "recovery:" + email, 3)
                user = one(
                    db,
                    "SELECT UserID, Email FROM user WHERE Email=%s AND AccountStatus='Active' FOR UPDATE",
                    (email,),
                )
                audit(
                    db,
                    user["UserID"] if user else None,
                    "PASSWORD_RESET_REQUEST",
                    allowed,
                )
                if (
                    allowed
                    and user
                    and os.getenv("SMTP_HOST")
                    and os.getenv("SMTP_FROM")
                ):
                    token = secrets.token_urlsafe(32)
                    write(
                        db,
                        """INSERT INTO password_reset_token(UserID,TokenHash,CreatedAt,ExpiresAt)
                                VALUES (%s,%s,UTC_TIMESTAMP(),UTC_TIMESTAMP()+INTERVAL 15 MINUTE)""",
                        (user["UserID"], digest(token)),
                    )
                    db.commit()
                    MAILER.submit(mail_link, user["Email"], token)
                return False
            need(operation == "login")
            pw = password(data.get("password"), 1)
            allowed = bucket(db, "login:" + email, 5)
            u = one(
                db,
                "SELECT "
                + USER
                + ",u.PasswordHash AS hash FROM user u WHERE u.Email=%s FOR UPDATE",
                (email,),
            )
            if (
                not allowed
                or not verify(u["hash"] if u else DUMMY, pw)
                or not u
                or u["status"] != "Active"
            ):
                audit(
                    db,
                    u["id"] if u else None,
                    "LOGIN_FAILURE" if allowed else "LOGIN_THROTTLED",
                    False,
                )
                db.commit()
                raise UserError(
                    "Incorrect email or password."
                    if allowed
                    else "Too many attempts. Try again in 15 minutes."
                )
            write(
                db,
                "DELETE FROM web_attempt WHERE Bucket=%s",
                (digest("login:" + email),),
            )
            if session.get("sid"):
                write(
                    db,
                    "DELETE FROM web_session WHERE SessionHash=%s",
                    (digest(session["sid"]),),
                )
            sid = secrets.token_urlsafe(32)
            write(
                db,
                "INSERT INTO web_session(SessionHash,UserID,LastSeen) VALUES(%s,%s,UTC_TIMESTAMP())",
                (digest(sid), u["id"]),
            )
            audit(db, u["id"], "LOGIN_SUCCESS")
            session.clear()
            session.update(sid=sid, uid=u["id"])
            return True
