import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'version.dart';

/// Where releases are published.
const releaseRepo = 'marso16/hyperlane';

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.url,
    required this.size,
    required this.sha256,
  });

  final String name;
  final Uri url;
  final int size;

  /// Lowercase hex digest published by GitHub, or null for very old releases.
  final String? sha256;
}

class AvailableUpdate {
  const AvailableUpdate({
    required this.version,
    required this.tag,
    required this.notes,
    required this.preRelease,
    required this.asset,
    required this.page,
  });

  final Version version;
  final String tag;
  final String notes;
  final bool preRelease;
  final ReleaseAsset asset;
  final Uri page;
}

/// Finds and downloads new versions from GitHub Releases.
///
/// Uses the public releases list rather than `/releases/latest`, because the
/// latter skips pre-releases and every 0.x version is published as one.
class UpdateChecker {
  UpdateChecker({this.repo = releaseRepo, HttpClient? client})
      : _client = client ?? HttpClient()
          ..connectionTimeout = const Duration(seconds: 10)
          ..userAgent = 'Hyperlane-Updater';

  final String repo;
  final HttpClient _client;

  /// Returns the newest release above [current] that has an asset called
  /// [assetName], or null when up to date.
  Future<AvailableUpdate?> check({
    required Version current,
    required String assetName,
    bool includePreReleases = true,
  }) async {
    final uri = Uri.https('api.github.com', '/repos/$repo/releases', {'per_page': '30'});
    final Object? body;
    try {
      final req = await _client.getUrl(uri);
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set('X-GitHub-Api-Version', '2022-11-28');
      final res = await req.close().timeout(const Duration(seconds: 20));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode == 403 || res.statusCode == 429) {
        throw const UpdateException('GitHub is rate-limiting update checks. Try again in an hour.');
      }
      if (res.statusCode != 200) {
        throw UpdateException('GitHub answered ${res.statusCode}.');
      }
      body = jsonDecode(text);
    } on UpdateException {
      rethrow;
    } on SocketException {
      throw const UpdateException('No internet connection.');
    } on TimeoutException {
      throw const UpdateException('GitHub did not respond.');
    } on FormatException {
      throw const UpdateException('Unexpected answer from GitHub.');
    } on HttpException catch (e) {
      throw UpdateException('Network error: ${e.message}');
    }
    return pickUpdate(
      body,
      current: current,
      assetName: assetName,
      includePreReleases: includePreReleases,
    );
  }

  /// Downloads [update]'s asset into [dir], checking size and SHA-256.
  ///
  /// When [requireDigest] is set, a release without a published digest is
  /// refused (Windows has no other integrity check; Android at least verifies
  /// the APK signature itself).
  Future<File> download(
    AvailableUpdate update,
    Directory dir, {
    bool requireDigest = true,
    void Function(int received, int total)? onProgress,
  }) async {
    final asset = update.asset;
    if (requireDigest && asset.sha256 == null) {
      throw const UpdateException('This release has no checksum, so it cannot be verified.');
    }
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, asset.name));
    final part = File('${file.path}.download');
    try {
      final req = await _client.getUrl(asset.url);
      final res = await req.close();
      if (res.statusCode != 200) {
        throw UpdateException('Download failed (${res.statusCode}).');
      }
      final digestSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(digestSink);
      final out = part.openWrite();
      var received = 0;
      await for (final chunk in res) {
        out.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        if (received > asset.size) throw const UpdateException('Download is larger than expected.');
        onProgress?.call(received, asset.size);
      }
      await out.close();
      hasher.close();

      if (received != asset.size) throw const UpdateException('Download was cut short.');
      final got = digestSink.value.toString();
      if (asset.sha256 != null && got != asset.sha256) {
        throw const UpdateException('Checksum mismatch: the download is corrupted or was tampered with.');
      }
      if (await file.exists()) await file.delete();
      return await part.rename(file.path);
    } on SocketException {
      throw const UpdateException('Connection lost while downloading.');
    } on HttpException catch (e) {
      throw UpdateException('Network error: ${e.message}');
    } finally {
      if (await part.exists()) await part.delete();
    }
  }

  void close() => _client.close(force: true);
}

/// Pure selection logic, separated for tests.
AvailableUpdate? pickUpdate(
  Object? releases, {
  required Version current,
  required String assetName,
  bool includePreReleases = true,
}) {
  if (releases is! List) return null;
  AvailableUpdate? best;
  for (final r in releases) {
    if (r is! Map || r['draft'] == true) continue;
    final pre = r['prerelease'] == true;
    if (pre && !includePreReleases) continue;
    final tag = r['tag_name'];
    final v = tag is String ? Version.tryParse(tag) : null;
    if (v == null || !(v > current)) continue;
    if (best != null && !(v > best.version)) continue;

    final assets = r['assets'];
    if (assets is! List) continue;
    for (final a in assets) {
      if (a is! Map || a['name'] != assetName) continue;
      final url = Uri.tryParse('${a['browser_download_url']}');
      final size = a['size'];
      if (url == null || url.scheme != 'https' || size is! int) continue;
      final digest = a['digest'];
      best = AvailableUpdate(
        version: v,
        tag: tag as String,
        notes: '${r['body'] ?? ''}',
        preRelease: pre,
        page: Uri.tryParse('${r['html_url']}') ?? Uri.https('github.com', '/$releaseRepo/releases'),
        asset: ReleaseAsset(
          name: assetName,
          url: url,
          size: size,
          sha256: digest is String && digest.startsWith('sha256:')
              ? digest.substring(7).toLowerCase()
              : null,
        ),
      );
    }
  }
  return best;
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
