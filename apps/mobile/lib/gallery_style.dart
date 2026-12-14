import 'dart:math' as math;
import 'package:flutter/material.dart';

/// 「暖霞奶油」共用色板，与拾光匣暖霞相册 Logo 及桌面端视觉体系保持一致。
const galleryAccent = Color(0xFFC55D42);
const galleryAccentPressed = Color(0xFFB55136);
const galleryPrimary = Color(0xFFD86F52);
const galleryOnPrimary = Color(0xFFFFFFFF);
const galleryAccentIndicator = Color(0xFFD86F52);
const gallerySoftPink = Color(0xFFF4B69C);
const galleryInk = Color(0xFF2C221D);
const galleryMuted = Color(0xFF8D7C73);
const galleryBackground = Color(0xFFFAF6F1);
const gallerySurface = Color(0xFFFFFFFF);
const gallerySelected = Color(0xFFFDEFE6);
const gallerySegmentTrack = Color(0xFFF2EAE2);
const galleryLine = Color(0xFFEFE5DC);
const galleryPeach = Color(0xFFFCE7DA);
const galleryError = Color(0xFFB84C42);
const galleryPreview = Color(0xFFFAF6F1);
const galleryPreviewTransparent = Color(0x00FAF6F1);
const galleryPhotoBadge = Color(0x992C221D);
const galleryBadgeBacked = Color(0xDB3E8061);
const galleryBadgeWarn = Color(0xE0C47E28);
const galleryBadgeAccent = Color(0xE6D86F52);
const gallerySuccess = Color(0xFF3E8061);
const transferPending = Color(0xFF8D7C73);

/// 三个模块共用柔和圆角线图标，选中时切换为暖霞主色并微微加粗。
class GalleryModuleIcon extends StatelessWidget {
  const GalleryModuleIcon(this.module, {super.key, this.selected = false});
  final int module;
  final bool selected;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 24,
    child: CustomPaint(
      painter: _ModulePainter(
        module,
        selected ? galleryAccent : galleryMuted,
        selected: selected,
      ),
    ),
  );
}

class _ModulePainter extends CustomPainter {
  _ModulePainter(this.module, this.color, {required this.selected});
  final int module;
  final Color color;
  final bool selected;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = selected ? 2.1 : 1.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (module == 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(2.5, 3.5, 19, 17),
          const Radius.circular(4),
        ),
        paint,
      );
      canvas.drawCircle(
        const Offset(8.2, 8.8),
        1.4,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        Path()
          ..moveTo(5, 17.2)
          ..lineTo(10, 12.2)
          ..lineTo(13, 15.2)
          ..lineTo(16.2, 11.4)
          ..lineTo(19.5, 17.2),
        paint,
      );
    } else if (module == 1) {
      canvas.drawCircle(const Offset(12, 12), 8.8, paint);
      canvas.drawCircle(
        const Offset(8.8, 10.2),
        1.1,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        const Offset(15.2, 10.2),
        1.1,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill,
      );
      canvas.drawArc(
        const Rect.fromLTWH(7.8, 10.2, 8.4, 7.2),
        .25,
        math.pi - .5,
        false,
        paint,
      );
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(3.5, 7.5)
          ..lineTo(20.5, 7.5)
          ..moveTo(16.5, 3.8)
          ..lineTo(20.5, 7.5)
          ..lineTo(16.5, 11.2)
          ..moveTo(20.5, 16.5)
          ..lineTo(3.5, 16.5)
          ..moveTo(7.5, 12.8)
          ..lineTo(3.5, 16.5)
          ..lineTo(7.5, 20.2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ModulePainter oldDelegate) =>
      oldDelegate.module != module ||
      oldDelegate.color != color ||
      oldDelegate.selected != selected;
}

/// 日期分组使用自然日；未知日期单独展示。
String mediaDateHeading(String? value, {DateTime? now}) {
  final date = DateTime.tryParse(value ?? '');
  if (date == null) return '日期待确认';
  final today = now ?? DateTime.now();
  if (date.year == today.year &&
      date.month == today.month &&
      date.day == today.day) {
    return '今天';
  }
  return '${date.year}年${date.month}月${date.day}日';
}
