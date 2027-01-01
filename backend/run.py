"""Local Flask application. Start from the repo root with bash backend/start.command."""

import os
from flask import Flask, jsonify
from werkzeug.exceptions import HTTPException
from backend.db import CONFIG, settings
from backend.service import Service
from backend.portal import portal


def load_mail_settings(path=None):
    """Read SMTP_* lines from backend/.private/smtp.env. Variables that are already set win."""
    path = path or CONFIG.parent / "smtp.env"
    if not path.is_file():
        return
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        name, found, value = line.partition("=")
        if found and name.strip().startswith("SMTP_"):
            os.environ.setdefault(name.strip(), value.strip().strip("\"'"))


def create_app(config=None, service=None, *, upload_mb=5):
    load_mail_settings()
    config = config or settings()
    app = Flask(__name__, static_folder=None)
    app.config.update(
        SECRET_KEY=config["secret"],
        SESSION_COOKIE_NAME="sl3_" + config.get("prefix", "test") + "sid",
        SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_SAMESITE="Strict",
        SESSION_COOKIE_SECURE=os.getenv("SCHOLARLINK_HTTPS") == "1",
        MAX_CONTENT_LENGTH=6 * 1024 * 1024,
        MAX_FORM_MEMORY_SIZE=256 * 1024,
        TRUSTED_HOSTS=["localhost", "127.0.0.1"],
    )
    service = service or Service(config)
    app.extensions["scholarlink"] = service
    app.register_blueprint(portal(service, upload_mb=upload_mb))

    @app.errorhandler(Exception)
    def safe_error(exc):
        if isinstance(exc, HTTPException):
            return jsonify(message=exc.description), exc.code
        if isinstance(exc, (KeyError, TypeError, ValueError)):
            return jsonify(message="Check the form fields and dates."), 422
        code = getattr(exc, "errno", None)
        if code == 1644:
            msg = getattr(exc, "msg", "Operation rejected.")
            if "Unauthorized" in msg or "access denied" in msg.lower():
                service.deny()
                return jsonify(message="Access denied or invalid stage."), 403
            return jsonify(message=msg), 409
        if code in (1062, 1216, 1217, 1451, 1452, 3819, 1406, 1264, 1265):
            return (
                jsonify(
                    message="This record already exists, is not valid or is used by other data, so nothing was changed."
                ),
                409,
            )
        # Do not print SQL, bind values, user input, secrets or reset links.
        app.logger.error("Backend error class=%s code=%s", type(exc).__name__, code)
        return (
            jsonify(
                message="Service unavailable. Check MySQL and the local configuration."
            ),
            503,
        )

    return app


if __name__ == "__main__":
    app = create_app()
    if not (os.getenv("SMTP_HOST") and os.getenv("SMTP_FROM")):
        print("SMTP not configured. Email recovery is disabled.")
    print("ScholarLink  →  http://127.0.0.1:5080/")
    print("Administrator: admin@scholarlink.test")
    app.run(host="127.0.0.1", port=5080, debug=False, use_reloader=False)
