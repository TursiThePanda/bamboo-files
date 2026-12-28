# Servery a síťové složky

## Připojení

Soubor > Připojit k serveru… (⌘K) nebo řádek Připojit k serveru… v sekci Servery v postranním panelu otevře dialog pro připojení. Zvolte protokol, vyplňte server a další údaje a klikněte na Připojit. Když je zaškrtnutá volba „Uložit mezi servery v postranním panelu“, server v postranním panelu zůstane a kliknutím na něj se znovu připojíte. Nový server se uloží, až když se k němu podaří připojit. Do pole Server můžete vložit celou adresu, například smb://nas/photos, a Bamboo Files ji rozdělí do správných polí. Název, ikona a skupina jsou pod Další volby. Uložený server můžete po kliknutí pravým tlačítkem upravit, přejmenovat v postranním panelu nebo odstranit.

Hesla se ukládají do vaší přihlašovací klíčenky, nikdy do souboru.

Když u uloženého serveru změníte hostitele nebo protokol, Bamboo staré heslo na nové místo neodešle: zapomene ho a při dalším připojení si řekne o nové (nebo ho zadáte v dialogu úprav).

Adresu můžete zadat i do řádku cesty (⌘L): `smb://nas.local/share`, `nfs://server/export`, `https://dav.example.com/files`, `sftp://user@host/folder`, `ftp://host/folder`, `s3://ACCESSKEY@endpoint/bucket`. U serveru, který ještě není uložený, se otevře předvyplněný dialog pro připojení.

Servery v místní síti, které se samy ohlašují (SMB, NFS, WebDAV, SFTP), se automaticky objeví v sekci V této síti pod sekcí Servery. Kliknutím se k serveru připojíte. Kde je to potřeba, zeptá se macOS na přihlašovací údaje a sdílenou složku. Sdílené složky, které připojil Finder nebo jiná aplikace, jsou v sekci Servery, dokud je neodpojíte. Natrvalo je přidáte pravým tlačítkem a volbou Přidat mezi servery….

## Ikona, barva a skupiny

V dialogu pro připojení vyberete u **Ikona** symbol a barvu serveru; „Výchozí podle protokolu“ ponechá symbol protokolu. Jakmile máte nějakou skupinu, volba **Skupina** do ní server zařadí. Stejné volby jsou v Nastavení > Servery, kde skupiny také vytváříte, přejmenováváte, sbalujete a mažete, a v postranním panelu: klikněte na server pravým tlačítkem > Přesunout do skupiny; klikněte pravým tlačítkem na skupinu > Přejmenovat nebo Smazat skupinu….

## SMB, NFS a WebDAV

Tyto servery se připojují stejně jako příkazem Připojit k serveru ve Finderu: sdílená složka se objeví ve /Volumes a může ji používat každá aplikace.

Volba „Připojit při spuštění Bamboo a znovu připojit po spánku nebo změně sítě“ udržuje sdílenou složku připojenou, dokud je Bamboo Files otevřený. Když se Mac probudí nebo přejde do jiné sítě, Bamboo počká na síť a sdílenou složku připojí znovu. V postranním panelu vidíte, jestli je server připojený, připojuje se, nebo je nedostupný. Když server odmítne jméno nebo heslo, Bamboo to samo znovu nezkouší, protože mnoho serverů po několika chybných přihlášeních účet zamkne. Připojte se ručně nebo server upravte a bude to pokračovat.

WebDAV jde přes HTTPS. Pro domácí NAS nebo testovací server v místní síti, který HTTPS neumí, zapněte v dialogu pro připojení „Prosté HTTP bez TLS (jen testovací servery v místní síti)“, nebo do řádku cesty zadejte adresu začínající `http://` nebo `webdav://` (`https://` a `davs://` ho nechají vypnuté). Přes prosté HTTP jdou soubory nešifrovaně, a pokud se server přihlašuje metodou Basic, také heslo: používejte to jen v síti, které věříte. Přepínač je ve výchozím stavu vypnutý a při změně protokolu se nepřenáší. Pokud server přihlášení nevyžaduje, nechte uživatelské jméno prázdné: Bamboo se připojí jako host. Server, který přihlášení vyžaduje, to oznámí a vy zadáte jméno a heslo.

