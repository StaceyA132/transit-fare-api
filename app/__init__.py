"""Flask application factory."""
from __future__ import annotations

import logging

from flask import Flask, send_from_directory

from .config import Config
from .db import init_pool
from .errors import register_error_handlers
from .routes import api


def create_app(config: type[Config] = Config) -> Flask:
    app = Flask(__name__, static_folder="static", static_url_path="/static")
    app.config.from_object(config)
    app.json.sort_keys = False
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")

    init_pool(app)
    register_error_handlers(app)
    app.register_blueprint(api)

    @app.get("/")
    def index():
        return send_from_directory(app.static_folder, "index.html")

    return app
