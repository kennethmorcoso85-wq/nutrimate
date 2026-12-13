# NutriMate Django REST API

Django REST API for the NutriMate Flutter app. The backend uses SQLite and
stores its database in `backend/db.sqlite3`.

## Setup

From this folder, create and activate a virtual environment, then install:

```powershell
py -3.13 -m venv .venv
.\.venv\Scripts\Activate.ps1
$env:DJANGO_DEBUG = "true"
$env:DJANGO_SECRET_KEY = [guid]::NewGuid().ToString()
pip install -r requirements.lock
python manage.py migrate
python manage.py createsuperuser --email nutrimate@admin.com --name "NutriMate Administrator"
python manage.py runserver 0.0.0.0:8000
```

No database server or database credentials are required. Django reads and
writes the existing `backend/db.sqlite3` file. Migrations update its schema
without deleting the database or its records; back up this file before
applying migrations to important data.

Set the administrator password when prompted. Use this same account to sign in
to the Flutter Admin dashboard and to Django Admin at `/django-admin/`; do not
create an admin account through public signup. Public signup only creates
regular users, and the Admin dashboard's create-user feature also creates only
regular users.

The API is served under `/api/v1/`. The Flutter Android emulator uses
`http://10.0.2.2:8000/api/v1/`; Windows desktop, web, and iOS simulator use
`http://127.0.0.1:8000/api/v1/`.

For a physical phone on the same Wi-Fi, use the computer's LAN IPv4 address
(for example `192.168.1.7`) for the Flutter API URL and allow that host in
Django. This HTTP setup is for local development only. In PowerShell, replace
the example IP with the computer's current address, then start the server:

```powershell
$env:DJANGO_ALLOWED_HOSTS = "127.0.0.1,localhost,10.0.2.2,192.168.1.7"
python manage.py runserver 0.0.0.0:8000
```

In another terminal, launch Flutter with the same IP:

```powershell
flutter run --dart-define=NUTRIMATE_API_BASE_URL=http://192.168.1.7:8000/api/v1/
```

The phone and computer must be on the same Wi-Fi, and Windows Firewall must
allow inbound TCP traffic on port `8000`. Set `NUTRIMATE_API_BASE_URL` at build
time to override the Flutter default.

## Available endpoints

- `GET /health/`
- `POST /auth/register/` (public registration always creates a User)
- `POST /admin/users/create/` (Admin creates a regular User account)
- `POST /auth/token/` and `POST /auth/token/refresh/` (JWT)
- `GET|PATCH /auth/me/` and `GET /auth/export/`
- `POST /auth/change-password/`, email-verification, and password-reset endpoints
- `DELETE /auth/account/` (requires the current password)
- `GET /admin/dashboard/`
- `GET /admin/reports/` (date-filtered aggregate counts)
- `GET /admin/audit/` (admin-only audit events)
- `GET /admin/users/`, `PATCH /admin/users/{id}/` (`is_active`)
- `GET|POST /categories/`, `GET|PATCH|DELETE /categories/{id}/`
- `GET|POST /foods/`, `GET|PATCH|DELETE /foods/{id}/`
- `GET|POST /meals/`, `GET|PATCH|DELETE /meals/{id}/`
- `GET|PUT /water/today/`
- `GET /water/daily/?date=YYYY-MM-DD`
- `GET|POST /water/entries/`, `GET|PATCH|DELETE /water/entries/{id}/`
- `GET|POST /measurements/`, `GET|PATCH|DELETE /measurements/{id}/`
- `GET|POST /content/`, `GET|PATCH|DELETE /content/{id}/`
- `GET|POST /recommendations/`, `GET|PATCH|DELETE /recommendations/{id}/`
- `GET|POST /announcements/`, `GET|PATCH|DELETE /announcements/{id}/`

Food and category writes, dashboard stats, and user administration require a
server-authorized admin account. Create the shared administrator once with
`createsuperuser`. Users can only access their own meal and water records.
When a meal references a published catalog food and serving count, the API
calculates and stores its name, calories, and macros from the server-side food
record; client-submitted totals cannot override those calculations. Existing
manually logged meals remain supported for compatibility.

Protected API endpoints always require a valid JWT, including in development;
there is no implicit development user or authentication bypass.

Email verification and password reset use one-time codes that expire after
15 minutes. In development without SMTP configuration, codes are printed to the
backend console. To send real email, configure these environment variables
before starting Django:

```powershell
$env:DJANGO_EMAIL_HOST = "smtp.example.com"
$env:DJANGO_EMAIL_PORT = "587"
$env:DJANGO_EMAIL_USER = "your-smtp-user"
$env:DJANGO_EMAIL_PASSWORD = "your-smtp-password"
$env:DJANGO_EMAIL_USE_TLS = "true"
$env:DJANGO_DEFAULT_FROM_EMAIL = "noreply@example.com"
```

Never commit SMTP credentials. Announcements are shown in the authenticated
in-app feed when their publish time is reached; push delivery is not configured.
User export and admin reports contain only the requesting user's data or
aggregate counts, respectively.

Daily water totals include itemized water entries plus an explicit
`manual_adjustment_ml` value. This preserves totals entered before itemized
logging was available and prevents entry create/update/delete operations from
silently losing those amounts. The daily endpoint returns a selected date's
saved total without creating an empty database row.

Login, public registration, email-verification requests, and password-reset
endpoints use scoped API throttles. Django's default local-memory cache is
process-local; configure a shared cache for multi-worker or multi-instance
deployments by setting both `DJANGO_CACHE_BACKEND` and `DJANGO_CACHE_LOCATION`.
Install the selected backend's required package separately when applicable.

`DJANGO_DEBUG` defaults to false and `DJANGO_SECRET_KEY` is required. For
production, set a unique secret, `DJANGO_DEBUG=false`,
`DJANGO_ALLOWED_HOSTS`, and explicit `CORS_ALLOWED_ORIGINS`; configure the
reverse proxy to serve HTTPS. If TLS terminates at a trusted proxy, set
`DJANGO_SECURE_PROXY_SSL_HEADER` to a comma-separated Django header/value pair
(for example `HTTP_X_FORWARDED_PROTO,https`) only when that proxy removes
client-supplied copies of the header and sets its own value.
`SECURE_SSL_REDIRECT`, secure cookies, and HSTS are enabled by default when
debug is off. Do not enable `DJANGO_ALLOW_ALL_CORS` outside isolated local
development. SQLite is intended for local development and small deployments;
assess database concurrency and backup requirements before using it in
production.

`requirements.lock` pins the backend dependency graph and hashes. Update it
from the declared ranges in `requirements.txt` using pip-tools, review the
resolved versions, and install from the lock file for repeatable environments.
For signed Android release artifacts, provide `NUTRIMATE_ANDROID_KEYSTORE`,
`NUTRIMATE_ANDROID_STORE_PASSWORD`, `NUTRIMATE_ANDROID_KEY_ALIAS`, and
`NUTRIMATE_ANDROID_KEY_PASSWORD` through a protected build environment. Never
commit keystores or signing passwords; without these values the release build
is unsigned rather than signed with the debug key.
