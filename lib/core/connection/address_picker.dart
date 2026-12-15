import '../platform/native_bridge.dart';

/// يختار عنوان IP الذي سيصل إليه الكمبيوتر: واجهة نقطة الاتصال أولًا،
/// ثم Wi-Fi العادي. يستبعد بيانات الجوال والواجهات الافتراضية.
LocalAddress? pickAddress(List<LocalAddress> all) {
  final excluded = RegExp(
    r'^(rmnet|ccmni|v4-|dummy|tun|ppp|lo|docker|veth|p2p)',
    caseSensitive: false,
  );
  int rank(String n) {
    final s = n.toLowerCase();
    if (RegExp(r'^(ap|swlan|softap|wigig)').hasMatch(s) || s == 'wlan1') {
      return 0;
    }
    if (s == 'wlan0') return 1;
    if (s.startsWith('wlan') || s.startsWith('eth')) return 2;
    return 3;
  }

  LocalAddress? best;
  var bestRank = 99;
  for (final a in all) {
    if (excluded.hasMatch(a.interfaceName)) continue;
    final r = rank(a.interfaceName);
    if (r < bestRank) {
      best = a;
      bestRank = r;
    }
  }
  return best;
}
