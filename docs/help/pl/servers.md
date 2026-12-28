# Serwery i foldery sieciowe

## Łączenie

Plik > Połącz z serwerem… (⌘K) lub wiersz Połącz z serwerem… w sekcji Serwery na pasku bocznym otwiera okno łączenia. Wybierz protokół, podaj serwer i pozostałe dane, a potem kliknij Połącz. Gdy zaznaczona jest opcja „Zachowaj wśród serwerów na pasku bocznym”, serwer zostaje na pasku bocznym, a kliknięcie go łączy ponownie. Nowy serwer zostaje zachowany dopiero po udanym połączeniu. W polu Serwer można wkleić cały adres, na przykład smb://nas/photos, a Bamboo Files rozdzieli go na właściwe pola. Nazwa, ikona i grupa są w sekcji Więcej opcji. Kliknij zachowany serwer prawym przyciskiem, aby go edytować, zmienić jego nazwę na pasku bocznym lub go usunąć.

Hasła są przechowywane w pęku kluczy login, nigdy w pliku.

Jeśli zmienisz host lub protokół zapisanego serwera, Bamboo nie wyśle starego hasła w nowe miejsce: zapomni je i przy następnym połączeniu poprosi o nowe (albo wpiszesz je w oknie edycji).

Adres możesz też wpisać w pasku ścieżki (⌘L): `smb://nas.local/share`, `nfs://server/export`, `https://dav.example.com/files`, `sftp://user@host/folder`, `ftp://host/folder`, `s3://ACCESSKEY@endpoint/bucket`. Dla serwera, który nie jest jeszcze zachowany, otwiera się wypełnione okno łączenia.

Serwery w sieci lokalnej, które same się ogłaszają (SMB, NFS, WebDAV, SFTP), pojawiają się automatycznie w sekcji W tej sieci, pod sekcją Serwery. Kliknięcie serwera nawiązuje połączenie. Tam, gdzie to potrzebne, macOS pyta o dane logowania i udział. Udziały połączone przez Findera lub inną aplikację są w sekcji Serwery, dopóki nie zostaną rozłączone. Aby je zachować, kliknij prawym przyciskiem i wybierz Dodaj do serwerów….

## Ikona, kolor i grupy

W oknie łączenia **Ikona** wybiera symbol i kolor serwera; „Domyślna według protokołu” zostawia symbol protokołu. Gdy istnieje jakaś grupa, **Grupa** umieszcza w niej serwer. Te same wybory są w Ustawienia > Serwery, gdzie też tworzysz, zmieniasz nazwy, zwijasz i usuwasz grupy, oraz na pasku bocznym: kliknij serwer prawym przyciskiem > Przenieś do grupy; kliknij grupę prawym przyciskiem > Zmień nazwę lub Usuń grupę….

## SMB, NFS i WebDAV

Te serwery są montowane tak samo jak przez polecenie Połącz z serwerem w Finderze: udział pojawia się w /Volumes i może go używać każda aplikacja.

Opcja „Łącz przy uruchomieniu Bamboo i ponownie po uśpieniu lub zmianie sieci” utrzymuje udział zamontowany, dopóki Bamboo Files jest otwarty. Gdy Mac się obudzi lub zmieni sieć, Bamboo czeka na sieć i montuje udział ponownie. Pasek boczny pokazuje, czy serwer jest połączony, łączy się, czy jest nieosiągalny. Gdy serwer odrzuci nazwę lub hasło, Bamboo nie próbuje ponownie sam, bo wiele serwerów blokuje konto po kilku błędnych logowaniach. Połącz się ręcznie lub zmień ustawienia serwera, a wszystko ruszy dalej.

WebDAV działa przez HTTPS. Dla domowego NAS-a lub serwera testowego w sieci lokalnej, który nie obsługuje HTTPS, włącz w oknie połączenia „Zwykłe HTTP bez TLS (tylko serwery testowe w sieci lokalnej)” albo wpisz w pasku ścieżki adres zaczynający się od `http://` lub `webdav://` (`https://` i `davs://` zostawiają to wyłączone). Przez zwykłe HTTP pliki są przesyłane bez szyfrowania, a przy logowaniu metodą Basic także hasło: używaj tego tylko w zaufanej sieci. Przełącznik jest domyślnie wyłączony i nie jest przenoszony przy zmianie protokołu. Jeśli serwer nie wymaga logowania, zostaw pustą nazwę użytkownika: Bamboo połączy się jako gość. Serwer, który wymaga logowania, to zgłosi, a ty wpiszesz nazwę użytkownika i hasło.

