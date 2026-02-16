# Dental Clinic Demo (WordPress + Docker)

This repository is a self-contained WordPress demo template.
It includes:
- full WordPress files in `site/`
- a seeded database in `db/seed.sql`
- Docker services for WordPress, MariaDB, and WP-CLI

## Demo Login
- Username: `demo_admin`
- Password: `demo_admin`

For local/demo use only. Do not use this setup for production.

## Quick Start
1. Copy environment file:
   - `cp .env.example .env`
2. Edit `.env`:
   - required: `HOST_PORT`, `SITE_URL`, `DB_PASSWORD`, `DB_ROOT_PASSWORD`
   - recommended: set unique `WP_*_KEY` and `WP_*_SALT` values
   - optional: `APP_SECRET_KEY`
3. Start containers:
   - `docker compose up -d`
4. Finalize setup:
   - `./setup.sh`

Open the site at `SITE_URL`, then sign in at `SITE_URL/wp-admin`.

## Typical Local Values
```env
HOST_PORT=8082
SITE_URL=http://localhost:8082
```

If those ports are already in use, choose different values and keep `SITE_URL` aligned with `HOST_PORT`.

## What setup.sh Does
- waits for DB + WordPress readiness
- applies `SITE_URL` in DB (`home`, `siteurl`, serialized replacements)
- enforces one admin account (`demo_admin`)
- normalizes admin email to `demo@example.test`
- clears credential-like DB options (SMTP/API/secret fields)
- sets `secret_key` from `APP_SECRET_KEY` if provided
- registers used uploads as media attachments when missing

## Reset to Seed State
`db/seed.sql` is imported only when DB volume is created.

```bash
docker compose down -v
docker compose up -d
./setup.sh
```

## Notes
- `.env` is intentionally ignored and must stay local.
- To inspect WordPress state with WP-CLI:
  - `docker compose run --rm wpcli plugin list`
