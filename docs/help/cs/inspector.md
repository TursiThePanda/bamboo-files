# Inspektor

⌥⌘P zobrazí vpravo v okně podokno náhledu. Nahoře je náhled vybraného souboru. Pod ním je inspektor: všechno, co Bamboo Files o souboru ví, rozdělené do částí. Kliknutím na název část sbalíte a Bamboo Files si pamatuje, které části máte sbalené.

Každá změna, kterou tady uděláte (oprávnění, skupina, Zamčeno, Skrytý, Skrýt příponu), je jeden krok pro Úpravy > Zpět (⌘Z).

## Obecné

Složka, ve které soubor je, jeho velikost s přesným počtem bajtů, data, kdy byl naposledy otevřen, a jeho štítky. K tomu dva přepínače: **Skrýt příponu** skryje část názvu za tečkou a **Skrytý** skryje celý soubor (skryté soubory zobrazíte pomocí ⇧⌘.).

U složky Bamboo Files spočítá, co je uvnitř: kolik položek obsahuje a kolik místa zabírají. U velké složky to chvíli trvá a číslo během počítání roste.

U souboru, který přišel z internetu nebo z Pošty, řádek **Odkud** ukazuje adresu, odkud byl stažen, stránku, která na něj odkazovala, a také aplikaci, která ho uložila, a kdy (Safari, Pošta, Bamboo Files…), stejně jako Informace ve Finderu. Údaje se jen zobrazují, nedají se měnit a soubor bez těchto značek řádek nemá.

Když je vybráno více položek, inspektor ukáže, kolik jich je, jejich celkovou velikost (složky se počítají) a složku, ve které jsou.

## Otevřít v aplikaci

Aplikace, která soubor otevírá. Vyberte jinou, aby se soubor otevřel v ní, nebo aby se stala aplikací pro všechny soubory tohoto druhu.

## Oprávnění

Čtení, zápis a spouštění pro vlastníka, skupinu a všechny ostatní jako zaškrtávací políčka. Totéž jako číslo: napište 644 a stiskněte Return. Skupinu vybíráte ze skupin, do kterých patříte. **Zamčeno** chrání soubor před změnami a před přesunem do koše. Změna vlastníka vyžaduje správce, a proto ho Bamboo Files jen zobrazuje.

Na serverech SFTP a FTP můžete oprávnění měnit také, pokud to server dovolí.

## Podrobnosti podle druhu souboru

- Obrázek: rozměry v pixelech, fotoaparát a objektiv, expozice, clona a ISO, kdy byl pořízen a kde. Kliknutím na místo ho otevřete v Mapách.
- Video nebo skladba: délka, rozměry obrazu, kodeky, datový tok, název, interpret a album.
- PDF: stránky, název, autor a jestli má heslo.
- Aplikace: verze, jaký macOS potřebuje a na jakých procesorech běží.
- Textový soubor: řádky, slova, kódování a konce řádků.

Soubory na serveru mají jen části Obecné a Oprávnění.

## Kontrolní součet

Kontrolní součet je otisk souboru. Weby ho často uvádějí vedle souboru ke stažení, abyste si ověřili, že soubor dorazil celý.

1. Vyberte algoritmus, který web uvádí: SHA-256, SHA-512, SHA-1 nebo MD5.
2. Klikněte na Spočítat. U velkého souboru to chvíli trvá, tlačítkem Zastavit výpočet ukončíte.
3. Kontrolní součet z webu vložte do pole pod výsledkem. Bamboo Files řekne, jestli se oba shodují.

Tlačítko Kopírovat uloží výsledek do schránky. MD5 a SHA-1 jsou staré: shoda ukazuje, že soubor není poškozený, ale ne, že ho nikdo záměrně nezměnil. Pokud web uvádí SHA-256, použijte ten.

## Time Machine

Když tento Mac zálohuje Time Machine, inspektor vypíše starší verze vybraného souboru nebo složky. Zálohovací disk musí být připojený a Bamboo Files potřebuje plný přístup k disku (viz [Problémy a řešení](troubleshooting.md)).

Klikněte na Zobrazit verze. U každé verze je datum a velikost a ta, která je stejná jako soubor v současné podobě, je označená Stejná jako teď. Každá verze má tři malá tlačítka; název tlačítka uvidíte, když na něm podržíte ukazatel:

- **Otevřít tuto verzi** verzi ukáže a nic nezmění.
- **Obnovit jako kopii vedle souboru** uloží starou verzi vedle souboru pod novým názvem.
- **Nahradit soubor touto verzí** dá po potvrzení starou verzi na místo souboru. Soubor, který tam byl, se přesune do koše.

Obnovení i nahrazení můžete vrátit pomocí ⌘Z. Obnovení velké složky chvíli trvá; tlačítko Zastavit ho ukončí a odstraní, co se do té doby zapsalo.

Pravým kliknutím na jeden soubor nebo složku na tomto Macu > Zobrazit starší verze otevře u něj podokno náhledu s touto sekcí rozbalenou a hned vypíše verze.
