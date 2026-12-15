import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Persistent Phone Folder Storage Service (`ZedAIStock` / `ZedAIStockDev`)
///
/// Automatically creates and maintains structured folders on the user's phone
/// upon installation and startup:
/// - `past/`      : Historical paper trades, alert history, analyzed stock log
/// - `present/`   : Live portfolio, monitored stocks, active signals & alerts
/// - `future/`    : Watchlist, Gemini AI predictions, trading plan settings
/// - `app_files/` : App config, sync logs, unified JSON backup manifest
///
/// Files are stored both in the app's external files directory and mirrored to
/// the phone's user-visible `Documents/<ZedAIStock>/` folder via Android MediaStore.
class AppFolderService {
  static const MethodChannel _channel = MethodChannel('com.personal.aistock/folder_storage');

  static const String folderPast = 'past';
  static const String folderPresent = 'present';
  static const String folderFuture = 'future';
  static const String folderAppFiles = 'app_files';

  static bool _initialized = false;
  static String? rootFolderName;
  static String? appFolderPath;
  static String? publicFolderPath;
  static bool publicFolderAccessible = false;
  static DateTime? lastSyncTime;

  static final Map<String, Timer> _debounceTimers = {};
  static Future<void> _writeQueue = Future.value();

  static bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Ensures all 4 folders (`past`, `present`, `future`, `app_files`) exist on the device.
  static Future<Map<String, dynamic>> ensureInitialized({bool force = false}) async {
    if (_initialized && !force && appFolderPath != null) {
      return {
        'rootFolderName': rootFolderName,
        'appFolderPath': appFolderPath,
        'publicFolderPath': publicFolderPath,
        'publicFolderAccessible': publicFolderAccessible,
      };
    }
    if (!isSupportedPlatform) {
      return {};
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('initFolders');
      if (raw != null) {
        rootFolderName = raw['rootFolderName']?.toString();
        appFolderPath = raw['appFolderPath']?.toString();
        publicFolderPath = raw['publicFolderPath']?.toString();
        publicFolderAccessible = raw['publicFolderAccessible'] == true;
        _initialized = true;
        return raw;
      }
    } on MissingPluginException {
      // Expected in unit/widget test environments without Android host
    } catch (e) {
      debugPrint('AppFolderService init notice: $e');
    }
    return {};
  }

  /// Writes JSON payload to `<subfolder>/<fileName>` (debounced per file key to avoid thrashing).
  static void scheduleSaveJson(
    String subfolder,
    String fileName,
    dynamic payload, {
    Duration delay = const Duration(milliseconds: 450),
  }) {
    if (!isSupportedPlatform) return;
    final key = '$subfolder/$fileName';
    _debounceTimers[key]?.cancel();
    _debounceTimers[key] = Timer(delay, () {
      saveJsonNow(subfolder, fileName, payload);
    });
  }

  /// Writes JSON payload immediately to the phone folder (queued sequentially).
  static Future<bool> saveJsonNow(
    String subfolder,
    String fileName,
    dynamic payload,
  ) async {
    try {
      final encoded = const JsonEncoder.withIndent('  ').convert({
        'updated_at': DateTime.now().toIso8601String(),
        'category': subfolder,
        'data': payload,
      });
      return await saveTextNow(
        subfolder,
        fileName,
        encoded,
        mimeType: 'application/json',
      );
    } catch (e) {
      debugPrint('AppFolderService encode error ($subfolder/$fileName): $e');
      return false;
    }
  }

  /// Writes plain text / log content immediately to `<subfolder>/<fileName>`.
  static Future<bool> saveTextNow(
    String subfolder,
    String fileName,
    String content, {
    String mimeType = 'text/plain',
  }) async {
    if (!isSupportedPlatform) return false;
    final completer = Completer<bool>();
    _writeQueue = _writeQueue.then((_) async {
      try {
        await ensureInitialized();
        final res = await _channel.invokeMapMethod<String, dynamic>('writeFile', {
          'subfolder': subfolder,
          'fileName': fileName,
          'content': content,
          'mimeType': mimeType,
        });
        lastSyncTime = DateTime.now();
        completer.complete(res?['ok'] == true);
      } on MissingPluginException {
        completer.complete(false);
      } catch (e) {
        debugPrint('AppFolderService write notice ($subfolder/$fileName): $e');
        completer.complete(false);
      }
    });
    return completer.future;
  }

  /// Reads raw JSON `data` field back from `<subfolder>/<fileName>` if present.
  static Future<dynamic> readJsonData(String subfolder, String fileName) async {
    if (!isSupportedPlatform) return null;
    try {
      final raw = await _channel.invokeMethod<String>('readFile', {
        'subfolder': subfolder,
        'fileName': fileName,
      });
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic> && decoded.containsKey('data')) {
          return decoded['data'];
        }
        return decoded;
      }
    } on MissingPluginException {
      // Ignored in tests
    } catch (e) {
      debugPrint('AppFolderService read notice ($subfolder/$fileName): $e');
    }
    return null;
  }

  /// Returns live file counts and paths across `past`, `present`, `future`, `app_files`.
  static Future<Map<String, dynamic>> getFolderStats() async {
    if (!isSupportedPlatform) return {};
    try {
      await ensureInitialized();
      final stats = await _channel.invokeMapMethod<String, dynamic>('getFolderStats');
      return stats ?? {};
    } on MissingPluginException {
      return {};
    } catch (e) {
      debugPrint('AppFolderService stats notice: $e');
      return {};
    }
  }
}
