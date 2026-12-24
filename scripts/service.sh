#!/system/bin/sh
while [ "$(getprop sys.boot_completed)" != "1" ]; do
  sleep 2
done
sleep 5
MOD=/data/adb/modules/rtl8188fu_wifi
if [ -f "$MOD/rtl8188fu.ko" ] && ! lsmod | grep -q "^rtl8188fu "; then
  insmod "$MOD/rtl8188fu.ko" rtw_power_mgnt=0 rtw_ips_mode=0 rtw_smart_ps=0 rtw_enusbss=0 rtw_usb_rxagg_mode=0 rtw_ampdu_enable=0 rtw_ht_enable=1 rtw_bw_mode=0 rtw_rx_stbc=0 rtw_tx_pwr_lmt_enable=0 2>/dev/null || true
fi
echo cubic > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || true
echo 0 > /proc/sys/net/ipv4/tcp_ecn 2>/dev/null || true
echo 0 > /proc/sys/net/ipv4/tcp_mtu_probing 2>/dev/null || true
iptables -t mangle -C POSTROUTING -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1300 2>/dev/null || \
  iptables -t mangle -I POSTROUTING -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1300 2>/dev/null || true
