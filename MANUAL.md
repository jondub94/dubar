# D.U.B.A.R. – användarmanual

*Diagnostic Utility Before Admin Resolution.* Kort manual på svenska. Samma innehåll finns som webbsida med flikar: [MANUAL.html](MANUAL.html).

## 1. Vad är D.U.B.A.R.?

D.U.B.A.R. (Diagnostic Utility Before Admin Resolution) är ett felsökningsverktyg som du kör från ett USB-minne på Windows, Mac eller Linux. Du säger vad som strular, till exempel ljud, nätverk eller kamera. Verktyget tittar efter orsaker och skriver en rapport på vanlig svenska: **vad som troligast är fel** och **vad du kan göra själv**. Kör den innan du hör av dig till IT.

## 2. Lägg den på ett USB-minne

1. Gå till **https://github.com/jondub94/dubar**, klicka på den gröna knappen **Code** och välj **Download ZIP**.
2. Packa upp ZIP-filen (högerklicka > Extrahera alla på Windows, dubbelklicka på Mac).
3. Kopiera hela mappen till USB-minnet. Rapporterna sparas sedan i mappen `reports` på minnet.

> **Windows:** högerklicka på ZIP-filen > Egenskaper > bocka i **Avblockera** > OK *innan* du packar upp. Annars kan Windows stoppa skripten.

## 3. Kör på Windows

1. Sätt i USB-minnet och öppna mappen.
2. Dubbelklicka på **`Starta-Windows.bat`**. Vill du ha fler kontroller: dubbelklicka på **`Starta-Windows-som-admin.bat`** och svara Ja när Windows frågar om administratörsrättigheter.
3. Följ frågorna i det svarta fönstret (se *Välj vad som strular*). Rapporten öppnas i webbläsaren när den är klar.

> **”Windows skyddade datorn” (SmartScreen)** betyder att Windows inte känner igen filen och vill att du ska vara försiktig. På en jobbdator: fråga IT först och kör inte om du inte fått OK. På din egen dator: klicka **Mer information** och sedan **Kör ändå**.

Tips: kör som den användare som har problemet. Om en admin loggar in med ett annat konto läser verktyget admin-kontots inställningar i stället, och rapporten varnar för det.

## 4. Kör på Mac

1. Dubbelklicka på **`Starta-Mac.command`**.
2. **Första gången:** högerklicka på filen > **Öppna** > **Öppna** igen i rutan. Då slutar macOS varna om ”okänd utvecklare”.
3. Ett Terminal-fönster öppnas. Om macOS frågar om Terminal får komma åt en mapp eller ett USB-minne: svara **OK**, annars kan rapporten inte sparas på minnet.
4. Fler kontroller: öppna Terminal och kör `sudo bash mac-linux/dubar.sh --lang sv` i verktygsmappen.

## 5. Kör på Linux

1. Öppna en terminal i verktygsmappen.
2. Kör `bash starta-linux.sh`. Fler kontroller: `sudo bash starta-linux.sh`.

## 6. Välj vad som strular

Verktyget visar en meny. Skriv siffran för det som inte fungerar och tryck Enter:

- **1** Ljud, **2** Ljusstyrka/skärm, **3** Fn-tangenter, **4** Nätverk/Wi-Fi/internet, **5** Skrivare, **6** Teams/Outlook/OneDrive, **7** Långsam dator, **8** Inloggning/MFA, **9** Bluetooth/headset, **10** Kamera, **11** Full kontroll (allt).
- Flera problem: skriv siffrorna med mellanslag eller komma, till exempel `1 4`. Bara Enter ger full kontroll.
- **När började problemet?** Skriv ett datum (ÅÅÅÅ-MM-DD), `idag` eller `igår`. Enter betyder ”vet inte”. Händelser runt det datumet markeras i rapporten.
- **Anonymisera rapporten?** Skriv `j` för att kryssa i rutan om du ska dela rapporten utanför IT. Enter betyder nej.

Det tar ungefär en minut.

## 7. Läs rapporten

