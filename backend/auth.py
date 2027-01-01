"""Server-side session, recovery and audit service."""

from email.message import EmailMessage
import hashlib
import re
import secrets
import os
import ssl
import smtplib
import logging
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
                secret = os.environ["SMTP_PASSWORD"]
                if host == "smtp.gmail.com":
                    # Google shows app passwords in groups of four. The spaces are not part of them.
                    secret = "".join(secret.split())
                server.login(os.environ["SMTP_USER"], secret)
            server.send_message(m)
    except Exception as exc:
        # Log the error type and SMTP code only, never the address, the link or the password.
        logging.warning(
            "Could not deliver recovery email (%s %s). Check SMTP configuration.",
            type(exc).__name__,
            getattr(exc, "smtp_code", ""),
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
                + ",s.LastSeen<=UTC_TIMESTAMP()-INTERVAL 30 MINUTE AS timedout FROM web_session s JOIN user u USING(UserID) WHERE s.SessionHash=%s FOR UPDATE OF s",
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
                "Session",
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
                import mysql.connector

                try:
                    call(
                        db,
                        "CALL sec_redeem_reset(%s,%s)",
                        (digest(token), HASHER.hash(pw)),
                    )
                except mysql.connector.Error as exc:
                    if exc.errno != 1644:
                        raise
                    db.rollback()
                    audit(db, None, "PASSWORD_RESET_FAILURE", False, "PasswordReset")
                    db.commit()
                    raise UserError(
                        "This link has expired or was already used."
                    ) from None
                session.clear()
                return False
            email = email_address(data.get("email"))
            if operation == "register":
                name = string(data.get("name"))
                pw = password(data.get("password"))
                import mysql.connector

                try:
                    call(db, "CALL sec_register(%s,%s,%s)", (name, email, HASHER.hash(pw)))
                except mysql.connector.Error as exc:
                    if exc.errno != 1062:
                        raise
                    raise UserError(
                        "This email is already registered. Sign in or use a different email."
                    ) from None
                return False
            if operation == "forgot":
                allowed = bucket(db, "recovery:" + email, 3)
                db.commit()
                if allowed:
                    token = secrets.token_urlsafe(32)
                    result = call(
                        db, "CALL sec_request_reset(%s,%s)", (email, digest(token))
                    )
                    if (
                        result
                        and result[0]["DeliveryUserID"]
                        and os.getenv("SMTP_HOST")
                        and os.getenv("SMTP_FROM")
                    ):
                        MAILER.submit(mail_link, email, token)
                else:
                    audit(db, None, "PASSWORD_RESET_REQUEST", False, "PasswordReset")
                return False
            need(operation == "login")
            pw = password(data.get("password"), 1)
            # NFR01: count attempts by account and by request origin. A success only gives back its own origin attempt.
            by_account = bucket(db, "login:" + email, 5)
            by_origin = bucket(db, "login-ip:" + (request.remote_addr or "local"), 30)
            allowed = by_account and by_origin
            u = one(
                db,
                "SELECT u.UserID AS id,u.AccountStatus AS status FROM user u WHERE u.Email=%s FOR SHARE",
                (email,),
            )
            found = (
                call(db, "CALL sec_login_lookup(%s)", (email,)) if allowed and u else []
            )
            if (
                not allowed
                or not verify(found[0]["PasswordHash"] if found else DUMMY, pw)
                or not found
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
            write(
                db,
                "UPDATE web_attempt SET Attempts=Attempts-1 WHERE Bucket=%s",
                (digest("login-ip:" + (request.remote_addr or "local")),),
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
