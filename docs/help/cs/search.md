# Hledání

⌘F nebo lupa na konci cesty změní řádek cesty v pole hledání. Napište část názvu. Bamboo prohledá složku, ve které jste, i všechny složky pod ní. Nerozlišuje přitom velikost písmen ani diakritiku a výsledky aktualizuje průběžně, jak píšete.

Na discích vašeho Macu hledání využívá index Spotlightu a výsledky jsou tu okamžitě. Složky, které Spotlight nemá v indexu (síťové sdílené složky, skryté složky, disky vyřazené z indexu), prochází Bamboo samo, což trvá déle.

Esc nebo ✕ v poli vás vrátí zpět do složky. Do složky, ve které jste hledali, se vrátíte i tlačítkem Zpět.

## Na serverech (SFTP, FTP, S3)

Na serveru SFTP, FTP nebo S3 nic není indexované, takže se Bamboo ptá serveru. Psaní do pole hledání jen průběžně filtruje složku, ve které jste. Enter nebo tlačítko Hledat i v podsložkách prohledá i složky pod ní; nálezy se objevují, jak přicházejí, i se složkou, ve které leží, a lišta pod seznamem ukazuje průběh a tlačítko Zrušit (stejně funguje Esc).

Aby hledání nemohlo běžet donekonečna ani zahltit server, skončí na těchto limitech: složky do hloubky 12 úrovní, 5 000 složek, 2 000 nálezů a 3 minuty. U S3 žádné složky neprocházíte: Bamboo čte seznam souborů po stránkách (po 1 000 souborech) a po 200 stránkách skončí. Když hledání skončí na limitu nebo se nějaká složka nedala přečíst, řádek pod seznamem řekne Neúplné a proč, a Pokračovat naváže tam, kde hledání skončilo. Složky, které se nedaly přečíst, se přeskočí a spočítají.

Server FTP se prohledává přes druhé spojení, takže složka, kterou procházíte, zůstane použitelná. Pokud server druhé spojení nepovolí, Bamboo se zeptá, zda smí hledání použít spojení panelu; panel a jeho přenosy pak čekají, dokud hledání neskončí.

U S3 je každých 1 000 vypsaných souborů jeden požadavek a u placeného úložiště stojí požadavky trochu peněz. Hledání v celém bucketu se proto nejdřív ptá; levnější je otevřít nejdřív složku v bucketu a hledat v ní.

Telefony (MTP) hledání nemají.

## Uložená hledání

Tlačítko + vedle lupy v poli hledání (Uložit hledání) ponechá hledání v postranním panelu. Bamboo se zeptá na název a nabídne text a složku jako výchozí. Hledání se objeví v sekci Hledání v postranním panelu a kliknutí ho spustí znovu ve stejné složce. Ukládá se jen text a složka, takže se výsledky vždy počítají znovu. Hledání na serveru si pamatuje adresu složky (protokol, uživatele, hostitele, port a cestu), nikdy heslo ani klíč. Kliknutí se nejdřív připojí k serveru, otevře složku a hned spustí hledání; když se připojení nezdaří, ukáže se chyba jako při běžném otevření složky a hledání se nespustí. Stejný text ve stejné složce na dvou serverech jsou dvě hledání.

Pravým kliknutím na uložené hledání najdete Otevřít v novém panelu, Přejmenovat a Odebrat z hledání; tažením změníte pořadí. Když složka není dostupná, například odpojený disk, je hledání ztlumené. Sekce se ukáže, až když nějaké hledání uložíte, a v Nastavení > Postranní panel ji můžete skrýt.
