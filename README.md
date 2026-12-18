# Kraterduell

Neon-Panzerduell für zwei Spieler an einem Gerät oder gegen einen Bot. Es läuft direkt im Browser und ist für iPad und iPhone gemacht.

**Spielen:** https://fadrri.github.io/kraterduell/

Aufs iPhone oder iPad holen: den Link in Safari öffnen, dann Teilen und „Zum Home-Bildschirm“. Nach dem ersten Öffnen startet das Spiel auch ohne Internet. Nur Anmelden und Bestenliste brauchen dann Netz.

## Inhalt

| Datei | Zweck |
|---|---|
| `index.html` | das ganze Spiel |
| `config.js` | Adresse und Schlüssel für Online-Konten und Bestenliste |
| `supabase-setup.sql` | richtet die Datenbank für Konten und Bestenliste ein |
| `supabase-update-stufen.sql` | Update für bestehende Datenbanken: erlaubt Stufen bis 100 (einmal im SQL Editor ausführen) |
| `supabase-update-entwickler.sql` | Exklusiver Titel „Entwickler“ nur für das Konto „Faddri“ (einmal im SQL Editor ausführen) |
| `sw.js` | Offline-Speicher, damit das Spiel ohne Internet startet |
| `manifest.webmanifest`, `icon-*.png`, `apple-touch-icon.png` | App-Symbol für den Home-Bildschirm |
| `fonts/` | Schriften, damit nichts aus dem Internet nachgeladen wird |

## Online-Konten und Bestenliste einrichten

GitHub Pages zeigt nur Dateien an und kann nichts speichern. Konten und Bestenliste laufen deshalb über eine kostenlose Datenbank bei [Supabase](https://supabase.com). Solange `config.js` leer ist, läuft das Spiel im Gastmodus: Der Fortschritt bleibt nur auf dem Gerät, und es gibt keine Bestenliste.

1. Auf supabase.com ein kostenloses Konto anlegen (Anmelden mit GitHub geht).
2. „New project“ anlegen. Name egal, Region z. B. Frankfurt. Das Datenbank-Passwort brauchst du für das Spiel nicht.
3. Links „SQL Editor“ öffnen, den ganzen Inhalt von `supabase-setup.sql` einfügen und „Run“ drücken. Das darf man auch mehrfach ausführen.
4. Unter „Project Settings“ → „API Keys“ (bzw. „Data API“) zwei Dinge abschreiben:
   - die **Project URL**, z. B. `https://abcdefgh.supabase.co`
   - den **Publishable key** (`sb_publishable_…`) oder den alten **anon public** Key
5. Beides in `config.js` eintragen:

   ```js
   window.KD_ONLINE = { url: 'https://abcdefgh.supabase.co', key: 'sb_publishable_…' };
   ```

**Niemals den „secret“- oder „service_role“-Key eintragen oder weitergeben.** Der gibt vollen Zugriff auf die Datenbank. Der Publishable key ist dafür gedacht, öffentlich im Browser zu stehen: Mit ihm kann man nur die Funktionen des Spiels aufrufen, nicht die Tabellen direkt lesen oder ändern.

## Wie die Konten funktionieren

- Ein Konto besteht aus einem Namen (2 bis 14 Zeichen) und einer 4-stelligen PIN. Beides wird über die eigene Bildschirmtastatur im Spiel eingegeben.
- Gespeichert werden Stufe (bis 100), Lootboxen, freigeschaltete Waffen und Cosmetics sowie die Statistik.
- Die PIN wird nur verschlüsselt (bcrypt) gespeichert. Nach 5 falschen Versuchen ist das Konto für 5 Minuten gesperrt.
- Die Bestenliste ist öffentlich und sortiert nach Treffern insgesamt. Ein Treffer ist ein Schuss, der den Gegner trifft. Im Modus Kraterball zählt jeder Schuss, der den Ball bewegt.

**Bitte keine echte PIN verwenden** (Bankkarte, Handy). Eine 4-stellige PIN ist nur ein einfacher Schutz für ein Spiel. Da alles im Browser läuft, könnte jemand mit Programmierkenntnissen seine eigenen Werte schönen. Jedes Speichern ist aber begrenzt, große Sprünge gehen nicht.
