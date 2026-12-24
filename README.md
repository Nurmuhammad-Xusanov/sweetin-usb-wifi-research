# sweetin-usb-wifi-research

Notes and scripts from trying to get a Realtek RTL8188FTV (`0bda:f179`) USB Wi-Fi dongle working on a Redmi Note 10 Pro India (`sweetin`, `M2101K6P`) running MIUI 14 (`Android 13`, `V14.0.1.0.TKFINXM`) with a dead internal Wi-Fi radio.

This repo contains only the scripts, build helpers, and findings. There are no prebuilt boot images, `.ko` binaries, firmware blobs, or copied kernel trees here.

## Short summary

- The internal Wi-Fi radio (`WCN3990`) fails at the hardware/firmware level on this unit (`icnss: PD service down`, `cause: FW crash`, `cnss-daemon` restarting every 3 seconds).
- Building `rtl8188fu.ko` into a `4.14.325-VantomKernel` boot image works. The dongle loads `rtlwifi/rtl8188fufw.bin`, scans 2.4 GHz networks cleanly, and finishes a WPA2-AES handshake.
- Renaming `wlan0` to `eth1` (or `eth2`) makes Android 13's built-in `EthernetTracker` pick up the interface, run DHCP, configure DNS, and register an `Active default network` so normal apps see a connection.
- On `4.14`, the `kelebek333/rtl8188fu` v4.3.23 driver passes ICMP and DNS reliably, but TCP/HTTPS traffic is unreliable (`net_error -100` in Chrome, intermittent `HTTP=200` and `HTTP=000` timeouts on `fast.com`).
- `VantomKernel` (`4.14.325`) also lacked `# CONFIG_SND_SOC_QCOM` support matching MIUI's `4.14.190` audio modules, so `/proc/asound/cards` reported `--- no soundcards ---` until restoring stock `4.14.190` boot patched with Magisk 31.1.

## Hardware tested

- Phone: Redmi Note 10 Pro India (`sweetin`, `M2101K6P`), unlocked bootloader, Magisk 31.1
- Stock kernel: `4.14.190-perf-g019d15b3d168`
- Test kernel: `ViP3R-KERNELs/kernel_xiaomi_sweet` (`NETHUNTER` branch, `4.14.325-VantomKernel`)
- USB Wi-Fi dongle: Realtek RTL8188FTV (`0bda:f179`, 2.4 GHz only)
- USB hub: QinHeng `1a86:809d` (includes a built-in `1a86:5394` USB 10/100 Ethernet chip using `cdc_ether`)
- Host build environment: Arch Linux with `ZyCromerZ/Clang 14.0.6` and host `ld.lld` / `llvm-*`

## Why the internal Wi-Fi was written off

Bluetooth worked and `wlan_mac.bin` was intact, so the issue was isolated using `dmesg`:

- `service-notifier: msm/modem/wlan_pd, state: 0xfffffff`
- `icnss: PD service down, pd_state: 5, state: 0x84f83: cause: FW crash`
- `cnss-daemon: wlfw_qmi_err_cb: Server disconnect, err -2` (repeating every 3 seconds)

Stopping `cnss-daemon` from a Magisk `service.d` script stops the crash loop.

## Making Android 13 apps see a USB Wi-Fi interface

Normally, bringing up `wlan0` with `wpa_supplicant` and `udhcpc` only works for root shell commands. Android 13 apps ask `ConnectivityService` for an active network and fail when it reports `Active default network: none`.

On this ROM, `dumpsys ethernet` showed that `EthernetTracker` was enabled and matching `eth\d+`. Renaming the USB Wi-Fi interface before starting `wpa_supplicant` gets Android to handle DHCP, DNS, and routing natively:

```sh
ip link set wlan0 down
ip link set wlan0 name eth1
ip link set eth1 up
```

Three other details caught during debugging:

1. Android's `/vendor/bin/hw/wpa_supplicant` (`v2.10-devel-13`) has no `-f` log file flag and only includes `nl80211` (no `wext`). Passing `-f` makes it print help text and exit. Logs go to `logcat -s wpa_supplicant`.
2. Creating `wpa_supplicant_usb.conf` as `root:root` with mode `600` fails with `Permission denied`. It needs `chown wifi:wifi` and `chmod 660`.
3. Any manual `ip rule add pref 100 from all lookup main` overrides Android's `fwmark` routing and breaks DNS/validation, so `scripts/usb_wifi.sh` removes it on startup.

## What the scripts do

- `scripts/service.sh`: Magisk boot script. Loads `rtl8188fu.ko` with `rtw_power_mgnt=0`, `rtw_ips_mode=0`, `rtw_smart_ps=0`, `rtw_enusbss=0`, `rtw_usb_rxagg_mode=0`, `rtw_ampdu_enable=0`, `rtw_ht_enable=1`, `rtw_bw_mode=0`, `rtw_rx_stbc=0`, and `rtw_tx_pwr_lmt_enable=0`. Also switches TCP congestion control from `bbr` to `cubic`, sets `tcp_ecn=0`, `tcp_mtu_probing=0`, and clamps TCP MSS to `1300`.
- `scripts/usb_wifi.sh`: Connects to a 2.4 GHz WPA2 network in one of three profiles (`safe`, `g`, or `fast`). Renames `wlan*` to `eth1` (or `eth2`), kicks off `wpa_supplicant` and `wpa_cli`, waits for `COMPLETED`, lets `EthernetTracker` handle DHCP/DNS, falls back to `udhcpc.sh` if needed, then prints signal, bitrate, ping, DNS, and an HTTPS check against `https://fast.com`.
- `scripts/udhcpc.sh`: Fallback DHCP handler used only if Android's `DhcpClient` does not assign an address within 10 seconds.
- `scripts/w.sh.example`: One-line Termux helper with placeholder credentials.

