# D.U.B.A.R. – användarmanual

*Diagnostic Utility Before Admin Resolution.* Kort manual på svenska. Samma innehåll finns som utskriftsvänlig sida: [MANUAL.html](MANUAL.html).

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

## 9. Vad den gör inte

- Den **ändrar ingenting** på datorn. Det finns inget ”fixa”-läge.
- Den **installerar ingenting**.
- Den **skickar ingenting** till någon. Rapporterna stannar på USB-minnet (om det är skrivskyddat: i mappen `Dubar-rapporter` på skrivbordet).
- Den samlar inga lösenord, personliga filer eller webbhistorik. Nätverkskontrollen kontaktar bara de adresser Windows, macOS och Android själva använder för att testa internet.

## 10. Felsökning

- **Windows stoppar filen eller skripten:** avblockera ZIP-filen före uppackning (se ovan). Kräver företaget signerade skript kan bara IT lösa det.
- **Mac säger ”okänd utvecklare”:** högerklicka på `Starta-Mac.command` > Öppna.
- **Rapporten öppnades inte:** körs verktyget som admin eller root öppnas inte webbläsaren. Öppna `rapport.html` i mappen själv (på Mac och Linux skrivs sökvägen ut i fönstret).
- **Rapporten hamnade på skrivbordet:** USB-minnet är skrivskyddat, så rapporten sparas i mappen `Dubar-rapporter` på skrivbordet (eller i hemmappen).
- **Något står som ”Kräver admin”:** kör igen med `Starta-Windows-som-admin.bat` (Windows) eller `sudo` (Mac/Linux), eller lämna det till IT.
- **”Okänt symptom”:** du skrev något utanför menyn. Starta om och välj en siffra, eller `all`.

Använder du hellre engelska? Använd `Start-Windows.bat`, `Start-Windows-as-admin.bat`, `Start-Mac.command` eller `bash start-linux.sh`. Allt är då på engelska (`report.html`, `summary.txt`).
