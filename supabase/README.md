# Supabase-Backend für alle Seiten auf yezun.de – Einrichtung

Ein Supabase-Projekt (`yezun-games`) für alle Seiten: zentrales Konto (yezun.de/konto), xox, handwriting, …
Dieses Verzeichnis enthält **alle** Migrationen und Edge Functions des Projekts.
Du brauchst: einen GitHub-Account, Node.js (für `npx`) und etwa 20 Minuten.

## Umzug aus xox (2026-11-10)

`supabase/` und die Workflows `supabase.yml` / `keepalive.yml` lagen bisher im Repo `xox` und sind
**unverändert** hierher umgezogen (Migrationsnamen und Timestamps identisch, damit `supabase db push` die
bestehenden Migrationen als bereits angewendet erkennt). Neu hinzugekommen:

- Migration `20261110000000_konto_recovery.sql`: Wiederherstellungs-E-Mail und Passwort-Reset
  (Tabellen `konto_recovery_emails`, `konto_tokens`, Cron-Job `purge-expired-konto-tokens`)
- Migration `20261110010000_handwriting.sql`: Tabellen `handwriting_glyphs`, `handwriting_settings`
- Edge Functions `recovery-email-set`, `recovery-email-remove`, `recovery-email-verify`,
  `password-reset-request`, `password-reset-confirm` (Helfer: `functions/_server/konto.ts`, `functions/_shared/konto.ts`)
- Migration `20261110020000_konto_password_change.sql` + Edge Function `password-change`: Passwort ändern mit
  serverseitiger Prüfung des aktuellen Passworts (Fehlversuche pro Konto begrenzt, Tabelle `konto_password_failures`),
  danach werden alle anderen Sitzungen beendet
- Migration `20261110030000_handwriting_quota.sql`: `variant` 0..2, `char` 1..4 Zeichen, höchstens 500 Glyphen pro Konto
- Migration `20261110040000_konto_token_limits.sql`: Bestätigungsmails höchstens 3 pro Empfängeradresse und Tag und
  200 pro Tag insgesamt (Tabelle `konto_mail_log`, nur Hash der Adresse); ein fehlgeschlagener Reset gibt einen
  Link nur frei, wenn seitdem kein neuerer angefordert wurde
- `config.toml`: Auth-URLs auf `/konto/` (xox-URLs bleiben erlaubt), `[functions.*]`-Einträge der neuen Functions
- Migration `20261110050000_konto_usernames_google.sql` + Edge Function `set-username`: Tabelle `konto_usernames`
  (Benutzername jedes Kontos, aus den künstlichen Adressen befüllt), `app_metadata.username` /
  `app_metadata.email_verified` im JWT, Google-Konten dürfen ihre echte Adresse in `auth.users` behalten
  (siehe Abschnitt „Google-Anmeldung“)
- Migration `20261110060000_konto_email_verified.sql`: Ein Konto ist erst nach Bestätigung der E-Mail-Adresse
  nutzbar (`recovery-email-verify` setzt `email_verified`), Handschrift-RLS verlangt ein bestätigtes Konto

- Migrationen `20261222000000_konto_pending_email.sql`, `20261222010000_konto_password_attempts.sql`,
  `20261222020000_konto_auth_guards.sql`: siehe „Kontosicherheit (2026-12-22)“
- Migration `20261224000000_tamagotchi_push.sql` + Edge Functions `tamagotchi-push`, `tamagotchi-push-send`: siehe
  „Pixelpet: Benachrichtigungen (Web Push)“

### Kontosicherheit (2026-12-22): Reihenfolge beim Einspielen

1. **Zuerst die drei Migrationen**, dann sofort die Functions. Der Workflow macht das in dieser Reihenfolge. Die alten
   Functions laufen gegen das neue Schema weiter; nur „Link erneut senden“ für eine geänderte Adresse antwortet bis zum
   Function-Deploy mit `nothing_pending`.
2. **Nie umgekehrt:** Die neuen Functions brauchen die neuen RPCs. Gegen das alte Schema schlagen Passwortänderung,
   Adresse eintragen oder entfernen und Konto löschen mit `internal` fehl.
3. Ältere SDK-Versionen funktionieren weiter.
4. Die Dashboard-Einstellung **Require current password when changing password** (Abschnitt 2) ist davon unabhängig.

Später aufräumen: `konto_password_check_allowed` und `konto_note_password_failure` werden nur noch von den alten
Functions gebraucht und können in einer späteren Migration entfallen.

