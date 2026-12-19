import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

// Tilaya's look: calm and light, one deep teal, soft mint cards, large plain text.
const kBg = Color(0xFFF6FAF8); // page
const kInk = Color(0xFF13211D); // text
const kSub = Color(0xFF55665F); // secondary text
const kPrimary = Color(0xFF0B6B5A); // buttons, the one accent
const kMint = Color(0xFFE1F3EC); // cards
const kLine = Color(0xFFCFE0D9); // thin borders
const kPeach = Color(0xFFFCE6DC); // "the other person" in Translate
const kDark = Color(0xFF0E1A17); // the camera screen only
// older names, kept so every screen picks up the new look
const kNavy = kBg;
const kCard = kMint;
const kTeal = kPrimary;
const kBlue = kPrimary;
const kOrange = Color(0xFFC96A3F);
const kPink = kPrimary;

ThemeData tildaTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: kPrimary, brightness: Brightness.light).copyWith(
    primary: kPrimary,
    onPrimary: Colors.white,
    surface: kBg,
    onSurface: kInk,
    surfaceContainerHighest: kMint,
    outline: kLine,
  );
  return ThemeData(
    useMaterial3: true,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: _EaseTransitions(),
      TargetPlatform.windows: _EaseTransitions(),
      TargetPlatform.iOS: _EaseTransitions(),
    }),
    colorScheme: scheme,
    scaffoldBackgroundColor: kBg,
    canvasColor: kBg,
    listTileTheme: const ListTileThemeData(iconColor: kPrimary, textColor: kInk),
    dialogTheme: DialogThemeData(
      backgroundColor: kBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    appBarTheme: const AppBarTheme(
        backgroundColor: kBg, foregroundColor: kInk, elevation: 0, scrolledUnderElevation: 0, centerTitle: false,
        titleTextStyle: TextStyle(color: kInk, fontSize: 22, fontWeight: FontWeight.w700)),
    textTheme: ThemeData.light().textTheme.apply(bodyColor: kInk, displayColor: kInk),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            backgroundColor: kPrimary, foregroundColor: Colors.white, minimumSize: const Size(64, 54),
            shape: const StadiumBorder(), textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            foregroundColor: kPrimary, side: const BorderSide(color: kLine), minimumSize: const Size(64, 50), shape: const StadiumBorder())),
    chipTheme: ChipThemeData(
        backgroundColor: kMint, selectedColor: kPrimary, side: BorderSide.none, shape: const StadiumBorder(),
        labelStyle: WidgetStateTextStyle.resolveWith(
          (states) => TextStyle(
            color: states.contains(WidgetState.selected) ? Colors.white : kInk,
            fontSize: 16,
          ),
        ),
        secondaryLabelStyle: const TextStyle(color: Colors.white),
        checkmarkColor: Colors.white),
    switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : kSub),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kPrimary : kLine)),
    dividerTheme: const DividerThemeData(color: kLine, space: 1),
    inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: kMint, hintStyle: const TextStyle(color: kSub),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none)),
  );
}

// Screens fade in and slide up a few pixels with an ease-out curve (never linear), about 250 ms.
class _EaseTransitions extends PageTransitionsBuilder {
  const _EaseTransitions();
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final a = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return FadeTransition(
      opacity: a,
      child: SlideTransition(position: Tween<Offset>(begin: const Offset(0, 0.04), end: Offset.zero).animate(a), child: child),
    );
  }
}

/// Uses the original launcher artwork as the in-app brand mark.
class TilayaMark extends StatelessWidget {
  const TilayaMark({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
        'native/icons/ic_launcher_xxxhdpi.png',
        width: size,
        height: size,
        excludeFromSemantics: true,
      );
}

class TilayaWidth extends StatelessWidget {
  const TilayaWidth({super.key, required this.child, this.maxWidth = 680});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      );
}

class TilayaBody extends StatelessWidget {
  const TilayaBody({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: TilayaWidth(child: child),
      );
}

class TilayaStatus extends StatelessWidget {
  const TilayaStatus({super.key, required this.text, this.icon = Icons.info_outline});
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: kMint,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: kPrimary, size: 18),
              const SizedBox(width: 8),
              Flexible(child: Text(text, style: const TextStyle(color: kInk, fontWeight: FontWeight.w600))),
            ]),
          ),
        ),
      );
}

/// A soft mint card. Every list row and panel in the app uses this, so the screens feel like one thing.
// Pressed buttons shrink a few pixels and spring back when released.
class TapScale extends StatefulWidget {
  const TapScale({super.key, required this.child});
  final Widget child;

  @override
  State<TapScale> createState() => _TapScaleState();
}

class _TapScaleState extends State<TapScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) {
          HapticFeedback.selectionClick();
          setState(() => _down = true);
        },
        onPointerUp: (_) => setState(() => _down = false),
        onPointerCancel: (_) => setState(() => _down = false),
        child: AnimatedScale(
          scale: _down && !MediaQuery.disableAnimationsOf(context) ? 0.96 : 1.0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: widget.child,
        ),
      );
}

