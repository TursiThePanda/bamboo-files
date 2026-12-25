# Archivy

## Rozbalování

Klikněte na archiv pravým tlačítkem a zvolte Rozbalit sem, nebo při dvou podoknech Rozbalit do druhého podokna. Když je v Nastavení > Archivy zapnutá volba „Dvojité kliknutí na archiv ho rozbalí“, udělá totéž dvojité kliknutí.

Bamboo rozbalí ZIP, tar (gz, bz2, xz), 7z, RAR, xar a cpio, i šifrované a rozdělené archivy. Samostatně komprimovaný soubor (`log.txt.gz`, také bz2 a xz) se rozbalí na ten soubor. U rozděleného archivu otevřete první část (`name.7z.001`) a Bamboo načte celou sadu. Archiv s jedinou položkou se rozbalí přímo jako tato položka. Více položek skončí ve složce pojmenované podle archivu.

U šifrovaného archivu se Bamboo zeptá na heslo. Když je heslo chybné, zeptá se znovu.

## Komprimace

Pravé kliknutí > Komprimovat do ZIP vytvoří archiv ve formátu, který je zvolený v Nastavení > Archivy. Název příkazu ten formát uvádí. Komprimovat s volbami… otevře dialog, kde zvolíte formát, heslo (zadává se dvakrát) a rozdělení na části. Položky stejného jména z různých složek se zabalí všechny, druhá dostane číslo, například report 2.pdf.

- ZIP zachová údaje macOS, třeba štítky, a otevře se všude.
- 7z a tar.xz vytvoří nejmenší soubory.
- Heslo zašifruje ZIP i 7z pomocí AES-256. U 7z rozhoduje Nastavení > Archivy, jestli se skryjí i názvy souborů.
- Odkazy se ve všech formátech ukládají jako odkazy, ne jako soubory, na které vedou.
- Rozdělení (7z a ZIP) rozdělí archiv na části zadané velikosti nebo na zadaný počet částí.

Archivy RAR Bamboo vytvářet neumí. K tomu je potřeba placený nástroj od RARLAB.

## Hesla

Když je zapnutá volba „Ukládat hesla k archivům do Klíčenky“, heslo, které zafungovalo, se uloží a příště se zkusí jako první. Tlačítko Zapomenout uložená hesla je všechna odstraní.

7z, RAR a šifrované archivy obstarává 7-Zip, který je součástí aplikace.
