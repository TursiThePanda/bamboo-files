# Práce se soubory

## Kopírování, přesouvání a vkládání

Kopírujte pomocí ⌘C a vkládejte pomocí ⌘V. Pokud chcete soubory místo kopírování přesunout, stiskněte v cílovém místě ⌥⌘V (Přesunout sem), nebo je nejdřív vyjměte pomocí ⌘X. Přetahování funguje uvnitř Bamboo Files i mezi Bamboo Files a jinými aplikacemi. Ve dvou podoknech F5 zkopíruje výběr do druhého podokna a F6 ho tam přesune.

Kopírování a přesouvání se řadí do fronty v dolní části okna. Fronta ukazuje průběh a rychlost a má tlačítka pro pozastavení a zastavení. Najednou běží jen jedna úloha, takže se dvě kopírování nepřetahují o jeden disk; jen otevření a uložení souboru na serveru na ni nečeká. Kopie dostane své jméno, až je hotová; do té doby je to skrytý soubor. Kopírování v rámci jednoho disku APFS vytvoří klon, který je hotový okamžitě a nezabírá žádné další místo.

Když už v cíli položka se stejným názvem je, Bamboo se zeptá: **Nahradit**, **Přeskočit**, nebo **Ponechat obě**. Mají-li stejný název dvě složky, nabídne se i **Sloučit**: zachová to, co je jen ve stávající složce, kdežto Nahradit dá celou stávající složku do koše. Přeskočit se nabízí při kopírování více položek, a to i uvnitř jediné složky, kterou slučujete. Dialog ukazuje obě položky vedle sebe: náhled, velikost a datum každé, novější a větší je označená (u serveru to, co vrátí jeho výpis). **Použít pro všechny** udělá totéž u všech dalších položek úlohy; složky, které nejde sloučit, se ptají vždy znovu. Znovu se zeptá i Nahradit zvolené tam, kde koš je, když úloha dojde na místo bez koše; totéž platí pro *Nahradit jen starší* níže. Nabídka **Pro všechny** místo toho nastaví pravidlo pro každou kolizi: *Ptát se vždy*, *Nahradit jen starší* nebo *Přeskočit stejné* (stejná velikost i datum). Platné pravidlo je příště vidět a *Ptát se vždy* ho zruší. Na serveru nebo sdílené složce bez koše Nahradit stávající položku smaže nadobro a nejde vrátit zpět; dialog to říká a Return pak znamená Ponechat obě. Esc vždy ruší.

Když se některý soubor ve složce nepodaří zkopírovat, kopírování té složky se zastaví a Bamboo odstraní, co už zapsal, takže nikde nezůstane napůl zkopírovaná složka. Při přesunu se originál nikdy nesmaže dřív, než dorazí celá kopie.

Výjimkou je složka ze serveru: položku, kterou server odmítne vydat (odkaz, který nikam nevede, soubor, který nesmíte číst), Bamboo vynechá a na konci ji vypíše, zbytek zkopíruje. Při přesunu taková položka zůstane na serveru.

Podržíte-li přetahovanou položku asi vteřinu nad složkou, složka se otevře, takže položku můžete pustit hlouběji, stejně jako ve Finderu.

## Výběr

Kliknutím položku vyberete. Kliknutí s ⇧ vybere všechno až po ni, kliknutí s ⌘ přidá nebo odebere jednu položku, ⌘A vybere vše. Vybírat můžete i tažením obdélníku: v zobrazení Ikony začněte na prázdném místě, v zobrazení Podrobnosti kdekoli v řádku mimo ikonu a název. Tažení, které začne na ikoně nebo názvu, soubory přesouvá.

## Vytvoření, přejmenování, duplikování

- Nová složka: ⇧⌘N. Nový textový soubor: Soubor > Nový textový soubor.
- Přejmenování: F2, nebo pravé kliknutí > Přejmenovat. Pokud by nový název ztratil nebo změnil příponu (stary.zip na zprava), Bamboo se zeptá jako Finder: ponechat příponu (Return), použít nový název, nebo Zrušit (Esc). Složky a změna jen velikosti písmen přípony se neptají.
- Duplikování: ⌘D.
- Nová složka s výběrem: ⌃⌘N vytvoří vedle vybraných položek složku a přesune je do ní.
- Kopírovat cestu: ⌥⌘C zkopíruje celou cestu k vybraným položkám, případně ke složce, ve které jste.

## Přejmenování více souborů najednou

