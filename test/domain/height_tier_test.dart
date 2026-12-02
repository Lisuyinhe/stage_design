import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/height_tier.dart';

void main() {
  test('四档身高与比例符合规格', () {
    expect(HeightTier.girl155.totalHeightCm, 155);
    expect(HeightTier.girl155.headHeightM, closeTo(0.345, 1e-9));
    expect(HeightTier.girl155.headWidthM, closeTo(0.240, 1e-9));
    expect(HeightTier.girl155.shoulderWidthM, closeTo(0.375, 1e-9));
    expect(HeightTier.girl155.upperBodyRatio, closeTo(0.56, 1e-9));
    expect(HeightTier.girl155.upperBodyM, closeTo(0.868, 1e-9));
    expect(HeightTier.girl155.lowerBodyM, closeTo(0.682, 1e-9));

    expect(HeightTier.boy165.totalHeightCm, 165);
    expect(HeightTier.boy165.upperBodyRatio, closeTo(0.555, 1e-9));
    expect(HeightTier.boy165.upperBodyM + HeightTier.boy165.lowerBodyM,
        closeTo(1.65, 1e-9));

    expect(HeightTier.woman175.totalHeightCm, 175);
    expect(HeightTier.woman175.upperBodyRatio, closeTo(0.55, 1e-9));
    expect(HeightTier.woman175.upperBodyM, closeTo(0.9625, 1e-9));

    expect(HeightTier.man180.totalHeightCm, 180);
    expect(HeightTier.man180.headHeightM, closeTo(0.355, 1e-9));
    expect(HeightTier.man180.upperBodyRatio, closeTo(0.54, 1e-9));
    expect(HeightTier.man180.lowerBodyM, closeTo(0.828, 1e-9));
  });

  test('档位解析默认成女，支持 wire 与中文名', () {
    expect(HeightTier.fromWire('MAN_180'), HeightTier.man180);
    expect(HeightTier.fromWire('未知'), HeightTier.woman175);
    expect(HeightTier.tryParse('小少女'), HeightTier.girl155);
    expect(HeightTier.tryParse('GIRL_155'), HeightTier.girl155);
    expect(HeightTier.tryParse('未知'), isNull);
  });
}
