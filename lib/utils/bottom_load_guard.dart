import 'package:flutter/widgets.dart';

/// 滑到底只排程一次載入。
///
/// 載入會改變清單高度，ScrollController 會再送出通知。若當下還停在底部，
/// 就會立刻再載入，setState 和捲動互相追趕，整個畫面一直閃。
class BottomLoadGuard {
  bool _latched = false;
  bool _scheduled = false;
  int _ticket = 0;

  void reset() {
    _latched = false;
    _scheduled = false;
    _ticket++;
  }

  void onScroll(
    ScrollPosition position,
    VoidCallback loadMore, {
    double trigger = 200,
    double rearm = 640,
  }) {
    if (!position.hasPixels || !position.hasContentDimensions) return;
    final after = position.extentAfter;
    if (after >= rearm) {
      _latched = false;
      return;
    }
    if (_latched || _scheduled || after > trigger) return;
    _latched = true;
    _scheduled = true;
    final ticket = _ticket;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ticket != _ticket) return;
      _scheduled = false;
      loadMore();
    });
  }
}
