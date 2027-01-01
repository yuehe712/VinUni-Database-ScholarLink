"""Application service for the existing ScholarLink blueprint."""

import io
import time
from flask import send_file
from backend.mysql_bridge import execute_workflow
from . import catalog, profiles, queries
from .auth import Auth, HASHER, email_address, password
from .db import session_db, one, call, need, enum, ident, string, scalar


def role(user):
    return "admin" if user["role"] == "Administrator" else "applicant"


def new_admin(data):
    """Validated fields of an administrator account. The password is hashed by the caller."""
    return (
        string(data.get("name"), 120),
        email_address(data.get("email")),
        string(data.get("employee"), 20),
        password(data.get("password"), 12),
    )


def workflow_input(action, data):
    for key in ["id", "period", "offer", "item", "major", "newAdmin"]:
        if key in data:
            ident(data[key])
    if action in ("verify", "reject"):
        if action == "verify":
            enum(data.get("decision"), ("Verified", "Rejected"))
        if action == "reject" or data.get("decision") == "Rejected":
            data["reason"] = string(data.get("reason"), 500)
        else:
            data["reason"] = None
    if action == "result":
        enum(data.get("result"), ["Waitlist", "Fail", "Pass"])
    if action == "evaluate":
        enum(data.get("decision"), ("Eligible", "Ineligible"))
        data["reason"] = string(data.get("reason"), 500)
    if action == "respond":
        enum(data.get("response"), ["Accept", "Decline"])
    if action == "approve":
        awards = data.get("awards")
        need(
            isinstance(awards, list)
            and len(awards) <= 50
            and all(ident(x) for x in awards)
        )
        need(
            data.get("confirmed") is True and len(set(awards)) == len(awards),
            "Confirm unique scholarship components.",
        )
    return data


