# Telefony s Androidem

Bamboo Files otevře telefon s Androidem připojený přes USB. Mac sám soubory v telefonu s Androidem nepřečte: Android je sdílí přes MTP, kterému macOS nerozumí. Bamboo Files telefon otevře jedním ze dvou způsobů:

- **V Bamboo Files.** Bamboo s telefonem komunikuje sám. Nic dalšího nemusíte instalovat, telefon ale vidí jen Bamboo Files, Finder a ostatní aplikace ne.
- **Jako disk.** Z telefonu se stane disk, podobně jako USB flash disk, a vidí ho i Finder a ostatní aplikace. K tomu je potřeba macFUSE, bezplatný doplněk, díky kterému mohou aplikace zobrazovat i jiné druhy disků. Bamboo Files pro to obsahuje telefonní část aplikace [Droidmount](<https://github.com/TursiThePanda/droidmount>). Pokud běží samotný Droidmount, Bamboo Files mu disk přenechá.

Telefon může najednou používat jen jedna aplikace. Když se telefon může otevřít jako disk, má disk přednost: Bamboo Files telefon uvolní, jakmile je disk připravený, a panel, který telefon zobrazoval, přejde do stejné složky na disku.

## Připojení telefonu

1. Připojte telefon a odemkněte ho. Android sdílí soubory, jen když je telefon odemčený.
2. V oznámení o USB na telefonu zvolte Přenos souborů.
3. Telefon se objeví v postranním panelu v sekci Tento Mac, s ikonou telefonu a svým názvem. Kliknutím ho otevřete.

Dokud telefon používá Bamboo Files, má tlačítko pro vysunutí.

Pokud se má telefon otevírat jako disk, je v seznamu šedý, dokud disk není připravený, což může trvat až minutu. Kliknutím na něj zjistíte, proč čeká, nebo zvolte Procházet v Bamboo Files a otevřete ho hned. Bamboo Files si pak telefon nechá, dokud ho nevysunete nebo neodpojíte, a disk se mezitím neotevře.

Pokud se telefon neotevře, zkontrolujte, že je odemčený a nastavený na Přenos souborů a že ho nepoužívá jiná aplikace (Android File Transfer, OpenMTP nebo Droidmount, který už telefon otevřel jako disk).

## Příprava disku (nepovinné)

Chcete-li otevírat telefony jako disk, otevřete Nastavení > Telefony > Telefony s Androidem > Nastavit…

1. Klikněte na Nainstalovat macFUSE. Bamboo Files stáhne oficiální instalátor, ověří, že ho vývojář podepsal a Apple zkontroloval, a otevře ho. Instalátor se jednou zeptá na heslo.
2. Klikněte na Otevřít Nastavení systému. Přepněte seznam na Podle kategorie, klikněte na ⓘ vedle položky Rozšíření systému souborů a zapněte macFUSE a macFUSE (local).

Až se u obou kroků objeví zaškrtnutí, připojte telefon. Bez macFUSE se telefony dál otevírají v Bamboo Files.

macFUSE můžete kdykoli odstranit jeho vlastním odinstalátorem, který najdete ve složce /Library/Filesystems/macfuse.fs/Contents/Resources.

## Nastavení

V Nastavení > Telefony > Telefony s Androidem:

- **Otevírat telefony s Androidem jako disk** zapíná a vypíná disk. Když je vypnutý, otevírají se telefony v Bamboo Files.
- **I když Bamboo Files neběží** nechá na pozadí běžet malého pomocníka Bamboo Phones, takže se telefon otevře jako disk ve Finderu a dalších aplikacích, i když je Bamboo Files zavřený. Spouští se po přihlášení. macOS ho uvádí v Nastavení systému > Obecné > Položky po přihlášení a rozšíření v části Povolit na pozadí. Když je přepínač vypnutý, otevírají se telefony jako disk jen tehdy, když je Bamboo Files otevřený. Funguje to jen pro kopii Bamboo Files ve složce Aplikace, aby se při každém přihlášení nespouštěla kopie otevřená z obrazu disku nebo ze Stažených souborů.

## Kopírování

Soubory do telefonu a z telefonu kopírujete a přesouváte jako v každé jiné složce: přetažením, klávesami F5 a F6 mezi dvěma podokny nebo puštěním na telefon v postranním panelu. Telefon si u souboru ukládá jen jeho obsah, takže se do něj nekopírují štítky, komentáře Finderu ani oprávnění. Telefon nemá koš: smazané soubory jsou nenávratně pryč a Bamboo Files vás na to před smazáním upozorní. Android považuje Report.txt a report.txt za stejný název, proto Bamboo Files nezkopíruje soubor přes jiný, jehož název se liší jen velikostí písmen. Zastaví se a oznámí to.

Rychlost závisí na telefonu a kabelu. S kabelem USB 2 počítejte zhruba s 5 až 20 MB/s.

Když je telefon otevřený jako disk a soubor se nepodaří odeslat (telefon se zamkl, má plné úložiště, vypadl kabel), nic se neztratí: kopie se uchová a dá vám vědět oznámení. Klikněte pravým tlačítkem na telefon v postranním panelu a zvolte Zobrazit neodeslané soubory.

## Náhledy

Když Bamboo Files ukazuje samotný telefon (ne jako disk), mají fotky a videa místo ikony souboru malý náhled, a to od velikosti ikon 32 bodů v seznamu i v zobrazení Ikony.

- **Fotky** (JPG, PNG, GIF, BMP, WebP, HEIC, HEIF, DNG) ukazují malý obrázek, který pro ně telefon uchovává.
- **Videa** (MP4, M4V, MOV, 3GP) ukazují jeden snímek. Bamboo Files přečte jen těch pár částí videa, které potřebuje, nikdy celý soubor.

Náhled dostanou jen řádky, které vidíte, a to chvilku po tom, co přestanete posouvat. Náhled, který se nenačte, se zkusí ještě jednou. Při kopírování do telefonu nebo z něj se čeká a vše, o co požádáte (otevření složky, kopírování), jde dopředu.

Některé soubory si ikonu ponechají: jiné druhy videí (MKV, WebM, AVI), soubory, ke kterým telefon malý obrázek nemá, poškozené soubory a videa příliš velká nebo příliš pomalá na rychlé přečtení. Zamčený nebo odpojený telefon ukazuje jen ikony.

Malé obrázky se ukládají v Macu do ~/Library/Caches/cz.red-panda.bamboo/phone-thumbs, nejvýše 200 MB; nejstarší se mažou první. Ukazují, co na vašich fotkách je. Všechny smažete v Nastavení > Telefony > Smazat náhledy z telefonu.

## Změny provedené v telefonu

Telefon Macu nedává vědět, že se jeho soubory změnily. Fotku, kterou telefonem pořídíte, zatímco je připojený, v Bamboo Files uvidíte, když složku znovu načtete (⌘R).

Na disku Bamboo otevřenou složku v telefonu každých pár sekund kontroluje, a tak zachytí změny provedené z tohoto Macu. Souborový systém telefonu si ale seznam složky po prvním načtení pamatuje. Fotka, kterou telefonem pořídíte, zatímco je připojený, se proto může ukázat až po dalším připojení.

## Vysunutí

Klikněte na tlačítko pro vysunutí vedle telefonu, nebo na telefon klikněte pravým tlačítkem a zvolte Vysunout. Dokud Bamboo do telefonu nebo z něj kopíruje, telefon nevysune.

Když byl telefon otevřený v Bamboo Files, jeho panely přejdou do vaší domovské složky a kliknutím na telefon ho znovu otevřete. Disk zůstane vysunutý, dokud telefon neodpojíte a znovu nepřipojíte.

Když telefon 30 sekund nezobrazuje žádný panel, Bamboo Files ho sám uvolní, aby ho mohla použít jiná aplikace.
