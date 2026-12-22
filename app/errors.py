"""Turn validation problems and PL/SQL application errors into JSON responses."""
from __future__ import annotations

import oracledb
from flask import Flask, jsonify

# Codes raised by fare_pkg with RAISE_APPLICATION_ERROR, mapped to HTTP status codes.
ORA_STATUS = {
    20001: 404,  # product not found or inactive
    20002: 400,  # invalid quantity
    20003: 409,  # machine not found or out of service
    20004: 404,  # card not found or blocked
    20005: 409,  # insufficient balance
    20006: 400,  # invalid amount
    20007: 404,  # sale not found
    20008: 409,  # sale already refunded
    20009: 400,  # unknown rider type
    20010: 400,  # invalid payment method
}


class ApiError(Exception):
    def __init__(self, message: str, status: int = 400):
        super().__init__(message)
        self.message = message
        self.status = status


def plsql_message(error: oracledb._Error) -> str:
    """'ORA-20005: Insufficient balance ...\nORA-06512: ...' -> 'Insufficient balance ...'"""
    first_line = error.message.splitlines()[0]
    return first_line.split(": ", 1)[1] if ": " in first_line else first_line


def register_error_handlers(app: Flask) -> None:
    @app.errorhandler(ApiError)
    def handle_api_error(err: ApiError):
        return jsonify(error=err.message), err.status

    @app.errorhandler(oracledb.DatabaseError)
    def handle_db_error(exc: oracledb.DatabaseError):
        (error,) = exc.args
        status = ORA_STATUS.get(error.code)
        if status is None:
            app.logger.exception("Unexpected database error")
            return jsonify(error="Database error"), 500
        return jsonify(error=plsql_message(error)), status

    @app.errorhandler(404)
    def handle_not_found(_):
        return jsonify(error="Not found"), 404

    @app.errorhandler(405)
    def handle_method_not_allowed(_):
        return jsonify(error="Method not allowed"), 405
