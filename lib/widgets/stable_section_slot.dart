import 'package:flutter/material.dart';

/// 資料還沒到時先佔住區塊高度。
/// 首頁若在滑動中把區塊高度收到 0，捲動位置會超出內容，畫面就只剩白底。
class StableSectionSlot extends StatefulWidget {
  const StableSectionSlot({
    super.key,
    required this.loading,
    required this.hasItems,
    required this.placeholder,
    required this.child,
  });

  final bool loading;
  final bool hasItems;
  final Widget placeholder;
  final Widget child;

  @override
  State<StableSectionSlot> createState() => _StableSectionSlotState();
}

class _StableSectionSlotState extends State<StableSectionSlot> {
  bool _hold = true;
  ScrollPosition? _position;

  @override
  void initState() {
    super.initState();
    if (!widget.loading && !widget.hasItems) {
      _hold = false;
    }
  }

  @override
  void didUpdateWidget(StableSectionSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hasItems) {
      _detach();
      return;
    }
    if (widget.loading) {
      _detach();
      _hold = true;
      return;
    }
    if (_hold) {
      _releaseWhenIdle();
    }
  }

  void _releaseWhenIdle() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.hasItems || widget.loading || !_hold) return;
      final position = Scrollable.maybeOf(context)?.position;
      if (position == null || !position.isScrollingNotifier.value) {
        setState(() => _hold = false);
        return;
      }
      _detach();
      _position = position;
      position.isScrollingNotifier.addListener(_onIdle);
    });
  }

  void _onIdle() {
    final position = _position;
    if (position == null || position.isScrollingNotifier.value) return;
    _detach();
    if (mounted && !widget.hasItems && !widget.loading && _hold) {
      setState(() => _hold = false);
    }
  }

  void _detach() {
    _position?.isScrollingNotifier.removeListener(_onIdle);
    _position = null;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hasItems) return widget.child;
    if (widget.loading || _hold) return widget.placeholder;
    return const SizedBox.shrink();
  }
}
