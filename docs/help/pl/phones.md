# Telefony z Androidem

Bamboo Files otwiera telefon z Androidem podłączony przez USB. Mac nie odczyta sam plików z telefonu z Androidem: Android udostępnia je przez MTP, którego macOS nie rozumie. Bamboo Files otwiera telefon na jeden z dwóch sposobów:

- **W Bamboo Files.** Bamboo sam komunikuje się z telefonem. Nie trzeba niczego instalować, ale telefon widzi tylko Bamboo Files, a Finder i inne aplikacje nie.
- **Jako dysk.** Telefon staje się dyskiem, tak jak pendrive, i widzą go też Finder oraz inne aplikacje. Potrzebny jest do tego macFUSE, darmowy dodatek, który pozwala aplikacjom pokazywać inne rodzaje dysków. Bamboo Files zawiera w tym celu część aplikacji [Droidmount](<https://github.com/TursiThePanda/droidmount>) odpowiedzialną za telefony. Jeśli działa sam Droidmount, Bamboo Files zostawia dysk jemu.

Z telefonu może naraz korzystać tylko jedna aplikacja. Gdy telefon może się otworzyć jako dysk, pierwszeństwo ma dysk: Bamboo Files zwalnia telefon, gdy tylko dysk jest gotowy, a karta, która pokazywała telefon, przechodzi do tego samego folderu na dysku.

## Podłączanie

1. Podłącz telefon i odblokuj go. Android udostępnia pliki tylko wtedy, gdy telefon jest odblokowany.
2. W powiadomieniu USB na telefonie wybierz Przesyłanie plików.
3. Telefon pojawi się na pasku bocznym w sekcji Ten Mac, z ikoną telefonu i swoją nazwą. Kliknij go, aby go otworzyć.

Gdy Bamboo Files korzysta z telefonu, ma on przycisk wysuwania.

Jeśli telefon ma się otwierać jako dysk, jest na liście wyszarzony, dopóki dysk nie będzie gotowy, co może potrwać do minuty. Kliknij go, aby zobaczyć, dlaczego czeka, albo wybierz Przeglądaj w Bamboo Files, aby od razu go otworzyć. Bamboo Files zatrzymuje wtedy telefon, dopóki go nie wysuniesz lub nie odłączysz, a dysk w tym czasie się nie otwiera.

Jeśli telefon się nie otwiera, sprawdź, czy jest odblokowany i ustawiony na Przesyłanie plików oraz czy nie korzysta z niego inna aplikacja (Android File Transfer, OpenMTP lub Droidmount, który już otworzył telefon jako dysk).

## Konfiguracja dysku (opcjonalnie)

Aby otwierać telefony jako dysk, otwórz Ustawienia > Telefony > Telefony z Androidem > Skonfiguruj…

1. Kliknij Zainstaluj macFUSE. Bamboo Files pobiera oficjalny instalator, sprawdza, czy podpisał go twórca i czy sprawdził go Apple, a potem go otwiera. Instalator raz zapyta o hasło.
2. Kliknij Otwórz Ustawienia systemowe. Przełącz listę na Według kategorii, kliknij ⓘ obok pozycji Rozszerzenia systemu plików i włącz macFUSE oraz macFUSE (local).

Gdy przy obu krokach pojawi się znacznik, podłącz telefon. Bez macFUSE telefony nadal otwierają się w Bamboo Files.

macFUSE można w każdej chwili usunąć jego własnym deinstalatorem, który znajduje się w /Library/Filesystems/macfuse.fs/Contents/Resources.

## Ustawienia

W Ustawieniach > Telefony > Telefony z Androidem:

- **Otwieraj telefony z Androidem jako dysk** włącza lub wyłącza dysk. Gdy ta opcja jest wyłączona, telefony otwierają się w Bamboo Files.
- **Także gdy Bamboo Files nie działa** utrzymuje w tle małego pomocnika, Bamboo Phones, dzięki czemu telefon otwiera się jako dysk w Finderze i innych aplikacjach nawet przy zamkniętym Bamboo Files. Pomocnik uruchamia się po zalogowaniu. macOS pokazuje go w Ustawieniach systemowych > Ogólne > Rzeczy otwierane podczas logowania i rozszerzenia, w sekcji Zezwalaj na działanie w tle. Gdy przełącznik jest wyłączony, telefony otwierają się jako dysk tylko wtedy, gdy Bamboo Files jest otwarty. Działa to tylko dla kopii Bamboo Files w folderze Aplikacje, aby kopia otwarta z obrazu dysku lub z Pobranych rzeczy nie uruchamiała się przy każdym logowaniu.

## Kopiowanie

Kopiuj i przenoś pliki na telefon i z telefonu jak w każdym folderze: przeciągając je, używając F5 i F6 między dwoma panelami lub upuszczając je na telefon na pasku bocznym. Telefon przechowuje tylko zawartość pliku, więc tagi, komentarze Findera i uprawnienia nie są na niego kopiowane. Telefon nie ma Kosza: usunięte pliki znikają na zawsze, a Bamboo Files uprzedza o tym przed usunięciem. Android traktuje Report.txt i report.txt jako tę samą nazwę, dlatego Bamboo Files nie kopiuje pliku na inny, którego nazwa różni się tylko wielkością liter. Zatrzymuje się i o tym informuje.

Szybkość zależy od telefonu i kabla. Kabel USB 2 daje mniej więcej od 5 do 20 MB/s.

Gdy telefon jest otwarty jako dysk i pliku nie da się wysłać (telefon się zablokował, jego pamięć jest pełna, kabel wypadł), nic nie ginie: kopia zostaje zachowana i informuje o tym powiadomienie. Kliknij telefon na pasku bocznym prawym przyciskiem i wybierz Pokaż niewysłane pliki.

## Miniatury

Gdy Bamboo Files pokazuje sam telefon (nie jako dysk), zdjęcia i filmy mają zamiast ikony pliku małą miniaturę, od rozmiaru ikon 32 punktów, na liście i w widoku Ikony.

- **Zdjęcia** (JPG, PNG, GIF, BMP, WebP, HEIC, HEIF, DNG) pokazują małą miniaturę, którą telefon przechowuje dla nich.
- **Filmy** (MP4, M4V, MOV, 3GP) pokazują jedną klatkę. Bamboo Files czyta tylko te kilka fragmentów filmu, których potrzebuje, nigdy całego pliku.

Miniaturę dostają tylko wiersze, które widać, chwilę po tym, jak przestaniesz przewijać, a miniatura, która się nie wczyta, jest próbowana jeszcze raz. Czekają, gdy kopiujesz na telefon lub z telefonu, a wszystko, o co poprosisz (otwarcie folderu, kopiowanie), idzie pierwsze.

Niektóre pliki zachowują ikonę: inne rodzaje filmów (MKV, WebM, AVI), pliki, dla których telefon nie ma małego obrazka, pliki uszkodzone oraz filmy za duże lub za wolne, by je szybko odczytać. Zablokowany lub odłączony telefon pokazuje tylko ikony.

Małe obrazki są przechowywane na Macu w ~/Library/Caches/cz.red-panda.bamboo/phone-thumbs, do 200 MB; najstarsze są usuwane najpierw. Pokazują, co jest na Twoich zdjęciach. Aby usunąć wszystkie, wybierz Ustawienia > Telefony > Usuń miniatury z telefonu.

## Zmiany wprowadzone na telefonie

Telefon nie informuje Maca o zmianach w swoich plikach. W Bamboo Files wczytaj folder ponownie (⌘R), aby zobaczyć zdjęcie zrobione telefonem, gdy jest podłączony.

Na dysku Bamboo co kilka sekund sprawdza otwarty folder telefonu, co wychwytuje zmiany wprowadzone z tego Maca. System plików telefonu zapamiętuje listę folderu po jej odczytaniu, więc zdjęcie zrobione telefonem, gdy jest podłączony, może się pojawić dopiero po ponownym podłączeniu.

## Wysuwanie

Kliknij przycisk wysuwania obok telefonu albo kliknij telefon prawym przyciskiem i wybierz Wysuń. Bamboo nie wysunie telefonu, dopóki kopiuje na niego lub z niego.

Jeśli telefon był otwarty w Bamboo Files, jego karty przechodzą do folderu domowego, a kliknięcie telefonu otwiera go ponownie. Dysk pozostaje wysunięty, dopóki nie odłączysz telefonu i nie podłączysz go ponownie.

Gdy przez 30 sekund żadna karta nie pokazuje telefonu, Bamboo Files sam go zwalnia, aby mogła z niego korzystać inna aplikacja.
