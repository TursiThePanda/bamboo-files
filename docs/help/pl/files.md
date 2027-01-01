# Praca z plikami

## Kopiowanie, przenoszenie i wklejanie

Kopiuj za pomocą ⌘C i wklejaj za pomocą ⌘V. Aby zamiast kopiować przenieść, naciśnij ⌥⌘V (Przenieś tutaj) w miejscu docelowym albo najpierw wytnij za pomocą ⌘X. Przeciąganie i upuszczanie działa w Bamboo Files oraz między Bamboo Files a innymi aplikacjami. Przy dwóch panelach F5 kopiuje zaznaczenie do drugiego panelu, a F6 je tam przenosi.

Kopiowanie i przenoszenie trafiają do kolejki na dole okna. Kolejka pokazuje postęp i szybkość oraz ma przyciski wstrzymania i zatrzymania. Naraz działa tylko jedno zadanie, więc dwa kopiowania nie walczą o ten sam dysk; tylko otwieranie i zapisywanie pliku na serwerze na nie nie czeka. Kopia dostaje swoją nazwę, gdy jest kompletna; do tego czasu jest ukrytym plikiem. Kopiowanie w obrębie jednego dysku APFS tworzy klon, który powstaje natychmiast i nie zajmuje dodatkowego miejsca.

Gdy element o tej samej nazwie już istnieje, Bamboo pyta: **Zastąp**, **Pomiń** czy **Zachowaj oba**. Gdy tę samą nazwę mają dwa foldery, dostępne jest też **Scal**: zachowuje to, co jest tylko w istniejącym folderze, a Zastąp przenosi cały istniejący folder do Kosza. Pomiń jest dostępne przy kopiowaniu kilku elementów, także wewnątrz jednego scalanego folderu. Okno pokazuje oba elementy obok siebie: podgląd, rozmiar i datę każdego, z oznaczeniem nowszego i większego (na serwerze to, co podaje jego lista). **Zastosuj do wszystkich** robi to samo z resztą zadania; foldery, których nie można scalić, są zawsze pytane od nowa. Bamboo pyta ponownie także o Zastąp wybrane tam, gdzie jest Kosz, gdy zadanie dojdzie do miejsca bez Kosza; to samo dotyczy *Zastąp tylko starsze* poniżej. Menu **Dla wszystkich** ustawia zamiast tego regułę dla każdej kolizji: *Pytaj za każdym razem*, *Zastąp tylko starsze* lub *Pomiń takie same* (ten sam rozmiar i data). Obowiązująca reguła jest widoczna następnym razem, a *Pytaj za każdym razem* ją znosi. Na serwerze lub udziale bez Kosza Zastąp usuwa istniejący element na stałe i nie można tego cofnąć; okno o tym mówi, a Return oznacza wtedy Zachowaj oba. Esc zawsze anuluje.

Gdy pliku wewnątrz folderu nie można skopiować, kopiowanie tego folderu zostaje przerwane, a Bamboo usuwa to, co zapisał, więc nie zostaje folder skopiowany do połowy. Przenoszenie nigdy nie usuwa oryginału, zanim nie dotrze cała kopia.

Wyjątkiem jest folder z serwera: element, którego serwer odmówi (dowiązanie donikąd, plik, którego nie możesz odczytać), zostaje pominięty i wymieniony na końcu, a reszta zostaje skopiowana. Przy przenoszeniu taki element zostaje na serwerze.

Przytrzymaj przeciągany element przez około sekundę nad folderem, a folder się otworzy, więc możesz upuścić element głębiej, tak jak w Finderze.

## Zaznaczanie

Kliknij rzecz, aby ją zaznaczyć. Kliknięcie z ⇧ zaznacza wszystko aż do niej, kliknięcie z ⌘ dodaje lub usuwa jedną rzecz, ⌘A zaznacza wszystko. Możesz też przeciągnąć prostokąt: w widoku ikon zacznij na pustym miejscu, w widoku szczegółów zacznij w dowolnym miejscu wiersza poza ikoną i nazwą. Przeciąganie rozpoczęte na ikonie lub nazwie przenosi pliki.

## Nowe, zmiana nazwy, powielanie

- Nowy folder: ⇧⌘N. Nowy plik tekstowy: Plik > Nowy plik tekstowy.
- Zmiana nazwy: F2 albo prawy przycisk > Zmień nazwę. Jeśli nowa nazwa usunęłaby lub zmieniła rozszerzenie (stary.zip na zprava), Bamboo pyta jak Finder: zachować rozszerzenie (Return), użyć nowej nazwy albo Anuluj (Esc). Nie pyta o foldery ani gdy zmienia się tylko wielkość liter rozszerzenia.
- Powielanie: ⌘D.
- Nowy folder z zaznaczonymi: ⌃⌘N tworzy folder obok zaznaczonych rzeczy i przenosi je do niego.
- Kopiuj ścieżkę: ⌥⌘C kopiuje pełną ścieżkę zaznaczonych rzeczy albo folderu, w którym jesteś.

