# Wyszukiwanie

⌘F lub lupa na końcu ścieżki zmienia pasek ścieżki w pole wyszukiwania. Wpisz część nazwy. Bamboo przeszukuje folder, w którym jesteś, i wszystkie foldery poniżej, bez względu na wielkość liter i znaki diakrytyczne, i aktualizuje wyniki w trakcie pisania.

Na dyskach Twojego Maca wyszukiwanie korzysta z indeksu Spotlight i działa natychmiast. Foldery, których Spotlight nie zaindeksował (udziały sieciowe, foldery ukryte, dyski wyłączone z indeksu), Bamboo przegląda sam, co trwa dłużej.

Esc lub ✕ w polu wraca do folderu. Przycisk Wstecz również wraca do folderu, w którym szukano.

## Na serwerach (SFTP, FTP, S3)

Na serwerze SFTP, FTP lub S3 nic nie jest indeksowane, więc Bamboo pyta serwer. Pisanie w polu wyszukiwania tylko na bieżąco filtruje folder, w którym jesteś. Enter lub przycisk Szukaj także w podfolderach przeszukuje też foldery poniżej; wyniki pojawiają się w miarę napływania, razem z folderem, w którym leżą, a pasek pod listą pokazuje postęp i przycisk Anuluj (Esc działa tak samo).

Aby wyszukiwanie nie trwało w nieskończoność i nie zalewało serwera, kończy się na tych limitach: foldery do 12 poziomów w głąb, 5 000 folderów, 2 000 wyników i 3 minuty. Na S3 nie ma folderów do przejścia: Bamboo czyta listę plików stronami (po 1 000 plików) i kończy po 200 stronach. Gdy wyszukiwanie kończy się na limicie albo nie udało się odczytać jakiegoś folderu, wiersz pod listą mówi Niekompletne i dlaczego, a Kontynuuj wznawia od miejsca, w którym się zatrzymało. Foldery, których nie udało się odczytać, są pomijane i liczone.

Serwer FTP jest przeszukiwany przez drugie połączenie, dzięki czemu folder, który przeglądasz, pozostaje używalny. Jeśli serwer nie pozwala na drugie połączenie, Bamboo pyta, czy wyszukiwanie może użyć połączenia panelu; panel i jego transfery czekają wtedy na koniec wyszukiwania.

Na S3 każde 1 000 wypisanych plików to jedno żądanie, a przy płatnym magazynie żądania kosztują trochę. Dlatego przeszukanie całego bucketu jest najpierw potwierdzane; taniej jest najpierw otworzyć folder w buckecie i szukać w nim.

Telefony (MTP) nie mają wyszukiwania.

## Zapisane wyszukiwania

Przycisk + obok lupy w polu wyszukiwania (Zapisz wyszukiwanie) zachowuje wyszukiwanie na pasku bocznym. Bamboo pyta o nazwę i proponuje na start tekst i folder. Wyszukiwanie pojawia się w sekcji Wyszukiwania na pasku bocznym, a kliknięcie uruchamia je ponownie w tym samym folderze. Zapisywane są tylko tekst i folder, więc wyniki są zawsze liczone od nowa. Wyszukiwanie na serwerze zapamiętuje adres folderu (protokół, użytkownika, host, port i ścieżkę), nigdy hasło ani klucz. Kliknięcie najpierw łączy z serwerem, otwiera folder i od razu uruchamia wyszukiwanie; jeśli połączenie się nie uda, błąd pokazuje się jak przy zwykłym otwarciu folderu i wyszukiwanie się nie uruchamia. Ten sam tekst w tym samym folderze na dwóch serwerach to dwa wyszukiwania.

Po kliknięciu zapisanego wyszukiwania prawym przyciskiem są Otwórz w nowej karcie, Zmień nazwę i Usuń z wyszukiwań; przeciągnij, by zmienić kolejność. Gdy folder jest niedostępny, na przykład odłączony dysk, wyszukiwanie jest przyciemnione. Sekcja pojawia się po zapisaniu wyszukiwania i można ją ukryć w Ustawienia > Pasek boczny.
