# Rodnei Explorer

Hartă și navigație offline pentru Munții Rodnei: aplicație Android și aplicație web pentru
iPhone, din același cod Flutter.

- hartă topografică inclusă în aplicație: relief, curbe de nivel, poteci, izvoare, vârfuri
- poziție GPS, altitudine aproximativă și busolă
- traseu calculat pe poteci: ține apăsat pe hartă, apoi „Traseu până aici”
- alertă la abaterea de la traseu
- înregistrarea traseului, import și export GPX
- ecran de urgență cu poziția ta și numerele de telefon

**Atenție:** datele pot fi incomplete sau greșite. Aplicația nu înlocuiește harta tipărită și
informațiile de la Salvamont.

## Pe iPhone: aplicația web

Varianta web merge offline și nu cere cont Apple Developer. Cât ai internet:

1. deschide în Safari adresa la care este publicată;
2. apasă Partajează, apoi „Adaugă la ecranul principal”;
3. deschide aplicația de pe ecranul principal și așteaptă mesajul că harta este salvată;
4. verifică: pornește modul avion și deschide-o din nou.

Browserul oprește GPS-ul când ecranul se stinge sau treci în altă aplicație. Aplicația ține
ecranul aprins cât înregistrează sau urmărește un traseu, deci ia o baterie externă.
Traseele sunt păstrate doar pe telefon; ștergerea aplicației le șterge și pe ele.

Publicarea se face automat pe GitHub Pages la fiecare modificare din `main`
(`.github/workflows/web.yml`). O singură dată, în Settings → Pages, alege Source:
„GitHub Actions”.

## Compilare

```
flutter pub get
flutter test
flutter build apk --release --target-platform android-arm64
python tools/build_web.py    # varianta web, în build/web
flutter build ipa            # doar pe Mac, cu Xcode și cont Apple Developer
```

APK-ul este semnat acum cu cheia de test a calculatorului pe care se compilează. Android
acceptă o actualizare doar dacă are aceeași semnătură, deci înainte de distribuire trebuie
[o cheie proprie](https://docs.flutter.dev/deployment/android#sign-the-app).

## Regenerarea hărții

```
pip install -r tools/requirements.txt
python tools/fetch_overture.py date/overture transportation/segment base/land \
    base/land_use base/water base/infrastructure divisions/division buildings/building
python tools/build_map.py date/overture date/dem assets/map
```

`date/dem` trebuie să conțină `N47E024.hgt` și `N47E025.hgt`, dezarhivate din
`https://s3.amazonaws.com/elevation-tiles-prod/skadi/N47/`.

## Date

- © contribuitorii OpenStreetMap, licență ODbL, prin Overture Maps Foundation (2026-12-16)
- relief: [Terrain Tiles](https://registry.opendata.aws/terrain-tiles/)
