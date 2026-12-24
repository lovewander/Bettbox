import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/utils/platform_check.dart';

class ExternalControl {
  static ServerSocket? _server;
  static TransportType? _transportType;
  static String? _authToken;
  static const int _maxLineBytes = 256;

  static String _generateToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static Future<void> start() async {
    if (!system.isDesktop || _server != null || appPath.isPortable) return;

    _authToken = _generateToken();
    final tokenFilePath = await appPath.controlTokenFilePath;
    try {
      await File(tokenFilePath).writeAsString(_authToken!, flush: true);
    } catch (_) {}

    _transportType = await PlatformChecker.getRecommendedTransport();

    if (_transportType == TransportType.unixSocket) {
      try {
        await _startUnixSocket();
        return;
      } catch (e) {
        commonPrint.warn('External control socket bind failed, using TCP: $e');
      }
    }
    await _startTcpSocket();
  }

  static Future<void> _startUnixSocket() async {
    final socketPath = await appPath.controlSocketPath;
    final type = FileSystemEntity.typeSync(socketPath);
    if (type != FileSystemEntityType.notFound) {
      try {
        await File(socketPath).delete();
      } catch (_) {}
    }
    final address = InternetAddress(socketPath, type: InternetAddressType.unix);
    _server = await ServerSocket.bind(address, 0);
    _listen();
  }

  static Future<void> _startTcpSocket() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final portFilePath = await appPath.controlPortFilePath;
    try {
      await File(portFilePath).writeAsString('${_server!.port}');
    } catch (_) {}
    _listen();
  }

  static void _listen() {
    _server!.listen(
      _handleClient,
      onError: (e) => commonPrint.warn('External control server error: $e'),
    );
  }

  static void _handleClient(Socket socket) {
    final buffer = <int>[];
    var handled = false;

    void closeSocket() {
      socket.close().catchError((_) {});
    }

    socket.listen(
      (chunk) {
        if (handled) return;
        for (final byte in chunk) {
          if (byte == 10 || byte == 13) {
            handled = true;
            final line = utf8.decode(buffer, allowMalformed: true);
            _handleAuthorizedLine(line);
            closeSocket();
            return;
          }
          buffer.add(byte);
          if (buffer.length > _maxLineBytes) {
            handled = true;
            commonPrint.warn('External control line exceeded $_maxLineBytes bytes');
            closeSocket();
            return;
          }
        }
      },
      onDone: () {
        if (!handled && buffer.isNotEmpty) {
          final line = utf8.decode(buffer, allowMalformed: true);
          _handleAuthorizedLine(line);
        }
        closeSocket();
      },
      onError: (_) => closeSocket(),
      cancelOnError: true,
    );
  }

  static void _handleAuthorizedLine(String rawLine) {
    final expectedToken = _authToken;
    if (expectedToken == null || expectedToken.isEmpty) return;
    final trimmed = rawLine.trim();
    final sep = trimmed.indexOf(' ');
    if (sep <= 0) {
      commonPrint.warn('External control rejected unauthorized command');
      return;
    }
    final token = trimmed.substring(0, sep);
    final command = trimmed.substring(sep + 1).trim();
    if (!_constantTimeEquals(token, expectedToken)) {
      commonPrint.warn('External control rejected invalid token');
      return;
    }
    _handleCommand(command);
  }

  static Future<void> stop() async {
    await _server?.close();
    _server = null;
    _transportType = null;
    _authToken = null;

    final tokenFilePath = await appPath.controlTokenFilePath;
    if (await File(tokenFilePath).exists()) {
      try {
        await File(tokenFilePath).delete();
      } catch (_) {}
    }

    final socketPath = await appPath.controlSocketPath;
    final type = FileSystemEntity.typeSync(socketPath);
    if (type != FileSystemEntityType.notFound) {
      try {
        await File(socketPath).delete();
      } catch (_) {}
    }

    final portFilePath = await appPath.controlPortFilePath;
    if (await File(portFilePath).exists()) {
      try {
        await File(portFilePath).delete();
      } catch (_) {}
    }
  }

  static Future<void> sendCommand(String command) async {
    if (!system.isDesktop) return;

    final tokenFilePath = await appPath.controlTokenFilePath;
    if (!await File(tokenFilePath).exists()) {
      throw StateError('Bettbox is not running');
    }
    final token = (await File(tokenFilePath).readAsString()).trim();
    if (token.isEmpty) {
      throw StateError('Bettbox control token is missing');
    }
    final payload = '$token $command';

    // Prefer Unix Domain Socket when the socket file exists.
    final socketPath = await appPath.controlSocketPath;
    final socketType = FileSystemEntity.typeSync(socketPath);
    if (socketType != FileSystemEntityType.notFound) {
      try {
        await _sendUnixCommand(socketPath, payload);
        return;
      } catch (_) {}
    }

    // Fall back to TCP loopback port file.
    final portFilePath = await appPath.controlPortFilePath;
    if (await File(portFilePath).exists()) {
      final content = await File(portFilePath).readAsString();
      final port = int.tryParse(content.trim());
      if (port != null) {
        try {
          await _sendTcpCommand(port, payload);
          return;
        } catch (_) {}
      }
    }

    throw StateError('Bettbox is not running');
  }

  static Future<void> _sendUnixCommand(
    String socketPath,
    String command,
  ) async {
    final address = InternetAddress(socketPath, type: InternetAddressType.unix);
    final socket = await Socket.connect(
      address,
      0,
    ).timeout(const Duration(seconds: 1));
    try {
      socket.write('$command\n');
      await socket.flush();
    } on SocketException catch (e) {
      if (!_isConnectionReset(e)) rethrow;
    } finally {
      try {
        await socket.close();
      } catch (_) {}
    }
  }

  static Future<void> _sendTcpCommand(int port, String command) async {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
    ).timeout(const Duration(seconds: 1));
    try {
      socket.write('$command\n');
      await socket.flush();
    } on SocketException catch (e) {
      if (!_isConnectionReset(e)) rethrow;
    } finally {
      try {
        await socket.close();
      } catch (_) {}
    }
  }

  static bool _isConnectionReset(SocketException e) {
    final osError = e.osError;
    if (osError == null) return false;
    const resetMessages = [
      'Connection reset by peer',
      'Connection refused',
      '远程主机强迫关闭了一个现有的连接',
      'An existing connection was forcibly closed',
    ];
    return osError.errorCode == 10054 ||
        resetMessages.any((m) => osError.message.contains(m));
  }

  static void _handleCommand(String command) {
    switch (command.trim()) {
      case 'exit':
        globalState.appController.handleExit();
      case 'restart':
        system.restartApp();
      case 'show':
        window?.show();
      default:
        commonPrint.warn('External control unknown command $command');
    }
  }
}
