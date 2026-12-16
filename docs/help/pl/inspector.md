# Inspektor

⌥⌘P pokazuje po prawej stronie okna panel podglądu. Na górze jest podgląd zaznaczonego pliku. Pod nim jest inspektor: to, co Bamboo Files wie o pliku, podzielone na sekcje. Kliknij tytuł sekcji, aby ją zwinąć; Bamboo Files pamięta, które sekcje są zwinięte.

Każda zmiana, którą tu wprowadzisz (uprawnienia, grupa, Zablokowany, Ukryty, Ukryj rozszerzenie), to jeden krok dla polecenia Edycja > Cofnij (⌘Z).

## Ogólne

Folder, w którym jest plik, jego wielkość z dokładną liczbą bajtów, daty, data ostatniego otwarcia i tagi. Są tu dwa przełączniki: **Ukryj rozszerzenie** ukrywa część nazwy po kropce, a **Ukryty** ukrywa sam plik (⇧⌘. pokazuje ukryte pliki).

W przypadku folderu Bamboo Files liczy jego zawartość: liczbę rzeczy i miejsce, które zajmują. Przy dużym folderze trwa to chwilę, a liczba rośnie w trakcie liczenia.

Dla pliku z internetu lub z Poczty wiersz **Pobrano z** pokazuje adres, z którego go pobrano, i stronę, która do niego prowadziła, oraz aplikację, która go zapisała, i kiedy (Safari, Poczta, Bamboo Files…), tak jak Informacje w Finderze. Dane są tylko pokazywane, nigdy zmieniane, a plik bez tych znaczników nie ma tego wiersza.

Gdy zaznaczono kilka elementów, inspektor pokazuje, ile ich jest, ich łączną wielkość (foldery są liczone) i folder, w którym leżą.

## Otwórz w aplikacji

Aplikacja, która otwiera plik. Wybierz inną, aby otworzyć w niej ten plik albo uczynić ją aplikacją dla wszystkich plików tego rodzaju.

## Uprawnienia

Odczyt, zapis i wykonywanie dla właściciela, grupy i wszystkich, jako pola do zaznaczenia. To samo jako liczba: wpisz 644 i naciśnij Return. Grupę wybiera się spośród grup, do których należysz. **Zablokowany** chroni plik przed zmianami i przed Koszem. Zmiana właściciela wymaga administratora, więc Bamboo Files tylko go pokazuje.

Na serwerach SFTP i FTP też można zmieniać uprawnienia, jeśli serwer na to pozwala.

## Szczegóły według rodzaju pliku

- Obraz: wymiary w pikselach, aparat i obiektyw, czas naświetlania, przysłona i ISO, data wykonania oraz miejsce. Kliknij miejsce, aby otworzyć je w Mapach.
- Wideo lub utwór: czas trwania, wymiary obrazu, kodeki, przepływność, tytuł, wykonawca i album.
- PDF: strony, tytuł, autor i informacja, czy plik ma hasło.
- Aplikacja: wersja, wymagana wersja macOS i procesory, na których działa.
- Plik tekstowy: wiersze, słowa, kodowanie i końce wierszy.

Pliki na serwerze pokazują tylko sekcje Ogólne i Uprawnienia.

## Suma kontrolna

Suma kontrolna to odcisk palca pliku. Witryny często podają ją obok pliku do pobrania, żeby można było sprawdzić, czy plik dotarł w całości.

1. Wybierz algorytm, który podaje witryna: SHA-256, SHA-512, SHA-1 lub MD5.
2. Kliknij Oblicz. Przy dużym pliku trwa to chwilę; Zatrzymaj przerywa obliczanie.
3. Wklej sumę kontrolną z witryny w pole pod wynikiem. Bamboo Files powie, czy obie sumy są zgodne.

Kopiuj umieszcza wynik w schowku. MD5 i SHA-1 są stare: zgodność pokazuje, że plik nie jest uszkodzony, ale nie dowodzi, że nikt nie zmienił go celowo. Używaj SHA-256, jeśli witryna ją podaje.

## Time Machine

Gdy kopie zapasowe tego Maca tworzy Time Machine, inspektor pokazuje starsze wersje zaznaczonego pliku lub folderu. Dysk kopii zapasowych musi być podłączony, a Bamboo Files potrzebuje Pełnego dostępu do dysku (zobacz [Problemy i rozwiązania](troubleshooting.md)).

Kliknij Pokaż wersje. Każda wersja ma datę i wielkość, a ta, która jest identyczna z obecnym plikiem, jest oznaczona jako Taka sama jak teraz. Każda wersja ma trzy małe przyciski; zatrzymaj nad którymś wskaźnik, aby zobaczyć jego nazwę:

- **Otwórz** pokazuje tę wersję i niczego nie zmienia.
- **Przywróć jako kopię** umieszcza starą wersję obok pliku, pod nową nazwą.
- **Zastąp** umieszcza starą wersję w miejscu pliku, po uprzednim pytaniu. Plik, który tam był, trafia do Kosza.

Jedno i drugie można cofnąć za pomocą ⌘Z. Przywracanie dużego folderu trwa chwilę; Zatrzymaj przerywa je i usuwa to, co zostało już zapisane.

Kliknięcie prawym przyciskiem jednego pliku lub folderu na tym Macu > Pokaż starsze wersje otwiera dla niego panel podglądu z rozwiniętą tą sekcją i od razu wypisuje wersje.
