# Third-party software

This app runs the unmodified [esptool v5.7.0](https://github.com/espressif/esptool/releases/tag/v5.7.0) macOS arm64 executable as a separate process. It comes from Espressif Systems and the esptool contributors. It is distributed under the [GNU General Public License, version 2 or later](https://github.com/espressif/esptool/blob/v5.7.0/LICENSE). The app includes the upstream license in `Contents/Resources/esptool-LICENSE.txt`.

The build produces the [corresponding esptool source archive](https://codeload.github.com/espressif/esptool/tar.gz/refs/tags/v5.7.0) alongside the app ZIP. Keep the source archive beside the binary when sharing builds. See the [upstream build workflow](https://github.com/espressif/esptool/blob/v5.7.0/.github/workflows/build_esptool.yml) and [flasher stub project](https://github.com/espressif/esp-flasher-stub).

This is an independent utility. Espressif has not endorsed it.
