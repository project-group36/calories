import 'package:calorie_app/theme.dart';
import 'package:calorie_app/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('熱量正負號與顏色', () {
    expect(signedKcal(396), '+396');
    expect(signedKcal(-225.4), '−225');
    expect(signedKcal(0), '0');
    expect(kcalColor(10), AppColors.limeInk);
    expect(kcalColor(-10), AppColors.red);
    expect(kcalColor(0), AppColors.muted);
    expect(kcalColor(-0.2), AppColors.muted); // 四捨五入後是 0，不該顯示成紅色
    expect(signedKcal(-0.2), '0');
  });

  test('時間格式', () {
    expect(hhmm(DateTime(2026, 11, 12, 8, 5)), '上午 8:05');
    expect(hhmm(DateTime(2026, 11, 12, 12, 20)), '中午 12:20');
    expect(hhmm(DateTime(2026, 11, 12, 15, 28)), '下午 3:28');
    expect(hhmm(DateTime(2026, 11, 12, 19, 0)), '晚上 7:00');
    expect(duration(1695), '0:28:15');
  });
}
