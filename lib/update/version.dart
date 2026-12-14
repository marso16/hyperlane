/// A semantic version such as `0.2.0` or `1.0.0-beta.2`.
///
/// Accepts an optional leading `v` (git tags) and ignores `+build` metadata
/// (Flutter reports `0.2.0+17`).
class Version implements Comparable<Version> {
  const Version(this.major, this.minor, this.patch, [this.pre = const []]);

  final int major;
  final int minor;
  final int patch;

  /// Pre-release identifiers: `beta.2` becomes `['beta', '2']`. Empty for a
  /// normal release.
  final List<String> pre;

  static final _pattern = RegExp(
    r'^v?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
  );

  static Version? tryParse(String text) {
    final m = _pattern.firstMatch(text.trim());
    if (m == null) return null;
    return Version(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3] ?? '0'),
      m[4]?.split('.') ?? const [],
    );
  }

  bool get isPreRelease => pre.isNotEmpty;

  @override
  int compareTo(Version o) {
    for (final (a, b) in [(major, o.major), (minor, o.minor), (patch, o.patch)]) {
      if (a != b) return a.compareTo(b);
    }
    // A normal release ranks above its own pre-releases.
    if (pre.isEmpty || o.pre.isEmpty) {
      return pre.isEmpty == o.pre.isEmpty ? 0 : (pre.isEmpty ? 1 : -1);
    }
    for (var i = 0; i < pre.length && i < o.pre.length; i++) {
      final x = int.tryParse(pre[i]);
      final y = int.tryParse(o.pre[i]);
      final c = (x != null && y != null)
          ? x.compareTo(y)
          : (x != null)
              ? -1
              : (y != null)
                  ? 1
                  : pre[i].compareTo(o.pre[i]);
      if (c != 0) return c;
    }
    return pre.length.compareTo(o.pre.length);
  }

  bool operator >(Version o) => compareTo(o) > 0;
  bool operator <(Version o) => compareTo(o) < 0;

  @override
  bool operator ==(Object other) => other is Version && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, pre.join('.'));

  @override
  String toString() => '$major.$minor.$patch${pre.isEmpty ? '' : '-${pre.join('.')}'}';
}