class Service(Auth):
    def expire(self):
        with session_db(self.config, "worker") as db:
            call(db, "CALL sp_expire_offers()")

    def workspace(self, user):
        staff = role(user) == "admin"
        self.expire()
        with session_db(self.config, role(user)) as db:
            data = queries.catalog(db, staff)
            data.update(
                apps=queries.cases(db, self.config, user), users=[], logs=[], slots=[]
            )
            if staff:
                data.update(queries.staff_lists(db, user))
        if staff:
            with session_db(self.config, "reporting") as db:
                data.update(queries.reports(db))
            from datetime import timedelta

            with session_db(self.config, "auth") as db:
                events = call(
                    db,
                    "CALL sec_security_events(%s,NULL,UTC_TIMESTAMP()-INTERVAL 365 DAY,UTC_TIMESTAMP()+INTERVAL 1 SECOND)",
                    (user["id"],),
                )
                data["logs"] = [
                    {
                        "event": e["EventType"],
                        "result": e["EventResult"],
                        "by": ("User #" + str(e["UserID"])) if e["UserID"] else "Guest",
                        "at": e["CreatedAt"] + timedelta(hours=7),
                    }
                    for e in reversed(events[-500:])
                ]
        return scalar(data)

    def case(self, user, aid):
        if role(user) != "admin":
            raise PermissionError()
        with session_db(self.config, "admin") as db:
            result = queries.cases(db, self.config, user, aid)
            if not result:
                raise PermissionError()
            return scalar(result[0])

    def submission(self, user, aid):
        return self.case(user, aid)

    def upload(self, user, aid, file):
        if role(user) != "applicant":
            raise PermissionError()
        with session_db(self.config, "applicant") as db:
            return profiles.upload(db, user, ident(aid), file)

    def attachment(self, user, aid, item):
        if role(user) != "admin":
            raise PermissionError()
        with session_db(self.config, "admin") as db:
            d = one(
                db,
                """SELECT f.OriginalName,f.FileBytes,f.MediaType FROM web_file f
              JOIN supporting_document d ON d.ApplicationID=f.ApplicationID AND d.FileReference=f.FileKey
              JOIN application a ON a.ApplicationID=d.ApplicationID
              WHERE a.AssignedAdminID=%s AND a.SubmittedAt IS NOT NULL AND a.ApplicationID=%s AND d.DocumentID=%s""",
                (user["id"], ident(aid), ident(item)),
            )
            if not d:
                raise PermissionError()
            return send_file(
                io.BytesIO(bytes(d["FileBytes"])),
                mimetype=d["MediaType"],
                as_attachment=True,
                download_name=d["OriginalName"],
                max_age=0,
            )

    def own_file(self, user, aid, key):
        """An applicant can reopen files of their own application, before and after submission."""
        if role(user) != "applicant":
            raise PermissionError()
        with session_db(self.config, "applicant") as db:
            f = one(
                db,
                """SELECT f.OriginalName,f.FileBytes,f.MediaType FROM web_file f
              JOIN application a ON a.ApplicationID=f.ApplicationID
              JOIN applicant p ON p.ApplicantID=a.ApplicantID
              WHERE p.UserID=%s AND f.ApplicationID=%s AND f.FileKey=%s""",
                (user["id"], ident(aid), string(key, 48)),
            )
        if not f:
            raise PermissionError()
        return send_file(
            io.BytesIO(bytes(f["FileBytes"])),
            mimetype=f["MediaType"],
            as_attachment=True,
            download_name=f["OriginalName"],
            max_age=0,
        )

    def change(self, user, action, data):
        # Retry only database deadlocks after rollback. Never retry uncertain network errors.
        for attempt in range(3):
            try:
                return self._change(user, action, data)
            except Exception as exc:
                if getattr(exc, "errno", None) != 1213 or attempt == 2:
                    raise
                time.sleep(0.04 * (attempt + 1))

    def _change(self, user, action, data):
        from backend.portal import ADMIN, APPLICANT

        account = role(user)
        if action not in (ADMIN if account == "admin" else APPLICANT):
            raise PermissionError()
        args = {}
        if action == "entity" and data.get("key") == "users":
            with session_db(self.config, "admin") as db:
                uid, status = catalog.update_account(db, user, data)
            with session_db(self.config, "auth") as db:
                return call(
                    db,
                    "CALL sp_set_account_status(%s,%s,%s)",
                    (user["id"], uid, status),
                )
        if action == "createAdmin":
            name, email, employee, pw = new_admin(data)
            with session_db(self.config, "auth") as db:
                return call(
                    db,
                    "CALL sec_create_admin(%s,%s,%s,%s,%s)",
                    (user["id"], name, email, HASHER.hash(pw), employee),
                )
        if action == "copy":
            aid = ident(data["id"])
            with session_db(self.config, "applicant") as db:
                profiles.lock(db, user["id"], aid)
                need(
                    not one(
                        db,
                        "SELECT Revision FROM web_case WHERE ApplicationID=%s AND Revision>0",
                        (aid,),
                    ),
                    "Copy only into a new, unsaved draft.",
                )
                db.commit()
                return call(
                    db,
                    "CALL sp_copy_prior_profile(%s,%s,%s)",
                    (user["id"], ident(data["source"]), aid),
                )
        if action == "entity":
            with session_db(self.config, "admin") as db:
                if data.get("key") != "slots":
                    return catalog.change_catalog(db, user, data)
                args["slot_key"] = catalog.allocation(db, data)
                action = "capacity"
                data = data["values"]
        elif action == "save":
            with session_db(self.config, "applicant") as db:
                return profiles.save(db, self.config, user, data)
        else:
            workflow_input(action, data)
            if action == "create":
                with session_db(self.config, "applicant") as db:
                    active = one(
                        db,
                        "SELECT AdmissionPeriodID id FROM admission_period WHERE Status<>'Closed' AND CURRENT_DATE BETWEEN OpeningDate AND ClosingDate",
                    )
                    # Annual windows never overlap, so at most one intake accepts applications.
                    need(
                        active and data.get("period", active["id"]) == active["id"],
                        "This intake is closed.",
                    )
                    data["period"] = active["id"]
            if action == "submit":
                with session_db(self.config, "applicant") as db:
                    profiles.prepare(db, user, data)
            if action in ("evaluate", "approve"):
                with session_db(self.config, "admin") as db:
                    x = one(
                        db,
                        """SELECT p.PreferenceID FROM application_preference p JOIN application a USING(ApplicationID)
                      WHERE a.ApplicationID=%s AND p.MajorID=%s AND a.AssignedAdminID=%s AND a.SubmittedAt IS NOT NULL""",
                        (data["id"], data["major"], user["id"]),
                    )
                    if not x:
                        raise PermissionError()
                    args["preference_id"] = x["PreferenceID"]
            if action in ("apply", "respond", "issue", "cancelApproval"):
                with session_db(self.config, account) as db:
                    scope = (
                        "o.AssignedAdminID=%s"
                        if account == "admin"
                        else "a.UserID=%s AND o.IssuedAt IS NOT NULL"
                    )
                    o = one(
                        db,
                        "SELECT o.OfferID FROM web_offers o JOIN applicant a USING(ApplicantID) WHERE o.OfferID=%s AND o.ApplicationID=%s AND "
                        + scope,
                        (data["offer"], data["id"], user["id"]),
                    )
                    if not o:
                        raise PermissionError()
                if action == "issue":
                    self.expire()
        with session_db(self.config, account) as db:
            return execute_workflow(db, user, action, data, **args)
