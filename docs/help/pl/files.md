# Praca z plikami

## Kopiowanie, przenoszenie i wklejanie

Kopiuj za pomocą ⌘C i wklejaj za pomocą ⌘V. Aby zamiast kopiować przenieść, naciśnij ⌥⌘V (Przenieś tutaj) w miejscu docelowym albo najpierw wytnij za pomocą ⌘X. Przeciąganie i upuszczanie działa w Bamboo Files oraz między Bamboo Files a innymi aplikacjami. Przy dwóch panelach F5 kopiuje zaznaczenie do drugiego panelu, a F6 je tam przenosi.

Kopiowanie i przenoszenie trafiają do kolejki na dole okna. Kolejka pokazuje postęp i szybkość oraz ma przyciski wstrzymania i zatrzymania. Naraz działa tylko jedno zadanie, więc dwa kopiowania nie walczą o ten sam dysk. Kopiowanie w obrębie jednego dysku APFS tworzy klon, który powstaje natychmiast i nie zajmuje dodatkowego miejsca.

Gdy plik o tej samej nazwie już istnieje, Bamboo pyta: Zastąp, Pomiń czy Zachowaj oba. Pole wyboru pozwala zrobić to samo z pozostałymi plikami.

## Nowe, zmiana nazwy, powielanie

- Nowy folder: ⇧⌘N. Nowy plik tekstowy: Plik > Nowy plik tekstowy.
- Zmiana nazwy: F2 albo prawy przycisk > Zmień nazwę.
- Powielanie: ⇧⌘D.
- Kopiuj ścieżkę: ⌥⌘C kopiuje pełną ścieżkę zaznaczonych rzeczy albo folderu, w którym jesteś.

## Kosz

⌘⌫ przenosi zaznaczenie do Kosza, skąd można je odłożyć z powrotem. Na udziale sieciowym bez Kosza Bamboo najpierw pyta, bo pliki zostałyby usunięte na dobre.

Kosz na pasku bocznym otwiera Kosz. macOS pozwala zaglądać do Kosza tylko aplikacjom z Pełnym dostępem do dysku, dlatego Bamboo pokazuje przycisk, który otwiera właściwą stronę Ustawień systemowych. Włącz tam Bamboo Files i otwórz Kosz ponownie. Opróżnij Kosz pyta, zanim cokolwiek usunie.

Pliki na serwerach SFTP, FTP i S3 nie mają Kosza: ich usunięcie jest trwałe i Bamboo informuje o tym przed usunięciem.

## Tagi

Bamboo używa tagów Findera, zapisanych razem z plikami. Pliki z tagami mają kolorowe kropki obok nazwy. Prawy przycisk > Tagi dodaje lub usuwa tag. Tagi na pasku bocznym pokazują wszystkie pliki z danym tagiem. W Ustawieniach > Tagi można zmieniać nazwy i kolory tagów.

## Pokaż informacje

⌘I otwiera okno informacji o zaznaczeniu: wielkość, daty, położenie i uprawnienia: odczyt, zapis i wykonywanie, to samo jako liczba, właściciel, grupa i blokada. Na serwerach SFTP i FTP można w nim także zmieniać uprawnienia, jeśli serwer na to pozwala.

## Cofanie

Edycja > Cofnij (⌘Z) cofa ostatnie przeniesienie do Kosza, zmianę nazwy, przeniesienie, kopiowanie, powielenie, nowy folder lub nowy plik tekstowy, tak jak w Finderze. Edycja > Powtórz (⇧⌘Z) wykonuje to ponownie. Cofnięcie kopiowania przenosi kopie do Kosza. Operacji na serwerach SFTP, FTP i S3 nie można cofnąć, bo serwer nie ma Kosza.

## Otwieranie plików

Return lub dwukrotne kliknięcie otwiera plik w domyślnej aplikacji. Prawy przycisk > Otwórz za pomocą pozwala wybrać inną aplikację. Plik z serwera jest najpierw pobierany. Jak zmiany wracają na serwer, opisuje strona [Serwery i foldery sieciowe](servers.md).