// A settings gear that turns a quarter circle (90°) on each tap, and back on the next.
class SettingsGear extends StatefulWidget {
  const SettingsGear({super.key, required this.onPressed, this.icon = Icons.settings, this.color, this.size, this.tooltip});
  final VoidCallback onPressed;
  final IconData icon;
  final Color? color;
  final double? size;
  final String? tooltip;

  @override
  State<SettingsGear> createState() => _SettingsGearState();
}

class _SettingsGearState extends State<SettingsGear> {
  double _turns = 0;

  @override
  Widget build(BuildContext context) => TapScale(
        child: IconButton(
          tooltip: widget.tooltip,
          onPressed: () {
            setState(() => _turns = _turns == 0 ? 0.25 : 0);
            widget.onPressed();
          },
          icon: AnimatedRotation(
            turns: MediaQuery.disableAnimationsOf(context) ? 0 : _turns,
            duration: const Duration(milliseconds: 250),
            child: Icon(widget.icon, color: widget.color, size: widget.size),
          ),
        ),
      );
}

class TildaCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final Color color;
  final VoidCallback? onTap;
  const TildaCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.color = kMint, this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: color,
        borderRadius: BorderRadius.circular(20),
        child: TapScale(child: InkWell(borderRadius: BorderRadius.circular(20), onTap: onTap, child: Padding(padding: padding, child: child))),
      );
}

/// A captured photo framed like a classic Polaroid: a white border, thicker along the
/// bottom, with a soft shadow. Used wherever Capture shows or saves a photo.
class PolaroidPhoto extends StatelessWidget {
  final ImageProvider image;
  final double height;
  const PolaroidPhoto({super.key, required this.image, this.height = 170});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 26),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(4),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 4))],
        ),
        child: Image(image: image, height: height, width: double.infinity, fit: BoxFit.cover),
      );
}

enum OrbState { idle, listening, reading, thinking, speaking }

String orbLabel(OrbState s) {
  switch (s) {
    case OrbState.listening:
      return 'Listening';
    case OrbState.reading:
      return 'Reading';
    case OrbState.thinking:
      return 'Thinking';
    case OrbState.speaking:
      return 'Speaking';
    case OrbState.idle:
      return 'Tap the mic and talk';
  }
}

/// Tilaya's voice shown as a few teal bars: still and low when idle, moving with your voice while listening,
/// a quick ripple while thinking, a steady pulse while she speaks. (Kept under its old name so every screen uses it.)
class TildaOrb extends StatefulWidget {
  final OrbState state;
  final double level; // 0..1 loudness, drives the bars while listening
  final double size;
  const TildaOrb({super.key, required this.state, this.level = 0, this.size = 190});

  @override
  State<TildaOrb> createState() => _TildaOrbState();
}

class _TildaOrbState extends State<TildaOrb> with SingleTickerProviderStateMixin {
  late final Ticker _tick;
  final _frame = ValueNotifier<int>(0);
  Duration _last = Duration.zero;
  double _phase = 0, _amp = 0.18, _speed = 0.6, _lvl = 0;

