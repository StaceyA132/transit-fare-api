import os


class Config:
    """Settings come from environment variables so the same image runs locally and on AWS."""

    DB_USER = os.environ.get("DB_USER", "fares")
    DB_PASSWORD = os.environ.get("DB_PASSWORD", "FaresPass123")
    DB_DSN = os.environ.get("DB_DSN", "localhost:1521/FREEPDB1")
    DB_POOL_MIN = int(os.environ.get("DB_POOL_MIN", "1"))
    DB_POOL_MAX = int(os.environ.get("DB_POOL_MAX", "4"))