Offener Vorschlag: Nie bestätigte Passwort-Konten belegen ihren Benutzernamen dauerhaft. Ein Cron-Job könnte sie nach
z. B. 30 Tagen ohne aktive Sitzung löschen (`email_verified = false`, nicht `legacy`). Das löscht Konten und ist
deshalb nicht eingebaut.

**Ab jetzt deployt nur noch dieses Repo nach Supabase.** Im Repo `xox` müssen `supabase/` und
`.github/workflows/supabase.yml` / `keepalive.yml` entfernt werden (sonst überschreiben sich zwei Repos
gegenseitig die Functions, und `db push` aus xox würde die neuen Migrationen als "remote only" bemängeln).
Die GitHub-Secrets/-Variablen aus Abschnitt 7 werden im Repo `konto` angelegt.

> Hinweis: `functions/_shared/` (Spielregeln, Profanity-Filter, Bot) wird vom xox-Frontend mitbenutzt. Nach dem
> Umzug muss xox diese Dateien selbst behalten (Kopie) – die Edge Functions hier nutzen ihre eigene Kopie.

> **Wichtig zur Sicherheit:** Der `service_role`-Schlüssel ("secret key") und das Datenbank-Passwort
> kommen **niemals** in eine Datei in diesem Repo, nicht in den Chat und nicht in eine GitHub-*Variable*.
> Öffentlich sein dürfen nur die Projekt-URL und der `anon`/"publishable"-Schlüssel.

## 1. Supabase-Projekt anlegen

1. Auf <https://supabase.com> mit GitHub anmelden.
2. **New project** → Name z. B. `yezun-games` (ein Projekt für alle Minispiele), Region **West EU (Ireland)** (`eu-west-1`; steht so in der Datenschutzerklärung, `app/src/legal/operator.ts`).
3. Ein starkes **Database Password** erzeugen lassen und in deinem Passwort-Manager speichern
   (wird in Schritt 5 und 6 gebraucht).
4. Warten, bis das Projekt bereit ist.
5. Unter **Project Settings → General** die **Reference ID** notieren (z. B. `abcdefghijklmnop`).
6. Unter **Project Settings → API Keys** notieren:
   - die **Project URL** (`https://<reference-id>.supabase.co`)
   - den **anon / publishable key** (öffentlich, darf ins Frontend)

## 2. Einstellungen im Dashboard (manuell, einmalig)

Diese Einstellungen stehen zwar in `supabase/config.toml`, die Datei gilt aber **nur für die lokale
Entwicklung**. Im gehosteten Projekt musst du sie selbst setzen:

| Wo im Dashboard | Einstellung | Wert |
|---|---|---|
| Authentication → Sign In / Providers | **Allow anonymous sign-ins** | an |
| Authentication → Sign In / Providers → **Email** | Enable Email provider | an |
| Authentication → Sign In / Providers → **Email** | **Confirm email** | **aus** |
| Authentication → Sign In / Providers → **Email** | Secure email change | aus |
| Authentication → Sign In / Providers → **Email** | **Secure password change** | **aus** (siehe unten) |
| Authentication → Sign In / Providers → **Email** | **Require current password when changing password** | **an** (siehe unten) |
| Authentication → Sign In / Providers → **Email** | **Minimum password length** | **8** |
| Authentication → URL Configuration | Site URL | `https://yezun.de/konto/` |
| Authentication → URL Configuration | Redirect URLs | `https://yezun.de/konto/`, `http://localhost:5173/konto/`, `https://yezun.de/xox/`, `http://localhost:5173/xox/` |
| Authentication → Sign In / Providers | **Allow manual linking** | **an** (Gast → Google-Konto per `linkIdentity`, siehe unten) |
| Authentication → Sign In / Providers → **Google** | Enable Sign in with Google | an (Client-ID/Secret siehe unten) |

**Secure password change** bleibt bewusst aus: Ist es an, verlangt GoTrue für jede Passwortänderung aus einer
Sitzung, die älter als 24 Stunden ist, einen Reauthentifizierungs-Code per E-Mail/SMS. Das bricht das
Gast-Upgrade (`register()` setzt bei einer meist älteren Gast-Sitzung E-Mail + Passwort per `updateUser`; ein Gast
hat keine Adresse für den Code) – und die künstlichen `.invalid`-Adressen können ohnehin keinen Code empfangen.
Die Konto-Seite ändert Passwörter über die Edge Function `password-change` (aktuelles Passwort serverseitig
geprüft).