  @override
  void initState() {
    super.initState();
    _tick = createTicker((e) {
      final dt = ((e - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
      _last = e;
      final st = widget.state;
      final ampTo = switch (st) { OrbState.idle => 0.16, OrbState.listening => 0.3, OrbState.thinking => 0.38, OrbState.speaking => 0.62, OrbState.reading => 0.34 };
      final spTo = switch (st) { OrbState.idle => 0.5, OrbState.listening => 1.4, OrbState.thinking => 2.6, OrbState.speaking => 1.9, OrbState.reading => 1.2 };
      final k = 1 - math.exp(-dt * 5);
      _amp += (ampTo - _amp) * k;
      _speed += (spTo - _speed) * k;
      _lvl += ((st == OrbState.listening ? (widget.level * 6).clamp(0.0, 1.0) : 0.0) - _lvl) * (1 - math.exp(-dt * 14));
      _phase += dt * _speed * 2 * math.pi;
      _frame.value++;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _tick.stop();
      _phase = 0;
    } else if (!_tick.isActive) {
      _last = Duration.zero;
      _tick.start();
    }
  }

  @override
  void dispose() {
    _tick.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: widget.size,
        height: widget.size * 0.55,
        child: CustomPaint(painter: _BarsPainter(this, _frame)),
      );
}

class _BarsPainter extends CustomPainter {
  final _TildaOrbState o;
  _BarsPainter(this.o, Listenable repaint) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    const n = 11;
    final gap = size.width / n;
    final w = gap * 0.42;
    final active = o.widget.state != OrbState.idle;
    for (var i = 0; i < n; i++) {
      final edge = 1 - ((i - (n - 1) / 2).abs() / ((n - 1) / 2)) * 0.55; // the middle bars are the tallest
      final wave = 0.5 + 0.5 * math.sin(o._phase + i * 0.7);
      final h = size.height * (0.14 + (o._amp + 0.5 * o._lvl) * wave * edge).clamp(0.12, 1.0);
      final x = gap * (i + 0.5);
      final paint = Paint()
        ..color = (active ? kPrimary : kPrimary.withOpacity(0.55))
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x, size.height / 2 - h / 2), Offset(x, size.height / 2 + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => true;
}

/// A glow that breathes along the screen edges. Blue while recording, grey when nothing is heard.
class GlowFrame extends StatefulWidget {
  final bool on;
  final bool quiet;
  final Widget child;
  const GlowFrame({super.key, required this.on, required this.child, this.quiet = false});

  @override
  State<GlowFrame> createState() => _GlowFrameState();
}

class _GlowFrameState extends State<GlowFrame> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        widget.child,
        if (widget.on)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _c,
                builder: (_, __) {
                  final a = widget.quiet
                      ? 0.18
                      : MediaQuery.disableAnimationsOf(context)
                          ? 0.30
                          : 0.30 + 0.30 * _c.value;
                  final c1 = widget.quiet ? Colors.grey : kPrimary;
                  final c2 = widget.quiet ? Colors.blueGrey : const Color(0xFF3FB59D);
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        radius: 1.05,
                        center: Alignment(0.6 * (_c.value - 0.5), 0.0),
                        colors: [Colors.transparent, Colors.transparent, c2.withOpacity(a * 0.6), c1.withOpacity(a)],
                        stops: const [0.0, 0.62, 0.84, 1.0],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ]);
}


enum _BtnState { idle, busy, done, failed }

/// A button that shows what happened: a spinner while it works, a check when it worked,
/// and a short shake when it did not. [onPressed] returns true for success.
class StatusButton extends StatefulWidget {
  const StatusButton({super.key, required this.label, required this.onPressed, this.disabledReason});
  final String label;
  final Future<bool> Function() onPressed;
  final String? disabledReason; // when set, the button is grey and tapping it says why
  @override
  State<StatusButton> createState() => _StatusButtonState();
}

class _StatusButtonState extends State<StatusButton> with SingleTickerProviderStateMixin {
  _BtnState _s = _BtnState.idle;
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  Future<void> _tap() async {
    if (widget.disabledReason != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(widget.disabledReason!)));
      return;
    }
    if (_s == _BtnState.busy) return;
    setState(() => _s = _BtnState.busy);
    var ok = false;
    try {
      ok = await widget.onPressed();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _s = ok ? _BtnState.done : _BtnState.failed);
    if (ok) {
      HapticFeedback.lightImpact();
    } else {
      HapticFeedback.mediumImpact();
      if (!MediaQuery.disableAnimationsOf(context)) _shake.forward(from: 0);
    }
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (mounted) setState(() => _s = _BtnState.idle);
  }

  @override
  Widget build(BuildContext context) {
    final grey = widget.disabledReason != null;
    final child = switch (_s) {
      _BtnState.busy => const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
      _BtnState.done => const Icon(Icons.check, size: 26),
      _BtnState.failed => const Icon(Icons.close, size: 26),
      _BtnState.idle => Text(widget.label),
    };
    return AnimatedBuilder(
      animation: _shake,
      builder: (_, c) => Transform.translate(offset: Offset(math.sin(_shake.value * math.pi * 6) * 8 * (1 - _shake.value), 0), child: c),
      child: TapScale(
        child: FilledButton(
          style: grey ? FilledButton.styleFrom(backgroundColor: kLine, foregroundColor: kSub) : null,
          onPressed: _tap,
          child: AnimatedSwitcher(duration: const Duration(milliseconds: 200), switchInCurve: Curves.easeOutCubic, child: KeyedSubtree(key: ValueKey(_s), child: child)),
        ),
      ),
    );
  }
}

/// A drag-to-pick wheel of numbers (used for age). Snaps, clicks on every number.
class NumberWheel extends StatelessWidget {
  const NumberWheel({super.key, required this.min, required this.max, required this.value, required this.onChanged});
  final int min, max, value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 150,
        child: ListWheelScrollView.useDelegate(
          controller: FixedExtentScrollController(initialItem: (value - min).clamp(0, max - min)),
          itemExtent: 48,
          perspective: 0.004,
          diameterRatio: 1.8,
          physics: const FixedExtentScrollPhysics(),
          onSelectedItemChanged: (i) {
            HapticFeedback.selectionClick();
            onChanged(min + i);
          },
          childDelegate: ListWheelChildBuilderDelegate(
            childCount: max - min + 1,
            builder: (_, i) => Center(
              child: Text('${min + i}', style: TextStyle(fontSize: min + i == value ? 32 : 24, fontWeight: min + i == value ? FontWeight.w800 : FontWeight.w500, color: min + i == value ? kInk : kSub)),
            ),
          ),
        ),
      );
}
