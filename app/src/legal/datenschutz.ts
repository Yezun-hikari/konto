// Datenschutzerklärung. Facts follow the code: supabase/migrations, supabase/functions, sdk/src, app/src and the
// READMEs/sources of the xox and handwriting sites (Pixelpet: supabase/migrations/*_tamagotchi*.sql). Keep this text in line when data handling changes.
import type { LegalDoc } from './types.ts';

const KONTO = '#/konto';
const TERMS = '#/nutzungsbedingungen';

export const datenschutz: LegalDoc = {
  title: 'Datenschutzerklärung',
  stand: '24. Dezember 2026',
  intro: [
    {
      p: 'Diese Erklärung gilt für die Seiten auf yezun.de, die das gemeinsame yezun.de-Konto nutzen: die Konto-Seite (yezun.de/konto), das Spiel XOX (yezun.de/xox), die Handschrift-App (yezun.de/handwriting) und das Haustier-Spiel Pixelpet (yezun.de/pixelpet). Sie beschreibt, welche personenbezogenen Daten dabei verarbeitet werden, wozu und wie lange.',
    },
    {
      p: 'Kurz gesagt: Im Konto speichern wir nur, was für Konto und Funktionen nötig ist. Es gibt keine Werbung und keine Cookies. Für die Besuchsstatistik nutzen wir Cloudflare Web Analytics (Abschnitt 2). Schriften werden von yezun.de selbst ausgeliefert, nicht von Drittanbietern.',
    },
  ],
  sections: [
    {
      heading: 'Verantwortlicher',
      blocks: [
        { p: 'Verantwortlich für die Datenverarbeitung auf diesen Seiten ist:' },
        { p: [{ field: 'name' }] },
        { p: ['E-Mail: ', { field: 'email', mailto: true }] },
        {
          p: 'yezun.de ist ein privates, nicht kommerzielles Hobbyprojekt. Für Fragen zum Datenschutz und zur Ausübung deiner Rechte genügt eine E-Mail an die oben genannte Adresse.',
        },
      ],
    },
    {
      heading: 'Bereitstellung der Webseiten und Besuchsstatistik',
      blocks: [
        {
          p: 'Die Seiten auf yezun.de werden über GitHub Pages ausgeliefert, einen Dienst der GitHub Inc. (USA). Beim Aufruf einer Seite verarbeitet GitHub technisch notwendige Daten, insbesondere deine IP-Adresse, Datum und Uhrzeit des Abrufs, die aufgerufene Adresse sowie Angaben zu Browser und Betriebssystem, und speichert sie in Server-Protokollen. Wir haben auf diese Protokolle keinen Zugriff.',
        },
        {
          p: 'Vorgeschaltet ist Cloudflare, ein Dienst der Cloudflare, Inc. (USA). Alle Seitenaufrufe laufen über dessen Netz. Cloudflare verarbeitet dabei dieselben Arten von Daten, um die Seiten auszuliefern und vor Angriffen zu schützen.',
        },
        {
          p: 'Rechtsgrundlage ist Art. 6 Abs. 1 lit. f DSGVO: Unser berechtigtes Interesse ist die sichere und zuverlässige Auslieferung der Seiten. Die Speicherdauer der Protokolle legen GitHub und Cloudflare fest.',
        },
        { h3: 'Besuchsstatistik (Cloudflare Web Analytics)' },
        {
          p: 'Auf XOX, der Handschrift-App und Pixelpet lädt dein Browser beim Aufruf ein Skript von Cloudflare (static.cloudflareinsights.com). Es misst, wie oft die Seiten aufgerufen werden und wie schnell sie laden, und sendet die Messdaten an Cloudflare. Auf der Konto-Seite wird das Skript blockiert.',
        },
        {
          p: 'Ausgewertet werden die aufgerufene Seite, die Seite, von der du kommst, Land, Gerätetyp, Browser, Betriebssystem und Ladezeiten. Bei der Übertragung erhält Cloudflare technisch bedingt auch deine IP-Adresse. Nach Angaben von Cloudflare verwendet der Dienst weder Cookies noch localStorage und erkennt einzelne Personen nicht anhand von IP-Adresse oder Browserkennung wieder. Wir sehen nur zusammengefasste Statistiken und verknüpfen sie nicht mit deinem Konto.',
        },
        {
          p: 'Rechtsgrundlage ist Art. 6 Abs. 1 lit. f DSGVO: Unser berechtigtes Interesse ist es, Nutzung und Ladezeiten der Seiten zu kennen und sie zu verbessern. Du kannst dieser Verarbeitung widersprechen (Abschnitt 12) oder das Skript mit einem Inhaltsblocker in deinem Browser sperren; die Seiten funktionieren auch ohne es.',
        },
        {
          p: 'Cloudflare speichert die einzelnen Messdaten nach eigenen Angaben 7 Tage lang und danach nur noch eine Stichprobe von etwa 10 %. Die Statistiken können wir bis zu sechs Monate zurück einsehen.',
        },
      ],
    },
    {
      heading: 'Das yezun.de-Konto',
      blocks: [
        {
          p: 'Mit einem Konto meldest du dich auf allen Seiten von yezun.de und auf mehreren Geräten an. Bei der Registrierung mit Benutzername und Passwort verarbeiten wir:',
        },
        {
          ul: [
            'den Benutzernamen (3–20 Zeichen), mit dem du dich anmeldest;',
            'dein Passwort, das ausschließlich als Hash-Wert (bcrypt) gespeichert wird – im Klartext kennt es niemand, auch wir nicht;',
            'eine interne Anmeldeadresse der Form benutzername@users.yezun-games.invalid. Sie ist keine echte E-Mail-Adresse und dient nur der technischen Anmeldung;',
            'deine E-Mail-Adresse samt Bestätigungsstatus und Zeitpunkten; änderst du sie, bis zur Bestätigung zusätzlich die neue Adresse. Wir nutzen sie nur, um dir den Bestätigungslink, auf Wunsch einen Link zum Zurücksetzen des Passworts und Sicherheitshinweise zu schicken: Wird dein Passwort oder deine E-Mail-Adresse geändert, das Passwort zurückgesetzt oder die Adresse entfernt, geht ein Hinweis an die bestätigte Adresse. Sie ist für niemanden sichtbar und wird nicht für Werbung oder Newsletter verwendet. Du kannst sie in deinem Konto ändern;',
            'technische Kontodaten wie Erstellungszeitpunkt, letzte Anmeldung und deine Anmeldesitzungen. Der Anmeldedienst (Supabase Auth) protokolliert dabei auch IP-Adresse und Browserkennung, um Sitzungen zu verwalten und Missbrauch zu erkennen.',
          ],
        },
        {
          p: 'Meldest du dich mit Google an, gilt zusätzlich Abschnitt 8. Ein Konto mit Google hat kein Passwort; an die Stelle der bestätigten E-Mail-Adresse tritt die Adresse deines Google-Kontos.',
        },
        {
          p: 'Rechtsgrundlage ist Art. 6 Abs. 1 lit. b DSGVO (Bereitstellung des Kontos gemäß den Nutzungsbedingungen). Die Daten bleiben gespeichert, bis du dein Konto löschst.',
        },
        { h3: 'Links in E-Mails' },
        {
          p: 'Bestätigungs- und Passwort-Links enthalten einen zufälligen, einmal verwendbaren Code. Gespeichert werden nur dessen Hash-Wert, die Adresse, an die der Link ging, und die Gültigkeitsdauer: 24 Stunden für Bestätigungslinks, 1 Stunde für Passwort-Links. Abgelaufene Einträge werden stündlich automatisch gelöscht.',
        },
        { h3: 'Schutz vor Missbrauch' },
        {
          p: 'Um Passwort-Rateversuche, das Ausprobieren vergebener Benutzernamen und massenhaften E-Mail-Versand zu verhindern, gelten Begrenzungen. Dafür speichern wir:',
        },
        {
          ul: [
            'fehlgeschlagene Passwortprüfungen und Versuche, einen Benutzernamen festzulegen (nur Konto und Zeitpunkt) – gelöscht nach einem Tag;',
            'für versendete E-Mails nur einen Hash-Wert (SHA-256) der Empfängeradresse, die Art der E-Mail und den Zeitpunkt, nicht die Adresse selbst – gelöscht nach zwei Tagen.',
          ],
        },
        { p: 'Rechtsgrundlage ist Art. 6 Abs. 1 lit. f DSGVO; unser berechtigtes Interesse ist die Sicherheit der Konten und des Dienstes.' },
      ],
    },
    {
      heading: 'Gastkonten',
      blocks: [
        {
          p: 'Du kannst XOX ohne Registrierung als Gast nutzen. Dafür wird automatisch ein anonymes Gastkonto angelegt – ohne Benutzername, E-Mail-Adresse oder Passwort. Daran hängen nur die Daten, die beim Spielen entstehen (Abschnitt 5).',
        },
        {
          p: 'Gastkonten, die 30 Tage lang nicht genutzt wurden, werden mit allen zugehörigen Daten automatisch gelöscht (außer während einer laufenden Partie). Du kannst deine Gastdaten jederzeit selbst auf der Konto-Seite löschen. Registrierst du dich als Gast, werden Fortschritt und Spitzname in das neue Konto übernommen.',
        },
        { p: 'Rechtsgrundlage ist Art. 6 Abs. 1 lit. b DSGVO.' },
      ],
    },
    {
      heading: 'XOX',
      blocks: [
        { p: 'Beim Online-Spielen verarbeiten wir:' },
        {
          ul: [
            'deinen Spitznamen (3–16 Zeichen). Er ist für deine Gegner sichtbar;',
            'deine Wertung je Spiel sowie die Zahl deiner Partien und Siege;',
            'deine Online-Partien: beteiligte Konten mit Spitznamen und Wertung, Spielverlauf, Ergebnis und Zeitpunkte. Eine Partie bleibt gespeichert, bis eines der beiden beteiligten Konten gelöscht wird;',
            'kurzzeitig einen Eintrag in der Warteschlange der Spielersuche, der beim Start einer Partie oder beim Verlassen der Suche entfernt wird;',
            'Chatnachrichten in Partien zwischen zwei Menschen (höchstens 200 Zeichen). Sie sind nur für die beiden Beteiligten der Partie lesbar, werden vor dem Speichern automatisch auf Beleidigungen und Links geprüft und nach 24 Stunden automatisch gelöscht.',
          ],
        },
        {
          p: 'Spitznamen und Chatnachrichten werden automatisch auf anstößige Wörter geprüft; ein Treffer verhindert nur das Speichern des betreffenden Textes. Einstellungen wie Farbschema und Ton speichert XOX nur in deinem Browser.',
        },
        { p: 'Rechtsgrundlage ist Art. 6 Abs. 1 lit. b DSGVO, für die Prüfung von Texten Art. 6 Abs. 1 lit. f DSGVO (Schutz der Spielenden vor Beleidigungen).' },
      ],
    },
    {
      heading: 'Handschrift',
      blocks: [
        {
          ul: [
            'Mit einem registrierten Konto werden deine erfassten Zeichen (die Stiftstriche je Zeichen und Variante) und einige Einstellungen (z. B. Ligaturen, Abstände, Strichbreiten) in deinem Konto gespeichert, damit du sie auf allen Geräten nutzen kannst. Nur du hast Zugriff darauf.',
            'Als Gast oder ohne Anmeldung bleiben Zeichen und Einstellungen ausschließlich im Speicher deines Browsers (localStorage) und werden nicht an uns übertragen. Nach einer Anmeldung fragt die App, ob sie vorhandene Zeichen in dein Konto übernehmen soll.',
            'Der Text, den du umwandelst, und die erzeugte Datei werden nur in deinem Browser verarbeitet und nicht hochgeladen. Ein Entwurf des Textes bleibt lokal in deinem Browser gespeichert.',
          ],
        },
        { p: 'Rechtsgrundlage ist Art. 6 Abs. 1 lit. b DSGVO. Die Daten im Konto bleiben gespeichert, bis du sie in der App oder mit deinem Konto löschst.' },
      ],
    },
    {
      heading: 'Pixelpet',
      blocks: [
        {
          p: 'Ohne bestätigtes Konto bleibt dein Spielstand ausschließlich im Speicher deines Browsers (localStorage) und wird nicht an uns übertragen. Mit einem bestätigten Konto wird er im Konto gespeichert; eine Kopie bleibt in deinem Browser, damit du auch offline spielen kannst.',
        },
        { p: 'Die Online-Funktionen von Pixelpet gibt es nur mit einem bestätigten Konto. Dabei verarbeiten wir:' },
        {
          ul: [
            'deinen Spielstand mit dem Zeitpunkt der letzten Speicherung. Darauf hast nur du Zugriff;',
            'ein Profil deines Haustiers: dein Benutzername, Name und Aussehen des Haustiers, Alter, Generation, Sammel- und Erfolgszahlen, Münzen, sein Zustand (z. B. Stimmung, Hunger, krank, schläft) und der Zeitpunkt der letzten Änderung. Das Profil können alle angemeldeten Personen sehen, auch Gäste, zum Beispiel in der Bestenliste. Verbirgst du es, bleibt es gespeichert, erscheint aber nicht mehr in Bestenliste und Suche und kann nicht mehr aufgerufen werden. Bei Freundschaftsanfragen, Besuchen, Geschenken und Hochzeiten sehen die Beteiligten weiterhin deinen Benutzernamen sowie Namen und Aussehen des Haustiers;',
            'deine Freundesliste und Freundschaftsanfragen samt Status und Zeitpunkten;',
            'die Zeitpunkte deiner verschickten Freundschaftsanfragen, um ein Tageslimit durchzusetzen. Einträge, die älter als ein Tag sind, werden bei deiner nächsten Anfrage gelöscht, spätestens mit deinem Konto;',
            'Besuche bei anderen Haustieren, verschickte und erhaltene Geschenke sowie Heiratsanträge und Hochzeiten (mit Benutzernamen und Haustiernamen beider Seiten), jeweils mit Zeitpunkt;',
            'deinen Online-Status: den Zeitpunkt, zu dem das Spiel bei dir zuletzt geöffnet war. Gespeichert wird immer nur der letzte Zeitpunkt. Sehen können ihn nur Personen, mit denen du gegenseitig befreundet bist, und nur solange dein Profil sichtbar ist;',
            'Ergebnisse von Duellen mit Freunden und den Punktestand gegen jeden Freund;',
            'im Spielstand auch die voraussichtlich nächsten Hinweise deines Haustiers (höchstens 24, für bis zu sieben Tage, jeweils Zeitpunkt und kurzer Text wie „Mochi ist krank!“). Dein Browser berechnet sie bei jedem Speichern neu. Verschickt werden sie nur, wenn du Benachrichtigungen einschaltest (siehe unten).',
          ],
        },
        {
          p: 'Bei gemeinsamen Live-Besuchen werden Bewegungen, Grüße und die Anwesenheit im Raum über unseren Dienstleister Supabase an die beteiligten Freunde übertragen; in den Tabellen des Spiels werden sie nicht gespeichert. Der Name des Haustiers wird vor dem Veröffentlichen automatisch auf anstößige Wörter geprüft.',
        },
        {
          p: 'Rechtsgrundlage ist Art. 6 Abs. 1 lit. b DSGVO, für die Prüfung von Namen und das Tageslimit für Anfragen Art. 6 Abs. 1 lit. f DSGVO. Die Daten bleiben höchstens gespeichert, bis du dein Konto löschst; Einträge, an denen zwei Konten beteiligt sind, bis eines der beiden gelöscht wird. Ältere Besuche, eingelöste Geschenke, erledigte Heiratsanträge und einzelne Duell-Ergebnisse werden bei weiterer Nutzung schon früher entfernt.',
        },
        { h3: 'Benachrichtigungen (Push)' },
        {
          p: 'Auf Wunsch meldet sich Pixelpet auf deinem Gerät, auch wenn die Seite geschlossen ist: wenn dein Haustier etwas braucht oder du eine Freundschaftsanfrage oder einen Heiratsantrag bekommst. Das ist ausgeschaltet, bis du es in den Optionen des Spiels einschaltest und deinem Browser erlaubst, und geht nur mit einem bestätigten Konto. Ohne Konto zeigt Pixelpet Hinweise nur, solange die Seite geöffnet ist; dafür wird nichts an uns übertragen.',
        },
        { p: 'Schaltest du Benachrichtigungen ein, speichern wir zu deinem Konto:' },
        {
          ul: [
            'für jedes Gerät (höchstens zehn) die Push-Adresse, die dein Browser bei seinem Push-Dienst anlegt, und zwei Schlüssel zum Verschlüsseln der Nachrichten, dazu den Zeitpunkt der ersten und der letzten Anmeldung des Geräts sowie Zahl und Zeitpunkt zuletzt fehlgeschlagener Zustellungen;',
            'bis zu welchem Zeitpunkt Hinweise schon verschickt wurden und wann der nächste ansteht;',
            'bei einer neuen Freundschaftsanfrage oder einem Heiratsantrag einen Vermerk, von welchem Konto sie kommt und wann sie verschickt wurde. Er wird nach 24 Stunden gelöscht (spätestens eine Stunde danach).',
          ],
        },
        {
          p: 'Während das Spiel bei dir geöffnet ist, verschicken wir keine Benachrichtigungen. Hinweise deines Haustiers aus dieser Zeit entfallen, Anfragen und Anträge kommen danach. Dafür nutzen wir den oben genannten Online-Status.',
        },
        {
          p: 'Zugestellt werden die Nachrichten über den Push-Dienst des Herstellers deines Browsers, je nach Gerät Google, Apple, Mozilla oder Microsoft. Dein Browser baut die Verbindung dorthin selbst auf. Unser Server übergibt dem Dienst die Push-Adresse und die Nachricht. Titel und Text sind Ende-zu-Ende verschlüsselt: Nur dein Browser kann sie lesen, der Push-Dienst nicht. Er erfährt aber, dass und wann eine Nachricht von yezun.de an dein Gerät geht, wie groß sie ist und welcher Art sie ist (Haustier oder Freunde), und kennt technisch bedingt die IP-Adresse deines Geräts. Ist dein Gerät nicht erreichbar, bewahrt er die Nachricht bis zu vier Stunden auf. Die Verarbeitung kann in den USA stattfinden (Abschnitt 10); für sie gilt die Datenschutzerklärung des jeweiligen Anbieters.',
        },
        {
          p: 'Rechtsgrundlage ist deine Einwilligung (Art. 6 Abs. 1 lit. a DSGVO, § 25 Abs. 1 TDDDG), die du durch das Einschalten erteilst. Du kannst sie jederzeit mit Wirkung für die Zukunft widerrufen, indem du Benachrichtigungen in den Optionen des Spiels auf dem jeweiligen Gerät wieder ausschaltest. Dann werden Push-Adresse und Schlüssel dieses Geräts gelöscht, beim letzten Gerät auch die übrigen Angaben dieser Liste. Entziehst du nur dem Browser die Erlaubnis oder löschst die Browserdaten, wird die Adresse ungültig.',
        },
        {
          p: 'Auch beim Abmelden gibt dein Browser die Adresse auf, aber nicht überall sofort: Meldest du dich auf der Konto-Seite oder in Pixelpet ab, geschieht es gleich, sonst beim nächsten Öffnen von Pixelpet auf diesem Gerät. Das gilt auch, wenn du dich in XOX oder der Handschrift-App abmeldest oder deine Sitzung von einem anderen Gerät aus beendet wird, zum Beispiel durch eine Passwortänderung. Bis dahin können auf dem Gerät weiter Benachrichtigungen für dein Konto erscheinen. Schalte sie dort vorher aus, wenn du das nicht möchtest, etwa auf einem geteilten Gerät.',
        },
        {
          p: 'Eine Adresse, die der Browser aufgegeben hat, löschen wir, sobald der Push-Dienst sie uns bei der nächsten Zustellung als ungültig meldet, spätestens mit deinem Konto.',
        },
      ],
    },
    {
      heading: 'Anmeldung mit Google',
      blocks: [
        {
          p: 'Wenn du „Mit Google anmelden“ oder „Mit Google registrieren“ wählst, wirst du zu Google weitergeleitet (Google Ireland Limited bzw. Google LLC, USA). Die Anmeldung dort findet zwischen dir und Google statt; dein Google-Passwort erhalten wir nicht. Für die Verarbeitung bei Google gilt dessen Datenschutzerklärung.',
        },
        {
          p: 'Nach der Anmeldung übermittelt Google an unseren Anmeldedienst deine Google-Kennung (ID), deine E-Mail-Adresse und die Angaben deines Google-Profils (Name und Adresse des Profilbilds). Diese Angaben werden im Konto gespeichert; verwendet werden nur Kennung und E-Mail-Adresse, um dein Konto zuzuordnen. Den Benutzernamen wählst du anschließend selbst.',
        },
        {
          p: 'Diese Art der Anmeldung ist freiwillig; Rechtsgrundlage ist deine Einwilligung (Art. 6 Abs. 1 lit. a DSGVO), die du durch die Wahl der Google-Anmeldung erteilst, sowie Art. 6 Abs. 1 lit. b DSGVO für das so angelegte Konto. Du kannst die Verbindung beenden, indem du dein Konto löschst; den Zugriff kannst du außerdem in deinem Google-Konto widerrufen.',
        },
      ],
    },
    {
      heading: 'Speicher im Browser, keine Cookies',
      blocks: [
        { p: 'Die Seiten setzen keine Cookies. Im Speicher deines Browsers (localStorage) legen sie ab:' },
        {
          ul: [
            'deine Anmeldesitzung (Zugangs-Token). Alle Seiten auf yezun.de teilen sich diesen Eintrag, deshalb bist du überall gleichzeitig angemeldet. Er wird beim Abmelden entfernt;',
            'Einstellungen wie das Farbschema und – je nach Seite – die oben genannten lokalen Daten;',
            'in Pixelpet deine Wahl, ob dieses Gerät Benachrichtigungen zeigt, und, wenn sie eingeschaltet sind, die Push-Adresse des Geräts mit der Kennung deines Kontos.',
          ],
        },
        {
          p: 'Während einer Anmeldung mit Google wird kurzzeitig ein technischer Vermerk im Sitzungsspeicher (sessionStorage) abgelegt. Pixelpet legt außerdem die Dateien des Spiels (ohne persönliche Daten) im Cache-Speicher deines Browsers ab, damit es auch offline funktioniert. Diese Speicherungen sind für die von dir gewünschten Funktionen unbedingt erforderlich (§ 25 Abs. 2 Nr. 2 TDDDG). Die Push-Anmeldung legt dein Browser nur an, wenn du Benachrichtigungen einschaltest (Abschnitt 7). Die Besuchsstatistik (Abschnitt 2) legt nach Angaben von Cloudflare nichts in deinem Browser ab.',
        },
      ],
    },
    {
      heading: 'Dienstleister und Empfänger',
      blocks: [
        { p: 'Wir setzen folgende Dienstleister ein, die Daten in unserem Auftrag verarbeiten:' },
        {
          ul: [
            [
              'Supabase Inc. (USA): Datenbank, Anmeldedienst und Serverfunktionen. Das Projekt liegt in der Region ',
              { field: 'supabaseRegion' },
              '; die Daten werden also in der EU gespeichert. Als US-Unternehmen kann Supabase dennoch Zugriff auf die Daten haben.',
            ],
            'Resend Inc. (USA): Versand der Konto-E-Mails (Bestätigungs- und Passwort-Links, Sicherheitshinweise) im Namen von konto@yezun.de. Resend erhält dafür die Empfängeradresse und den Inhalt der E-Mail.',
            'GitHub Inc. (USA): Auslieferung der Webseiten (Abschnitt 2).',
            'Cloudflare, Inc. (USA): Auslieferung und Schutz der Webseiten sowie Besuchsstatistik (Abschnitt 2).',
          ],
        },
        {
          p: 'Google erhält Daten nur, wenn du die Google-Anmeldung wählst (Abschnitt 8) oder in einem Browser mit dem Push-Dienst von Google Benachrichtigungen einschaltest. Schaltest du in Pixelpet Benachrichtigungen ein, erhält der Push-Dienst deines Browsers (Google LLC, Apple Inc., Mozilla Corporation oder Microsoft Corporation, alle USA, bzw. deren europäische Gesellschaften) die Push-Adresse und die verschlüsselten Nachrichten (Abschnitt 7). Diese Anbieter handeln dabei in eigener Verantwortung. Andere Spielende sehen in XOX deinen Spitznamen, deine Wertung, den Partieverlauf und deine Chatnachrichten in gemeinsamen Partien; in Pixelpet sehen sie das Profil deines Haustiers mit deinem Benutzernamen (Abschnitt 7). Darüber hinaus geben wir keine Daten weiter und verkaufen keine Daten.',
        },
        { h3: 'Übermittlung in die USA' },
        {
          p: 'Bei den genannten US-Unternehmen kann eine Übermittlung in die USA oder ein Zugriff von dort stattfinden. Sie stützt sich auf den Angemessenheitsbeschluss der EU-Kommission zum EU-US Data Privacy Framework (Art. 45 DSGVO), soweit das jeweilige Unternehmen danach zertifiziert ist, und andernfalls auf die Standardvertragsklauseln der EU-Kommission (Art. 46 Abs. 2 lit. c DSGVO).',
        },
      ],
    },
    {
      heading: 'Speicherdauer im Überblick',
      blocks: [
        {
          ul: [
            'Kontodaten, Spitzname, Wertung, Partien, Handschrift- und Pixelpet-Daten: bis zur Löschung deines Kontos (Partien und gemeinsame Pixelpet-Einträge: bis eines der beiden beteiligten Konten gelöscht wird);',
            'Gastkonten: bis zur Löschung durch dich, spätestens nach 30 Tagen ohne Nutzung;',
            'Chatnachrichten: 24 Stunden;',
            'Links in E-Mails: 24 Stunden bzw. 1 Stunde gültig, danach innerhalb einer Stunde gelöscht;',
            'Protokolle zur Missbrauchsabwehr: ein bis zwei Tage (Tageslimit für Freundschaftsanfragen in Pixelpet: siehe Abschnitt 7);',
            'Benachrichtigungen in Pixelpet: Push-Adresse und Schlüssel eines Geräts, bis du sie dort ausschaltest, der Push-Dienst die Adresse als ungültig meldet oder du dein Konto löschst; Vermerke zu Anfragen und Anträgen 24 Stunden, danach innerhalb einer Stunde gelöscht; nicht zugestellte Nachrichten beim Push-Dienst bis zu vier Stunden;',
            'Besuchsstatistik: einzelne Messdaten 7 Tage, danach eine Stichprobe (Abschnitt 2);',
            'Daten im Browser: bis du sie löschst; die Anmeldesitzung wird beim Abmelden entfernt.',
          ],
        },
      ],
    },
    {
      heading: 'Deine Rechte',
      blocks: [
        { p: 'Du hast im Rahmen der gesetzlichen Voraussetzungen das Recht auf:' },
        {
          ul: [
            'Auskunft über die zu dir gespeicherten Daten (Art. 15 DSGVO);',
            'Berichtigung unrichtiger Daten (Art. 16 DSGVO);',
            'Löschung (Art. 17 DSGVO);',
            'Einschränkung der Verarbeitung (Art. 18 DSGVO);',
            'Datenübertragbarkeit (Art. 20 DSGVO);',
            'Widerspruch gegen Verarbeitungen, die auf Art. 6 Abs. 1 lit. f DSGVO beruhen, aus Gründen, die sich aus deiner besonderen Situation ergeben (Art. 21 DSGVO);',
            'Widerruf einer Einwilligung mit Wirkung für die Zukunft (Art. 7 Abs. 3 DSGVO);',
            'Beschwerde bei einer Datenschutz-Aufsichtsbehörde, insbesondere in dem Mitgliedstaat deines Aufenthaltsorts (Art. 77 DSGVO).',
          ],
        },
        {
          p: [
            'Dein Konto oder deine Gastdaten kannst du jederzeit selbst auf der ',
            { text: 'Konto-Seite', href: KONTO },
            ' löschen. Dabei werden alle zugehörigen Daten entfernt, einschließlich Benutzername, E-Mail-Adresse, Wertungen, Partien, Handschrift- und Pixelpet-Daten (auch der Push-Adressen). Für alle anderen Anliegen schreib an ',
            { field: 'email', mailto: true },
            '.',
          ],
        },
      ],
    },
    {
      heading: 'Pflicht zur Angabe, keine automatisierten Entscheidungen',
      blocks: [
        {
          p: 'Für ein Konto mit Passwort sind Benutzername, Passwort und E-Mail-Adresse erforderlich; ohne sie kann kein Konto angelegt werden. XOX kannst du auch ohne diese Angaben als Gast spielen.',
        },
        {
          p: 'Eine automatisierte Entscheidungsfindung einschließlich Profiling im Sinne von Art. 22 DSGVO findet nicht statt. Die automatische Wortprüfung von Spitznamen, Haustiernamen und Chatnachrichten verhindert lediglich das Speichern einzelner Texte.',
        },
      ],
    },
    {
      heading: 'Änderungen',
      blocks: [
        {
          p: [
            'Wir passen diese Erklärung an, wenn sich die Seiten oder die Rechtslage ändern. Es gilt die jeweils hier veröffentlichte Fassung. Siehe auch die ',
            { text: 'Nutzungsbedingungen', href: TERMS },
            '.',
          ],
        },
      ],
    },
  ],
};
