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

## Grenzen

Der Spielstand wird im Browser berechnet. Wer es darauf anlegt, kann Münzen oder Alter seines eigenen Haustiers
fälschen – das betrifft nur die Bestenliste, nie die Daten anderer. Geschenke sind serverseitig begrenzt.