**Require current password when changing password** muss dagegen **an** sein. Sonst kann ein gestohlenes
Access-Token das Passwort direkt bei GoTrue (`PUT /auth/v1/user`) ändern und danach auch die
Wiederherstellungs-Adresse austauschen. Mit der Einstellung verlangt GoTrue dort das aktuelle Passwort. Das
Gast-Upgrade (`register()`) und der Passwort-Reset gehen weiter, weil ein Gast noch kein Passwort hat und der Reset
über die Admin-API läuft. So schaltest du sie ein:

1. Supabase-Dashboard → Projekt `yezun-games` → **Authentication → Sign In / Providers → Email**.
2. **Require current password when changing password** einschalten (die Beschriftung kann leicht abweichen), **Save**.
   **Secure password change** bleibt aus.
3. Testen: auf der Konto-Seite einmal das Passwort ändern und ein neues Konto registrieren.

Die Einstellung funktioniert mit der alten und der neuen Fassung von `password-change`. In `config.toml` gibt es dafür
(Stand CLI 3.0.0) keinen Schlüssel, der lokale Stack läuft also ohne sie.

**Leaked password protection** (gleiche Seite, optional): lehnt Passwörter ab, die in bekannten Datenlecks stehen
(Abgleich mit HaveIBeenPwned). Der Security Advisor meldet, dass der Schutz aus ist. Je nach Tarif ist er nicht
verfügbar. Ein abgelehntes Passwort meldet die Konto-Seite als `weak_password`.

**Restrisiko:** Ein gestohlenes Access-Token bleibt bis zu 1 Stunde (`jwt_expiry`) gültig und kann in dieser Zeit die
Daten des Kontos lesen und ändern. Dauerhaften Zugang verhindern die Einstellung oben und die Trigger
`konto_guard_password` und `konto_guard_identity` (siehe „Google-Anmeldung“).

### Härtung (Pflicht, einmalig)

| Wo im Dashboard | Einstellung | Wert |
|---|---|---|
| Realtime → Settings | **Allow public access** | **aus**. Folge: Live-Updates per Realtime verbinden sich nicht (Channels sind dann nur privat). Das ist gewollt, die Seite fragt den Spielstand stattdessen alle 3 Sekunden ab. Auf "an" stellen ist nur nötig, wenn Zugriff ohne Wartezeit wichtiger ist als diese Härtung. |
| Database → Extensions | `pg_graphql` | **deaktiviert** (wird nicht gebraucht, vergrößert nur die Angriffsfläche) |
| Database → Extensions | `pg_cron` | **aktiviert** (Migration macht das selbst; nur prüfen) |
| Authentication → Rate Limits | Anonyme Anmeldungen pro Stunde und IP | niedrig, z. B. **30** |

- `pg_cron` löscht täglich (03:17 UTC) Gastkonten, die seit 30 Tagen nicht aktiv waren und keine laufende
  Partie haben. Kontrolle: **Integrations → Cron** zeigt den Job `purge-stale-guests`. Fehlt er (z. B. weil
  `pg_cron` beim `db push` nicht verfügbar war), `pg_cron` aktivieren und im SQL Editor ausführen:
  `select cron.schedule('purge-stale-guests', '17 3 * * *', 'select public.purge_stale_guests()');`
- `pg_cron` löscht stündlich abgelaufene Konto-Links (Job `purge-expired-konto-tokens`). Fehlt der Job:
  `select cron.schedule('purge-expired-konto-tokens', '41 * * * *', 'delete from public.konto_tokens where expires_at < now()');`
- Ebenso stündlich: `purge-konto-password-failures` (Fehlversuche älter als 1 Tag), `purge-konto-mail-log`
  (Mail-Protokoll älter als 2 Tage) und `purge-konto-username-attempts` (`set-username`-Versuche älter als 1 Tag).
  Fehlen sie, die `do $$ … $$`-Blöcke am Ende von `20261110020000_konto_password_change.sql`,
  `20261110040000_konto_token_limits.sql` und `20261110050000_konto_usernames_google.sql` im SQL Editor ausführen.
- `pg_cron` löscht außerdem stündlich Chat-Nachrichten, die älter als 24 Stunden sind (Job `purge-old-chat-messages`).
  Fehlt der Job, genauso im SQL Editor nachholen:
  `select cron.schedule('purge-old-chat-messages', '23 * * * *', $$delete from public.match_messages where created_at < now() - interval '24 hours'$$);`
- Optional: Authentication → Attack Protection → CAPTCHA. Erst aktivieren, wenn das Frontend es unterstützt
  (sonst schlägt jede Gast-Anmeldung fehl).
