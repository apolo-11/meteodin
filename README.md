<p align="center">
  <img src="Meteodin/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="100" alt="Ikona Meteodinu">
</p>

<h1 align="center">Meteodin</h1>

<p align="center">
  Hodinová předpověď, srážkový radar a widget pro iPhone.<br>
  Pro Česko a okolí hranic · iOS 17+ · Čeština a angličtina
</p>

<p align="center">
  <a href="docs/screenshots/predpoved.png"><img src="docs/screenshots/predpoved.png" width="23%" alt="Hodinová předpověď s grafem teploty a srážek"></a>
  <a href="docs/screenshots/vyhled.png"><img src="docs/screenshots/vyhled.png" width="23%" alt="Desetidenní výhled počasí"></a>
  <a href="docs/screenshots/radar.png"><img src="docs/screenshots/radar.png" width="23%" alt="Mapa srážkového radaru"></a>
  <a href="docs/screenshots/vitr.png"><img src="docs/screenshots/vitr.png" width="23%" alt="Hodinový graf rychlosti a nárazů větru"></a>
</p>

## Co Meteodin umí

- **Hodinová předpověď** z modelu ALADIN CZ 1 km až na 72 hodin podle dostupnosti dat. V interaktivních grafech najdete teplotu, srážky, oblačnost ve třech výškách, vítr a nárazy.
- **Srážkový radar** s animací poslední hodiny a odhadem pohybu srážek až na dalších 60 minut od posledního měření.
- **Desetidenní výhled** z modelu ECMWF IFS s denními teplotami, srážkami a větrem.
- **Oblíbená místa a poloha.** Místo vyhledáte podle názvu nebo PSČ. Při použití GPS aplikace vyhledá nejbližší obec přímo v zařízení.
- **Malý a střední widget** s grafem teploty a srážek pro vybrané místo.

## Spuštění v Xcode

1. Otevřete `Meteodin.xcodeproj` v Xcode.
2. Vyberte sdílené schéma **Meteodin** a simulátor iPhonu s iOS 17 nebo novějším.
3. Spusťte aplikaci pomocí **⌘R**. Předpověď a radar potřebují internetové připojení. Pro ruční vyzkoušení můžete vybrat Prahu.

Projekt používá SwiftUI, Swift Charts, MapKit a WidgetKit. Nemá externí balíčky a pro spuštění nepotřebuje klíč k API.

Pro instalaci na fyzický iPhone s vlastním Apple účtem nastavte svůj vývojářský tým a vlastní identifikátory aplikace a widgetu v **Signing & Capabilities** u targetů **Meteodin** a **MeteodinWidget**. Widgetu ponechte identifikátor ve tvaru `<identifikátor aplikace>.widget`. Oběma targetům nastavte stejnou App Group. Její hodnotu aktualizujte také v [entitlements](Shared/Meteodin.entitlements) a u `SelectedPlace.group` v [Forecast.swift](Shared/Forecast.swift). Widget **Meteodin** pak přidáte z galerie widgetů iOS.

## Zdroje dat

| Funkce | Zdroj |
| --- | --- |
| Hodinová předpověď | [ALADIN CZ 1 km od ČHMÚ](https://opendata.chmi.cz/meteorology/weather/nwp_aladin/CZ_1km/) přes [Open-Meteo](https://open-meteo.com/en/docs/chmi-api) |
| Desetidenní výhled | [ECMWF IFS přes Open-Meteo](https://open-meteo.com/en/docs/ecmwf-api) |
| Radar a odhad COTREC | [Otevřená radarová data ČHMÚ](https://opendata.chmi.cz/meteorology/weather/radar/) |
| Názvy a souřadnice obcí | [GeoNames](https://download.geonames.org/export/dump/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.cs). Výběr se zaokrouhlenými souřadnicemi je v [Localities.tsv](Meteodin/Localities.tsv). |

Veřejné API Open-Meteo je určené pro nekomerční použití. [Podmínky Open-Meteo](https://open-meteo.com/en/terms)

## Soukromí

Zásady soukromí jsou dostupné v nastavení aplikace a také v repozitáři [česky](Meteodin/cs.lproj/PrivacyPolicy.md) a [anglicky](Meteodin/en.lproj/PrivacyPolicy.md).

## Vydání

[Podklady pro App Store](docs/app-store.md)

## Licence

Zdrojový kód Meteodinu je pod licencí [MIT](LICENSE). Pro data třetích stran platí licence a podmínky uvedené v sekci Zdroje dat.
