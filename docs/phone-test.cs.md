# Test telefonu s kontrolou libfuse (BAM-9)

Potřebuješ: nový Bamboo Files (tato větev), macFUSE s povoleným rozšířením, Android telefon s kabelem. Na Macu se budou objevovat okna.

1. Spusť Bamboo Files, v Nastavení zapni telefony. Zkontroluj, že Bamboo Phones běží (Monitor aktivity).
2. Odemkni telefon, připoj kabelem, v USB oznámení vyber Přenos souborů.
3. Má se objevit svazek telefonu v /Volumes a v postranním panelu Bamboo Files. Žádné oznámení „Telefony nejsou dostupné“.
4. Projdi složky (DCIM, Download), otevři náhled fotky.
5. Zkopíruj soubor z Macu na telefon a jiný z telefonu na Mac; zkontroluj velikost a otevření.
6. Vysuň telefon v Bamboo Files a vytáhni kabel; svazek zmizí, nic nezůstane v /Volumes.
7. Negativní zkouška: v Terminálu `sudo mv /usr/local/lib/libfuse3.4.dylib /usr/local/lib/x.bak`, ukonči a znovu spusť Bamboo Phones. Telefon se nepřipojí a přijde oznámení „Telefony nejsou dostupné“. Pak soubor vrať zpět; do několika sekund se telefon připojí sám.
8. Napiš, co jsi viděl; log agenta: `log show --last 5m --predicate 'process == "Bamboo Phones"'`.
