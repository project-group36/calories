import 'package:calorie_app/route_map.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('配速顏色是連續光譜：越慢越偏黃、越快越偏紅', () {
    double hue(double x) => HSVColor.fromColor(RouteMap.paceColor(x)).hue;
    expect(hue(0), greaterThan(40)); // 慢：黃色
    expect(hue(1), lessThan(10)); // 快：紅色
    expect(hue(0.5), inInclusiveRange(15, 40)); // 平均：橘色
    // 越快色相越往紅色移動，中間沒有跳色
    for (var i = 1; i <= 20; i++) {
      final a = hue((i - 1) / 20), b = hue(i / 20);
      expect(b, lessThan(a));
      expect(a - b, lessThan(5));
    }
  });
}
