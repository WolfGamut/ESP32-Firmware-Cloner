<img src="Assets/AppIconSource.png" width="112" alt="ESP32 board">

# ESP32 Firmware Cloner

A native Mac app to back up, restore and compare raw flash images on compatible ESP32 boards over USB. It runs locally and bundles [Espressif's esptool 5.7.0](https://github.com/espressif/esptool/releases/tag/v5.7.0). No separate Python installation, Homebrew or network connection is required to use the app.

**Apple Silicon only (M-series).** The app targets macOS 11 or later, including macOS 15. The deployment target is not a guarantee that every OS and board combination has been tested.

<a href="docs/screenshots/main-window.png"><img src="docs/screenshots/main-window.png" width="760" alt="ESP32 Firmware Cloner in dark mode with device, backup, write, verification and activity controls"></a>

<details>
<summary>View the chip selection menu</summary>

<a href="docs/screenshots/chip-selection.png"><img src="docs/screenshots/chip-selection.png" width="680" alt="Chip menu with Auto detect selected and the available ESP32 variants and ESP8266 listed"></a>

</details>

## Open the app

Unzip `ESP32-Firmware-Cloner-arm64.zip`, move **ESP32 Firmware Cloner.app** to Applications and double-click it. Wait for **esptool ready**. You can run **Check esptool** without plugging in a board.

Local builds are ad hoc signed and not notarized. macOS may block a downloaded copy. Only use builds you trust or [build from source](#build-from-source).

## Back up a board

1. Connect the source board with a USB data cable. Close other serial monitors.
2. Select the board's serial port. Leave **Chip** on **Auto detect** and click **Probe Flash**. Note the chip model and detected flash capacity.
3. Choose a new `.bin` filename. Keep **Read size** at `ALL` for a full backup and click **Read Firmware**.
4. Wait for **Backup saved**. The log includes the byte count and SHA-256 digest. The saved file is selected for writing. **Verify Only** compares it with the connected board without writing or erasing.

Reads start at address zero. A fixed size such as `4MB` reads that many bytes, which may be only part of the flash. The app checks the byte count before saving and never replaces an existing backup. Failed or cancelled reads discard the temporary file.

## Restore a backup

**Writing overwrites the target's data.** Use only boards and firmware you are authorized to copy. Back up the target first, then reselect the source image. Each successful read selects the newest backup.

1. Disconnect the source. Connect the target, confirm its port and use **Probe Flash** again. Check that the chip model, flash capacity and board wiring match the source.
2. Select the source `.bin`. Use offset `0x0` for a full backup. A standalone application image may require a different offset supplied by its author.
3. Leave **Erase whole chip first** off unless you intend to erase even the sectors outside the image. Click **Write Firmware** and check the port, file, byte count and offset before confirming.
4. Keep power and USB connected until the operation finishes. Check the log for verification. Use **Verify Only** for a separate comparison at the selected offset.

For the most recent backup in the current session, the app checks its digest when reopening the same path and requests the source chip type when detected. A matching digest does not establish board compatibility. Flash encryption, secure boot and download restrictions can prevent copying or booting a backup. The app does not override esptool's protections.

## Troubleshooting

| Symptom | What to try |
| --- | --- |
| No port or port busy | Check the cable, close serial monitors and click **Refresh**. Check whether the board's USB-to-serial bridge needs a macOS driver. |
| Connection fails or stops mid-transfer | Try `115200` baud. On boards with BOOT and RESET, select **Manual boot before**, hold BOOT, tap RESET and release BOOT while connecting. |
| Flash size is unknown | Run **Probe Flash**. If you know the physical capacity, enter that exact size instead of `ALL`. |
| esptool check fails | Reinstall the complete app bundle or rebuild it. This check does not use the board. |
| Exit code or signal | Check the final error in the log. Signal 15 means the process was terminated, which can happen after **Cancel**. It is different from exit code 15. |

Enable **Verbose log** for additional diagnostics. Only **Probe Flash** requests a low-level serial trace. See Espressif's [troubleshooting guide](https://docs.espressif.com/projects/esptool/en/latest/esp32/troubleshooting.html) and [flash commands](https://docs.espressif.com/projects/esptool/en/latest/esp32/esptool/basic-commands.html).

**Keep backups private.** Flash images can contain Wi-Fi credentials, device keys and personal data. Do not attach firmware to public issues. Redact paths, serial numbers and device identifiers from **Copy Log** output before sharing it.

## Build from source

Use an Apple Silicon Mac with Xcode or Command Line Tools providing Swift 5.7 or newer. From the repository root, run the offline tests and then build the app.

```sh
./Scripts/test.sh
./build-app.sh
```

The first build downloads the pinned arm64 esptool executable archive and its source from GitHub. The script checks both SHA-256 digests, caches the downloads under `.build/`, verifies the helper's signature and runs its version check. Open `dist/ESP32 Firmware Cloner.app` to try the result.

The [GitHub Actions workflow](.github/workflows/build.yml) runs the tests and checks the unpacked app on macOS 15 and 26. It produces build artifacts without publishing a release. Hardware testing still requires a board.

## Packaging

Keep `ESP32-Firmware-Cloner-arm64.zip`, `esptool-v5.7.0-source.tar.gz` and `SHA256SUMS` together when distributing a build. Run `shasum -a 256 -c SHA256SUMS` in that directory to check both archives. See [third-party notices](THIRD_PARTY.md).

For general distribution, follow Apple's [Developer ID and notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Repackage the final app and regenerate the checksums after signing and stapling.
