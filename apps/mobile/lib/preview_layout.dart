import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'gallery_style.dart';

/// 原文件铺满预览区域，工具浮在画面上，点图可收起与恢复。
class PreviewLayout extends StatefulWidget {
  const PreviewLayout({
    super.key,
    required this.topBar,
    required this.canvas,
    this.bottomBar,
    this.canHideControls = true,
    this.reserveControls = false,
  });

  final PreferredSizeWidget topBar;
  final Widget canvas;
  final Widget? bottomBar;
  final bool canHideControls;
  final bool reserveControls;

  @override
  State<PreviewLayout> createState() => _PreviewLayoutState();
}

class _PreviewLayoutState extends State<PreviewLayout> {
  bool controlsVisible = true;

  @override
  void didUpdateWidget(PreviewLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.canHideControls) controlsVisible = true;
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.dark,
    child: Scaffold(
      backgroundColor: galleryPreview,
      extendBodyBehindAppBar: !widget.reserveControls,
      appBar: controlsVisible ? widget.topBar : null,
      // 选脸时上下工具栏让出画布，保证靠近照片边缘的人脸也能点击。
      bottomNavigationBar: widget.reserveControls && widget.bottomBar != null
          ? SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .46,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(8),
                  child: widget.bottomBar,
                ),
              ),
            )
          : null,
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.canHideControls
                ? () => setState(() => controlsVisible = !controlsVisible)
                : null,
            child: widget.canvas,
          ),
          if (controlsVisible && !widget.reserveControls) ...[
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height:
                  MediaQuery.paddingOf(context).top +
                  widget.topBar.preferredSize.height +
                  16,
              child: const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [galleryPreview, galleryPreviewTransparent],
                    ),
                  ),
                ),
              ),
            ),
            if (widget.bottomBar != null)
              Positioned(
                key: const ValueKey('preview-bottom-overlay'),
                left: 0,
                right: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [galleryPreviewTransparent, galleryPreview],
                      stops: [0, 0.35],
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
                      child: widget.bottomBar!,
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    ),
  );
}
