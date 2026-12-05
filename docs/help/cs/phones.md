# Telefony s Androidem

Bamboo Files otevře telefon s Androidem připojený přes USB jako disk. Obsahuje telefonní část aplikace [Droidmount](<https://github.com/TursiThePanda/droidmount>), takže kromě macFUSE nemusíte nic dalšího instalovat.

## Příprava

Mac sám soubory v telefonu s Androidem nepřečte: Android je sdílí přes MTP, kterému macOS nerozumí. Bamboo Files z telefonu udělá disk pomocí macFUSE, bezplatného doplňku, díky kterému mohou aplikace zobrazovat i jiné druhy disků. Používá ho řada aplikací pro cloudové a síťové disky.

Když poprvé připojíte telefon, Bamboo Files vám přípravu nabídne. Otevřít ji můžete i v Nastavení > Obecné > Telefony s Androidem > Nastavit…

1. Klikněte na Nainstalovat macFUSE. Bamboo Files stáhne oficiální instalátor, ověří, že ho vývojář podepsal a Apple zkontroloval, a otevře ho. Instalátor se jednou zeptá na heslo.
2. Klikněte na Otevřít Nastavení systému. Přepněte seznam na Podle kategorie, klikněte na ⓘ vedle položky Rozšíření systému souborů a zapněte macFUSE a macFUSE (local).

Až se u obou kroků objeví zaškrtnutí, připojte telefon. Pokud kliknete na Teď ne, Bamboo Files už přípravu sám nenabídne a funguje jako dosud, jen bez telefonů.

macFUSE můžete kdykoli odstranit jeho vlastním odinstalátorem, který najdete ve složce /Library/Filesystems/macfuse.fs/Contents/Resources.

## Nastavení

V Nastavení > Obecné > Telefony s Androidem:

- **Otevírat telefony s Androidem připojené přes USB** zapíná a vypíná celou funkci.
- **I když Bamboo Files neběží** nechá na pozadí běžet malého pomocníka Bamboo Phones, takže se telefon otevře ve Finderu a dalších aplikacích, i když je Bamboo Files zavřený. Spouští se po přihlášení. macOS ho uvádí v Nastavení systému > Obecné > Položky po přihlášení a rozšíření v části Povolit na pozadí. Když je přepínač vypnutý, otevírají se telefony jen tehdy, když je Bamboo Files otevřený. Funguje to jen pro kopii Bamboo Files ve složce Aplikace, aby se při každém přihlášení nespouštěla kopie otevřená z obrazu disku nebo ze Stažených souborů.

Pokud běží samotný Droidmount, Bamboo Files mu telefony přenechá.

## Připojení telefonu

1. Připojte telefon a odemkněte ho. Android sdílí soubory, jen když je telefon odemčený.
2. V oznámení o USB na telefonu zvolte Přenos souborů.
3. Telefon se objeví v postranním panelu v sekci Tento Mac, s ikonou telefonu a tlačítkem pro vysunutí.

Telefon připojený v režimu Přenos souborů, který se neotevřel, je v seznamu šedý. Kliknutím na něj zjistíte proč: macFUSE není připravený, telefon je zamčený, nebo byl vysunut. Vysunutý telefon odpojte a znovu připojte, aby se zase otevřel.

## Kopírování

Soubory do telefonu a z telefonu kopírujete a přesouváte jako v každé jiné složce: přetažením, klávesami F5 a F6 mezi dvěma podokny nebo puštěním na telefon v postranním panelu. Telefon si u souboru ukládá jen jeho obsah, takže se do něj nekopírují štítky, komentáře Finderu ani oprávnění. Kopie z telefonu si zachovají datum souboru.

Rychlost závisí na telefonu a kabelu. S kabelem USB 2 počítejte zhruba s 5 až 20 MB/s.

Pokud se soubor nepodaří odeslat (telefon se zamkl, má plné úložiště, vypadl kabel), nic se neztratí: kopie se uchová a dá vám vědět oznámení. Klikněte pravým tlačítkem na telefon v postranním panelu a zvolte Zobrazit neodeslané soubory.

## Změny provedené v telefonu

Telefon Macu nedává vědět, že se jeho soubory změnily. Bamboo proto otevřenou složku v telefonu každých pár sekund kontroluje, a tak zachytí změny provedené z tohoto Macu. Souborový systém telefonu si ale seznam složky po prvním načtení pamatuje. Fotka, kterou telefonem pořídíte, zatímco je připojený, se proto může ukázat až po dalším připojení.

## Vysunutí

Klikněte na tlačítko pro vysunutí vedle telefonu, nebo na telefon klikněte pravým tlačítkem a zvolte Vysunout. Dokud Bamboo do telefonu nebo z něj kopíruje, telefon nevysune. Vysunutý telefon zůstane vysunutý, dokud ho neodpojíte a znovu nepřipojíte.
