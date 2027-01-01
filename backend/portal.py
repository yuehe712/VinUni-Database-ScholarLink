"""Serve the web interface and same-origin admissions API."""

from pathlib import Path
import secrets
import os
from flask import Blueprint, Response, jsonify, request, session, send_from_directory

ROOT = Path(__file__).resolve().parents[1] / "frontend"
PUBLIC = {
    p.name
    for p in (ROOT / "static").iterdir()
    if (p.suffix in {".js", ".css"} and p.name != "demo.js")
    or p.name
    in {"vinuni-campus.webp", "montserrat-latin.woff2", "montserrat-vietnamese.woff2"}
}
APPLICANT = {"create", "copy", "save", "submit", "withdraw", "respond"}
ADMIN = {
    "start",
    "verify",
    "schedule",
    "reject",
    "result",
    "evaluate",
    "approve",
    "issue",
    "cancelApproval",
    "createAdmin",
    "reassign",
    "apply",
    "entity",
}


def portal(service, *, reports_only=False, upload_mb=5):
    """Bind the provided backend service."""
    bp = Blueprint("scholarlink", __name__)
    mode = "reports" if reports_only else "api"
    index = (ROOT / "index.html").read_text(encoding="utf-8")
    index = index.replace('data-mode="api"', 'data-mode="' + mode + '"')

    if upload_mb not in (4, 5):
        raise ValueError("Unsupported upload limit")
    index = index.replace("<html ", f'<html data-upload-mb="{upload_mb}" ', 1)

    def token():
        return session.setdefault("scholarlink_csrf", secrets.token_urlsafe(32))

    @bp.before_request
    def csrf():
        if request.method == "POST":
            expected = session.get("scholarlink_csrf", "")
            received = request.headers.get("X-CSRF-Token", "")
            if not expected or not secrets.compare_digest(
                expected.encode(), received.encode()
            ):
                if hasattr(service, "deny"):
                    service.deny()
                return jsonify(message="Reload the page before submitting again."), 403

    @bp.after_request
    def headers(resp):
        resp.headers["Cache-Control"] = "private, no-store"
        resp.headers["X-Content-Type-Options"] = "nosniff"
        resp.headers["Content-Security-Policy"] = (
            "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
            "img-src 'self' data:; frame-ancestors 'none'; object-src 'none'; base-uri 'none'"
        )
        return resp

    @bp.get("/")
    def home():
        return Response(index, mimetype="text/html")

    @bp.get("/static/<name>")
    def assets(name):
        if name not in PUBLIC:
            return "", 404
        return send_from_directory(ROOT / "static", name)

    @bp.get("/api/session")
    def session_info():
        return jsonify(
            user=service.current_user(),
            csrf=token(),
            mailEnabled=bool(os.getenv("SMTP_HOST") and os.getenv("SMTP_FROM")),
        )

    @bp.post("/api/auth/<operation>")
    def auth(operation):
        allowed = (
            {"login", "logout"}
            if reports_only
            else {"login", "logout", "register", "forgot", "reset"}
        )
        if operation not in allowed:
            return jsonify(message="Unsupported action."), 404
        data = request.get_json()
        if not isinstance(data, dict):
            return jsonify(message="Expected a JSON object."), 400
        outcome = service.auth(operation, data)
        if operation in ("login", "logout", "reset"):
            session.pop("scholarlink_csrf", None)
        return jsonify(
            authenticated=bool(outcome),
            csrf=token(),
            mailEnabled=bool(os.getenv("SMTP_HOST") and os.getenv("SMTP_FROM")),
        )

    def require_user(roles):
        user = service.current_user()
        if not user:
            raise SessionExpired()
        if user["role"] not in roles or (
            reports_only and user["role"] != "Administrator"
        ):
            raise PermissionError()
        return user

    @bp.get("/api/workspace")
    def workspace():
        user = require_user({"Administrator", "Applicant"})
        data = service.workspace(user)
        return jsonify(
            {**data, "user": user, "reportsOnly": reports_only, "csrf": token()}
        )

    if not reports_only:

        @bp.get("/api/applications/<int:case_id>")
        def submission(case_id):
            user = require_user({"Administrator"})
            return jsonify(service.submission(user, case_id))

        @bp.get("/api/cases/<int:case_id>")
        def detail(case_id):
            user = require_user({"Administrator"})
            return jsonify(service.case(user, case_id))

        @bp.post("/api/actions/<action>")
        def change(action):
            roles = (
                {"Applicant"}
                if action in APPLICANT
                else {"Administrator"}
                if action in ADMIN
                else set()
            )
            user = require_user(roles)
            data = request.get_json()
            if not isinstance(data, dict):
                return jsonify(message="Expected an object."), 400
            service.change(user, action, data)
            return jsonify(ok=True)

        @bp.post("/api/cases/<int:case_id>/files")
        def upload(case_id):
            user = require_user({"Applicant"})
            file = request.files["file"]
            file.seek(0, 2)
            size = file.tell()
            file.seek(0)
            if size > upload_mb * 1024 * 1024:
                return jsonify(message=f"Choose a file up to {upload_mb} MB."), 413
            return jsonify(key=service.upload(user, case_id, file))

        @bp.get("/api/applications/<int:case_id>/documents/<key>")
        def own_file(case_id, key):
            user = require_user({"Applicant"})
            return service.own_file(user, case_id, key)

        @bp.get("/api/cases/<int:case_id>/files/<int:item>")
        def attachment(case_id, item):
            user = require_user({"Administrator"})
            return service.attachment(user, case_id, item)

    @bp.errorhandler(PermissionError)
    def denied(_exc):
        if hasattr(service, "deny"):
            service.deny()
        return (
            jsonify(message="Access denied. Check your assignment and permissions."),
            403,
        )

    @bp.errorhandler(SessionExpired)
    def login_needed(_exc):
        session.clear()
        return (
            jsonify(message="Session ended. Please sign in again.", csrf=token()),
            401,
        )

    @bp.errorhandler(UserError)
    def invalid(exc):
        return jsonify(message=str(exc)), 422

    return bp


class SessionExpired(Exception):
    pass


class UserError(Exception):
    """Use only for safe, human-readable validation messages."""