Usage in Termux:

```sh
su -c "sh /data/adb/modules/rtl8188fu_wifi/usb_wifi.sh 'YOUR_SSID' 'YOUR_PASSWORD' safe"
```

Firmware must be placed in both paths inside the Magisk module:

- `system/vendor/firmware/rtlwifi/rtl8188fufw.bin`
- `system/etc/firmware/rtlwifi/rtl8188fufw.bin`

## Kernel build notes (Arch Linux)

Issues hit when compiling `4.14.325-VantomKernel` with `kelebek333/rtl8188fu` placed under `drivers/staging/rtl8188fu/`:

- Five unused Realtek driver entries in `drivers/staging/` (`rtl8192eu` through `88x2bu`) had to be commented out of `Kconfig`/`Makefile`.
- Disabled `CONFIG_COMPAT_VDSO` (no `CROSS_COMPILE_ARM32` on the host) and module signing (OpenSSL 3.5 removed `ENGINE_*` APIs used by `extract-cert`).
- Used host `/usr/bin/ld.lld` and `/usr/bin/llvm-*` because the bundled linker lacked `libxml2.so.2`.
- Used `build/bc-shim` with `build/timeconst_250.h` (`HZ=250`) to satisfy the `bc` build step without installing `bc`.
- Added `-DCONFIG_LITTLE_ENDIAN -DCONFIG_PLATFORM_ANDROID -DCONFIG_IOCTL_CFG80211 -DRTW_USE_CFG80211_STA_EVENT` to `rtl8188fu/Makefile` and kept `CONFIG_MP_INCLUDED = y`.
- Repacked the Magisk-patched boot image with the newly built `xiaomi-sdmmagpie.dtb` instead of the stock `4.14.190` DTB (repacking with the stock DTB hung on boot).

## Test results and limits

What worked reliably:

- `iw dev wlan0 scan` saw nearby 2.4 GHz networks (`-54` to `-74 dBm`, `72.2 Mbit/s` link rate).
- Association and WPA2-AES 4-way handshake succeeded consistently in under 3 seconds.
- `EthernetTracker` assigned `192.168.1.107/24` and set `Active default network` without needing a separate app.
- Turning off Realtek's defaults (`rtw_power_mgnt=2`, `rtw_ips_mode=1`, `rtw_usb_rxagg_mode=2`) dropped local LAN ping from `4.9-136 ms` with occasional loss to `3.1-4.6 ms` with `0%` loss (both 56-byte and 1300-byte packets).

What failed:

- Chrome logged repeated TLS failures: `handshake failed; returned -1, SSL error code 1, net_error -100`.
- Termux `curl https://fast.com` returned `HTTP=200` (`35295 B/s`, `0.747 s`) on one run, then timed out with `HTTP=000` (`8.0 s`) on subsequent runs while `ping 1.1.1.1` (`61-67 ms`, `0%` loss) and `ping google.com` (`78.2 ms`) kept working.
- Switching between `safe` (`ampdu=0, ht=1, bw=0, stbc=0`) and `g` (`ht=0`) did not make HTTPS reliable.
- Wireless ADB (`adb connect <ip>:5555`) reached `OPEN` on TCP 5555 but stayed `offline` because of the same large-packet TCP stall. `usb_wifi.sh` no longer enables `service.adb.tcp.port` so USB ADB stays accessible.
- `VantomKernel` lacked Qualcomm sound card drivers compatible with MIUI's 37 vendor `audio_*.ko` modules (`4.14.190`), leaving no sound device. Restoring the stock Magisk-patched boot image immediately brought back `0 [sm6150idpsndcar]: sm6150-idp-snd-card`.

## Better alternatives

- If you have the same USB hub, plug Ethernet into its built-in `1a86:5394` port (`cdc_ether`). Android registers it through `EthernetTracker` without custom Wi-Fi drivers.
- For USB Wi-Fi on a phone or Linux device, use an adapter with a better mainline/Android driver such as `MT7601U`, `AR9271`, or `RTL8811CU`.
- For basic 2.4 GHz scanning (`iw dev wlan0 scan`) in Termux, the dongle works fine on the custom kernel without running `usb_wifi.sh`.

## Upstream projects

- [ViP3R-KERNELs/kernel_xiaomi_sweet](https://github.com/ViP3R-KERNELs/kernel_xiaomi_sweet) (`NETHUNTER` branch)
- [kelebek333/rtl8188fu](https://github.com/kelebek333/rtl8188fu)
- [ZyCromerZ/Clang](https://github.com/ZyCromerZ/Clang)

## License

MIT. See [LICENSE](LICENSE).
