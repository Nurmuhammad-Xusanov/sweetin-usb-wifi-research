#!/system/bin/sh
# Usage: su -c "sh /data/adb/modules/rtl8188fu_wifi/usb_wifi.sh 'SSID' 'PASSWORD' [safe|g|fast]"
SSID="$1"
PASS="$2"
MODE="${3:-safe}"
MOD=/data/adb/modules/rtl8188fu_wifi
BB=/data/adb/magisk/busybox
WPA=/vendor/bin/hw/wpa_supplicant
CLI=/vendor/bin/wpa_cli
SOCK=/data/vendor/wifi/sockets
CONF=/data/vendor/wifi/wpa_supplicant_usb.conf
DHCPSCRIPT="$MOD/udhcpc.sh"

[ -n "$SSID" ] || { echo "Usage: sh $0 'WIFI_NAME' 'WIFI_PASSWORD' [safe|g|fast]"; exit 1; }

# Profile selection
case "$MODE" in
  g)
    AMPDU=0; HT=0; BW=0; STBC=0
    ;;
  fast)
    AMPDU=1; HT=1; BW=33; STBC=1
    ;;
  safe|*)
    MODE="safe"
    AMPDU=0; HT=1; BW=0; STBC=0
    ;;
esac
echo "=== Mode: $MODE (ampdu=$AMPDU ht=$HT bw=$BW stbc=$STBC) ==="

# TCP stability tuning for Realtek USB Wi-Fi
echo cubic > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || true
echo 0 > /proc/sys/net/ipv4/tcp_ecn 2>/dev/null || true
echo 0 > /proc/sys/net/ipv4/tcp_mtu_probing 2>/dev/null || true
iptables -t mangle -C POSTROUTING -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1300 2>/dev/null || \
  iptables -t mangle -I POSTROUTING -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1300 2>/dev/null || true

# Prevent Android captive portal '!' exclamation mark blocking validation
settings put global captive_portal_mode 0 >/dev/null 2>&1 || true
settings put global captive_portal_detection_enabled 0 >/dev/null 2>&1 || true
settings put global private_dns_mode off >/dev/null 2>&1 || true

# Remove any stale policy rule that hijacks Android EthernetTracker fwmark routing
ip rule del pref 100 lookup main 2>/dev/null || true

# Reload rtl8188fu if loaded with different profile parameters
NEED_RELOAD=0
if lsmod | grep -q "^rtl8188fu "; then
  [ "$(cat /sys/module/rtl8188fu/parameters/rtw_power_mgnt 2>/dev/null)" != "0" ] && NEED_RELOAD=1
  [ "$(cat /sys/module/rtl8188fu/parameters/rtw_ampdu_enable 2>/dev/null)" != "$AMPDU" ] && NEED_RELOAD=1
  [ "$(cat /sys/module/rtl8188fu/parameters/rtw_ht_enable 2>/dev/null)" != "$HT" ] && NEED_RELOAD=1
  [ "$(cat /sys/module/rtl8188fu/parameters/rtw_bw_mode 2>/dev/null)" != "$BW" ] && NEED_RELOAD=1
  [ "$(cat /sys/module/rtl8188fu/parameters/rtw_rx_stbc 2>/dev/null)" != "$STBC" ] && NEED_RELOAD=1
  if [ "$NEED_RELOAD" = "1" ]; then
    echo "Reloading rtl8188fu.ko for mode=$MODE..."
    pkill -f "wpa_supplicant_usb.conf" 2>/dev/null || true
    rmmod rtl8188fu 2>/dev/null || true
    sleep 1
  fi
fi
if ! lsmod | grep -q "^rtl8188fu "; then
  insmod "$MOD/rtl8188fu.ko" \
    rtw_power_mgnt=0 rtw_ips_mode=0 rtw_smart_ps=0 rtw_enusbss=0 rtw_usb_rxagg_mode=0 \
    rtw_ampdu_enable=$AMPDU rtw_ht_enable=$HT rtw_bw_mode=$BW rtw_rx_stbc=$STBC \
    rtw_tx_pwr_lmt_enable=0 || { echo "Failed to load rtl8188fu.ko"; exit 1; }
  sleep 2
fi

# Find USB Wi-Fi interface (wlan* or already-renamed wireless eth*)
IFACE=""
for d in /sys/class/net/wlan*; do
  [ -d "$d" ] && IFACE="$(basename "$d")" && break
done
if [ -z "$IFACE" ]; then
  for d in /sys/class/net/eth*; do
    [ -d "$d/wireless" ] && IFACE="$(basename "$d")" && break
  done
fi
[ -n "$IFACE" ] || { echo "No USB Wi-Fi interface found! Check OTG hub/dongle."; exit 1; }

