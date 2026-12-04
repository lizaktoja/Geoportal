# GeoportalOffline

Otwórz GeoportalOffline.xcodeproj w Xcode, wybierz iPhone'a, w Signing & Capabilities ustaw swój Team
(i ewentualnie zmień Bundle Identifier z com.example.GeoportalOffline na własny), Run.

- Config.layers (WMS.swift): nazwa warstwy WMS – sprawdź w GetCapabilities, jeśli mapa jest pusta.
- Config.baseURL: jeśli https nie działa, użyj http + wyjątek ATS dla mapy.geoportal.gov.pl.
