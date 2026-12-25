# Problémy a řešení

## macOS hlásí, že Bamboo Files nelze otevřít

Bamboo Files není podepsaný placeným vývojářským certifikátem Apple, takže ho macOS při prvním spuštění zastaví. Otevřete Nastavení systému > Soukromí a zabezpečení, sjeďte dolů ke zprávě o Bamboo Files a klikněte na Přesto otevřít. Stačí to udělat jednou. Aktualizace se pak otevírají bez toho.

## macOS se pořád ptá, jestli smí Bamboo Files otevřít složku

macOS chrání Plochu, Dokumenty, Stažené soubory, iCloud Drive a další cloudové disky, síťové disky a externí disky. Bez plného přístupu k disku se na každé z těchto míst zeptá, když ho Bamboo Files otevírá poprvé. Pokud chcete odpovědět jednou za všechna, otevřete Nastavení > Obecné > Přístup k souborům a klikněte na Zapnout…, nebo přejděte do Nastavení systému > Soukromí a zabezpečení > Plný přístup k disku a zapněte Bamboo Files. macOS vás možná požádá, abyste Bamboo Files otevřeli znovu.

S plným přístupem k disku může Bamboo Files otevřít všechno, co je ve vašem účtu, proto ho zapněte jen tehdy, když mu věříte. Aplikace je podepsaná vlastním certifikátem, ne placeným od Applu. macOS ji podle něj pozná: přístup zůstane zapnutý i po aktualizaci a jiný program, který se za Bamboo Files vydává, ho nezíská.

Oprávnění zůstane zachované i po aktualizaci Bamboo Files. Bamboo Files tuto možnost nabídne jednou, při prvním spuštění.

## Koš vypadá prázdný nebo hlásí, že potřebuje přístup

macOS ukazuje obsah koše jen aplikacím s plným přístupem k disku. Zapněte ho podle postupu výše a koš otevřete znovu.

## Síťová sdílená složka se znovu nepřipojí

Zkontrolujte, jestli je u serveru zapnutá volba „Připojit při spuštění Bamboo a znovu připojit po spánku nebo změně sítě“ (pravé kliknutí na server v postranním panelu > Upravit…). Bamboo se znovu připojuje, jen když je otevřený. Pokud je server ve vaší domácí síti a vy jste mimo domov, musíte se nejdřív připojit k VPN.

## SFTP se pokaždé ptá na heslo

Bamboo používá ssh Macu. Nastavte si klíč (`ssh-keygen` a potom `ssh-copy-id user@host`) a ssh se bude přihlašovat bez hesla, v Bamboo stejně jako v Terminálu. Heslo, které uložíte v dialogu pro připojení, se uchovává v Klíčence.

## FTPS odmítá certifikát

Mac nedůvěřuje NAS ani routeru s vlastním certifikátem. Upravte server a zaškrtněte „Přijmout certifikát s vlastním podpisem“. Dělejte to jen u vlastních zařízení.

## „Zobrazit ve Finderu“ v jiné aplikaci pořád otevírá Finder

Po zapnutí volby „Otevírat ‚Zobrazit ve Finderu‘ v Bamboo Files“ ukončete druhou aplikaci a znovu ji otevřete. Aplikace si toto nastavení načítají při spuštění.

## Něco jiného

Nahlaste to na <https://github.com/TursiThePanda/bamboo-files/issues>. Napište, co jste udělali, co se stalo a jakou máte verzi (najdete ji v Bamboo Files > O aplikaci Bamboo Files).