## Zmiana nazw wielu plików naraz

Zaznacz kilka rzeczy i naciśnij F2 (Plik > Zmień nazwy 3 elementów…). ⇧F2 otwiera ten sam arkusz także dla jednej rzeczy. Otworzy się arkusz z krokami u góry i tabelą wszystkich starych i nowych nazw pod nimi. Część nazwy, która się zmienia, jest wyróżniona kolorem.

Dodaj tyle kroków, ile potrzebujesz. Są wykonywane od góry i można je przesuwać w górę i w dół:

- **Znajdź i zamień**: z uwzględnieniem wielkości liter lub bez. Gdy włączone jest Wyrażenie regularne, `$1` w zamianie oznacza pierwszą grupę w nawiasach.
- **Numeracja**: od czego zacząć, o ile zwiększać za każdym razem, ile cyfr oraz czy liczba ma być przed nazwą, po niej czy zamiast niej. Liczby są nadawane w kolejności, w jakiej posortowany jest folder.
- **Data**: dzień wykonania zdjęcia albo data modyfikacji lub utworzenia pliku, w jednym z czterech formatów.
- **Wielkość liter**.
- **Dodaj tekst** na początku lub na końcu.

Pod krokami **Reguły** zapisują kroki pod nazwą: *Zapisz kroki jako…* zapisuje bieżące kroki, zapisana reguła z listy przywraca swoje kroki, a *Zmień nazwę reguły* i *Usuń regułę* zmieniają listę. Zapis pod zajętą nazwą pyta przed zastąpieniem kroków, a Usuń regułę też pyta. Reguły są przechowywane tylko na tym Macu.

Rozszerzenie pozostaje bez zmian, chyba że włączysz Zmieniaj też rozszerzenia. Nazwa, której nie można użyć, jest czerwona, a obok niej jest podany powód: pusta nazwa, nazwa, którą miałyby dwie rzeczy, albo nazwa, która już jest w folderze. Przycisk Zmień nazwę pozostaje nieaktywny, dopóki wszystkie nazwy nie będą poprawne.

Cała zmiana nazw to jeden krok dla polecenia Edycja > Cofnij. Działa w folderach na tym Macu i na zamontowanych dyskach, ale nie na serwerach SFTP, FTP i S3 ani w telefonach, a także nie w Ostatnich, tagach i wynikach wyszukiwania.

## Obracanie obrazów

Kliknięcie prawym przyciskiem jednego lub kilku obrazów > Obróć w lewo albo Obróć w prawo obraca je bez otwierania przeglądarki. Tak jak w przeglądarce zmienia się tylko kierunek zapisany w pliku, a obraz nie jest ponownie kompresowany. Polecenia są dostępne dla plików JPEG, HEIC, PNG, TIFF i Photoshop. Jedno ⌘Z cofa wszystkie obrazy obrócone razem. Jeśli obrazu nie da się obrócić, komunikat go wymienia.

## Konwersja obrazów

Kliknięcie prawym przyciskiem jednego lub kilku obrazów > Konwertuj obraz… otwiera okno z formatem (JPEG, HEIC lub PNG), jakością, rozmiarem (oryginalny, 640, 1280, 2560 pikseli lub własna dłuższa krawędź) i opcją Usuń metadane (EXIF, GPS), domyślnie wyłączoną. Każdy wynik to nowy plik obok oryginału, nazwany na przykład „photo 2.jpg”; oryginał nigdy się nie zmienia. Obrazy animowane i wielostronicowe (GIF, APNG, strony TIFF) oraz zdjęcia RAW są pomijane, a kolejka to zgłasza. Obrazy odczytuje i zapisuje izolowany dekoder, nie sama aplikacja.

## Kosz

⌘⌫ przenosi zaznaczenie do Kosza, skąd można je odłożyć z powrotem. Na udziale sieciowym bez Kosza Bamboo najpierw pyta, bo pliki zostałyby usunięte na dobre. Tam, gdzie usunięcia nie da się cofnąć, domyślnym wyborem pytania jest Anuluj: zarówno Return, jak i Esc anulują.

Kosz na pasku bocznym otwiera Kosz. macOS pozwala zaglądać do Kosza tylko aplikacjom z Pełnym dostępem do dysku, dlatego Bamboo pokazuje przycisk, który otwiera właściwą stronę Ustawień systemowych. Włącz tam Bamboo Files i otwórz Kosz ponownie. Opróżnij Kosz pyta, zanim cokolwiek usunie. Opróżnia też Kosz na pozostałych podłączonych dyskach i informuje o tym w pytaniu. Dysk, który odpowiada dłużej niż dwie sekundy, na przykład dlatego, że musi się rozkręcić, jest pomijany; opróżnij Kosz ponownie, gdy będzie gotowy.

Pliki na serwerach SFTP, FTP i S3 nie mają Kosza: ich usunięcie jest trwałe i Bamboo informuje o tym przed usunięciem.

## Tagi

