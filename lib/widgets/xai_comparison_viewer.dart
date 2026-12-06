import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../core/constants/app_constants.dart';
import '../core/theme/app_theme.dart';

enum XaiMode { gradCam, lime }

class XaiComparisonViewer extends StatefulWidget {
  final String imagePath;
  final Uint8List? gradCamBytes;
  final Uint8List? limeBytes;
  final bool isComputingLime;
  final int inferenceTimeMs;
  final VoidCallback onRequestLime;
  final VoidCallback onClear;

  const XaiComparisonViewer({
    super.key,
    required this.imagePath,
    required this.gradCamBytes,
    required this.limeBytes,
    required this.isComputingLime,
    required this.inferenceTimeMs,
    required this.onRequestLime,
    required this.onClear,
  });

  @override
  State<XaiComparisonViewer> createState() => _XaiComparisonViewerState();
}

class _XaiComparisonViewerState extends State<XaiComparisonViewer> {
  XaiMode _mode = XaiMode.gradCam;
  double _splitFraction = 0.50;
  double _overlayOpacity = 0.78;

  void _selectMode(XaiMode mode) {
    setState(() => _mode = mode);
    if (mode == XaiMode.lime && widget.limeBytes == null && !widget.isComputingLime) {
      widget.onRequestLime();
    }
  }

  void _updateSplit(double localDx, double maxWidth) {
    if (maxWidth <= 0) return;
    setState(() {
      _splitFraction = (localDx / maxWidth).clamp(0.02, 0.98);
    });
  }