Vyberte několik položek a stiskněte F2 (Soubor > Přejmenovat 3 položky…). ⇧F2 otevře stejný list i pro jedinou položku. V listu jsou nahoře kroky a pod nimi tabulka všech starých a nových názvů. Část názvu, která se mění, je barevně vyznačená.

Kroků přidejte, kolik potřebujete. Provádějí se odshora a můžete je posouvat výš a níž:

- **Najít a nahradit**: s rozlišováním velkých a malých písmen, nebo bez něj. Když zapnete Regulární výraz, `$1` v náhradě zastupuje první skupinu v závorkách.
- **Číslování**: od kolika začít, o kolik pokaždé přičíst, kolik číslic, a jestli má číslo být před názvem, za ním, nebo místo něj. Čísla se řídí pořadím, ve kterém je složka seřazená.
- **Datum**: den, kdy byla fotka pořízena, nebo datum změny či vytvoření souboru, v jednom ze čtyř formátů.
- **Velikost písmen**.
- **Přidat text** na začátek nebo na konec.

Pod kroky **Pravidla** uloží kroky pod jménem: *Uložit kroky jako…* uloží současné kroky, uložené pravidlo v seznamu kroky vrátí a *Přejmenovat pravidlo* a *Smazat pravidlo* seznam upraví. Uložení pod už použitým jménem se před nahrazením kroků zeptá a Smazat pravidlo se zeptá také. Pravidla se uchovávají jen na tomto Macu.

Přípona zůstává, jak je, dokud nezapnete Měnit i příponu. Název, který použít nejde, je červený a vedle něj je důvod: prázdný název, název, který by měly dvě položky, nebo název, který už ve složce je. Tlačítko Přejmenovat je vypnuté, dokud nejsou všechny názvy v pořádku.

Celé přejmenování je jeden krok pro Úpravy > Zpět. Funguje ve složkách na tomto Macu a na připojených discích, ne na serverech SFTP, FTP a S3 ani v telefonech, a ne v Nedávných, ve štítcích a ve výsledcích hledání.

## Otáčení obrázků

Pravým kliknutím na jeden nebo více obrázků > Otočit doleva nebo Otočit doprava je otočíte, aniž byste otevírali prohlížeč. Stejně jako v prohlížeči se změní jen směr zapsaný v souboru a obrázek se znovu nekomprimuje. Příkazy se nabízejí u souborů JPEG, HEIC, PNG, TIFF a Photoshop. Jedno ⌘Z vrátí všechny obrázky, které se otočily společně. Když se některý obrázek otočit nepodaří, zpráva ho pojmenuje.

## Převod obrázků

Pravým kliknutím na jeden nebo více obrázků > Převést obrázek… otevře okno s formátem (JPEG, HEIC nebo PNG), kvalitou, velikostí (původní, 640, 1280, 2560 pixelů nebo vlastní délka delší strany) a volbou Odstranit metadata (EXIF, GPS), která je ve výchozím stavu vypnutá. Každý výsledek je nový soubor vedle originálu s názvem jako „photo 2.jpg“; originál se nikdy nezmění. Animované a vícestránkové obrázky (GIF, APNG, stránky TIFF) a fotografie RAW se přeskočí a fronta to oznámí. Obrázky čte a zapisuje izolovaný dekodér, ne samotná aplikace.

## Koš

⌘⌫ přesune výběr do koše, odkud ho můžete vrátit zpět. Na síťové sdílené složce, která koš nemá, se Bamboo nejdřív zeptá, protože soubory by se smazaly natrvalo. Kde smazání nejde vzít zpět, je výchozí volbou dotazu Zrušit, takže Return i Esc mazání zruší.

Koš otevřete kliknutím na Koš v postranním panelu. macOS dovolí nahlížet do koše jen aplikacím s plným přístupem k disku, a proto Bamboo zobrazí tlačítko, které otevře správnou stránku Nastavení systému. Tam Bamboo Files zapněte a koš otevřete znovu. Příkaz Vysypat koš se před smazáním čehokoli zeptá. Vysype i koše ostatních připojených disků a v dotazu to uvede. Disk, který neodpoví do dvou sekund (například se teprve roztáčí), se vynechá; až se probudí, vysypte koš znovu.

Soubory na serverech SFTP, FTP a S3 koš nemají. Jejich smazání je trvalé a Bamboo vás na to před smazáním upozorní.

## Štítky

