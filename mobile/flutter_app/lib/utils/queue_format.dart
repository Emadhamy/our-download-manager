// Arabic labels and formatting helpers for the queues UI.

import '../bridge/dto.dart';
import '../l10n/odm_strings.dart';
import 'format.dart';

String twoDigits(int n) => localizeDigits(n.toString().padLeft(2, '0'));

String formatClock(int hour, int minute) =>
    '${twoDigits(hour)}:${twoDigits(minute)}';

String formatDateTimeLocal(DateTime dt) =>
    '${dt.year}/${twoDigits(dt.month)}/${twoDigits(dt.day)} '
    '${twoDigits(dt.hour)}:${twoDigits(dt.minute)}';

String formatSchedule(BridgeSchedule schedule, [OdmStrings strings = OdmStrings.ar]) {
  return switch (schedule) {
    BridgeSchedule_Immediate() => strings.t('sched_immediate'),
    BridgeSchedule_Daily(:final hour, :final minute) =>
      strings.t('sched_daily', <Object?>[formatClock(hour, minute)]),
    BridgeSchedule_Once(:final at) => () {
        final parsed = DateTime.tryParse(at)?.toLocal();
        return parsed == null
            ? strings.t('sched_once', <Object?>[at])
            : strings.t('sched_once', <Object?>[formatDateTimeLocal(parsed)]);
      }(),
  };
}

String finishActionLabel(String action, [OdmStrings strings = OdmStrings.ar]) {
  switch (action) {
    case 'shutdown':
      return strings.t('finish_shutdown');
    case 'sleep':
      return strings.t('finish_sleep');
    case 'hibernate':
      return strings.t('finish_hibernate');
    case 'exit_app':
      return strings.t('finish_exit_app');
    case 'none':
    default:
      return strings.t('finish_none');
  }
}

String finishActionEmoji(String action) {
  switch (action) {
    case 'shutdown':
      return '⏻';
    case 'sleep':
      return '☾';
    case 'hibernate':
      return '❄';
    case 'exit_app':
      return '✕';
    default:
      return '•';
  }
}

String queueItemStatusLabel(String? status, [OdmStrings strings = OdmStrings.ar]) {
  switch (status) {
    case 'downloading':
      return strings.t('st_downloading');
    case 'retrying':
      return strings.t('st_retrying');
    case 'checking':
      return strings.t('st_checking');
    case 'queued':
      return strings.t('st_queued');
    case 'paused':
      return strings.t('f_paused');
    case 'completed':
      return strings.t('st_completed');
    case 'failed':
      return strings.t('st_failed');
    case 'cancelled':
      return strings.t('st_cancelled');
    case null:
      return strings.t('st_missing');
    default:
      return status;
  }
}