Bamboo używa tagów Findera, zapisanych razem z plikami. Pliki z tagami mają kolorowe kropki obok nazwy. Prawy przycisk > Tagi dodaje lub usuwa tag. Tagi na pasku bocznym pokazują wszystkie pliki z danym tagiem. W Ustawieniach > Tagi można zmieniać nazwy i kolory tagów.

## Pokaż informacje

⌘I (i Pokaż informacje w menu Plik oraz w menu kontekstowym) pokazuje [inspektor](inspector.md) obok plików, dla zaznaczonego pliku lub folderu. Ponowne naciśnięcie ukrywa inspektor. Zawiera wielkość, daty, położenie, pochodzenie i uprawnienia: odczyt, zapis i wykonywanie, to samo jako liczba, właściciela, grupę i blokadę. Bez zaznaczenia pokazuje bieżący folder. Na serwerach SFTP i FTP inspektor także zmienia uprawnienia, jeśli serwer na to pozwala. Dopóki jest widoczny, pozycja nazywa się Ukryj informacje.

## Cofanie

Edycja > Cofnij (⌘Z) cofa ostatnie przeniesienie do Kosza, zmianę nazwy, przeniesienie, kopiowanie, powielenie, nowy folder lub nowy plik tekstowy, tak jak w Finderze. Cofa też zmianę nazw wielu plików, zmienione uprawnienia i obrót obrazu w przeglądarce. Edycja > Powtórz (⇧⌘Z) wykonuje to ponownie. Cofnięcie kopiowania przenosi kopie do Kosza. Operacji na serwerach SFTP, FTP i S3 nie można cofnąć, bo serwer nie ma Kosza.

## Otwieranie plików

Return lub dwukrotne kliknięcie otwiera plik w domyślnej aplikacji. Prawy przycisk > Otwórz za pomocą pozwala wybrać inną aplikację. Obrazy otwierają się w przeglądarce Bamboo Files; zobacz [Obrazy](pictures.md). Plik z serwera jest najpierw pobierany. Jak zmiany wracają na serwer, opisuje strona [Serwery i foldery sieciowe](servers.md).

## Mapa miejsca

Kliknij prawym przyciskiem folder, dysk lub ulubioną pozycję i wybierz **Pokaż mapę miejsca** (albo to samo polecenie w menu Plik), aby zobaczyć, co zajmuje miejsce. Każda pozycja folderu to karta: im większa karta, tym więcej miejsca zajmuje na dysku, największa u góry po lewej. Karta folderu ma nagłówek z nazwą i rozmiarem i pokazuje, co zawiera; otwórz ją, aby zejść głębiej. Pierwsze siedem pozycji ma po jednym kolorze, takim samym jak na liście obok mapy, reszta jest szara. Mapa wypełnia się, gdy Bamboo liczy; przycisk Zatrzymaj w nagłówku okna kończy liczenie wcześniej i zachowuje to, co znaleziono, **Skanuj ponownie** zaczyna od początku.

Najedź myszą na kawałek, aby zobaczyć w dymku jego nazwę, miejsce, rozmiar i udział; jego wiersz na liście też się podświetla, i odwrotnie. Kliknij folder, aby go otworzyć, a plik, aby zobaczyć jego ścieżkę i rozmiar pod mapą, tak samo na mapie i na liście. Wracasz przyciskiem W górę, klawiszem Esc albo krokiem ścieżki nad mapą. Karta **Mniejsze elementy** oznacza wiele elementów zbyt małych, by je narysować. Kliknij prawym przyciskiem cokolwiek, także nagłówek karty, aby wybrać **Pokaż w folderze nadrzędnym**, **Pokaż w Finderze** i **Przenieś do Kosza**. Przeniesienie do kosza można cofnąć poleceniem Edycja > Cofnij, a mapa przelicza rozmiary bez nowego skanowania.

Obok mapy jest lista największych elementów wyświetlanego folderu z rozmiarem i udziałem. Pokazuje te same elementy co mapa i jest przeznaczona dla VoiceOver: każdy wiersz podaje nazwę, rodzaj, rozmiar i udział, a akcja Otwórz wchodzi do folderu.

Suma może się różnić od tego, co pokazuje Finder. Bamboo dodaje to, co pliki zajmują na dysku. Na dysku APFS klony (kopie współdzielące dane) i migawki mogą być policzone dwa razy, a plik o kilku nazwach jest liczony raz. Traktuj liczby jako dobrą wskazówkę, gdzie podziało się miejsce, a nie dokładny bilans.

Niektórych folderów nie można odczytać bez **Pełny dostęp do dysku**. Bez niego mapa podaje, ile pozostało zamkniętych, i oferuje przycisk otwierający Ustawienia systemowe; włącz tam Bamboo Files i skanuj ponownie. Bamboo Files nie może włączyć go samo. Gdy jest już włączony, kilka folderów systemowych pozostaje zamkniętych, bo macOS chroni je przed każdą aplikacją. Mapa to mówi i nie prosi ponownie o dostęp; to normalne, a komunikat można zamknąć.
