// Small display formatters shared by the download UI.

import '../data/app_settings.dart';

/// Converts western digits (0123) to Arabic-Indic (٠١٢٣) when the
/// `number_format` setting is `arabic`. Independent of the UI language.
String localizeDigits(String input) {
  if (AppSettings.instance.config.numberFormat != 'arabic') return input;
  const eastern = '٠١٢٣٤٥٦٧٨٩';
  return input.replaceAllMapped(
    RegExp(r'[0-9]'),
    (m) => eastern[int.parse(m.group(0)!)],
  );
}

/// 1234567890 → "1.2 GB" (binary units, Arabic-friendly).
String formatBytes(BigInt bytes) {
  if (bytes < BigInt.zero) return '—';
  if (bytes == BigInt.zero) return '0 B';
  double b = bytes.toDouble();
  const units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
  int i = 0;
  while (b >= 1024 && i < units.length - 1) {
    b /= 1024;
    i++;
  }
  final String s = i == 0 ? b.toStringAsFixed(0) : b.toStringAsFixed(1);
  return localizeDigits('$s ${units[i]}');
}

/// Bytes-per-second → "8.1 MB/s".
String formatSpeed(double bytesPerSec) {
  if (bytesPerSec <= 0) return '';
  return '${formatBytes(BigInt.from(bytesPerSec.toInt()))}/s';
}

/// "02:31" remaining-time style from seconds.
String formatDuration(int seconds) {
  if (seconds <= 0) return '—';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return localizeDigits(h > 0 ? '$h:$mm:$ss' : '$mm:$ss');
}
