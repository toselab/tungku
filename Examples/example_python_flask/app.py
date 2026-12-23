# example_python_flask: one Flask page on Python 3.15, started by the app as the site's own server.
import os
import platform
import sqlite3
import ssl
from importlib.metadata import version

from flask import Flask, request

app = Flask(__name__)


@app.get("/")
def home():
    text = (
        "example_python_flask: ok\n"
        f"Python {platform.python_version()}, Flask {version('flask')}, "
        f"SQLite {sqlite3.sqlite_version}, {ssl.OPENSSL_VERSION}\n"
        f"host: {request.host}, behind the web server: {request.headers.get('X-Forwarded-Proto', 'no')}\n"
    )
    return text, 200, {"Content-Type": "text/plain; charset=utf-8"}


if __name__ == "__main__":
    app.run(host="127.0.0.1", port=int(os.environ["PORT"]))
