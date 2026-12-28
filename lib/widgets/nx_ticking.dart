import 'dart:async';

import 'package:flutter/widgets.dart';

/// Rebuilds only [builder] every [every] — for a clock on a busy page (recorder, meeting
/// room), so the rest of the page isn't rebuilt each second with it.
class NxTicking extends StatefulWidget {
  const NxTicking({super.key, this.every = const Duration(seconds: 1), required this.builder});

  final Duration every;
  final WidgetBuilder builder;

  @override
  State<NxTicking> createState() => _NxTickingState();
}

class _NxTickingState extends State<NxTicking> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() => _timer = Timer.periodic(widget.every, (_) {
        if (mounted) setState(() {});
      });

  @override
  void didUpdateWidget(NxTicking old) {
    super.didUpdateWidget(old);
    if (old.every == widget.every) return;
    _timer?.cancel();
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
