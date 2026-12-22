FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /srv/app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app
COPY db ./db
COPY wsgi.py .

RUN useradd --create-home appuser
USER appuser

EXPOSE 8080

# Apply any schema changes, then serve with gunicorn (python-oracledb thin mode needs no Oracle client).
CMD ["sh", "-c", "python -m db.migrate && exec gunicorn --bind 0.0.0.0:8080 --workers 2 --access-logfile - wsgi:app"]
