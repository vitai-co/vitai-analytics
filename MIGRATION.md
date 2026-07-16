# مهاجرت Umami (analytics.vitai.ir) به سرور جدید

Umami بدون‌حالت (stateless) است؛ **همهٔ داده در PostgreSQL** است. پس مهاجرت یعنی:
بکاپِ Postgres قدیمی → بالا آوردن همان image روی سرور جدید → ری‌استورِ Postgres → سوییچ DNS.

چون کل دیتابیس منتقل می‌شود، `websiteId` (`23e536f9-8b1a-4215-8651-376f66293a9b`) ثابت می‌ماند
و **web لازم نیست دوباره instrument یا build شود** (به شرط اینکه دامنه `analytics.vitai.ir` ثابت بماند).

## پیش‌نیازها که باید از سرور فعلی برداری
- رشتهٔ اتصال Postgres قدیمی: `postgresql://USER:PASS@umami-azt-service:5432/umamilvd_db`
- مقدار `APP_SECRET` (یا در نسخهٔ قدیمی `HASH_SALT`) از env سرویس فعلی → **عیناً** روی سرور جدید بگذار.
- تگ دقیق نسخهٔ image فعلی (اگر پین شده). نسخهٔ سرور جدید باید هم‌سطح یا جدیدتر باشد.

## گام ۱ — بکاپ (روی جایی که به Postgres قدیمی دسترسی دارد)
host قدیمی داخلیِ Runflare است و معمولاً از بیرون در دسترس نیست. پس این را از
کنسول/شل داخل محیط Runflare یا یک کانتینر متصل به شبکهٔ داخلی اجرا کن:

```bash
export SRC_DATABASE_URL='postgresql://USER:PASS@umami-azt-service:5432/umamilvd_db'
./scripts/backup.sh
# خروجی: umami-backup-YYYYMMDD-HHMMSS.dump  → این فایل را به سرور جدید کپی کن
```

اگر `pg_dump` در آن محیط نیست، با یک کانتینر موقت بگیر:
```bash
docker run --rm --network <runflare-net> -e PGPASSWORD=PASS postgres:16-alpine \
  pg_dump -h umami-azt-service -U USER -d umamilvd_db -Fc --no-owner --no-privileges \
  > umami-backup.dump
```

## گام ۲ — بالا آوردن سرور جدید (Docker)
```bash
cp .env.example .env      # مقادیر واقعی؛ APP_SECRET همان قدیمی
docker compose up -d
docker compose ps         # صبر کن db سالم (healthy) شود
```

## گام ۳ — ری‌استور
```bash
./scripts/restore.sh umami-backup-YYYYMMDD-HHMMSS.dump
```
اگر Postgresِ سرور جدید مدیریت‌شده است (نه کانتینر compose):
```bash
DEST_DATABASE_URL='postgresql://USER:PASS@host:5432/umami' \
  ./scripts/restore.sh umami-backup-YYYYMMDD-HHMMSS.dump
```

## گام ۴ — اعتبارسنجی (قبل از سوییچ DNS)
با یک زیردامنهٔ موقت یا `http://SERVER_IP:3000` باز کن و چک کن:
- [ ] لاگین ادمین کار می‌کند
- [ ] لیست websiteها + `websiteId` بالا هست
- [ ] آمار تاریخی (بازدید/رویدادها) دیده می‌شود

## گام ۵ — سوییچ DNS و TLS
- رکورد `analytics.vitai.ir` را به سرور جدید point کن.
- TLS را روی سرور جدید تأمین کن (reverse proxy مثل Caddy/nginx جلوی پورت 3000، یا TLS مدیریت‌شدهٔ پلتفرم).
- چون `NEXT_PUBLIC_UMAMI_URL` همان `analytics.vitai.ir` است، با ثابت‌ماندن دامنه هیچ تغییری در web لازم نیست.

## گام ۶ — پاک‌سازی
- سرویس قدیمی Runflare را **چند روز نگه دار** (rollback سریع).
- بعد از اطمینان، سرویس Umami و Postgres قدیمی را حذف کن.

## اگر سرور جدید هم Runflare است
همین ریپو + Dockerfile تک‌خطی را روی یک سرویس جدید deploy کن (Expose Port = 3000)،
یک Postgres مدیریت‌شدهٔ جدید بساز، `DATABASE_URL` و `APP_SECRET` را ست کن،
و برای ری‌استور از مسیر `DEST_DATABASE_URL` در `restore.sh` استفاده کن.
