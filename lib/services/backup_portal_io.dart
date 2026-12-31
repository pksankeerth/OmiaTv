import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'lan_bubble_sync_io.dart';

typedef PortalRestoreHandler = void Function(String rawJson);

class BackupPortalServer {
  HttpServer? _server;
  String _url = '';
  String _token = '';

  bool get isSupported => true;
  bool get isRunning => _server != null;
  String get url => _url;
  String get token => _token;

  String _generateToken() {
    final rng = Random.secure();
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return List.generate(12, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  Future<bool> start({
    required Future<String> Function() onDownloadJson,
    required PortalRestoreHandler onUploadJson,
  }) async {
    await stop();
    final ip = await getLocalLanIp();
    _token = _generateToken();
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0, shared: true);
      final port = _server!.port;
      _url = 'http://$ip:$port/?token=$_token';
      unawaited(
        _server!.forEach((HttpRequest request) async {
          try {
            await _handleRequest(
              request,
              onDownloadJson: onDownloadJson,
              onUploadJson: onUploadJson,
            );
          } catch (_) {
            try {
              request.response.statusCode = HttpStatus.internalServerError;
              await request.response.close();
            } catch (_) {}
          }
        }),
      );
      return true;
    } catch (_) {
      await stop();
      return false;
    }
  }

  Future<void> _handleRequest(
    HttpRequest request, {
    required Future<String> Function() onDownloadJson,
    required PortalRestoreHandler onUploadJson,
  }) async {
    final reqToken = request.uri.queryParameters['token'] ?? '';
    if (reqToken != _token) {
      request.response.statusCode = HttpStatus.forbidden;
      request.response.headers.contentType = ContentType.text;
      request.response.write('Invalid or expired one-time token.');
      await request.response.close();
      return;
    }

    if (request.method == 'GET' && request.uri.path == '/') {
      request.response.headers.contentType = ContentType.html;
      request.response.write(_buildPortalHtml(_token));
      await request.response.close();
      return;
    }

    if (request.method == 'GET' && request.uri.path == '/download') {
      final jsonStr = await onDownloadJson();
      request.response.headers.contentType = ContentType.json;
      request.response.headers.set(
        'Content-Disposition',
        'attachment; filename="omiatv-backup.json"',
      );
      request.response.write(jsonStr);
      await request.response.close();
      return;
    }

    if (request.method == 'POST' && request.uri.path == '/upload') {
      final body = await utf8.decoder.bind(request).join();
      if (body.trim().isEmpty) {
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write('Empty backup payload');
        await request.response.close();
        return;
      }
      onUploadJson(body);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'ok': true}));
      await request.response.close();
      return;
    }

    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }

  String _buildPortalHtml(String token) => '''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>OmiaTV Backup Portal</title>
<style>
  body { margin:0; padding:24px; background:#070B14; color:#F2F6FC; font-family:system-ui,sans-serif; }
  .card { max-width:460px; margin:0 auto; background:#0E1628; border:1px solid #00D4FF55; border-radius:16px; padding:22px; }
  h1 { margin:0 0 6px; font-size:20px; color:#00D4FF; }
  p { font-size:13px; color:#AAB8CE; line-height:1.45; }
  .btn { display:block; width:100%; box-sizing:border-box; margin-top:14px; padding:12px 16px; border:none; border-radius:10px; font-weight:800; font-size:14px; text-align:center; text-decoration:none; background:#00D4FF; color:#06121E; cursor:pointer; }
  input[type=file] { margin-top:14px; width:100%; color:#DCE8F9; }
  #msg { margin-top:12px; font-size:13px; color:#7CEBFF; }
</style>
</head>
<body>
  <div class="card">
    <h1>OmiaTV Backup Portal</h1>
    <p>Temporary Wi-Fi portal secured with a one-time token. Download a JSON backup or upload one to preview and safely restore on your TV.</p>
    <a class="btn" href="/download?token=$token">Download Backup (.json)</a>
    <hr style="border-color:#FFFFFF18;margin:20px 0;" />
    <p><strong>Upload Backup to TV</strong></p>
    <input id="file" type="file" accept=".json,application/json" />
    <button class="btn" id="uploadBtn" type="button">Send to TV for Preview</button>
    <div id="msg"></div>
  </div>
<script>
  document.getElementById('uploadBtn').addEventListener('click', async () => {
    const f = document.getElementById('file').files[0];
    const msg = document.getElementById('msg');
    if (!f) { msg.textContent = 'Select a .json backup file first.'; return; }
    const text = await f.text();
    const res = await fetch('/upload?token=$token', { method: 'POST', headers: {'Content-Type':'application/json'}, body: text });
    msg.textContent = res.ok ? 'Uploaded! Check your TV to preview and confirm restore.' : 'Upload failed (' + res.status + ').';
  });
</script>
</body>
</html>
''';

  Future<void> stop() async {
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
    _url = '';
    _token = '';
  }
}

Future<String> writeBackupToAppStorage(String fileName, String json) async {
  final sep = Platform.pathSeparator;
  final dir = Directory('${Directory.systemTemp.path}${sep}omiatv_backups');
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  final file = File('${dir.path}$sep$fileName');
  await file.writeAsString(json);
  return file.path;
}