  @override
  Widget build(BuildContext context) {
    final activeOverlay = _mode == XaiMode.gradCam ? widget.gradCamBytes : widget.limeBytes;
    final activeTag = _mode == XaiMode.gradCam ? 'Grad-CAM' : 'LIME';

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppConstants.radiusLg),
        border: Border.all(color: AppColors.border, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppConstants.radiusLg - 1),
            ),
            child: SizedBox(
              width: double.infinity,
              height: AppConstants.previewHeight,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final dividerX = width * _splitFraction;

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => _updateSplit(d.localPosition.dx, width),
                    onHorizontalDragUpdate: (d) => _updateSplit(d.localPosition.dx, width),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.file(
                          File(widget.imagePath),
                          fit: BoxFit.cover,
                        ),
                        if (activeOverlay != null)
                          ClipRect(
                            clipper: _RightRevealClipper(_splitFraction),
                            child: Opacity(
                              opacity: _overlayOpacity,
                              child: Image.memory(
                                activeOverlay,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                              ),
                            ),
                          ),
                        if (activeOverlay != null)
                          Positioned(
                            left: (dividerX - 1.25).clamp(0.0, width - 2.5),
                            top: 0,
                            bottom: 0,
                            child: Container(
                              width: 2.5,
                              color: Colors.white.withAlpha(235),
                            ),
                          ),
                        if (activeOverlay != null)
                          Positioned(
                            left: (dividerX - 19).clamp(4.0, width - 42.0),
                            top: (AppConstants.previewHeight / 2) - 19,
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withAlpha(65),
                                    blurRadius: 10,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.compare_arrows_rounded,
                                size: 20,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        Positioned(
                          top: 12,
                          left: 12,
                          child: _OverlayPill(
                            text: 'Original',
                            color: Colors.black.withAlpha(160),
                          ),
                        ),
                        Positioned(
                          top: 12,
                          right: 54,
                          child: _OverlayPill(
                            text: activeTag,
                            color: _mode == XaiMode.gradCam
                                ? AppColors.primary.withAlpha(220)
                                : AppColors.accent.withAlpha(225),
                          ),
                        ),
                        Positioned(
                          top: 10,
                          right: 10,
                          child: Material(
                            color: Colors.black.withAlpha(155),
                            shape: const CircleBorder(),
                            child: InkWell(
                              onTap: widget.onClear,
                              customBorder: const CircleBorder(),
                              child: const SizedBox(
                                width: 34,
                                height: 34,
                                child: Icon(
                                  Icons.close_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 10,
                          left: 12,
                          child: _OverlayPill(
                            text: '⚡ ${widget.inferenceTimeMs} ms',
                            color: Colors.black.withAlpha(160),
                          ),
                        ),
                        Positioned(
                          bottom: 10,
                          right: 12,
                          child: _OverlayPill(
                            text: 'ডানে: অরিজিনাল • বামে: $activeTag',
                            color: Colors.black.withAlpha(150),
                          ),
                        ),
                        if (_mode == XaiMode.lime && widget.isComputingLime)
                          Container(
                            color: Colors.black.withAlpha(150),
                            child: const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 30,
                                  height: 30,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.8,
                                    color: Colors.white,
                                  ),
                                ),
                                SizedBox(height: 12),
                                Text(
                                  'LIME সুপারপিক্সেল বিশ্লেষণ চলছে...',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _ModeTabButton(
                        label: 'Grad-CAM (Primary)',
                        icon: Icons.whatshot_rounded,
                        isSelected: _mode == XaiMode.gradCam,
                        onTap: () => _selectMode(XaiMode.gradCam),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ModeTabButton(
                        label: 'LIME Regions',
                        icon: Icons.grid_view_rounded,
                        isSelected: _mode == XaiMode.lime,
                        onTap: () => _selectMode(XaiMode.lime),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Text(
                      'হিটম্যাপ স্বচ্ছতা',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 4,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                        ),
                        child: Slider(
                          value: _overlayOpacity,
                          min: 0.30,
                          max: 0.95,
                          activeColor: AppColors.primary,
                          inactiveColor: AppColors.divider,
                          onChanged: (v) => setState(() => _overlayOpacity = v),
                        ),
                      ),
                    ),
                    Text(
                      '${(_overlayOpacity * 100).round()}%',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _mode == XaiMode.gradCam ? _buildGradCamLegend() : _buildLimeLegend(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGradCamLegend() {
    return Row(
      children: [
        const Text(
          'কম প্রভাব',
          style: TextStyle(fontSize: 11, color: AppColors.textMuted, fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 7,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              gradient: const LinearGradient(
                colors: [
                  Color(0xFF1D4ED8),
                  Color(0xFF06B6D4),
                  Color(0xFF22C55E),
                  Color(0xFFEAB308),
                  Color(0xFFDC2626),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        const Text(
          'বেশি প্রভাব',
          style: TextStyle(fontSize: 11, color: AppColors.textMuted, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  Widget _buildLimeLegend() {
    return const Row(
      children: [
        Icon(Icons.square_rounded, size: 12, color: Color(0xFF10B981)),
        SizedBox(width: 5),
        Expanded(
          child: Text(
            'সবুজ: সিদ্ধান্তে সহায়ক অংশ',
            style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary, fontWeight: FontWeight.w600),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        SizedBox(width: 8),
        Icon(Icons.square_rounded, size: 12, color: Color(0xFFDC2626)),
        SizedBox(width: 5),
        Expanded(
          child: Text(
            'লাল: বিপরীত প্রভাব',
            style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary, fontWeight: FontWeight.w600),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _RightRevealClipper extends CustomClipper<Rect> {
  final double splitFraction;

  _RightRevealClipper(this.splitFraction);

  @override
  Rect getClip(Size size) {
    final left = size.width * splitFraction;
    return Rect.fromLTRB(left, 0, size.width, size.height);
  }

  @override
  bool shouldReclip(covariant _RightRevealClipper oldClipper) {
    return oldClipper.splitFraction != splitFraction;
  }
}

class _OverlayPill extends StatelessWidget {
  final String text;
  final Color color;

  const _OverlayPill({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  const _ModeTabButton({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isSelected ? AppColors.primary : AppColors.background,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? AppColors.primary : AppColors.border,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: isSelected ? Colors.white : AppColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isSelected ? Colors.white : AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