## SFTP

Bamboo używa własnego ssh Maca, więc działa tak jak `ssh` w Terminalu: Twoje klucze w ~/.ssh, agent ssh, aliasy z ~/.ssh/config (Host, User, Port, ProxyJump) i known_hosts. Serwerem może być alias z ~/.ssh/config. Puste pole folderu otwiera Twój folder domowy na serwerze.

Gdy ssh potrzebuje hasła lub hasła do klucza, Bamboo pokazuje własne okno dialogowe. Pytanie, które zadaje sam serwer (na przykład o kod jednorazowy), ma w tytule nazwę serwera, aby było jasne, że odpowiedź trafi do niego. Przy pierwszym połączeniu z serwerem Bamboo pokazuje odcisk jego klucza i pyta, czy mu ufasz, tak jak robi to ssh.

## FTP i FTPS

Szyfrowanie wybierasz w oknie łączenia: brak, jawne TLS (port 21) lub niejawne TLS (port 990). Bez TLS FTP wysyła hasło i pliki bez szyfrowania. Aby użyć anonimowego FTP, zostaw nazwę użytkownika pustą.

Opcja „Akceptuj certyfikat z podpisem własnym” jest przeznaczona dla Twoich własnych urządzeń w sieci lokalnej, takich jak NAS czy router z własnym certyfikatem. Bez niej certyfikat, któremu Mac nie ufa, zostaje odrzucony.

Przy pierwszym połączeniu Bamboo Files pokazuje odcisk SHA-256 certyfikatu. Porównaj go z odciskiem, który pokazuje Twoje urządzenie, i kliknij Połącz. Bamboo Files zapamiętuje ten certyfikat i odmawia połączenia, jeśli serwer kiedyś przedstawi inny. Jeśli urządzenie naprawdę dostało nowy certyfikat, edytuj serwer i wyłącz, a potem ponownie włącz tę opcję.

## S3

Amazon S3 i zgodne serwery: MinIO, RustFS, Garage, Ceph, Backblaze B2, Wasabi i inne. Jako serwer podaj punkt końcowy (`s3.amazonaws.com` dla Amazona), klucz dostępu i tajny klucz, a także region, jeśli Twój dostawca go wymaga. Zostaw zasobnik pusty, aby zobaczyć wszystkie zasobniki.

Na najwyższym poziomie Nowy folder tworzy zasobnik. Bamboo najpierw pyta o jego nazwę, bo S3 nie potrafi zmienić nazwy zasobnika. Duże pliki są wysyłane w częściach. Klasę pamięci dla nowych plików ustawisz osobno dla każdego serwera w oknie łączenia, w sekcji Więcej opcji.

## Praca z plikami na serwerze

SFTP, FTP i S3 przegląda sam Bamboo, więc inne aplikacje nie widzą ich jako dysków. W Bamboo działają jak każdy folder: możesz kopiować, wklejać i przeciągać pliki do nich i z nich, zmieniać nazwy, tworzyć foldery i usuwać. Transfery przechodzą przez tę samą kolejkę co lokalne kopiowanie, z postępem, wstrzymywaniem i zatrzymywaniem.

Usuwanie na serwerze jest trwałe. Bamboo najpierw pyta.

Otwarcie pliku najpierw pobiera go do lokalnej kopii. Gdy zachowasz go w aplikacji, w której go edytujesz, Bamboo wyśle go z powrotem na serwer. Jeśli w międzyczasie ktoś zmienił plik na serwerze, Bamboo pyta, czy wysłać Twoją wersję. Można to wyłączyć w Ustawieniach > Serwery. Jeśli zmiany nie dotrą na serwer, zanim zakończysz Bamboo, Twoja wersja zostanie na tym Macu, a Bamboo zaproponuje jej wysłanie przy następnym uruchomieniu. Bamboo przechowuje do około 1 GB takich kopii i usuwa te najdawniej używane, nigdy jednak kopii ze zmianami, których nie ma na serwerze.

Pliki pobrane z serwera dostają ten sam znacznik kwarantanny co pliki pobrane w Safari, więc macOS sprawdza aplikację lub skrypt przed uruchomieniem.
