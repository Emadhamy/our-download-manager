import 'package:flutter_test/flutter_test.dart';
import 'package:odm_app/bridge/dto.dart';
import 'package:odm_app/utils/queue_format.dart';

void main() {
  test('formats schedules and finish actions in Arabic', () {
    expect(formatSchedule(const BridgeSchedule.immediate()), 'فوري');
    expect(
      formatSchedule(const BridgeSchedule.daily(hour: 2, minute: 5)),
      'يوميًا 02:05',
    );
    expect(finishActionLabel('none'), 'لا شيء');
    expect(finishActionLabel('exit_app'), 'إغلاق التطبيق');
    expect(finishActionLabel('shutdown'), 'إيقاف تشغيل الجهاز');
    expect(queueItemStatusLabel('downloading'), 'جارٍ التحميل');
    expect(queueItemStatusLabel(null), 'الملف غير موجود');
  });
}
