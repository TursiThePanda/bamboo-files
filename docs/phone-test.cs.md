# Test telefonu bez macFUSE (BAM-9)

Výchozí cesta: telefony jdou přes MTP v Bamboo Files, macFUSE ani sudo nejsou potřeba. Potřebuješ: nový Bamboo Files (tato větev), Android telefon s kabelem. Na Macu se budou objevovat okna.

1. Spusť Bamboo Files. Zkontroluj, že `/usr/local/lib/libfuse3.4.dylib` neexistuje (`ls /usr/local/lib | grep fuse`).
2. Odemkni telefon, připoj kabelem, v USB oznámení vyber Přenos souborů.
3. Telefon se objeví v postranním panelu Bamboo Files (MTP). Nepřijde žádné oznámení „Telefony nejsou dostupné“.
4. Projdi složky (DCIM, Download), otevři náhled fotky.
5. Zkopíruj soubor z Macu na telefon a jiný z telefonu na Mac; zkontroluj velikost a otevření.
6. Vysuň telefon v Bamboo Files a vytáhni kabel; telefon z panelu zmizí.
7. Po celou dobu nesmí přijít žádné oznámení od Bamboo Phones; log: `log show --last 5m --predicate 'process == "Bamboo Phones"'` nesmí obsahovat „is not signed by macFUSE“.
8. Napiš, co jsi viděl.
