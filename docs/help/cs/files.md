# Práce se soubory

## Kopírování, přesouvání a vkládání

Kopírujte pomocí ⌘C a vkládejte pomocí ⌘V. Pokud chcete soubory místo kopírování přesunout, stiskněte v cílovém místě ⌥⌘V (Přesunout sem), nebo je nejdřív vyjměte pomocí ⌘X. Přetahování funguje uvnitř Bamboo Files i mezi Bamboo Files a jinými aplikacemi. Ve dvou podoknech F5 zkopíruje výběr do druhého podokna a F6 ho tam přesune.

Kopírování a přesouvání se řadí do fronty v dolní části okna. Fronta ukazuje průběh a rychlost a má tlačítka pro pozastavení a zastavení. Najednou běží jen jedna úloha, takže se dvě kopírování nepřetahují o jeden disk. Kopírování v rámci jednoho disku APFS vytvoří klon, který je hotový okamžitě a nezabírá žádné další místo.

Když už v cíli soubor se stejným názvem je, Bamboo se zeptá: Nahradit, Přeskočit, nebo Ponechat obě. Zaškrtávacím políčkem použijete stejnou volbu i pro všechny další soubory.

## Vytvoření, přejmenování, duplikování

- Nová složka: ⇧⌘N. Nový textový soubor: Soubor > Nový textový soubor.
- Přejmenování: F2, nebo pravé kliknutí > Přejmenovat.
- Duplikování: ⇧⌘D.
- Kopírovat cestu: ⌥⌘C zkopíruje celou cestu k vybraným položkám, případně ke složce, ve které jste.

## Koš

⌘⌫ přesune výběr do koše, odkud ho můžete vrátit zpět. Na síťové sdílené složce, která koš nemá, se Bamboo nejdřív zeptá, protože soubory by se smazaly natrvalo.

Koš otevřete kliknutím na Koš v postranním panelu. macOS dovolí nahlížet do koše jen aplikacím s plným přístupem k disku, a proto Bamboo zobrazí tlačítko, které otevře správnou stránku Nastavení systému. Tam Bamboo Files zapněte a koš otevřete znovu. Příkaz Vysypat koš se před smazáním čehokoli zeptá.

Soubory na serverech SFTP, FTP a S3 koš nemají. Jejich smazání je trvalé a Bamboo vás na to před smazáním upozorní.

## Štítky

Bamboo používá štítky Finderu, které jsou uložené přímo u souborů. Soubory se štítkem mají vedle názvu barevné tečky. Pravým kliknutím > Štítky štítek přidáte nebo odeberete. Štítek v postranním panelu vypíše všechny soubory, které ho mají. V Nastavení > Štítky můžete štítky přejmenovat a změnit jejich barvy.

## Informace

⌘I otevře okno s informacemi o výběru: velikost, data, umístění a oprávnění: čtení, zápis a spouštění, totéž jako číslo, vlastník, skupina a zámek. Na serverech SFTP a FTP v něm můžete oprávnění také měnit, pokud to server dovolí.

## Vrácení akcí

Úpravy > Zpět (⌘Z) vrátí poslední přesun do koše, přejmenování, přesun, kopírování, duplikování, novou složku nebo nový textový soubor, stejně jako ve Finderu. Úpravy > Znovu (⇧⌘Z) akci provede znovu. Vrácení kopírování přesune vytvořené kopie do koše. Operace na serverech SFTP, FTP a S3 vrátit nelze, protože server nemá koš.

## Otevírání souborů

Return nebo dvojité kliknutí otevře soubor ve výchozí aplikaci. Pravým kliknutím > Otevřít v aplikaci zvolíte jinou aplikaci. Soubor na serveru se nejdřív stáhne. Jak se úpravy dostanou zpět na server, popisuje stránka [Servery a síťové složky](servers.md).