Rapporten heter **`rapport.html`** och ligger i `reports/` på minnet, i en mapp med datorns namn och tid. Dubbelklicka på den om den inte öppnades själv.

- **Mest trolig orsak** högst upp: det som bäst förklarar problemet.
- **Gör så här** under varje fynd: nästa steg i klartext.
- **Felsökningsstegar** för nätverk och inloggning: visar steg för steg var det tar stopp.
- **Alla kontroller**: allt som kollades, grönt (OK) till rött (Fel). Tekniska detaljer är ihopfällda.
- **Vad har hänt senaste 30 dagarna**: uppdateringar, drivrutiner, installationer, krascher och omstarter.
- **Inte kontrollerat**: sådant verktyget inte kunde se, med skäl (till exempel ”Kräver admin”). En tom problemlista betyder alltså inte att allt är bra om något står här.

## 8. Skicka till IT

I rapportmappen finns tre saker att skicka:

- **`sammanfattning.txt`**: kort text att klistra in i ett ärende eller ett chattmeddelande.
- **ZIP-filen** med samma namn som mappen (ligger bredvid den): allt i ett, bifoga i ärendet.
- **`results.json`**: samma resultat för skript och ärendesystem (för IT).

Rapporten innehåller datornamn, användarnamn och IP-adresser. Ska den delas utanför IT: kryssa i **Anonymisera** (skriv `j`) innan körning och läs igenom rapporten innan du skickar den.

## 9. F.I.X.A.R.: fixa det som går

F.I.X.A.R. (Fix Issues X-plained After Review) är följeslagaren till D.U.B.A.R. Den läser den senaste D.U.B.A.R.-rapporten, letar efter fynd den kan fixa och föreslår fixarna en i taget. Bara Windows.

**Så startar du**

1. Kör först D.U.B.A.R. så det finns en rapport.
2. Dubbelklicka på **`Starta-FIXAR-som-admin.bat`** och svara Ja när Windows frågar om administratörsrättigheter. De flesta fixar kräver admin.
3. F.I.X.A.R. visar varje förslag med det exakta kommandot och frågar om du vill köra det. Svara `j` för ja.

**Tre regler**

- **Inget körs utan ett ja.** Standardsvaret är nej, så Enter betyder nej.
- **Bara riskfria fixar kan köras.** Allt riskigare är bara ett råd, till exempel ”kontakta IT”. Det gäller bland annat avstängda tjänster och en WMI som har stannat.
- **Pin kör aldrig något på distans.** Jaet ges alltid vid datorn.

**Efter varje fix** kör F.I.X.A.R. D.U.B.A.R. igen för det symptomet och kollar att fyndet är borta. Är det kvar erbjuds ångra om det finns, annars står det ”stoppa här och kontakta IT”. Resten av fixarna hoppas då över.

**Fixar i version 1**

| Fix | Vad den gör | Bra att veta |
|---|---|---|
| `FIX_FLUSH_DNS` | Töm DNS-cachen | Hjälper när en sida inte hittas men internet verkar fungera |
| `FIX_RENEW_IP` | Förnya IP-adressen | Nätverket bryts en kort stund. Erbjuds inte via direktkabel till Pin |
| `FIX_RESTART_SPOOLER` | Starta om utskriftskön | Hjälper när utskrifter hänger sig |
| `FIX_START_DNSCACHE` | Starta DNS-klienten | Startar tjänsten om den har stannat |
| `FIX_START_AUDIO` | Starta ljudtjänsterna | Startar Windows ljudtjänster om dom har stannat |
| `FIX_SYNC_TIME` | Synka klockan | Rättar en klocka som går fel |
| `FIX_GPUPDATE` | Uppdatera grupprinciper | Bara på domänanslutna datorer |
| `FIX_CLEAR_TEAMS_CACHE_NEW / _CLASSIC` | Rensa Teams-cachen | Teams måste vara stängt. F.I.X.A.R. måste köras som den inloggade användaren |

**Loggen** sparas i `reports\_fixar\fixar_<dator>_<tid>.json` och `.txt`. Var rapporten anonymiserad står en kod i stället för datornamnet.

