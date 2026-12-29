# Sincrolocke para iOS (iPhone 17)

Fork de [JuegadorX/SincroLocke](https://github.com/JuegadorX/SincroLocke) que añade un cliente nativo para iOS con **melonDS 1.1** embebido, respetando el 100% del servidor, las reglas, el formato de parches `SLKP1` y la seguridad del proyecto original.

El servidor (`servidor/`), el lanzador de Windows (`cliente/`) y los scripts de despliegue (`despliegue/`) no se han modificado.

## Cómo instalar `Sincrolocke.ipa` en un iPhone sin ordenador propio

GitHub Actions compila `Sincrolocke.ipa` sin firmar en cada push a `main` y en cada release `v*`.

1. Descarga `Sincrolocke.ipa` desde la pestaña **Actions** (artefacto `ipa`) o desde **Releases**.
2. Instala **SideStore** en el iPhone (solo se necesita un ordenador **una única vez**, durante unos 5 minutos, para emparejar el iPhone; después las apps se instalan y renuevan cada 7 días directamente desde el móvil por Wi-Fi).
   - También es compatible con AltStore o Sideloadly si tienes un ordenador a mano.
3. Abre SideStore en el iPhone → **My Apps** → **+** → elige `Sincrolocke.ipa`.
4. Copia tu ROM original de Pokémon HeartGold (`.nds`) a la app **Archivos** del iPhone.
5. Abre **Sincrolocke**, introduce la dirección HTTPS del servidor, tu usuario y contraseña (los mismos que en la web), elige tu locke, selecciona tu HeartGold original y pulsa **Jugar**.

## Qué incluye esta versión iOS

- Lector de memoria en tiempo real sobre `MainRAM` de melonDS 1.1 (`ios/SincrolockeNucleo/`), portado 1:1 desde `cliente/lector.py`, `cliente/parche.py`, `cliente/red.py` y `cliente/rom.py`.
- Token de sesión guardado en **Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
- Cola persistente `pendiente.json` con reintentos exponenciales hasta 30 s si se corta la conexión.
- Sin savestates ni trucos en la interfaz.
- Controles táctiles (cruceta, A/B/X/Y/L/R/Start/Select), pantalla inferior táctil mapeada a 256×192, háptica y soporte automático para mandos Bluetooth (`GCController`).
