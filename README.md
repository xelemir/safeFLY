<div align="center">

# safeFLY

### Fly Responsibly. Explore Airspace with Confidence.

**safeFLY** is the essential iOS map companion for drone pilots in Germany:
real-time air traffic control zones, nature reserves, wind profiles, offline
maps, and instant flight checks, built on **official DFS mapping data**. Optional
providers extend zone coverage to 22 more European countries. Completely free
and open source.

[![App Store version](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fitunes.apple.com%2Flookup%3Fid%3D6755426394%26country%3Dde&query=%24.results%5B0%5D.version&label=App%20Store&prefix=v&logo=apple&color=0D96F6)](https://apps.apple.com/de/app/safefly/id6755426394)
[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/Platform-iOS%2018%2B-lightgrey?logo=apple)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-orange?logo=swift&logoColor=white)

<img src="media/readme-hero.jpg" alt="safeFLY: Where can I fly? One look tells you. Official geozones from 23 countries, shown on the map around Stuttgart" width="760">

🌐 [gruettecloud.com/safeFLY](https://gruettecloud.com/safeFLY) &nbsp;·&nbsp; 🍏 [App Store](https://apps.apple.com/de/app/safefly/id6755426394)

</div>

---

> ⚠️ **Disclaimer:** safeFLY is an unofficial tool and is **not** a source of
> truth for flight clearance. Geozone and weather data are retrieved from
> third-party services (see [Data sources](#data-sources)) and may be
> incomplete, delayed, or inaccurate. Always confirm with official sources
> and comply with all applicable regulations before flying.

## Features

### 🗺️ Drone map
Interactive MapKit view with the official **DIPUL / DFS** geozone overlay
(plus any enabled neighbouring-country providers) rendered live. Tap anywhere
to check that location. Toggle the layers you care about:

- Airports & aerodromes
- Control zones & restricted areas
- Temporary flight restrictions
- Nature reserves & recreational areas
- Residential, industrial & government areas
- Motorways, highways, railways & waterways
- Model flying fields

### 🇪🇺 Coverage beyond Germany
Germany (DIPUL / DFS) is the core. You can additionally enable official
drone-zone providers for **Austria, Belgium, Bulgaria, Cyprus, the Czech Republic,
Denmark, Estonia, Finland, France, Iceland, Ireland, Latvia, Liechtenstein,
Luxembourg, the Netherlands, Norway, Romania, Slovakia, Slovenia, Spain, Sweden
and Switzerland** (Liechtenstein comes with the Swiss FOCA provider)
in Settings, each pulling
from that country's own aviation authority. A coverage layer dims areas without
data, with a lighter shade for providers you haven't switched on yet, so
availability is clear at a glance.

### 📍 Zone details & flight validation
Tap a point to see the geozones affecting it: zone **name**, **type**,
**restriction**, **upper/lower altitude limits**, and the **legal reference**
behind each one, so you get an instant read on whether you can fly there.

### 🌤️ Wind & weather (DFS ICON-D2 model)
Aeronautical weather tailored to drone operations, with a 24-hour hourly forecast:

- **Wind profile at 10 / 50 / 100 / 150 m AGL** (speed + direction)
- **Gusts** at 10 m AGL
- **QNH** (pressure), **temperature**, **humidity**
- **Cloud cover** and **rain / snow** precipitation
- **Kp index** (geomagnetic activity, which can affect GPS), hour by hour

General forecast data falls back to Open-Meteo where the DFS coverage area
doesn't apply.

### 🌅 Widget & golden hour
- **Widget** (small, medium, Lock Screen): the weather verdict where you are, wind and
  gusts, and the next golden hour. It covers the weather only, not geozones.
- **Flight weather on the map** (optional): tints the map by the weather verdict. Where a
  control zone leaves only the lowest 25 or 45 m free, it rates the wind at that height.
- **Golden hour notification** (optional, mornings and evenings separately): only when
  low clouds, rain and visibility promise nice light, together with the flight verdict.

### 📥 Offline maps & zone packages
Fly with no connection. Download the base map for any area you draw, and pull
offline geozone packages for supported countries, then check restrictions
entirely offline. Ideal for remote areas or travelling abroad without mobile
data. Downloaded packages are kept up to date in the background.

### ⚙️ Pilot profile
Store your **drone class** (C0–C4) and **operator ID** for quick reference,
plus onboarding to get set up fast.

### 🌍 Localization
Fully available in 19 languages: **English**, **German**, **French**, **Dutch**,
**Italian**, **Spanish**, **Danish**, **Swedish**, **Norwegian Bokmål**,
**Finnish**, **Icelandic**, **Estonian**, **Latvian**, **Czech**, **Slovak**,
**Slovenian**, **Romanian**, **Bulgarian** and **Greek**.

## Data sources

safeFLY only queries public endpoints; it does not redistribute their data.

| Source | Region | Used for |
| --- | --- | --- |
| **DIPUL** (Digitale Plattform Unbemannte Luftfahrt) | Germany 🇩🇪 | geozones |
| **Austro Control** (Dronespace) | Austria 🇦🇹 | geozones |
| **skeyes / BCAA** (DroneGuide) | Belgium 🇧🇪 | geozones |
| **CAA Bulgaria** (ГД ГВА) | Bulgaria 🇧🇬 | geozones |
| **DCA Cyprus** (drones.gov.cy) | Cyprus 🇨🇾 | geozones |
| **ŘLP ČR** (DroneMap) | Czech Republic 🇨🇿 | geozones |
| **Trafikstyrelsen** | Denmark 🇩🇰 | geozones |
| **Transpordiamet / EANS** | Estonia 🇪🇪 | geozones |
| **Traficom / Flyk** (Droneinfo) | Finland 🇫🇮 | geozones |
| **DGAC / Géoportail** | France 🇫🇷 | geozones |
| **Samgöngustofa / Náttúrufræðistofnun** (CC BY 4.0) | Iceland 🇮🇸 | geozones |
| **Irish Aviation Authority** | Ireland 🇮🇪 | geozones |
| **Latvijas gaisa satiksme (LGS)** | Latvia 🇱🇻 | geozones |
| **DAC** (Direction de l'Aviation Civile) | Luxembourg 🇱🇺 | geozones |
| **Rijksoverheid / LVNL** | Netherlands 🇳🇱 | geozones |
| **Luftfartstilsynet** (dronesoner.no) | Norway 🇳🇴 | geozones |
| **ROMATSA** | Romania 🇷🇴 | geozones, UAS NOTAMs |
| **Dopravný úrad** | Slovakia 🇸🇰 | geozones |
| **CAA Slovenia** (Javna agencija za civilno letalstvo) | Slovenia 🇸🇮 | geozones, built-up areas |
| **ENAIRE** (Drones) | Spain 🇪🇸 | geozones |
| **LFV / Transportstyrelsen** (Drönarkartan) | Sweden 🇸🇪 | geozones |
| **FOCA (BAZL) / swisstopo** | Switzerland 🇨🇭 & Liechtenstein 🇱🇮 | geozones |
| **EEA** (Natura 2000) | AT · BE · BG · CY · ES · IE · LV · NL · RO · SE · SK | nature reserves |
| **OpenFreeMap** (Liberty style) | Global | offline base map tiles |
| **DFS Deutsche Flugsicherung** | Germany 🇩🇪 | aeronautical weather (UTM service, ICON-D2) |
| **Open-Meteo** ([open-meteo.com](https://open-meteo.com)) | Global | general weather forecast |
| **NOAA SWPC** ([swpc.noaa.gov](https://www.swpc.noaa.gov)) | Global | planetary Kp index |

These services are not affiliated with this project and retain all rights to
their respective data.

## Requirements

- iOS 18.0 or later
- Xcode 16 or later

## Building

1. Clone the repo and open `safeFLY.xcodeproj` in Xcode.
2. Set your own signing team: select the **safeFLY** target →
   **Signing & Capabilities** → choose your **Team**. (The committed
   `DEVELOPMENT_TEAM` belongs to the original author and won't work for you.)
   Also change the build setting `APP_BUNDLE_ID` (`com.gruettecloud.droneMaps`):
   the app, the widget and their shared app group are all named after it.
3. Build and run on a simulator or device.

No API keys are required; all backing services are public and keyless.

## Contributing

Contributions are welcome! Bug reports, feature ideas, and pull requests all help.

By contributing, you agree that your contributions are licensed under the
Apache License 2.0.

## Support the project

If safeFLY is useful to you, you can support its development:

<a href="https://buymeacoffee.com/jan04">
  <img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" height="50" alt="Buy Me A Coffee">
</a>

## License

Licensed under the [Apache License 2.0](LICENSE).

Icons are from [Google Material Symbols](https://fonts.google.com/icons),
also licensed under Apache 2.0. The drone icon is "Drone" from
[Font-GIS](https://github.com/Viglino/font-gis) by Jean-Marc Viglino, licensed under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). See [NOTICE](NOTICE) for attributions.
