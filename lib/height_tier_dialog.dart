import 'package:material_ui/material_ui.dart';

import 'domain/actor.dart';
import 'domain/actor_pose.dart';
import 'domain/camera_solver.dart';
import 'domain/height_tier.dart';
import 'domain/pose_preset.dart';
import 'domain/position2d.dart';
import 'rendering/figure_paint.dart';
import 'domain/pose_rig.dart';
import 'rendering/tier_palette.dart';

/// 四档身高说明弹窗：四列正视图，头顶身高、脚下名称。
Future<void> showHeightTierDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _HeightTierDialog(),
  );
}

class _HeightTierDialog extends StatelessWidget {
  const _HeightTierDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('身高档位'),
      content: SizedBox(
        width: 520,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var index = 0; index < HeightTier.values.length; index++)
              _TierColumn(
                tier: HeightTier.values[index],
                color: tierPreviewColor(HeightTier.values[index]),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _TierColumn extends StatelessWidget {
  const _TierColumn({required this.tier, required this.color});

  final HeightTier tier;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: ValueKey('height-tier-${tier.wireValue}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${tier.totalHeightCm.toStringAsFixed(0)} cm',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: 86,
          height: 210,
          child: CustomPaint(
            painter: _HeightFigurePainter(tier: tier, color: color),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          tier.label,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _HeightFigurePainter extends CustomPainter {
  _HeightFigurePainter({required this.tier, required this.color});

  final HeightTier tier;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const bottom = 200.0;
    const pixelsPerMeter = 100.0;
    final actor = Actor(
      id: 'height-preview-${tier.wireValue}',
      label: tier.label,
      color: '#000000',
      heightTier: tier,
      pose: ActorPose.standing,
      position: const Position2D(x: 0, z: 0),
      facingDeg: 0,
    );
    final rig = buildPoseRig(actor, PoseParameters.zero);
    final centerX = size.width / 2;
    Offset project(Vector3 point) => Offset(
          centerX + point.x * pixelsPerMeter,
          bottom - point.y * pixelsPerMeter,
        );

    final fill = Paint()..color = color;
    for (final bone in rig.bones) {
      final start = project(bone.start);
      final end = project(bone.end);
      if (bone.isCylinder) {
        drawCylinder(
          canvas,
          start,
          end,
          bone.startWidthM * pixelsPerMeter,
          bone.endWidthM * pixelsPerMeter,
          color,
        );
      } else {
        drawTaperedLimb(
          canvas,
          start,
          end,
          bone.startWidthM * pixelsPerMeter,
          bone.endWidthM * pixelsPerMeter,
          fill,
        );
      }
    }
    drawSphericalHead(
      canvas,
      project(rig.headCenter),
      rig.headRadiusM * pixelsPerMeter,
      color,
    );
  }

  @override
  bool shouldRepaint(covariant _HeightFigurePainter oldDelegate) {
    return oldDelegate.tier != tier || oldDelegate.color != color;
  }
}
