// AR/MR 짝 연결: 한 곡의 두 버전(원곡 AR · 반주 MR)을 `song.json`의 `"pair"` id로 묶는다.
//
// 같은 폴더에 `song.json`이 `{"kind":"mr","pair":"pair-…"}`처럼 저장되고, 같은 id를 가진
// 다른 곡 폴더가 짝이다. 짝이 없는 곡(song.json 없음 · pair 없음 · 상대가 지워짐)은
// 예전과 똑같이 단일 곡으로 동작한다. `kind`는 그대로 두고 키만 더한다.
//
// 짝을 맺으면 섹션 마커(sections.json) · 가사(lyrics.json · lyrics.lrc)를 두 폴더가
// 함께 쓴다: 연결할 때 한쪽에만 있으면 다른 쪽에 복사하고, 저장할 때마다 미러링한다.
import 'dart:convert';
import 'dart:io';

class SongPairStore {
  SongPairStore._();

  static const songFile = 'song.json';
  static const pairKey = 'pair';

  /// 짝을 맺은 두 곡이 함께 쓰는 파일들.
  static const sharedFiles = ['sections.json', 'lyrics.json', 'lyrics.lrc'];

  static int _seq = 0;

  static String _norm(String path) =>
      Directory(path).absolute.path.replaceAll(RegExp(r'/+$'), '');

  static Map<String, dynamic> _read(String dir) {
    try {
      final j = jsonDecode(File('$dir/$songFile').readAsStringSync());
      if (j is Map<String, dynamic>) return j;
      if (j is Map) return j.cast<String, dynamic>();
    } on Object {
      // sin archivo o dañado: se empieza de cero
    }
    return <String, dynamic>{};
  }

  static bool _write(String dir, Map<String, dynamic> map) {
    if (!Directory(dir).existsSync()) return false;
    try {
      final f = File('$dir/$songFile');
      final tmp = File(
        '${f.path}.${DateTime.now().microsecondsSinceEpoch}-${_seq++}.tmp',
      );
      tmp.writeAsStringSync(jsonEncode(map), flush: true);
      tmp.renameSync(f.path);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// 이 곡의 짝 id (없으면 null).
  static String? pairIdOf(String dir) {
    final v = _read(dir)[pairKey];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  /// [stemsRoot] 안에서 같은 pair id를 가진 다른 곡 폴더 (없으면 null).
  static String? partnerOf(String stemsRoot, String dir) {
    final id = pairIdOf(dir);
    if (id == null) return null;
    final root = Directory(stemsRoot);
    if (!root.existsSync()) return null;
    final me = _norm(dir);
    try {
      for (final e in root.listSync()) {
        if (e is! Directory) continue;
        if (_norm(e.path) == me) continue;
        if (pairIdOf(e.path) == id) return e.path;
      }
    } on FileSystemException {
      return null;
    }
    return null;
  }

  /// [dirA]와 [dirB]를 짝으로 묶는다. 두 폴더의 `song.json`에 같은 pair id를 쓰고
  /// (`kind` 등 다른 값은 그대로), 한쪽에만 있는 공유 메타(섹션·가사)를 다른 쪽에 복사한다.
  static bool link(String dirA, String dirB, {String? pairId}) {
    final a = _norm(dirA), b = _norm(dirB);
    if (a == b) return false;
    if (!Directory(a).existsSync() || !Directory(b).existsSync()) return false;
    final id = pairId?.trim().isNotEmpty == true
        ? pairId!.trim()
        : 'pair-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_seq++}';
    final beforeA = _read(a);
    final beforeB = _read(b);
    final okA = _write(a, {...beforeA, pairKey: id});
    if (!okA) return false;
    final okB = _write(b, {...beforeB, pairKey: id});
    if (!okB) {
      _write(a, beforeA); // el primero tampoco queda con un id huérfano
      return false;
    }
    _shareMeta(a, b);
    return true;
  }

  /// 짝 id를 지운다. [stemsRoot]를 주면 같은 id를 가진 다른 곡 폴더에서도 지운다.
  static bool unlink(String dir, {String? stemsRoot}) {
    final id = pairIdOf(dir);
    if (id == null) return false;
    bool clear(String d) {
      final m = _read(d);
      if (m.remove(pairKey) == null) return false;
      return _write(d, m);
    }

    var ok = clear(dir);
    if (stemsRoot != null) {
      final root = Directory(stemsRoot);
      final me = _norm(dir);
      if (root.existsSync()) {
        try {
          for (final e in root.listSync()) {
            if (e is! Directory || _norm(e.path) == me) continue;
            if (pairIdOf(e.path) == id) {
              ok = clear(e.path) || ok;
            }
          }
        } on FileSystemException {
          // lo que quede se trata como suelto al no encontrar pareja
        }
      }
    }
    return ok;
  }

  static void _shareMeta(String a, String b) {
    for (final f in sharedFiles) {
      final fa = File('$a/$f'), fb = File('$b/$f');
      try {
        if (fa.existsSync() && !fb.existsSync()) {
          fa.copySync(fb.path);
        } else if (fb.existsSync() && !fa.existsSync()) {
          fb.copySync(fa.path);
        }
      } on FileSystemException {
        // si no se puede copiar, cada uno conserva lo suyo
      }
    }
  }

  /// [fromDir]에 있는 공유 메타를 [toDir]로 복사한다([overwrite]면 덮어쓴다).
  static void copySharedMeta(
    String fromDir,
    String toDir, {
    bool overwrite = false,
  }) {
    for (final f in sharedFiles) {
      final src = File('$fromDir/$f'), dst = File('$toDir/$f');
      try {
        if (!src.existsSync()) continue;
        if (overwrite || !dst.existsSync()) src.copySync(dst.path);
      } on FileSystemException {
        // sin copia, se sigue
      }
    }
  }

  /// 저절로 바뀐 공유 파일 하나를 짝 폴더에도 그대로 반영한다.
  /// 원본이 없어졌으면(예: 마커 0개 · 싱크 없는 가사) 짝 쪽의 낡은 파일도 지운다.
  static bool mirrorSharedFile(
    String dir,
    String? partnerDir,
    String fileName,
  ) {
    if (partnerDir == null) return false;
    final src = File('$dir/$fileName');
    final dst = File('$partnerDir/$fileName');
    try {
      if (src.existsSync()) {
        final tmp = File(
          '${dst.path}.${DateTime.now().microsecondsSinceEpoch}-${_seq++}.tmp',
        );
        src.copySync(tmp.path);
        tmp.renameSync(dst.path);
        return true;
      }
      if (dst.existsSync()) {
        dst.deleteSync();
        return true;
      }
    } on FileSystemException {
      return false;
    }
    return false;
  }
}
