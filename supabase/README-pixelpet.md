# Backend für Pixelpet – gehört ins `konto`-Repo

Alle Seiten auf yezun.de teilen **ein** Supabase-Projekt, und dessen Migrationen und Edge Functions liegen laut
Konvention im Repo [`Yezun-hikari/konto`](https://github.com/Yezun-hikari/konto) (dessen `supabase.yml` deployt sie).
Die Dateien hier sind deshalb nur die Vorlage zum Übernehmen:

| Datei hier | Ziel im `konto`-Repo |
|---|---|
| `migrations/20261209000000_tamagotchi.sql` | `supabase/migrations/20261209000000_tamagotchi.sql` |
| `migrations/20261210000000_tamagotchi_marriage.sql` | `supabase/migrations/20261210000000_tamagotchi_marriage.sql` |
| `functions/tamagotchi-profile/index.ts` | `supabase/functions/tamagotchi-profile/index.ts` (schreibt jetzt auch `pet_id`) |

**Reihenfolge:** Die Edge Function schreibt die Spalte `pet_id`, die erst die zweite Migration anlegt – Migration und
Function also zusammen ausrollen (der `supabase.yml`-Workflow im `konto`-Repo macht beides). Der Client kommt mit
beidem zurecht: Ohne die zweite Migration fehlt nur das Heiraten (er liest die Profile mit `select *`).
Später dazugekommen und nur hier im Repo: alle weiteren `*_tamagotchi_*.sql` und `functions/tamagotchi-push*`.

Zusätzlich in `supabase/config.toml` des `konto`-Repos (unverändert, die Heirat braucht keine neue Function):

```toml
# Tamagotchi (yezun.de/tamagotchi): publishes the pet profile (confirmed accounts only, name filter).
[functions.tamagotchi-profile]
verify_jwt = true
```

Die Edge Function benutzt `../_server/http.ts` (CORS nur für `https://yezun.de` und localhost) und
`../_shared/profanity.ts` (`checkNickname`) aus dem `konto`-Repo.

## Was die Migration anlegt

| Tabelle / Funktion | Zweck | Zugriff |
|---|---|---|
| `tamagotchi_saves` | ganzer Spielstand (jsonb ≤ 64 KB), `rev` gegen gleichzeitiges Überschreiben von zwei Geräten | eigene Zeile, nur bestätigte Konten |
| `tamagotchi_profiles` | öffentliche Kurzinfo zum Haustier (Freunde, Bestenliste) | alle mit Sitzung lesen (auch Gäste); schreiben nur die Edge Function |
| `tamagotchi_friends` | Freundesliste (einseitig, max. 100) | eigene lesen/löschen; hinzufügen über `tamagotchi_add_friend(username)` |
| `tamagotchi_visits` | ein Besuch pro Besucher, Gastgeber und Tag | nur über `tamagotchi_visit(host)` / `tamagotchi_collect_visits()` |
| `tamagotchi_gifts` | Essen verschenken, max. 5 pro Tag, Briefkasten max. 50 | nur über `tamagotchi_send_gift(...)` / `tamagotchi_claim_gifts()` |

Die zweite Migration (Heirat, wie bei den Handhelds mit Verbindung):

| Tabelle / Funktion | Zweck | Zugriff |
|---|---|---|
| `tamagotchi_profiles.pet_id` | Id des aktuellen Haustiers (von der Edge Function geschrieben, UUID geprüft, eindeutig: eine fremde Pet-Id ergibt 409 `pet_taken`) | wie das Profil |
| `tamagotchi_marriages` | Heiratsanträge und ihr Ausgang (`open`, `accepted`, `declined`, `void`) mit Namen beider Haustiere | nur über die RPCs |
| `tamagotchi_propose_marriage(to, my_pet, their_pet)` | Antrag: beide Haustiere erwachsen/Senior, nicht in der Tagesstätte, sichtbar, noch nicht verheiratet, Pet-Ids = aktuelle Profile; Antragsteller folgt dem Ziel; max. 3 offene und 10 Anträge pro Tag; einer pro Paar; nach einer Ablehnung 24 h Pause für dieses Paar | bestätigte Konten |
| `tamagotchi_marriage_proposals(my_pet)` | eingehende offene Anträge für genau dieses Haustier (7 Tage gültig, nur solange beide Haustiere noch dieselben sind) | bestätigte Konten |
| `tamagotchi_accept_marriage(id, my_pet)` | Annehmen: prüft alles erneut (Sperre auf beide Haustiere, damit kein Haustier zweimal heiratet), alle anderen offenen Anträge beider Haustiere verfallen, der Annehmende folgt dem Antragsteller zurück; liefert den Partner | nur das Ziel |
| `tamagotchi_decline_marriage(id)` | Ablehnen | nur das Ziel |
| `tamagotchi_marriage_results()` | angenommene Heiraten der letzten 30 Tage, aus Sicht des Aufrufers (`my_pet` + Partner) | bestätigte Konten |

Beide Spieler bekommen das Ei im Spiel selbst: der Annehmende sofort, der Antragsteller beim nächsten Abfragen über
`tamagotchi_marriage_results()`. Der Client wendet eine Heirat nur auf genau das Haustier `my_pet` und nur einmal an
(Id in `mailSeen` im Spielstand) – ein zweites Gerät oder ein verlorener Spielstand kann die Hochzeit also weder
verdoppeln noch verlieren.

„Bestätigt“ heißt wie bei `handwriting_*`: nicht anonym und `app_metadata.email_verified = true`.
Konto löschen entfernt alles per `ON DELETE CASCADE`.

Getestet gegen PostgreSQL 16 mit nachgebauten Supabase-Rollen (`anon`, `authenticated`, `service_role`) und
`auth.uid()` / `auth.jwt()`: eigene/fremde Spielstände, veraltete Revision, Profil nicht direkt beschreibbar,
Freunde/Besuche/Geschenke inkl. Limits, Gäste und unbestätigte Konten abgewiesen, verborgene Profile, Cascade.
Heirat: Antrag, Annehmen, Ablehnen, falsche/veraltete Pet-Ids (auf beiden Seiten), Kind/Tagesstätte/schon
verheiratet abgewiesen, Doppelanträge (auch in Gegenrichtung), max. 3 offene Anträge, Ablauf nach 7 Tagen,
keine direkte Tabellen-/Hilfsfunktions-Rechte, Gäste/unbestätigt/anon abgewiesen, zwei gleichzeitige Annahmen für
dasselbe Haustier (nur eine gelingt), fremde Pet-Id nicht veröffentlichbar und nie blockierend (Heirat an Konto + Pet gebunden),
Tageslimit trotz wechselnder Pet-Ids, 24-h-Pause nach Ablehnung, Cascade.

## Benachrichtigungen (Web Push)

Migration `20261224000000_tamagotchi_push.sql`, Edge Functions `tamagotchi-push` und `tamagotchi-push-send`,
`_shared/webpush.ts` (VAPID und Verschlüsselung nur mit WebCrypto).

Der Server simuliert nichts. Der Client rechnet bei jedem Speichern voraus und legt die nächsten Hinweise in den
Spielstand: `state.push = { rev, items: [{ t: <ms>, b: <Text> }] }` (höchstens 24). Der Plan gilt nur, wenn `rev` die
Revision genau dieser Zeile ist; ein alter Client, der einen veralteten Plan mitschleppt, löst also nichts aus.

| Tabelle / Funktion | Zweck | Zugriff |
|---|---|---|
| `tamagotchi_push_config` | eine Zeile: VAPID-Schlüsselpaar, Geheimnis zwischen Cron-Job und Versand, Projekt-Adresse; füllt sich beim ersten Aufruf selbst | niemand direkt |
| `tamagotchi_push_subscriptions` | Push-Adresse und Schlüssel je Browser, höchstens 10 pro Konto (die am längsten nicht gesehene fällt weg) | niemand direkt |
| `tamagotchi_push_state` | je Konto: bis wohin der Plan verschickt ist (`last_t`) und wann der nächste Hinweis fällig ist (`next_t`) | niemand direkt |
| `tamagotchi_push_queue` | neue Freundschaftsanfragen und Heiratsanträge (nur wer gefragt hat), 24 h aufbewahrt; füllen Trigger, die die Anfrage selbst nie scheitern lassen | niemand direkt |
| `tamagotchi_push_setup`, `_subscribe`, `_unsubscribe` | für die Edge Function `tamagotchi-push` | nur `service_role` |
| `tamagotchi_push_sender`, `_claim`, `_report` | für die Edge Function `tamagotchi-push-send` | nur `service_role` |
| `tamagotchi_push_tick()` | Cron-Job `tamagotchi-push`, jede Minute: ruft den Versand über `pg_net` auf, wenn etwas fällig ist | nur der Cron-Job |
| `tamagotchi_push_purge()` | Cron-Job `purge-tamagotchi-push`, stündlich: alte Einträge der Warteschlange, Laufprotokoll dieser beiden Jobs nach 3 Tagen | nur der Cron-Job |

Edge Function `tamagotchi-push` (mit Login, nur bestätigte Konten): `{action:'key'}` → `{key}`,
`{action:'subscribe', endpoint, p256dh, auth}` und `{action:'unsubscribe', endpoint}` → `{ok:true}`. Angenommen werden
nur Adressen der bekannten Push-Dienste (Google, Apple, Mozilla, Microsoft), damit der Server nirgendwo sonst hin
sendet.

Regeln beim Versand:

- Jede Nachricht geht höchstens einmal raus, auch bei gleichzeitigen Läufen. Scheitert die Zustellung, wird sie nicht
  wiederholt. Bei 404/410 wird das Gerät gelöscht.
- Sind mehrere Hinweise fällig, kommt nur der neueste. Hinweise des Haustiers verfallen nach 2 Stunden, Anfragen und
  Anträge nach 24 Stunden oder sobald sie beantwortet sind.
- Solange das Spiel offen ist (Herzschlag jünger als 90 s), geht nichts raus. Hinweise des Haustiers, die bis zum
  letzten Herzschlag fällig waren, entfallen danach (der Spieler war ja da); spätere kommen. Anfragen und Anträge
  warten, bis das Spiel zu ist.
- Dieselbe Person löst innerhalb von 24 Stunden nur einen Hinweis je Art aus.
- Ein neues Gerät bekommt keine alten Hinweise.
- Beim Abmelden gibt der Browser die Push-Adresse auf (Konto-Seite: sofort, `app/src/pixelpet-push.ts` im `konto`-Repo;
  Pixelpet: sofort oder beim nächsten Öffnen; XOX, Handschrift oder eine anderswo beendete Sitzung: erst beim nächsten
  Öffnen von Pixelpet auf dem Gerät). Die Zeile hier fällt bei der nächsten Zustellung weg (404/410).
- Ein Lauf holt nach etwa 300 Nachrichten nichts mehr ab (CPU-Limit der Edge Functions), der nächste macht weiter.

**Reihenfolge:** zuerst `konto` (Migration, dann Functions, macht der Workflow), danach `pixelpet`. Ein alter Client
speichert weiter wie bisher (ohne Plan kommen nur Anfragen und Anträge), ein neuer Client ohne das neue Backend meldet
sich nur, solange die Seite offen ist. Von Hand ist nichts einzurichten. Wie man prüft, ob es läuft, steht in
`supabase/README.md` im `konto`-Repo.

Getestet gegen PostgreSQL 16 (nachgebaute Rollen, `cron` und `net` als Attrappen): Wasserstand, gleichzeitige Abholer,
Zurückhalten bei offenem Spiel, kaputte Pläne, veraltete Revision, Trigger, Rechte, Cascade; beide Functions unter Deno
gegen einen nachgebauten Push-Dienst.

## Grenzen

Der Spielstand wird im Browser berechnet. Wer es darauf anlegt, kann Münzen oder Alter seines eigenen Haustiers
fälschen – das betrifft nur die Bestenliste, nie die Daten anderer. Geschenke sind serverseitig begrenzt.
