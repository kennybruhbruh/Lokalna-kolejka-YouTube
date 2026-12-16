# Lokalna kolejka YouTube

Tweak do YouTube, który tworzy lokalną kolejkę filmów i działa także w LiveContainer oraz w IPA z wstrzykniętym dylibem.

## Funkcje

- Dodawanie filmów do lokalnej kolejki z menu kontekstowego (akcja „Dodaj do kolejki”)
- Automatyczne przechodzenie do następnego filmu po zakończeniu bieżącego
- Odtwarzanie w tle bez wybudzania ekranu
- Obsługa przycisku „następny” na ekranie blokady i w Centrum Sterowania
- Zarządzanie kolejką: podgląd, zmiana kolejności, usuwanie
- Ustawienia w ustawieniach YouTube (sekcja „Lokalna kolejka”)

## Jak to działa

Tweak nie używa Cydia Substrate. Opiera się wyłącznie na swizzlingu metod w runtime Objective-C, dzięki czemu można go ładować w środowiskach bez jailbreaka.

### Dodawanie do kolejki

Tweak podmienia handler natywnej akcji „Dodaj do kolejki” (dawniej „Odtwórz jako następny w kolejce”), wyciąga identyfikator filmu z klikniętego elementu i zapisuje go w lokalnej kolejce. Nazwy akcji są dopasowywane do listy tytułów w wielu językach.

Podmiana natywnej akcji ma jedną wadę: podczas sterowania telewizorem (np. przez Cast) natywna akcja dodaje filmy do kolejki na TV, a tweak przechwytuje ją i dodaje do kolejki lokalnej. Włącz wtedy opcję **Osobna pozycja w menu dla lokalnej kolejki**. Natywna akcja zostaje nietknięta, a obok niej pojawia się osobna pozycja „Dodaj do lokalnej kolejki”.

### Automatyczne przechodzenie

Tweak przechwytuje natywny mechanizm autonav/autoplay YouTube:

1. Hooki na `nextEndpointForAutonav`, `nextEndpointForAutoplay`, `autonavEndpoint` i `autoplayEndpoint` zwracają następny film z kolejki zamiast rekomendacji.
2. Hooki na `playNext`, `playAutonav` i `playAutoplay` zdejmują element z kolejki przy przejściu.
3. Natywne przejście działa także w tle, bez wybudzania ekranu.
4. Przewinięcie na koniec filmu również przesuwa kolejkę.

## Budowanie

Wymagane są nagłówki YouTube w katalogu `Headers/YouTubeHeader` (repozytorium PoomSmart/YouTubeHeader). Workflow w `.github/workflows` pobiera je automatycznie.

```bash
make package THEOS_PACKAGE_SCHEME=rootless
```

## Użycie

1. Zbuduj dylib albo pobierz go z artefaktów GitHub Actions.
2. Wczytaj go w LiveContainer (folder Tweaks) lub wstrzyknij do IPA.
3. Ustawienia znajdziesz w Ustawienia YouTube → Lokalna kolejka.

## Ustawienia

- **Automatyczne przechodzenie dalej**: po zakończeniu filmu odtwarza następny z kolejki
- **Pokaż przycisk następnego filmu** / **Pokaż przycisk kolejki**: przyciski w nakładce odtwarzacza
- **Pokaż przycisk kolejki w pasku górnym**: okrągły przycisk w stylu Liquid Glass obok przycisków YouTube (czat, powiadomienia, wyszukiwanie), który otwiera lokalną kolejkę
- **Osobna pozycja w menu dla lokalnej kolejki**: zostawia natywną akcję kolejki YouTube (np. do sterowania telewizorem) i dodaje obok osobną pozycję „Dodaj do lokalnej kolejki”
- **Otwórz lokalną kolejkę**: podgląd i zarządzanie kolejką
- **Wyczyść lokalną kolejkę**: usuwa wszystkie elementy

## Historia zmian

### 0.0.5
- Nowość: przycisk lokalnej kolejki w pasku górnym, po lewej stronie natywnych przycisków. Używa efektu Liquid Glass (`UIGlassEffect`, iOS 26+), a na starszych systemach rozmycia systemowego, i dopasowuje się do trybu jasnego/ciemnego. Położenie jest wykrywane z geometrii paska, więc nie zależy od nazw klas YouTube. Można go wyłączyć w ustawieniach.

### 0.0.4
- Nowość: opcja „Osobna pozycja w menu dla lokalnej kolejki”. Zostawia natywną akcję kolejki YouTube (działa np. przy sterowaniu telewizorem) i dodaje obok osobną pozycję „Dodaj do lokalnej kolejki”. W tym trybie tweak nie zależy też od etykiety natywnej akcji.
- Naprawa: toast (np. „Dodano do kolejki”) miał odwrotny motyw niż urządzenie: jasny w trybie ciemnym i na odwrót. Tweak pokazuje teraz własny toast, którego kolory podążają za trybem jasnym/ciemnym. Gdy nie ma okna do wyświetlenia, używany jest toast YouTube.
- Makefile: aktualizacja numeru wersji działa teraz także na Linuksie (GitHub Actions), a `BASE_VERSION` jest ustawione na 0.0.4.

### 0.0.3
- Naprawa: „Dodaj do kolejki” otwierało reklamę YouTube Premium, bo nowy YouTube zmienił nazwę natywnej akcji.
- Naprawa: crash przy zmianie ustawień, spowodowany błędną sygnaturą hooka `sendActionsForControlEvents:`.
- Hooki `setHidden:` i `setRelatedVideosVisible:` instalują się tylko raz i tylko wtedy, gdy klasa sama implementuje metodę.
- Naprawa: przy włączonym automatycznym przechodzeniu odtwarzał się ponownie bieżący film zamiast następnego z kolejki (nieaktualne ID „pobranego” elementu).
- Naprawa: podwójne przejście (natywny autonav + nasza nawigacja) mogło pominąć element kolejki.
- Naprawa: dodawanie do kolejki z niektórych miejsc (np. zakładka „Wideo” kanału) kończyło się błędem albo dodawało film, który właśnie oglądasz. ID filmu jest teraz odczytywane z danych samego menu, a gdy się nie da, tweak nie dodaje już bieżącego filmu „na ślepo”.
- Nowość: opcja „Diagnostyka” w ustawieniach kopiuje dane menu do schowka, gdy nie uda się ustalić filmu.
- Dylib jest budowany tylko dla arm64, z install name `@rpath/YTLocalQueue.dylib` (lepsza zgodność z injectorami w Feather/FlareStore).
- Interfejs przetłumaczony na polski.
- Nowość: system tłumaczeń. Napisy są w `Localization/*.strings` i wbudowywane w dylib podczas budowania; każdy może dodać własny język (patrz TRANSLATING.md). Polski jest pierwszym tłumaczeniem.

## Znane problemy

- Przejście do następnego filmu może nie działać we wszystkich scenariuszach.
- Wykrywanie końca filmu bywa zawodne w niektórych przypadkach.

## Licencja

MIT
