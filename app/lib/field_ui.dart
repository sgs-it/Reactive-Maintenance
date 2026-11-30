import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

const fieldGreen = Color(0xff126747);
const fieldInk = Color(0xff112c29);
const fieldBorder = Color(0xffdce7e3);

class FieldGreeting extends StatefulWidget {
  const FieldGreeting({super.key, this.now = DateTime.now});
  final DateTime Function() now;
  @override
  State<FieldGreeting> createState() => _FieldGreetingState();
}

class _FieldGreetingState extends State<FieldGreeting>
    with WidgetsBindingObserver {
  Timer? timer;
  late String greeting;
  void sync() {
    timer?.cancel();
    final local = widget.now().toLocal();
    final hour = local.hour;
    greeting = hour < 12
        ? 'Good morning'
        : hour < 18
        ? 'Good afternoon'
        : 'Good evening';
    final next = DateTime(
      local.year,
      local.month,
      local.day,
      hour < 12
          ? 12
          : hour < 18
          ? 18
          : 24,
    );
    timer = Timer(next.difference(local), () {
      if (mounted) setState(sync);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(sync);
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    greeting,
    style: const TextStyle(
      color: Color(0xff455f55),
      fontSize: 14,
      fontWeight: FontWeight.w600,
    ),
  );
}

class GardenStrip extends StatelessWidget {
  const GardenStrip({
    super.key,
    required this.art,
    required this.colors,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final String art;
  final List<Color> colors;
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(17),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: .36,
                heightFactor: 1,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const LinearGradient(
                    colors: [Colors.transparent, Colors.white, Colors.white],
                    stops: [0, .4, 1],
                  ).createShader(r),
                  child: Image.asset(
                    'assets/$art.jpg',
                    fit: BoxFit.cover,
                    alignment: Alignment.centerRight,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    ),
  );
}

class RmcsMark extends StatelessWidget {
  const RmcsMark({super.key, this.size = 32});
  final double size;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * .22),
    child: Image.asset(
      'assets/rmcs-mark.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
    ),
  );
}

class FieldForm extends StatelessWidget {
  const FieldForm({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.header,
    this.busy = false,
    this.scrollable = true,
  });
  final Widget title;
  final Widget content;
  final List<Widget> actions;
  final Widget? header;
  final bool busy;
  final bool scrollable;
  @override
  Widget build(BuildContext context) {
    if (kIsWeb || MediaQuery.sizeOf(context).width >= 600) {
      return AlertDialog(
        scrollable: scrollable,
        title: title,
        content: content,
        actions: actions,
      );
    }
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: title,
          automaticallyImplyLeading: false,
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: busy ? null : () => Navigator.maybePop(context),
          ),
        ),
        body: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
            children: [
              if (header != null) ...[header!, const SizedBox(height: 12)],
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: content,
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: Material(
          color: Colors.white,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 5,
                children: actions,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FieldFact extends StatelessWidget {
  const FieldFact(this.icon, this.label, this.value, {super.key});
  final IconData icon;
  final String label, value;
  @override
  Widget build(BuildContext context) => value.isEmpty
      ? const SizedBox.shrink()
      : Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: fieldBorder)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: fieldGreen, size: 19),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: Text(
                  label,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(flex: 5, child: Text(value)),
            ],
          ),
        );
}

class CaptureBorder extends CustomPainter {
  const CaptureBorder();
  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = const Color(0xff62a96c)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(12),
        ),
      );
    for (final segment in path.computeMetrics()) {
      for (double pos = 0; pos < segment.length; pos += 10) {
        canvas.drawPath(segment.extractPath(pos, pos + 6), line);
      }
    }
  }

  @override
  bool shouldRepaint(CaptureBorder oldDelegate) => false;
}