- **Nach der Einrichtung einmal testen:** auf der Seite ein Konto registrieren und wieder löschen. Das prüft,
  dass das gehostete Projekt die künstliche Domain `.invalid` (`<name>@users.yezun-games.invalid`) annimmt.
  Die Datenbank lehnt jede andere E-Mail-Adresse ab (Trigger `enforce_synthetic_email`), außer bei Google-Konten.

### Google-Anmeldung („Mit Google anmelden“)

1. **Google Cloud Console** (<https://console.cloud.google.com>) → Projekt wählen oder anlegen →
   **APIs & Services → OAuth consent screen** (bzw. „Google Auth Platform“): App-Name „Yezun“, Support-Mail,
   autorisierte Domain `yezun.de`, Scopes nur `openid`, `…/auth/userinfo.email`, `…/auth/userinfo.profile`.
   Danach veröffentlichen („In production“), sonst können sich nur Testnutzer anmelden.
2. **APIs & Services → Credentials → Create credentials → OAuth client ID**, Typ **Web application**:
   - Authorized JavaScript origins: `https://yezun.de`
   - Authorized redirect URI: `https://<reference-id>.supabase.co/auth/v1/callback`
     (für lokale Entwicklung zusätzlich `http://127.0.0.1:54321/auth/v1/callback`)
   Client-ID und Client-Secret notieren (Secret in den Passwort-Manager, **nicht** ins Repo).
3. Supabase-Dashboard → **Authentication → Sign In / Providers → Google**: aktivieren, Client-ID und
   Client-Secret eintragen, speichern. Die dort angezeigte Callback-URL muss genau der Redirect-URI aus Schritt 2
   entsprechen.
4. **Authentication → Sign In / Providers**: **Allow manual linking** einschalten. Ohne das schlägt
   `linkIdentity` fehl, und ein Gast würde bei „Mit Google anmelden“ ein neues, leeres Konto bekommen.
5. **Authentication → URL Configuration → Redirect URLs**: `https://yezun.de/konto/` muss eingetragen sein (die
   Seite leitet nach `https://yezun.de/konto/?return=…` zurück; ein Eintrag ohne Platzhalter erlaubt auch die
   Query). Für lokale Tests `http://localhost:5173/konto/`.
6. Lokal: `supabase/.env` (von Git ignoriert) mit `SUPABASE_AUTH_EXTERNAL_GOOGLE_CLIENT_ID=…` und
   `SUPABASE_AUTH_EXTERNAL_GOOGLE_SECRET=…`, dann `npx supabase start` (`config.toml` hat
   `[auth.external.google] enabled = true` und `enable_manual_linking = true`).
7. Testen: als Gast „Mit Google anmelden“ → Benutzername wählen → Konto-Seite zeigt „Angemeldet mit Google als …“;
   im Dashboard (Authentication → Users) hat der Nutzer dieselbe ID wie vorher der Gast und
   `raw_app_meta_data` enthält `username` und `"email_verified": true`.

Was die Datenbank daraus macht:
- `auth.users.email` darf nur bei Google-Konten eine echte Adresse sein (Trigger `enforce_synthetic_email`:
  `providers` enthält `google`, `provider = 'google'` oder es gibt eine `google`-Zeile in `auth.identities`). Eine
  künstliche Adresse wird nie durch eine echte ersetzt (sonst ginge die Anmeldung per Benutzername verloren).
- Konten mit echter Adresse (Google) können kein Passwort bekommen (Trigger `konto_guard_password` auf `auth.users`).
- Nur ein Gast kann Google verknüpfen. Bei registrierten Konten lehnt der Trigger `konto_guard_identity` auf
  `auth.identities` jede weitere Identität ab (GoTrue meldet „Error creating identity“). Sonst könnte ein gestohlenes
  Token ein fremdes Google-Konto als dauerhaften Zugang eintragen. Soll es später eine Funktion „Google mit
  bestehendem Konto verknüpfen“ geben, muss dieser Trigger angepasst werden. Abschalten im Notfall:
  `drop trigger konto_guard_identity on auth.identities;` bzw. `drop trigger konto_guard_password on auth.users;`
- Benutzernamen stehen für alle Konten in `konto_usernames` (kein Client-Zugriff) und im JWT unter
  `app_metadata.username`. Google-Konten wählen ihn einmal über `set-username` (409 `username_taken`, max.
  10 Versuche pro 15 Minuten). Ein Name ist kontoübergreifend eindeutig: Registriert jemand per Passwort einen
  Namen, den ein Google-Konto schon hat, scheitert das mit `username_taken` (GoTrue meldet das als 500
  „Database error …“).
- `app_metadata.email_verified`: Google-Konten sofort `true`, neue Passwort-Konten `false` bis zum Klick auf den
  Bestätigungslink, Bestandskonten (vor der Migration) `true` und `legacy: true`. Ohne `true` verweigern
  `set-username` und `password-change` mit 403 `email_unverified`, und die Handschrift-Tabellen sind gesperrt.
- Google-Konten haben kein Passwort: `recovery-email-set`/`-remove` und `password-change` antworten mit 400
  `not_password_account`; `delete-account` verlangt statt des Passworts `{ confirm: <benutzername> }` und eine
  frische Anmeldung (JWT `iat` und Anmeldezeit in `amr` höchstens 10 Minuten alt, sonst 401 `reauth_required`).

### E-Mail-Versand (Resend) für Wiederherstellungs-E-Mail und Passwort-Reset

Die Konto-Functions verschicken Mails selbst über die Resend-HTTP-API (nicht über Supabase-Auth-Mails; in
`auth.users` steht weiterhin nur die künstliche Adresse).

1. Auf <https://resend.com> die Domain `yezun.de` hinzufügen und die angezeigten DNS-Einträge (SPF/DKIM) beim
   Domain-Anbieter setzen, bis Resend "Verified" zeigt. Absender ist `Yezun Konto <konto@yezun.de>`.
2. API-Key erzeugen (Berechtigung "Sending access", nur Domain `yezun.de`).
3. Als **Function-Secret** setzen (nicht ins Repo, nicht als GitHub-Variable):
   ```sh
   npx supabase secrets set RESEND_API_KEY=re_... --project-ref <reference-id>
   ```
   (oder Dashboard → Edge Functions → Secrets). Ohne den Key antworten `recovery-email-set` und
   `password-reset-request` mit **503** `mail_unavailable` ("Der E-Mail-Versand ist derzeit nicht eingerichtet.").
   Lokal: `supabase/functions/.env` mit `RESEND_API_KEY=...` (von Git ignoriert), `npx supabase functions serve --env-file supabase/functions/.env`.

Ablauf und Regeln:
- Nur registrierte Konten (keine Gäste). Setzen/Entfernen verlangt das aktuelle Passwort (serverseitig geprüft).
  `recovery-email-set` mit `{ resend: true }` schickt ohne Passwort einen neuen Link an die hinterlegte, noch
  unbestätigte Adresse (gleiche Limits; 400 `nothing_pending`, wenn keine offen ist).
- Die echte Adresse liegt in `konto_recovery_emails` (kein Client-Zugriff). Der Client sieht nur die maskierte
  Adresse über die RPC `konto_recovery_email_status()` (`{ email: 'ma***@example.com', verified }`, keine Zeile =
  keine Adresse).
- Links: `https://yezun.de/konto/#/verify-email?token=…` (24 h) bzw. `#/reset?token=…` (1 h). Token = 32 Zufallsbytes
  (base64url), gespeichert nur als sha256, einmalig verwendbar; ein neuer Link macht ältere ungültig, eine neue oder
  entfernte Adresse macht alle offenen Links ungültig.
- **Adresse ändern:** Eine bestätigte Adresse gilt weiter, bis die neue bestätigt ist (Spalte `pending_email`). Erst
  dann wird sie ersetzt, und offene Reset-Links an die alte Adresse werden ungültig. `konto_recovery_email_status()`
  liefert die offene Adresse maskiert als `pending_email`. Eine Passwortänderung oder ein Reset verwirft die offene
  Adresse und alle offenen Links (`konto_password_changed`), damit ein Eindringling sie nicht nachträglich bestätigt.
- Rate-Limits (gezählt in `konto_tokens` und, je Mailart getrennt, in `konto_mail_log`):
  - Bestätigungsmails: 5 pro Konto und Stunde, 3 pro Adresse und Tag, 200 pro Tag insgesamt.
  - Reset-Mails: 3 pro Konto und Stunde, pro Adresse 6 in 24 Stunden und danach eine alle 2 Stunden, 300 pro Tag
    insgesamt. Ein festes Tagesmaximum pro Adresse könnte ein Fremder in Minuten aufbrauchen und den Besitzer für den
    Rest des Tages aussperren. So wartet der Besitzer höchstens 2 Stunden.
  - Hinweis-Mails: 10 pro Adresse und Tag.
  - Der Resend-Tarif muss diese Mengen hergeben, sonst greift dessen Limit zuerst.
- **Hinweis-Mails** ohne Token-Link gehen an die bestätigte Adresse, wenn eine neue Adresse angefordert, die Adresse
  entfernt oder das Passwort geändert bzw. zurückgesetzt wurde. Sie laufen im Hintergrund; ein Fehler dabei
  blockiert nichts.
- **Falsche Passwörter:** höchstens 5 in 15 Minuten pro Konto. Der Versuch wird vor der Prüfung reserviert
  (`konto_password_check_begin`), parallele Anfragen umgehen das Limit also nicht. Ein richtiges Passwort oder ein Reset
  setzt den Zähler zurück. Ist Supabase Auth nicht erreichbar, kommt 503 `auth_unavailable`, und es wird nichts gezählt.
- Passwörter: mindestens 8 Zeichen, höchstens 72 **Bytes** in UTF-8 (Umlaute zählen doppelt, Emojis meist vierfach).
- `password-reset-request` antwortet immer gleich (`{ status: 'ok' }`), auch zeitlich: Suche und Versand laufen
  nach der Antwort (`EdgeRuntime.waitUntil`). Mails gehen nur an **bestätigte** Adressen.
- Nach erfolgreichem Reset werden **alle Sitzungen** des Kontos beendet (`auth.sessions` gelöscht, damit sind alle
  Refresh-Tokens ungültig). Bereits ausgegebene Access-Tokens laufen spätestens nach `jwt_expiry` (1 h) ab.
- Fehler kommen als `{ error: <code>, message: <deutscher Text> }`.

### Pixelpet: Benachrichtigungen (Web Push)

**Nichts davon wird von Hand eingerichtet.** Die Migration schaltet `pg_net` ein und legt die Cron-Jobs an, das
VAPID-Schlüsselpaar erzeugt die Edge Function `tamagotchi-push` beim ersten Aufruf selbst, das Geheimnis zwischen
Datenbank und Versand erzeugt die Datenbank. Es gibt kein Secret, das jemand setzen oder kopieren muss.

Ablauf: Der Client legt beim Speichern die nächsten Hinweise im Spielstand ab (`state.push`). Der Cron-Job
`tamagotchi-push` prüft jede Minute in der Datenbank, ob etwas fällig ist, und ruft nur dann über `pg_net` die Edge
Function `tamagotchi-push-send` auf. Sie holt die fälligen Nachrichten mit `tamagotchi_push_claim` (jede höchstens
einmal), verschlüsselt sie und schickt sie an den Push-Dienst des Browsers. Tabellen und Regeln stehen in
`README-pixelpet.md`.

Reihenfolge: zuerst dieses Repo ausrollen, dann `pixelpet`. Alte und neue Clients laufen mit dem alten und dem neuen
Backend weiter; ohne das neue Backend gibt es nur Hinweise bei geöffneter Seite.

Prüfen (SQL Editor):

```sql
-- Jobs vorhanden? (tamagotchi-push, purge-tamagotchi-push)
select jobname, schedule, active from cron.job where jobname like '%tamagotchi-push';
-- letzte Läufe
select d.status, d.return_message, d.start_time from cron.job_run_details d join cron.job j using (jobid)
 where j.jobname = 'tamagotchi-push' order by d.start_time desc limit 5;
-- eingerichtet? (eine Zeile, sobald jemand Benachrichtigungen eingeschaltet hat; Schlüssel nicht mit ausgeben)
select base_url, created_at from public.tamagotchi_push_config;
-- angemeldete Geräte
select count(*), count(*) filter (where failures > 0) as mit_fehlern from public.tamagotchi_push_subscriptions;
-- Antworten des Versands (pg_net bewahrt sie 6 Stunden auf): 200 und {"ok":true,"sent":1,"gone":0,"failed":0}
select created, status_code, timed_out, error_msg, content from net._http_response order by created desc limit 10;
```

Abgelehnte Zustellungen stehen im Log der Function `tamagotchi-push-send` (nur Dienst und Status, nie die Adresse).
Keine Zeile in `net._http_response` heißt: Es war nichts fällig. Fehlt ein Job oder `pg_net`, die Erweiterung unter
**Database → Extensions** aktivieren und den `do $$ … $$`-Block am Ende der Migration im SQL Editor ausführen.
Anhalten im Notfall: `select cron.unschedule('tamagotchi-push');`

Die Zeile in `tamagotchi_push_config` **nicht löschen**: Mit einem neuen Schlüsselpaar nehmen die Push-Dienste für die
schon angemeldeten Geräte nichts mehr an, bis jedes Gerät Pixelpet wieder geöffnet hat.

**Regel für neue Migrationen:** Neue Tabellen, Sequenzen und Funktionen in `public` bekommen für `anon` und
`authenticated` **keine** Rechte mehr automatisch (Default Privileges sind entzogen). Jede neue Tabelle braucht
RLS und ein ausdrückliches `grant select … to authenticated`, jede Funktion, die ein Client aufrufen darf, ein
ausdrückliches `grant execute`. Was nicht freigegeben wird, bleibt zu.

Nicht manuell nötig (passiert automatisch durch Migration bzw. Deploy):
- Tabellen, RLS-Regeln, Realtime-Freigabe für `queue` und `matches`, Funktion `ping()`,
  E-Mail-Trigger und Cron-Job für alte Gastkonten.
- "Verify JWT" der Edge Functions (kommt aus `config.toml`).
- `SUPABASE_URL` und `SUPABASE_SERVICE_ROLE_KEY` für die Edge Functions (stellt Supabase selbst bereit).

## 3. Supabase CLI am eigenen Rechner anmelden

Im Projektordner (`konto`) im Terminal:

```sh
npx supabase login
```

Es öffnet sich der Browser, dort bestätigen.

## 4. Projekt verknüpfen

```sh
npx supabase link --project-ref <reference-id>
```

Nach dem Datenbank-Passwort fragen lassen und eingeben (nicht als Parameter in die Kommandozeile schreiben).

## 5. Datenbank einrichten (Migrationen)

```sh
npx supabase db push
```

Das legt die Tabellen `profiles`, `ratings`, `queue`, `matches`, `match_messages`, `konto_recovery_emails`,
`konto_tokens`, `konto_password_failures`, `konto_mail_log`, `handwriting_glyphs`, `handwriting_settings` und `tamagotchi_*` mit allen Sicherheitsregeln an.
Kontrolle im Dashboard unter **Table Editor**: bei jeder Tabelle steht "RLS enabled".

## 6. Edge Functions hochladen

```sh
npx supabase functions deploy --project-ref <reference-id>
```

Danach sind unter **Edge Functions** neunzehn Funktionen sichtbar:
`set-nickname`, `matchmake`, `move`, `resign`, `claim-timeout`, `delete-account`, `bot-game`, `bot-move`, `chat-send`
(xox), `tamagotchi-profile`, `tamagotchi-push`, `tamagotchi-push-send` (Pixelpet) und `set-username`, `recovery-email-set`, `recovery-email-remove`, `password-change`,
`recovery-email-verify`, `password-reset-request`, `password-reset-confirm` (Konto). Bei den letzten drei steht "Verify JWT" auf **aus** (aus `config.toml`, gewollt:
sie werden ohne Login aus Mail-Links aufgerufen und prüfen ihr Token selbst), ebenso bei `tamagotchi-push-send` (ruft nur die
Datenbank auf, prüft ihr Geheimnis selbst).

## 7. GitHub einrichten (automatisches Deployment)

Im GitHub-Repo → **Settings → Secrets and variables → Actions**.

**Secrets** (Tab "Secrets", geheim):

| Name | Wert | woher |
|---|---|---|
| `SUPABASE_ACCESS_TOKEN` | persönlicher Token | supabase.com → Account → **Access Tokens** → Generate new token. Bei einem Token mit eingeschränkten Rechten nötig: **Connection Pooling: Read** (sonst scheitert `db push` mit einer IPv6-Meldung), **Project Settings: Read**, **Edge Functions: Read-write** |
| `SUPABASE_DB_PASSWORD` | Datenbank-Passwort | aus Schritt 1.3 |

**Variables** (Tab "Variables", öffentlich sichtbar – nur öffentliche Werte!):

| Name | Wert |
|---|---|
| `SUPABASE_PROJECT_REF` | Reference ID aus Schritt 1.5 |
| `VITE_SUPABASE_URL` | Project URL aus Schritt 1.6 |
| `VITE_SUPABASE_ANON_KEY` | anon / publishable key aus Schritt 1.6 |

Außerdem: **Settings → Pages → Source: GitHub Actions**.

Ab jetzt gilt:
- Push auf `main` mit Änderungen unter `supabase/` → Workflow *Deploy Supabase* spielt Migrationen und Functions ein.
- Push auf `main` → Workflow *Deploy to GitHub Pages* baut die Seite.
- Workflow *Keep Supabase awake* ruft alle 3 Tage `ping()` auf, damit das kostenlose Projekt nicht pausiert.
  Einmal manuell testen: **Actions → Keep Supabase awake → Run workflow**.

## Neues Projekt anbinden (eigene Tabellen)

1. Neue Migration hier anlegen: `npx supabase migration new <projekt>_<was>` (Timestamp muss nach dem neuesten
   liegen; bestehende Migrationen **nie** ändern oder umbenennen, sie sind live schon angewendet).
2. Tabellen mit Projekt-Präfix benennen (`handwriting_…`, `konto_…`; die xox-Tabellen bleiben aus Kompatibilität
   ohne Präfix). Jede Zeile hängt an `auth.users (id) on delete cascade` – so löschen Konto-Löschung und die
   Gast-Bereinigung alles mit.
3. `alter table … enable row level security;` und **ausdrücklich** freigeben, was Clients brauchen
   (Default Privileges sind entzogen, siehe oben). Muster:
   - nur lesen, Schreiben über Edge Function / `security definer`-Funktion: `grant select … to authenticated`
     (so xox);
   - direkt schreiben, nur eigene Zeilen, nur registrierte Nutzer: siehe `20261110010000_handwriting.sql`
     (Policy mit `user_id = (select auth.uid())` und
     `coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false`, grants
     `select, insert, update, delete … to authenticated`, nichts an `anon`);
   - Größe von `jsonb`-Spalten per `check (pg_column_size(...) <= …)` begrenzen.
4. `security definer`-Funktionen: `set search_path = ''`, `revoke execute … from public, anon, authenticated`, dann
   gezielt `grant execute` (meist nur `service_role`).
5. Edge Function: Ordner `functions/<name>/index.ts`, Helfer `serve` (mit Login) bzw. `servePublic` (ohne) aus
   `functions/_server/http.ts`, Eintrag `[functions.<name>]` mit `verify_jwt` in `config.toml`.
6. Push auf `main` → Workflow *Deploy Supabase* spielt alles ein.

## Lokal entwickeln (optional, braucht Docker Desktop)

```sh
npx supabase start            # startet Datenbank, Auth, Realtime, Functions lokal
npx supabase db reset         # optional: Datenbank leeren und alle Migrationen neu einspielen
npx supabase functions serve  # Edge Functions mit Hot-Reload
npx supabase stop             # alles wieder beenden
```

`npx supabase start` zeigt lokale URL und Schlüssel an. Diese Werte in eine eigene `.env.local`
(wird von Git ignoriert) als `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY` eintragen
(`VITE_SUPABASE_URL=http://127.0.0.1:54321`, Schlüssel = `ANON_KEY`), dann `npx vite`.

Gegen sich selbst testen: zweiten Tab mit `?authslot=2` vor dem `#` öffnen
(z. B. `http://localhost:5173/xox/?authslot=2#/online`). Der Tab bekommt eine eigene Sitzung.
Funktioniert nur im Entwicklungsmodus, nicht auf der veröffentlichten Seite.

## Was wo liegt

- `migrations/` – Datenbankschema, RLS, SQL-Funktionen `finish_match`, `matchmake`, `ping`,
  `purge_stale_guests`, `send_match_message`, `konto_*`, Trigger `enforce_synthetic_email`,
  `konto_account_meta`, `konto_username_store`, `konto_guard_password` (auf `auth.users`), `konto_guard_identity`
  (auf `auth.identities`)
- `functions/<name>/index.ts` – die Edge Functions
- `functions/_shared/` – reiner TS-Code ohne Deno-APIs (`rules.ts`, `profanity.ts`, `bot.ts`, `konto.ts`, `webpush.ts`), mit
  vitest-Tests (`*.test.ts`)
- `functions/_server/` – nur für Edge Functions (CORS, Login-Prüfung, Datenbankzugriff)

## Fehlersuche

- **Functions antworten mit 401**, obwohl man eingeloggt ist: Falls das Projekt die neuen
  "JWT Signing Keys" nutzt, kann die Gateway-Prüfung ("Verify JWT") Probleme machen. Dann in
  `config.toml` bei allen Functions `verify_jwt = false` setzen und neu deployen – die Functions
  prüfen den Login trotzdem selbst (`getUser`).
- **Projekt pausiert**: im Dashboard auf *Restore* klicken, dann den Keepalive-Workflow prüfen.
- **Benutzer löschen**: Spieler können ihr Konto selbst löschen (Konto → Konto löschen). Manuell: Authentication → Users → Benutzer löschen. Profil, Elo, Warteschlange und
  dessen Partien werden automatisch mitgelöscht.