## SFTP

Bamboo používá vlastní ssh Macu, takže funguje stejně jako `ssh` v Terminálu: vaše klíče v ~/.ssh, ssh agent, aliasy z ~/.ssh/config (Host, User, Port, ProxyJump) i known_hosts. Jako server můžete zadat alias z ~/.ssh/config. Když necháte složku prázdnou, otevře se vaše domovská složka na serveru.

Když ssh potřebuje heslo nebo heslo ke klíči, Bamboo zobrazí vlastní dialog. Otázka, kterou klade přímo server (třeba na jednorázový kód), má v nadpisu název serveru, abyste věděli, že odpověď jde jemu. Při prvním připojení k serveru Bamboo ukáže otisk jeho klíče a zeptá se, jestli mu důvěřujete, stejně jako ssh.

## FTP a FTPS

Šifrování zvolíte v dialogu pro připojení: žádné, explicitní TLS (port 21) nebo implicitní TLS (port 990). Bez TLS posílá FTP heslo i soubory nešifrovaně. Pro anonymní FTP nechte uživatelské jméno prázdné.

Volba „Přijmout certifikát s vlastním podpisem“ je určená pro vaše vlastní zařízení v místní síti, třeba NAS nebo router s vlastním certifikátem. Bez ní se certifikát, kterému Mac nedůvěřuje, odmítne.

Při prvním připojení Bamboo Files ukáže otisk certifikátu SHA-256. Porovnejte ho s otiskem, který ukazuje vaše zařízení, a klikněte na Připojit. Bamboo Files si certifikát zapamatuje a pokud server někdy předloží jiný, připojení odmítne. Když zařízení opravdu dostalo nový certifikát, upravte server a volbu vypněte a znovu zapněte.

## S3

Amazon S3 a kompatibilní servery: MinIO, RustFS, Garage, Ceph, Backblaze B2, Wasabi a další. Jako server zadejte koncový bod (pro Amazon `s3.amazonaws.com`), dále přístupový klíč, tajný klíč a region, pokud ho váš poskytovatel vyžaduje. Když necháte bucket prázdný, uvidíte všechny buckety.

Na nejvyšší úrovni vytvoří Nová složka bucket. Bamboo se nejdřív zeptá na jeho název, protože S3 neumí bucket přejmenovat. Velké soubory se nahrávají po částech. Třídu úložiště pro nové soubory nastavíte u každého serveru zvlášť, v dialogu pro připojení pod Další volby.

## Práce se soubory na serveru

SFTP, FTP a S3 prochází Bamboo sám, takže je ostatní aplikace jako disky nevidí. V Bamboo se chovají jako každá jiná složka: soubory do nich a z nich kopírujete, vkládáte a přetahujete, přejmenováváte je, vytváříte složky a mažete. Přenosy jdou stejnou frontou jako místní kopírování, s průběhem, pozastavením a zastavením.

Mazání na serveru je trvalé. Bamboo se proto nejdřív zeptá.

Otevřený soubor se nejdřív stáhne do místní kopie. Když ho uložíte v aplikaci, ve které ho upravujete, Bamboo ho pošle zpět na server. Pokud soubor na serveru mezitím někdo změnil, Bamboo se zeptá, jestli máte svou verzi nahrát. Vypnout to můžete v Nastavení > Servery. Pokud změny na server nedorazí dřív, než Bamboo ukončíte, vaše verze zůstane na tomto Macu a Bamboo ji při příštím spuštění nabídne k nahrání. Bamboo si těchto kopií nechává zhruba do 1 GB a odstraňuje ty nejdéle nepoužité, nikdy ale kopii se změnami, které nejsou na serveru.

Soubory stažené ze serveru dostanou stejný příznak karantény jako soubory stažené v Safari, takže macOS aplikaci nebo skript před spuštěním zkontroluje.
