import 'package:material_ui/material_ui.dart';

import '../../core/discovery.dart';

/// The id a device row registers under: its address, since a device typed
/// in by hand may not have announced an id yet.
String dropIdOf(DiscoveredDevice d) => '${d.address.address}:${d.port}';

/// Routes files dragged over the window to the device row under the pointer.
///
/// The window has one drop target (in the home shell). Device rows register
/// themselves here with a key; while files are dragged, the shell reports the
/// pointer position and the row under it lights up. On drop the shell asks
/// which device, if any, the files landed on.
class DropRouter extends ChangeNotifier {
  DropRouter._();

  static final instance = DropRouter._();

  final _rows = <String, GlobalKey>{};

  bool _dragging = false;
  String? _hover;

  /// Files are being dragged over the window.
  bool get dragging => _dragging;

  /// The device id whose row is under the pointer.
  String? get hover => _hover;

  void register(String deviceId, GlobalKey key) => _rows[deviceId] = key;

  void unregister(String deviceId, GlobalKey key) {
    if (_rows[deviceId] == key) _rows.remove(deviceId);
  }

  /// The device id whose row contains [global], if any.
  String? deviceAt(Offset global) {
    for (final e in _rows.entries) {
      final box = e.value.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final local = box.globalToLocal(global);
      if ((Offset.zero & box.size).contains(local)) return e.key;
    }
    return null;
  }

  void move(Offset global) {
    final id = deviceAt(global);
    if (_dragging && id == _hover) return;
    _dragging = true;
    _hover = id;
    notifyListeners();
  }

  void end() {
    if (!_dragging && _hover == null) return;
    _dragging = false;
    _hover = null;
    notifyListeners();
  }
}

/// Registers its child with [DropRouter] under [id] and rebuilds it with
/// `hot` true while dragged files hover over it.
class DropZone extends StatefulWidget {
  const DropZone({super.key, required this.id, required this.builder});

  final String id;
  final Widget Function(BuildContext context, bool hot) builder;

  @override
  State<DropZone> createState() => _DropZoneState();
}

class _DropZoneState extends State<DropZone> {
  final _key = GlobalKey();
  final _router = DropRouter.instance;

  @override
  void initState() {
    super.initState();
    _router.register(widget.id, _key);
  }

  @override
  void didUpdateWidget(DropZone old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      _router.unregister(old.id, _key);
      _router.register(widget.id, _key);
    }
  }

  @override
  void dispose() {
    _router.unregister(widget.id, _key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _router,
      builder: (context, _) => KeyedSubtree(
        key: _key,
        child: widget.builder(context, _router.hover == widget.id),
      ),
    );
  }
}