# Rename wlan* -> eth1 so Android 13 EthernetTracker registers it natively
case "$IFACE" in
  wlan*)
    TARGET="eth1"
    if [ -d "/sys/class/net/$TARGET" ]; then
      TARGET="eth2"
    fi
    echo "Renaming $IFACE -> $TARGET for Android native EthernetService..."
    pkill -f "wpa_supplicant_usb.conf" 2>/dev/null || true
    ip link set "$IFACE" down 2>/dev/null || true
    sleep 1
    if ip link set "$IFACE" name "$TARGET" 2>/dev/null; then
      IFACE="$TARGET"
      echo "Renamed OK -> $IFACE"
    else
      echo "Rename failed, keeping $IFACE"
    fi
    ;;
esac
echo "Using interface: $IFACE"

mkdir -p /data/vendor/wifi "$SOCK"
cat > "$CONF" <<CONFEOF
ctrl_interface=$SOCK
update_config=1
ap_scan=1
country=UZ
network={
    ssid="$SSID"
    psk="$PASS"
    key_mgmt=WPA-PSK
    scan_ssid=1
}
CONFEOF
chown wifi:wifi "$CONF"
chmod 660 "$CONF"
restorecon "$CONF" 2>/dev/null || true

pkill -f "wpa_supplicant_usb.conf" 2>/dev/null || true
pkill -f "udhcpc.*$IFACE" 2>/dev/null || true
rm -f "$SOCK/$IFACE"
sleep 1

ip link set "$IFACE" mtu 1400 up
iw dev "$IFACE" set power_save off 2>/dev/null || true
sleep 1

echo "Starting wpa_supplicant (nl80211) on $IFACE..."
"$WPA" -i "$IFACE" -c "$CONF" -D nl80211 -B 2>/dev/null
sleep 2

"$CLI" -p "$SOCK" -i "$IFACE" enable_network 0 >/dev/null 2>&1 || true
"$CLI" -p "$SOCK" -i "$IFACE" select_network 0 >/dev/null 2>&1 || true
"$CLI" -p "$SOCK" -i "$IFACE" reconnect >/dev/null 2>&1 || true

i=0
STATUS=""
while [ $i -lt 40 ]; do
  sleep 1
  STATUS=$("$CLI" -p "$SOCK" -i "$IFACE" status 2>/dev/null | grep "^wpa_state=" | cut -d= -f2)
  echo "  [$i] wpa_state=${STATUS:-waiting}"
  [ "$STATUS" = "COMPLETED" ] && break
  if [ $i -eq 8 ] && [ "$STATUS" = "DISCONNECTED" ]; then
    "$CLI" -p "$SOCK" -i "$IFACE" scan >/dev/null 2>&1 || true
    "$CLI" -p "$SOCK" -i "$IFACE" reconnect >/dev/null 2>&1 || true
  fi
  i=$((i+1))
done

if [ "$STATUS" != "COMPLETED" ]; then
  echo "ERROR: did not reach COMPLETED (state=$STATUS)"
  "$CLI" -p "$SOCK" -i "$IFACE" status 2>/dev/null | head -n 10
  exit 1
fi

ip link set "$IFACE" mtu 1400 2>/dev/null || true
iw dev "$IFACE" set power_save off 2>/dev/null || true
echo "WPA2 CONNECTED to $SSID on $IFACE ($MODE)!"

j=0
IP=""
while [ $j -lt 10 ]; do
  sleep 1
  IP=$(ip -4 addr show "$IFACE" 2>/dev/null | awk '/inet /{print $2}' | head -n 1)
  [ -n "$IP" ] && break
  j=$((j+1))
done

if [ -z "$IP" ]; then
  echo "Android DHCP did not assign yet, running udhcpc fallback..."
  "$BB" udhcpc -i "$IFACE" -s "$DHCPSCRIPT" -n -q -t 8 || echo "DHCP failed"
  IP=$(ip -4 addr show "$IFACE" 2>/dev/null | awk '/inet /{print $2}' | head -n 1)
else
  echo "Android native DHCP OK: $IP"
fi

echo "=== STATUS ($MODE) ==="
echo "IP: ${IP:-NONE} | MTU=1400 | MSS=1300 | cubic | ECN=0"
dumpsys connectivity 2>/dev/null | grep "Active default network" | head -n 1
if [ -n "$IP" ]; then
  iw dev "$IFACE" link 2>/dev/null | grep -E "signal|bitrate" | head -n 3 || true
  echo "--- PING ---"
  ping -c 3 1.1.1.1 2>&1 | tail -n 2 || true
  echo "--- DNS ---"
  ping -c 1 google.com 2>&1 | head -n 2 || true
  echo "--- HTTPS TEST (fast.com) ---"
  if command -v curl >/dev/null 2>&1; then
    curl -o /dev/null -s -w "HTTP=%{http_code} SPEED=%{speed_download}B/s TIME=%{time_total}s\n" --max-time 8 https://fast.com || echo "HTTPS FAILED"
  else
    "$BB" wget -O /dev/null -T 8 https://fast.com 2>&1 | tail -n 2 || echo "HTTPS TEST SKIPPED"
  fi
fi
