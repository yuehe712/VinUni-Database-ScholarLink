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
if [ ! -f "${SCHOLARLINK_CONFIG:-backend/.private/phase3.json}" ]; then
  "$python_bin" -m backend.setup_db
fi
"$python_bin" -m backend.check_mysql
port="${SCHOLARLINK_PORT:-5080}"
if ! [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] || (( port > 65535 )); then
  echo "Invalid SCHOLARLINK_PORT" >&2
  exit 1
fi
export SCHOLARLINK_ORIGIN="${SCHOLARLINK_ORIGIN:-http://127.0.0.1:$port}"
echo "ScholarLink is starting at http://127.0.0.1:$port/  (Ctrl+C to stop)"
exec "$python_bin" -m backend.serve "$port"
