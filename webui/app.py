"""Web UI of xdp_lb: edits the configuration database, then runs "xdp_lb_userspace apply"."""
import os
import sqlite3
import subprocess
from pathlib import Path
from urllib.parse import urlsplit

from flask import Flask, abort, flash, redirect, render_template, request

DB = "/var/lib/xdp_lb/xdp_lb.db"
SCHEMA = (Path(__file__).parent.parent / "xdp_lb_schema.sql").read_text()
APPLY = ["sudo", "-n", "/usr/local/sbin/xdp_lb_userspace", "apply"]

app = Flask(__name__)
app.secret_key = os.urandom(16)  # signs the flash() messages


def open_db():
    db = sqlite3.connect(DB)
    db.row_factory = sqlite3.Row
    db.executescript(SCHEMA)
    return db


def apply(edit, *args):
    """Runs edit(db, *args) and applies the result; on an error the old values are kept."""
    db = open_db()
    old = sqlite3.connect(":memory:")
    db.backup(old)
    try:
        with db:
            edit(db, *args)
    except (sqlite3.Error, ValueError) as error:
        flash(f"Not applied: {error}")
        return False

    result = subprocess.run(APPLY, capture_output=True, text=True)
    if result.returncode == 0:
        flash("Applied")
        return True
    old.backup(db)
    flash(f"Not applied: {result.stderr}")
    # 2: it failed after it began to write, so write the old values again.
    if result.returncode == 2 and subprocess.run(APPLY).returncode:
        flash("The old values could not be written back. Check the load balancer.")
    return False


def read_services(db):
    services = [dict(row) for row in db.execute("SELECT * FROM service ORDER BY id")]
    for service in services:
        rows = db.execute("SELECT address FROM backend WHERE service_id = ? ORDER BY id", (service["id"],))
        service["backends"] = "\n".join(row["address"] for row in rows)
    return services


def save_device(db, form):
    db.execute("REPLACE INTO device (id, ip_address, fragment_handling, icmp_pmtu) VALUES (1, ?, ?, ?)",
               (form["ip_address"].strip(), "fragment_handling" in form, "icmp_pmtu" in form))


def save_service(db, service_id, form):
    values = (form["vip"].strip(), int(form["port"]), form["protocol"], form["mode"])
    backends = form["backends"].split()
    if not backends:
        raise ValueError("a service needs at least one backend")

    if service_id:
        db.execute("UPDATE service SET vip = ?, port = ?, protocol = ?, mode = ? WHERE id = ?",
                   (*values, service_id))
        db.execute("DELETE FROM backend WHERE service_id = ?", (service_id,))
    else:
        service_id = db.execute("INSERT INTO service (vip, port, protocol, mode) VALUES (?, ?, ?, ?)",
                                values).lastrowid
    db.executemany("INSERT INTO backend (service_id, address) VALUES (?, ?)",
                   [(service_id, address) for address in backends])


def delete_service(db, service_id):
    db.execute("DELETE FROM service WHERE id = ?", (service_id,))


@app.before_request
def refuse_other_sites():
    """There is no login, so a POST must come from a page of this UI."""
    origin = urlsplit(request.headers.get("Origin", ""))
    if request.method == "POST" and origin.hostname not in ("127.0.0.1", "localhost"):
        abort(403)


@app.get("/")
def index():
    db = open_db()
    device = db.execute("SELECT * FROM device").fetchone() or {}
    return render_template("index.html", device=device, services=read_services(db))


@app.post("/device")
def device_form():
    apply(save_device, request.form)
    return redirect("/")


@app.route("/service", methods=["GET", "POST"])
@app.route("/service/<int:service_id>", methods=["GET", "POST"])
def service_form(service_id=None):
    service = next((s for s in read_services(open_db()) if s["id"] == service_id), None)
    if service_id and not service:
        abort(404)
    if request.method == "POST":
        if apply(save_service, service_id, request.form):
            return redirect("/")
        service = request.form  # show what was typed, so it can be corrected
    return render_template("service.html", service=service or {})


@app.post("/service/<int:service_id>/delete")
def delete_form(service_id):
    apply(delete_service, service_id)
    return redirect("/")


@app.get("/history")
def history():
    rows = open_db().execute("SELECT at, config FROM apply_log ORDER BY id DESC LIMIT 50")
    return render_template("history.html", rows=rows)


if __name__ == "__main__":
    app.run("127.0.0.1", 8080, threaded=False)  # one change at a time