> **Jobbdator:** på en dator som någon annan ansvarar för ska du fråga IT innan du kör F.I.X.A.R. Den ändrar saker och behöver admin.

## 10. Kolla en telefon

D.U.B.A.R. kan också läsa av en telefon som sitter i datorn med USB-kabel. Den läser bara: inget ändras på telefonen och inga fixar görs. Du får en rapport med råd, precis som för datorn.

| Dator | Android och GrapheneOS | iPhone |
|---|---|---|
| Mac | `Starta-Telefon-Mac.command` (kräver `adb`) | samma fil (kräver libimobiledevice) |
| Linux | `bash starta-telefon-linux.sh` (kräver paketet `adb`) | samma fil (kräver `libimobiledevice-utils` och `usbmuxd`) |
| Windows | `Starta-Telefon-Windows.bat` (kräver Googles `adb`, se nedan) | går inte, koppla in den i en Mac, Linux eller D.A.G.A.G. |

**Android:** Inställningar > Om telefonen, tryck på Byggnummer 7 gånger. Gå sedan till Inställningar > System > Utvecklaralternativ och slå på USB-felsökning. Koppla in telefonen och tryck **Tillåt** på telefonen.

**GrapheneOS:** samma som Android, men lås upp telefonen innan du kopplar in den. GrapheneOS stänger USB-data när telefonen är låst.

**iPhone:** lås upp telefonen, koppla in den och tryck **Lita på**.

**adb på Windows:** ladda ner Googles *SDK Platform-Tools* från developer.android.com/tools/releases/platform-tools och lägg `adb.exe`, `AdbWinApi.dll` och `AdbWinUsbApi.dll` i mappen `tools\adb` på USB-minnet. D.U.B.A.R. skickar inte med adb.

Den kollar version och säkerhetsuppdatering, batteriets hälsa och temperatur, lagring, flygläge, Wi-Fi, mobildata, automatisk tid, appar som kraschar och hur länge telefonen varit igång. Serienummer, IMEI, telefonnummer, nätverksnamn och telefonens namn sparas aldrig.

> **Slå av USB-felsökning igen när du är klar**, särskilt på GrapheneOS. Jobbtelefoner kan ha utvecklaralternativen spärrade: fråga IT först.

## 11. Vad den gör inte

- Den **ändrar ingenting** på datorn. D.U.B.A.R. har inget ”fixa”-läge. Fixar görs av F.I.X.A.R., och bara efter ett ja.
- Den **installerar ingenting**.
- Den **skickar ingenting** till någon. Rapporterna stannar på USB-minnet (om det är skrivskyddat: i mappen `Dubar-rapporter` på skrivbordet).
- Den samlar inga lösenord, personliga filer eller webbhistorik. Nätverkskontrollen kontaktar bara de adresser Windows, macOS och Android själva använder för att testa internet.

## 12. Felsökning

- **Windows stoppar filen eller skripten:** avblockera ZIP-filen före uppackning (se ovan). Kräver företaget signerade skript kan bara IT lösa det.
- **Mac säger ”okänd utvecklare”:** högerklicka på `Starta-Mac.command` > Öppna.
- **Rapporten öppnades inte:** körs verktyget som admin eller root öppnas inte webbläsaren. Öppna `rapport.html` i mappen själv (på Mac och Linux skrivs sökvägen ut i fönstret).
- **Rapporten hamnade på skrivbordet:** USB-minnet är skrivskyddat, så rapporten sparas i mappen `Dubar-rapporter` på skrivbordet (eller i hemmappen).
- **Något står som ”Kräver admin”:** kör igen med `Starta-Windows-som-admin.bat` (Windows) eller `sudo` (Mac/Linux), eller lämna det till IT.
- **”Okänt symptom”:** du skrev något utanför menyn. Starta om och välj en siffra, eller `all`.

Använder du hellre engelska? Använd `Start-Windows.bat`, `Start-Windows-as-admin.bat`, `Start-Mac.command` eller `bash start-linux.sh`. Allt är då på engelska (`report.html`, `summary.txt`).
