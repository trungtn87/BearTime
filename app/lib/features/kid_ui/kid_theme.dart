import 'package:material_ui/material_ui.dart';

/// Bảng màu và kiểu chữ riêng cho các màn hình của bé.
///
/// Ý tưởng chung: mỗi phút dùng máy là mật ong gấu kiếm được. Còn mật thì trời
/// sáng, hết mật thì trời tối và gấu buồn ngủ. Khu vực Phụ huynh không dùng
/// giao diện này.
abstract final class KidColors {
  static const ink = Color(0xFF16324A);
  static const inkSoft = Color(0xFF4A6478);
  static const paper = Color(0xFFE4F5F7);
  static const card = Color(0xFFFFFFFF);
  static const cardEdge = Color(0xFFBFDDE3);

  static const honey = Color(0xFFFFC02E);
  static const honeyDeep = Color(0xFFE09600);
  static const honeyPale = Color(0xFFFFF0C2);
  static const honeyInk = Color(0xFF6B4300);

  static const leaf = Color(0xFF1F9D62);
  static const leafDeep = Color(0xFF14744A);
  static const leafPale = Color(0xFFD3F4E0);

  static const coral = Color(0xFFF0604D);
  static const coralDeep = Color(0xFFB73B2B);
  static const coralPale = Color(0xFFFFE0DA);

  static const dusk = Color(0xFF1E2A5A);
}

abstract final class KidType {
  /// Chữ tròn đậm cho tiêu đề, nút và con số.
  static TextStyle display(
    double size, {
    Color color = KidColors.ink,
    double weight = 700,
    double height = 1.15,
  }) => TextStyle(
    fontFamily: 'Baloo2',
    fontVariations: [FontVariation('wght', weight)],
    fontSize: size,
    height: height,
    color: color,
  );

  /// Chữ thường để đọc nội dung; đủ dấu tiếng Việt.
  static TextStyle body(
    double size, {
    Color color = KidColors.ink,
    FontWeight weight = FontWeight.w400,
  }) => TextStyle(
    fontFamily: 'BeVietnamPro',
    fontSize: size,
    fontWeight: weight,
    height: 1.4,
    color: color,
  );
}

final ThemeData kidThemeData = ThemeData(
  fontFamily: 'BeVietnamPro',
  colorScheme: ColorScheme.fromSeed(
    seedColor: KidColors.leaf,
    primary: KidColors.leafDeep,
    surface: KidColors.card,
    onSurface: KidColors.ink,
  ),
  scaffoldBackgroundColor: KidColors.paper,
  appBarTheme: AppBarTheme(
    backgroundColor: KidColors.paper,
    foregroundColor: KidColors.ink,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    titleTextStyle: KidType.display(21),
  ),
);

enum ChunkyTone { honey, leaf, coral, plain }

/// Nút dày có cạnh dưới, lún xuống khi bấm.
class ChunkyButton extends StatefulWidget {
  const ChunkyButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.tone = ChunkyTone.honey,
    this.face,
    this.edge,
    this.foreground,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    this.minHeight = 56,
    this.minWidth = 0,
    this.radius = 18,
    this.dimWhenDisabled = true,
  });

  ChunkyButton.label({
    Key? key,
    required VoidCallback? onPressed,
    required String label,
    IconData? icon,
    ChunkyTone tone = ChunkyTone.honey,
    double fontSize = 19,
    double minHeight = 56,
  }) : this(
         key: key,
         onPressed: onPressed,
         tone: tone,
         minHeight: minHeight,
         child: Row(
           mainAxisSize: MainAxisSize.min,
           mainAxisAlignment: MainAxisAlignment.center,
           children: [
             if (icon != null) ...[
               Icon(icon, size: fontSize + 6),
               const SizedBox(width: 8),
             ],
             Flexible(
               child: Text(
                 label,
                 textAlign: TextAlign.center,
                 style: TextStyle(fontSize: fontSize),
               ),
             ),
           ],
         ),
       );

  final VoidCallback? onPressed;
  final Widget child;
  final ChunkyTone tone;
  final Color? face;
  final Color? edge;
  final Color? foreground;
  final EdgeInsets padding;
  final double minHeight;
  final double minWidth;
  final double radius;
  final bool dimWhenDisabled;

  @override
  State<ChunkyButton> createState() => _ChunkyButtonState();
}

class _ChunkyButtonState extends State<ChunkyButton> {
  static const _depth = 5.0;
  bool _down = false;

  void _setDown(bool value) {
    if (_down != value) setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final (toneFace, toneEdge, toneInk) = switch (widget.tone) {
      ChunkyTone.honey => (KidColors.honey, KidColors.honeyDeep, KidColors.ink),
      ChunkyTone.leaf => (
        KidColors.leafDeep,
        const Color(0xFF0B5535),
        Colors.white,
      ),
      ChunkyTone.coral => (
        KidColors.coralDeep,
        const Color(0xFF842519),
        Colors.white,
      ),
      ChunkyTone.plain => (KidColors.card, KidColors.cardEdge, KidColors.ink),
    };
    final dim = !enabled && widget.dimWhenDisabled;
    final face = dim ? const Color(0xFFD5E3E7) : widget.face ?? toneFace;
    final edge = dim ? const Color(0xFFBACDD3) : widget.edge ?? toneEdge;
    final ink = dim ? const Color(0xFF5D7482) : widget.foreground ?? toneInk;
    final pressed = _down && enabled;

    return Semantics(
      button: true,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        onTapDown: enabled ? (_) => _setDown(true) : null,
        onTapUp: enabled ? (_) => _setDown(false) : null,
        onTapCancel: enabled ? () => _setDown(false) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 70),
          margin: EdgeInsets.only(top: pressed ? _depth - 1 : 0),
          padding: EdgeInsets.only(bottom: pressed ? 1 : _depth),
          decoration: BoxDecoration(
            color: edge,
            borderRadius: BorderRadius.circular(widget.radius),
          ),
          child: Container(
            constraints: BoxConstraints(
              minHeight: widget.minHeight - _depth,
              minWidth: widget.minWidth,
            ),
            padding: widget.padding,
            decoration: BoxDecoration(
              color: face,
              borderRadius: BorderRadius.circular(widget.radius),
              border: Border.all(color: edge, width: 2),
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: IconTheme.merge(
                data: IconThemeData(color: ink),
                child: DefaultTextStyle.merge(
                  style: KidType.display(19, color: ink),
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Thẻ trắng viền dày dùng chung cho màn hình của bé.
class KidPanel extends StatelessWidget {
  const KidPanel({
    super.key,
    required this.child,
    this.color = KidColors.card,
    this.edge = KidColors.cardEdge,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final Color color;
  final Color edge;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: edge, width: 2),
      ),
      child: child,
    );
  }
}

/// Phóng nhẹ một lần khi xuất hiện; tắt khi máy bật "giảm chuyển động".
class PopIn extends StatelessWidget {
  const PopIn({super.key, required this.child, this.from = 0.7});

  final Widget child;
  final double from;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: from, end: 1),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutBack,
      builder: (_, value, child) => Transform.scale(scale: value, child: child),
      child: child,
    );
  }
}
