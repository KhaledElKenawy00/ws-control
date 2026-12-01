# WhatsApp Manager

Multi-account WhatsApp Web desktop manager with Supabase backend.

## Stack
- Flutter Desktop (Windows/Linux)
- Supabase PostgreSQL + Edge Functions + Auth + RLS
- Chromium for WhatsApp Web sessions

## Supabase setup
```bash
supabase start
supabase db reset  # applies migrations
supabase functions serve api
```
Set function secrets from `supabase/functions/.env.example`.

## Flutter setup
```bash
flutter pub get
# update lib/core/constants/app_constants.dart with your Supabase URL + anon key
flutter run -d windows   # or linux
```

## First-time super admin
Master admin key is `MASTER_ADMIN_KEY` secret. Login via app Super Admin Access.

## Windows build
```bash
flutter pub get
flutter build windows --release
```
Output: `build/windows/x64/runner/Release/`

Build installer with Inno Setup using `installer.iss`.
