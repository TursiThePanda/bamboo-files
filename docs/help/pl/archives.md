# Archiwa

## Rozpakowywanie

Kliknij archiwum prawym przyciskiem i wybierz Rozpakuj tutaj albo, przy dwóch panelach, Rozpakuj do drugiego panelu. Gdy w Ustawieniach > Archiwa włączona jest opcja „Dwukrotne kliknięcie archiwum rozpakowuje je”, to samo robi dwukrotne kliknięcie.

Bamboo rozpakowuje ZIP, tar (gz, bz2, xz), 7z, RAR, xar i cpio, także archiwa zaszyfrowane i podzielone. Pojedynczy skompresowany plik (`log.txt.gz`, także bz2 i xz) rozpakowuje się do tego pliku. W przypadku archiwum podzielonego otwórz pierwszą część (`name.7z.001`), a Bamboo odczyta cały zestaw. Archiwum z jedną rzeczą w środku rozpakowuje się jako ta rzecz. Kilka rzeczy trafia do folderu nazwanego tak jak archiwum.

W przypadku zaszyfrowanego archiwum Bamboo pyta o hasło, a jeśli było błędne, pyta ponownie.

## Kompresowanie

Prawy przycisk > Kompresuj do ZIP tworzy archiwum w formacie wybranym w Ustawieniach > Archiwa. Nazwa polecenia podaje ten format. Kompresuj z opcjami… otwiera okno dialogowe z formatem, hasłem (wpisywanym dwa razy) i dzieleniem na części. Elementy o tej samej nazwie z różnych folderów trafiają do archiwum wszystkie; drugi dostaje numer, na przykład report 2.pdf.

- ZIP zachowuje szczegóły macOS, takie jak tagi, i otwiera się wszędzie.
- 7z i tar.xz dają najmniejsze pliki.
- Hasło szyfruje ZIP i 7z algorytmem AES-256. W przypadku 7z Ustawienia > Archiwa decydują, czy ukrywać także nazwy plików.
- Dowiązania są w każdym formacie zapisywane jako dowiązania, a nie jako pliki, do których prowadzą.
- Dzielenie (7z i ZIP) tnie archiwum na części o podanej wielkości lub na podaną liczbę części.

Bamboo nie tworzy archiwów RAR. Do tego potrzebne jest płatne narzędzie firmy RARLAB.

## Hasła

Gdy włączona jest opcja „Zachowuj hasła archiwów w pęku kluczy”, hasło, które zadziałało, zostaje zachowane i następnym razem jest próbowane jako pierwsze. Zapomnij zachowane hasła usuwa je wszystkie.

7z, RAR i zaszyfrowane archiwa obsługuje 7-Zip, który jest dołączony do aplikacji.