Bamboo používá štítky Finderu, které jsou uložené přímo u souborů. Soubory se štítkem mají vedle názvu barevné tečky. Pravým kliknutím > Štítky štítek přidáte nebo odeberete. Štítek v postranním panelu vypíše všechny soubory, které ho mají. V Nastavení > Štítky můžete štítky přejmenovat a změnit jejich barvy.

## Informace

⌘I (a také Informace v nabídce Soubor a v místní nabídce) ukáže [inspektor](inspector.md) vedle souborů, na vybraném souboru nebo složce. Dalším stisknutím inspektor skryjete. Najdete v něm velikost, data, umístění, odkud položka přišla a oprávnění: čtení, zápis a spouštění, totéž jako číslo, vlastník, skupina a zámek. Když nic není vybráno, ukáže právě otevřenou složku. Na serverech SFTP a FTP v něm můžete oprávnění také měnit, pokud to server dovolí. Dokud je vidět, jmenuje se položka Skrýt informace.

## Vrácení akcí

Úpravy > Zpět (⌘Z) vrátí poslední přesun do koše, přejmenování, přesun, kopírování, duplikování, novou složku nebo nový textový soubor, stejně jako ve Finderu. Vrátí také přejmenování více souborů, změnu oprávnění a otočení obrázku v prohlížeči. Úpravy > Znovu (⇧⌘Z) akci provede znovu. Vrácení kopírování přesune vytvořené kopie do koše. Operace na serverech SFTP, FTP a S3 vrátit nelze, protože server nemá koš.

## Otevírání souborů

Return nebo dvojité kliknutí otevře soubor ve výchozí aplikaci. Pravým kliknutím > Otevřít v aplikaci zvolíte jinou aplikaci. Obrázky se otevírají v prohlížeči Bamboo Files, viz [Obrázky](pictures.md). Soubor na serveru se nejdřív stáhne. Jak se úpravy dostanou zpět na server, popisuje stránka [Servery a síťové složky](servers.md).

## Mapa místa

Klikněte pravým tlačítkem na složku, disk nebo oblíbenou položku a zvolte **Zobrazit mapu místa** (nebo stejný příkaz v nabídce Soubor), abyste viděli, co zabírá místo. Každá položka složky je karta, čím větší karta, tím víc místa na disku zabírá, největší vlevo nahoře. Karta složky má záhlaví s názvem a velikostí a uvnitř ukazuje, co obsahuje; otevřením se dostanete hlouběji. Prvních sedm položek má každá svou barvu, stejnou jako v seznamu vedle mapy, ostatní jsou šedé. Mapa se plní, zatímco Bamboo počítá; tlačítko Zastavit v záhlaví okna počítání předčasně ukončí a ponechá, co se našlo, **Skenovat znovu** začne od začátku.

Najeďte myší na kousek a v bublině uvidíte jeho název, umístění, velikost a podíl; zvýrazní se i jeho řádek v seznamu, a naopak. Kliknutím na složku ji otevřete, kliknutím na soubor uvidíte pod mapou jeho cestu a velikost, na mapě i v seznamu stejně. Zpět vás vrátí tlačítko Nahoru, Esc nebo krok cesty nad mapou. Karta **Menší položky** zastupuje mnoho položek, které jsou příliš malé na vykreslení. Pravým tlačítkem na cokoli, i na záhlaví karty, vyvoláte **Zobrazit v nadřazené složce**, **Zobrazit ve Finderu** a **Přesunout do koše**. Přesun do koše lze vrátit příkazem Úpravy > Zpět a mapa velikosti přepočítá bez nového měření.

Vedle mapy je seznam největších položek zobrazené složky s velikostí a podílem. Ukazuje stejné položky jako mapa a je určený pro VoiceOver: každý řádek říká název, druh, velikost a podíl a akce Otevřít vstoupí do složky.

Součet se může lišit od toho, co ukazuje Finder. Bamboo sčítá, co soubory zabírají na disku. Na disku APFS se klony (kopie sdílející data) a snímky mohou započítat dvakrát a soubor s více jmény se počítá jednou. Čísla berte jako dobré vodítko, kam místo zmizelo, ne jako přesnou bilanci.

Některé složky nejdou bez **Plný přístup k disku** přečíst. Bez něj mapa řekne, kolik jich zůstalo zavřených, a nabídne tlačítko, které otevře Nastavení systému; zapněte tam Bamboo Files a skenujte znovu. Bamboo Files si ho samo zapnout nemůže. Když už je zapnutý, několik systémových složek zůstane zavřených i tak, protože je macOS chrání před každou aplikací. Mapa to řekne a znovu o přístup nežádá; je to normální a upozornění jde zavřít.
