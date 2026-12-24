#!/system/bin/sh
case "$1" in
  bound|renew)
    ip addr flush dev "$interface" 2>/dev/null || true
    ip addr add "${ip}/${subnet:-255.255.255.0}" dev "$interface" 2>/dev/null || \
      /data/adb/magisk/busybox ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}" up
    if [ -n "$router" ]; then
      GW=$(echo "$router" | awk '{print $1}')
      ip route replace default via "$GW" dev "$interface" table main 2>/dev/null || true
      ip rule del pref 100 lookup main 2>/dev/null || true
      ip rule add pref 100 from all lookup main 2>/dev/null || true
      setprop net.dns1 "${dns%% *}" 2>/dev/null || true
      [ -n "$(getprop net.dns1)" ] || setprop net.dns1 1.1.1.1
      setprop net.dns2 8.8.8.8
      echo "DHCP OK: IP=$ip GW=$GW DNS=${dns:-1.1.1.1}"
    fi
    ;;
esac
