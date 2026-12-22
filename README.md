# Transit Fare API

[![CI](https://github.com/StaceyA132/transit-fare-api/actions/workflows/ci.yml/badge.svg)](https://github.com/StaceyA132/transit-fare-api/actions/workflows/ci.yml)

Full-stack fare and ticket sales app for a transit system. Oracle PL/SQL handles fare pricing
and sales records, a Flask API serves the data, and a plain JavaScript page acts as the ticket
machine and back-office console. Everything runs in Docker, with scripts for setup and backups
on Linux (Bash) and Windows (PowerShell), and a guide for deploying to AWS EC2.

![Ticket machine and fare card screen](docs/screenshots/ticket-machine.png)

![Daily revenue report and recent sales](docs/screenshots/reports.png)

## What it does

- **Sell tickets** at a ticket machine: single rides, express rides, 7-day and 30-day passes,
  with full, student (25% off) and reduced (50% off) fares. Pay by cash, credit, debit or fare card.
- **Fare cards**: issue new cards, look up balance and recent activity, reload with $1 to $200.
  Paying with a card uses the card's own rider type and can never overdraw it.
- **Refunds** that put money back on the card, and refuse to refund a reload that was already spent.
- **Audit trail**: every sale and refund is logged by a database trigger, and every fare change
  is kept in a price history table.
- **Daily revenue report** by station and payment method, with refunds counted separately.

## How it is built

```
Browser (HTML/CSS/JS, fetch)
        │  JSON over HTTP
        ▼
Flask REST API (Python, gunicorn)  ── validates input, maps errors to HTTP codes
        │  python-oracledb, bind variables
        ▼
Oracle Database Free 23ai
  ├─ fare_pkg (PL/SQL package): fare math, record_sale, issue_card, reload_card, refund_sale
  ├─ triggers: sale audit log, fare price history, total = unit price × quantity
  ├─ views: v_daily_revenue, v_station_revenue
  └─ constraints: balance ≥ 0, quantity 1-10, valid payment methods and statuses
```

All business rules live in the database, so every client (this page, a ticket machine, a mobile
app) gets the same fare math. Writes go through `fare_pkg`, which locks the fare card row
(`SELECT ... FOR UPDATE`) so two machines can't spend the same balance at once.

| Area | Tools |
| --- | --- |
| Database | Oracle SQL, PL/SQL packages, triggers, views, Data Pump (expdp/impdp) |
| Back end | Python 3.12, Flask, python-oracledb, gunicorn |
| Front end | HTML, CSS, JavaScript (fetch / AJAX, no framework) |
| Ops | Docker, Docker Compose, Bash, PowerShell, cron / Task Scheduler |
| Cloud | AWS EC2 (Amazon Linux 2023), security groups, user data |
| Quality | pytest (71 tests), GitHub Actions CI, ShellCheck, PSScriptAnalyzer |

## Run it locally

You need Docker Desktop (Mac/Windows) or Docker Engine (Linux).

```bash
git clone https://github.com/StaceyA132/transit-fare-api.git
cd transit-fare-api
./scripts/setup.sh                 # Windows: powershell -File .\scripts\setup.ps1
```

Then open <http://localhost:8080>. The first start downloads the Oracle image and takes a few
minutes. Setup writes a `.env` file with random passwords; keep it, because the database volume
uses those passwords. To start over completely: `docker compose down -v`.

## API

| Method | Path | What it does |
| --- | --- | --- |
| GET | `/api/health` | API and database status |
| GET | `/api/products` | Fare products and base prices |
| GET | `/api/rider-types` | Full, student, reduced and their discounts |
| GET | `/api/machines` | Ticket machines, stations and status |
| GET | `/api/quote?product=&rider_type=&quantity=` | Price from `fare_pkg.calc_fare` |
| POST | `/api/sales` | Sell tickets (`fare_pkg.record_sale`) |
| GET | `/api/sales?limit=&machine_id=` | Recent sales |
| GET | `/api/sales/{id}` | One sale |
| POST | `/api/sales/{id}/refund` | Refund (`fare_pkg.refund_sale`) |
| GET | `/api/sales/{id}/audit` | Audit log rows written by the trigger |
| POST | `/api/cards` | Issue a fare card |
| GET | `/api/cards/{number}` | Balance and recent activity |
| POST | `/api/cards/{number}/reload` | Add value (`fare_pkg.reload_card`) |
| GET | `/api/reports/daily?date=YYYY-MM-DD` | Revenue by payment method and station |

Example:

```bash
curl -X POST http://localhost:8080/api/sales -H "Content-Type: application/json" \
  -d '{"machine_id":"TVM-101","product_code":"SINGLE_RIDE","quantity":2,
       "payment_method":"FARE_CARD","card_number":"1000200030004001"}'
```

Errors come back as JSON with a matching status code, for example
`409 {"error": "Insufficient balance: card has 1.00, fare is 3.00"}`. The message comes straight
from the PL/SQL `RAISE_APPLICATION_ERROR` call.

## Tests

```bash
pip install -r requirements-dev.txt
./scripts/run_tests.sh             # starts a throwaway Oracle container on port 1522
```

The 71 tests cover the SQL script runner and input validation, then go end to end through
Flask into PL/SQL: fare math and rounding, card payments, insufficient balance, blocked cards,
out-of-service machines, refunds, reloads, the daily report and each trigger. CI runs the same
suite against an Oracle service container on every push.

## Operations

| Task | Linux / macOS | Windows |
| --- | --- | --- |
| Start everything | `./scripts/setup.sh` | `.\scripts\setup.ps1` |
| Back up (Data Pump, keeps newest 7) | `./scripts/backup.sh` | `.\scripts\backup.ps1` |
| Restore a backup | `./scripts/restore.sh backups/<file>.dmp.gz` | |
| Check a deployment | `./scripts/smoke_test.sh http://host` | |
| Rebuild the schema | `docker compose exec api python -m db.migrate --reset` | same |

## Deploy to AWS

See [docs/aws-deploy.md](docs/aws-deploy.md): launch an Amazon Linux 2023 EC2 instance, paste
[`deploy/aws/user-data.sh`](deploy/aws/user-data.sh) as user data, and it installs Docker, starts
the stack on port 80 and schedules nightly backups.

## Project layout

```
app/            Flask app: routes, validation, error mapping, static page
db/             SQL scripts (tables, fare_pkg, triggers, views, seed) and migrate.py
scripts/        setup, backup, restore, smoke test, test runner (Bash + PowerShell)
deploy/aws/     EC2 user data
tests/          pytest unit and integration tests
```

Fares, stations and cards are made-up sample data.
