# Problemy i rozwiązania

## macOS informuje, że nie można otworzyć Bamboo Files

Bamboo Files nie jest podpisany płatnym certyfikatem dewelopera Apple, więc macOS blokuje go przy pierwszym uruchomieniu. Otwórz Ustawienia systemowe > Prywatność i ochrona, przewiń w dół do komunikatu o Bamboo Files i kliknij Otwórz mimo to. Trzeba to zrobić tylko raz. Uaktualnienia otwierają się już bez tego.

## macOS ciągle pyta, czy Bamboo Files może otworzyć folder

macOS chroni Biurko, Dokumenty, Pobrane rzeczy, iCloud Drive i inne dyski w chmurze, dyski sieciowe oraz dyski zewnętrzne. Bez Pełnego dostępu do dysku pyta o każde z tych miejsc, gdy Bamboo Files otwiera je po raz pierwszy. Aby odpowiedzieć raz dla wszystkich, otwórz Ustawienia > Ogólne > Dostęp do plików i kliknij Włącz… albo przejdź do Ustawień systemowych > Prywatność i ochrona > Pełny dostęp do dysku i włącz Bamboo Files. macOS może poprosić o ponowne otwarcie Bamboo Files.

Z pełnym dostępem do dysku Bamboo Files może otworzyć wszystko na Twoim koncie, więc włącz go tylko wtedy, gdy ufasz Bamboo Files. Aplikacja jest podpisana własnym certyfikatem, a nie płatnym certyfikatem Apple. macOS rozpoznaje ją po nim: dostęp pozostaje włączony po aktualizacji, a inny program, który podaje się za Bamboo Files, go nie dostanie.

Uprawnienie pozostaje, gdy Bamboo Files się uaktualnia. Bamboo Files proponuje to raz, przy pierwszym uruchomieniu.

## Kosz wygląda na pusty lub informuje, że potrzebuje dostępu

macOS pokazuje zawartość Kosza tylko aplikacjom z Pełnym dostępem do dysku. Włącz go tak, jak opisano powyżej, i otwórz Kosz ponownie.

## Udział sieciowy nie łączy się ponownie

Sprawdź, czy dla serwera włączona jest opcja „Łącz przy uruchomieniu Bamboo i ponownie po uśpieniu lub zmianie sieci” (kliknij go prawym przyciskiem na pasku bocznym > Edytuj…). Bamboo łączy się ponownie tylko wtedy, gdy jest otwarty. Jeśli serwer jest w Twojej sieci domowej, a Ty jesteś poza domem, najpierw musisz połączyć się z VPN.

## SFTP za każdym razem pyta o hasło

Bamboo używa ssh Maca. Skonfiguruj klucz (`ssh-keygen`, a potem `ssh-copy-id user@host`), a ssh będzie logować się bez hasła, zarówno w Bamboo, jak i w Terminalu. Hasło zachowane w oknie łączenia jest przechowywane w pęku kluczy.

## FTPS odrzuca certyfikat

Mac nie ufa NAS-owi ani routerowi z własnym certyfikatem. Edytuj serwer i zaznacz „Akceptuj certyfikat z podpisem własnym”. Rób to tylko dla własnych urządzeń.

## „Pokaż w Finderze” w innej aplikacji nadal otwiera Findera

Po włączeniu opcji „Otwieraj ‚Pokaż w Finderze’ w Bamboo Files” zamknij drugą aplikację i otwórz ją ponownie. Aplikacje odczytują to ustawienie przy uruchomieniu.

## Coś innego

Zgłoś to na <https://github.com/TursiThePanda/bamboo-files/issues>. Opisz, co zostało zrobione i co się stało, oraz podaj wersję z Bamboo Files > Bamboo Files – informacje.
