# Telefony z Androidem

Bamboo Files otwiera telefon z Androidem podłączony przez USB jak dysk. Zawiera część aplikacji [Droidmount](<https://github.com/TursiThePanda/droidmount>) odpowiedzialną za telefony, więc poza macFUSE nie trzeba niczego instalować.

## Konfiguracja

Mac nie odczyta sam plików z telefonu z Androidem: Android udostępnia je przez MTP, którego macOS nie rozumie. Bamboo Files zamienia telefon w dysk przy pomocy macFUSE, darmowego dodatku, który pozwala aplikacjom pokazywać inne rodzaje dysków. Korzysta z niego wiele aplikacji do dysków w chmurze i dysków sieciowych.

Gdy po raz pierwszy podłączysz telefon, Bamboo Files zaproponuje konfigurację. Możesz ją też otworzyć w Ustawieniach > Ogólne > Telefony z Androidem > Skonfiguruj…

1. Kliknij Zainstaluj macFUSE. Bamboo Files pobiera oficjalny instalator, sprawdza, czy podpisał go twórca i czy sprawdził go Apple, a potem go otwiera. Instalator raz zapyta o hasło.
2. Kliknij Otwórz Ustawienia systemowe. Przełącz listę na Według kategorii, kliknij ⓘ obok pozycji Rozszerzenia systemu plików i włącz macFUSE oraz macFUSE (local).

Gdy przy obu krokach pojawi się znacznik, podłącz telefon. Jeśli klikniesz Nie teraz, Bamboo Files sam nie zaproponuje już konfiguracji i działa jak dotąd, tylko bez telefonów.

macFUSE można w każdej chwili usunąć jego własnym deinstalatorem, który znajduje się w /Library/Filesystems/macfuse.fs/Contents/Resources.

## Ustawienia

W Ustawieniach > Ogólne > Telefony z Androidem:

- **Otwieraj telefony z Androidem podłączone przez USB** włącza lub wyłącza całą funkcję.
- **Także gdy Bamboo Files nie działa** utrzymuje w tle małego pomocnika, Bamboo Phones, dzięki czemu telefon otwiera się w Finderze i innych aplikacjach nawet przy zamkniętym Bamboo Files. Pomocnik uruchamia się po zalogowaniu. macOS pokazuje go w Ustawieniach systemowych > Ogólne > Rzeczy otwierane podczas logowania i rozszerzenia, w sekcji Zezwalaj na działanie w tle. Gdy przełącznik jest wyłączony, telefony otwierają się tylko wtedy, gdy Bamboo Files jest otwarty. Działa to tylko dla kopii Bamboo Files w folderze Aplikacje, aby kopia otwarta z obrazu dysku lub z Pobranych rzeczy nie uruchamiała się przy każdym logowaniu.

Jeśli działa sam Droidmount, Bamboo Files zostawia telefony jemu.

## Podłączanie

1. Podłącz telefon i odblokuj go. Android udostępnia pliki tylko wtedy, gdy telefon jest odblokowany.
2. W powiadomieniu USB na telefonie wybierz Przesyłanie plików.
3. Telefon pojawi się na pasku bocznym w sekcji Ten Mac, z ikoną telefonu i przyciskiem wysuwania.

Telefon podłączony w trybie Przesyłanie plików, który nie jest otwarty, jest na liście wyszarzony. Kliknij go, aby zobaczyć dlaczego: macFUSE nie jest skonfigurowany, telefon jest zablokowany albo został wysunięty. Po wysunięciu odłącz telefon i podłącz go ponownie, aby znowu go otworzyć.

## Kopiowanie

Kopiuj i przenoś pliki na telefon i z telefonu jak w każdym folderze: przeciągając je, używając F5 i F6 między dwoma panelami lub upuszczając je na telefon na pasku bocznym. Telefon przechowuje tylko zawartość pliku, więc tagi, komentarze Findera i uprawnienia nie są na niego kopiowane. Kopie z telefonu zachowują datę pliku.

Szybkość zależy od telefonu i kabla. Kabel USB 2 daje mniej więcej od 5 do 20 MB/s.

Jeśli pliku nie da się wysłać (telefon się zablokował, jego pamięć jest pełna, kabel wypadł), nic nie ginie: kopia zostaje zachowana i informuje o tym powiadomienie. Kliknij telefon na pasku bocznym prawym przyciskiem i wybierz Pokaż niewysłane pliki.

## Zmiany wprowadzone na telefonie

Telefon nie informuje Maca o zmianach w swoich plikach. Bamboo co kilka sekund sprawdza otwarty folder telefonu, co wychwytuje zmiany wprowadzone z tego Maca. System plików telefonu zapamiętuje listę folderu po jej odczytaniu, więc zdjęcie zrobione telefonem, gdy jest podłączony, może się pojawić dopiero po ponownym podłączeniu.

## Wysuwanie

Kliknij przycisk wysuwania obok telefonu albo kliknij telefon prawym przyciskiem i wybierz Wysuń. Bamboo nie wysunie telefonu, dopóki kopiuje na niego lub z niego. Telefon pozostaje wysunięty, dopóki go nie odłączysz i nie podłączysz ponownie.
