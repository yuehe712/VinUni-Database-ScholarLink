#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [ ! -x backend/.venv/bin/python ]; then
  runner="${PYTHON:-python3}"
  if [ -z "${PYTHON:-}" ] && [ -x /opt/anaconda3/bin/python ]; then
    runner=/opt/anaconda3/bin/python
  fi
  "$runner" -m venv backend/.venv
fi
python_bin=backend/.venv/bin/python
if ! "$python_bin" -c 'import flask, argon2, mysql.connector, waitress' 2>/dev/null; then
  "$python_bin" -m pip install --disable-pip-version-check -r backend/requirements.txt
fi
if [ ! -f "${SCHOLARLINK_CONFIG:-backend/.private/settings.json}" ]; then
  "$python_bin" -m backend.setup_db
fi
"$python_bin" -m backend.check_mysql
echo "ScholarLink is starting at http://127.0.0.1:5080/  (Ctrl+C to stop)"
exec "$python_bin" -m waitress --listen=127.0.0.1:5080 --threads=4 --max-request-body-size=6291456 --call backend.run:create_app
