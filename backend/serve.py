"""Local launcher. Start one expiry loop per serving process."""

import logging
import sys
import threading

from waitress import serve
from .run import create_app


def expiry_loop(service, stop):
    while not stop.is_set():
        try:
            service.expire()
        except Exception as exc:
            logging.warning("Offer expiry retry in 60s (%s)", type(exc).__name__)
        stop.wait(60)


if __name__ == "__main__":
    app = create_app()
    stop = threading.Event()
    worker = threading.Thread(
        target=expiry_loop, args=(app.extensions["scholarlink"], stop), daemon=True
    )
    worker.start()
    try:
        serve(
            app,
            host="127.0.0.1",
            port=int(sys.argv[1]),
            threads=4,
            max_request_body_size=6291456,
        )
    finally:
        stop.set()
        worker.join(5)
