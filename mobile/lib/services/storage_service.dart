import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/portfolio.dart';
import '../models/stock_summary.dart';
import '../models/signal.dart';
import '../models/alert.dart';
import 'app_folder_service.dart';

class StorageService {
  static const String keyBaseUrl = 'backend_base_url';
  static const String keyAuthToken = 'auth_jwt_token';
  static const String keyFcmToken = 'fcm_device_token';
  static const String keyCachedPortfolio = 'cached_portfolio_json';
  static const String keyCachedPaperTrades = 'cached_paper_trades_json';
  static const String keyCachedStocks = 'cached_stocks_json';
  static const String keyCachedSignals = 'cached_signals_json';
  static const String keyCachedAlerts = 'cached_alerts_json';
  static const String keyCachedOverview = 'cached_overview_json';
  static const String keyActiveAlgorithm = 'user_active_algorithm';
  static const String keyAutoTakeProfit = 'user_auto_take_profit';

  /// Primary Production Cloud URL (Render 24/7)
  static const String cloudProductionUrl = 'https://personal-ai-stock-backend.onrender.com';

  /// Standard Local Development URL (for USB debugging with adb reverse)
  static const String localDevUrl = 'http://127.0.0.1:8000';

  /// Compile-time configured API URL passed via `--dart-define=API_URL=https://...`
  static const String definedApiUrl = String.fromEnvironment('API_URL', defaultValue: '');

  /// Default base URL logic:
  /// Always load the live cloud backend by default! No copy-pasting needed.
  static String get defaultBaseUrl {
    if (definedApiUrl.isNotEmpty) {
      return definedApiUrl.trim();
    }
    return cloudProductionUrl;
  }

  static String? _cachedActiveBaseUrl;

  static void invalidateCachedUrl() {
    _cachedActiveBaseUrl = null;
  }

  static Future<String> getBaseUrl() async {
    if (_cachedActiveBaseUrl != null && _cachedActiveBaseUrl!.isNotEmpty) {
      return _cachedActiveBaseUrl!;
    }
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(keyBaseUrl)?.trim();

    // 1. If user explicitly entered a custom URL
    if (saved != null && saved.isNotEmpty && saved != cloudProductionUrl) {
      final isLocal = saved.contains('127.0.0.1') ||
          saved.contains('localhost') ||
          saved.contains('10.0.2.2') ||
          saved.startsWith('http://192.168.') ||
          saved.startsWith('http://10.');

      if (!isLocal) {
        _cachedActiveBaseUrl = saved;
        return saved;
      }

      // If user saved a local IP earlier, test if it is currently reachable
      // If laptop is switched OFF or phone is on cellular data, smoothly fall back to 24/7 Cloud!
      try {
        final res = await http
            .get(Uri.parse('$saved/api/v1/health'))
            .timeout(const Duration(milliseconds: 700));
        if (res.statusCode == 200) {
          _cachedActiveBaseUrl = saved;
          return saved;
        }
      } catch (_) {
        // Laptop server unreachable; gracefully route to 24/7 cloud backend
      }
    }

    // 2. Default directly to 24/7 Cloud Production Backend
    _cachedActiveBaseUrl = defaultBaseUrl;
    return defaultBaseUrl;
  }

  static Future<void> resetToDefaultCloudUrl() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyBaseUrl, cloudProductionUrl);
    _cachedActiveBaseUrl = cloudProductionUrl;
    await syncConfigToFolder();
  }

  static Future<void> setBaseUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = url.trim();
    await prefs.setString(keyBaseUrl, clean);
    _cachedActiveBaseUrl = clean;
    await syncConfigToFolder();
  }

  static Future<String?> getAuthToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyAuthToken);
  }

  static Future<void> setAuthToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyAuthToken, token);
  }

  static Future<void> clearAuthToken() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyAuthToken);
  }

  static Future<String?> getFcmToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyFcmToken);
  }

  static Future<void> setFcmToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyFcmToken, token);
  }

  static const String keyWatchlist = 'user_watchlist_symbols';

  static Future<List<String>> getWatchlist() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getStringList(keyWatchlist);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final folderData = await AppFolderService.readJsonData(AppFolderService.folderFuture, 'watchlist.json');
    if (folderData is List) {
      final restored = folderData.map((e) => e.toString().toUpperCase()).toList();
      if (restored.isNotEmpty) {
        await prefs.setStringList(keyWatchlist, restored);
      }
      return restored;
    }
    return [];
  }

  static Future<void> saveWatchlist(List<String> symbols) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = symbols.map((s) => s.toUpperCase()).toList();
    await prefs.setStringList(keyWatchlist, clean);
    AppFolderService.scheduleSaveJson(AppFolderService.folderFuture, 'watchlist.json', clean);
  }

  static Future<bool> toggleWatchlist(String symbol) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(keyWatchlist) ?? [];
    final upper = symbol.toUpperCase();
    bool added;
    if (list.contains(upper)) {
      list.remove(upper);
      added = false;
    } else {
      list.add(upper);
      added = true;
    }
    await prefs.setStringList(keyWatchlist, list);
    AppFolderService.scheduleSaveJson(AppFolderService.folderFuture, 'watchlist.json', list);
    return added;
  }

  // ────────────────────────────────────────────────────────────
  // Offline & Persistent Local Storage for Paper Trades & Portfolio
  // Ensures trades are NEVER lost when app is closed / reopened!
  // ────────────────────────────────────────────────────────────

  static Future<void> saveCachedPortfolio(PortfolioSummary portfolio) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = portfolio.toJson();
      final jsonStr = jsonEncode(payload);
      await prefs.setString(keyCachedPortfolio, jsonStr);
      AppFolderService.scheduleSaveJson(AppFolderService.folderPresent, 'portfolio_live.json', payload);
    } catch (e) {
      debugPrint('Error caching portfolio locally: $e');
    }
  }

  static Future<PortfolioSummary?> getCachedPortfolio() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(keyCachedPortfolio);
      if (str != null && str.isNotEmpty) {
        final decoded = jsonDecode(str);
        return PortfolioSummary.fromJson(decoded);
      }
      final folderData = await AppFolderService.readJsonData(AppFolderService.folderPresent, 'portfolio_live.json');
      if (folderData is Map<String, dynamic>) {
        await prefs.setString(keyCachedPortfolio, jsonEncode(folderData));
        return PortfolioSummary.fromJson(folderData);
      }
    } catch (e) {
      debugPrint('Error reading cached portfolio: $e');
    }
    return null;
  }

  static Future<void> saveCachedPaperTrades(List<PaperTrade> trades) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawList = trades.map((t) => t.toJson()).toList();
      await prefs.setString(keyCachedPaperTrades, jsonEncode(rawList));
      AppFolderService.scheduleSaveJson(AppFolderService.folderPast, 'paper_trades_history.json', rawList);
    } catch (e) {
      debugPrint('Error caching paper trades: $e');
    }
  }

  static Future<List<PaperTrade>> getCachedPaperTrades() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(keyCachedPaperTrades);
      if (str != null && str.isNotEmpty) {
        final List decoded = jsonDecode(str);
        return decoded.map((item) => PaperTrade.fromJson(item)).toList();
      }
      final folderData = await AppFolderService.readJsonData(AppFolderService.folderPast, 'paper_trades_history.json');
      if (folderData is List && folderData.isNotEmpty) {
        await prefs.setString(keyCachedPaperTrades, jsonEncode(folderData));
        return folderData.map((item) => PaperTrade.fromJson(item)).toList();
      }
    } catch (e) {
      debugPrint('Error reading cached paper trades: $e');
    }
    return [];
  }

  static Future<void> addLocalPaperTrade(PaperTrade trade) async {
    try {
      final trades = await getCachedPaperTrades();
      // Insert at the front (latest first)
      trades.insert(0, trade);
      await saveCachedPaperTrades(trades);
    } catch (e) {
      debugPrint('Error adding local paper trade: $e');
    }
  }

  static Future<void> saveCachedStocks(List<StockSummary> stocks, {String market = 'INDIA'}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final isUs = market.toUpperCase() == 'US';
      final key = isUs ? '${keyCachedStocks}_US' : '${keyCachedStocks}_INDIA';
      final payload = stocks.map((s) => s.toJson()).toList();
      await prefs.setString(key, jsonEncode(payload));
      AppFolderService.scheduleSaveJson(
        AppFolderService.folderPresent,
        isUs ? 'stocks_us_live.json' : 'stocks_india_live.json',
        payload,
      );
    } catch (_) {}
  }

  static Future<List<StockSummary>> getCachedStocks({String market = 'INDIA'}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = market.toUpperCase() == 'US' ? '${keyCachedStocks}_US' : '${keyCachedStocks}_INDIA';
      final str = prefs.getString(key) ?? prefs.getString(keyCachedStocks);
      if (str != null && str.isNotEmpty) {
        final List decoded = jsonDecode(str);
        return decoded.map((e) => StockSummary.fromJson(e)).toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> saveCachedSignals(List<StockSignal> signals) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = signals.map((s) => s.toJson()).toList();
      await prefs.setString(keyCachedSignals, jsonEncode(payload));
      AppFolderService.scheduleSaveJson(AppFolderService.folderPresent, 'signals_latest.json', payload);
    } catch (_) {}
  }

  static Future<List<StockSignal>> getCachedSignals() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(keyCachedSignals);
      if (str != null && str.isNotEmpty) {
        final List decoded = jsonDecode(str);
        return decoded.map((e) => StockSignal.fromJson(e)).toList();
      }
      final folderData = await AppFolderService.readJsonData(AppFolderService.folderPresent, 'signals_latest.json');
      if (folderData is List && folderData.isNotEmpty) {
        await prefs.setString(keyCachedSignals, jsonEncode(folderData));
        return folderData.map((e) => StockSignal.fromJson(e)).toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> saveCachedAlerts(List<StockAlert> alerts) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = alerts.map((a) => a.toJson()).toList();
      await prefs.setString(keyCachedAlerts, jsonEncode(payload));
      final unread = alerts.where((a) => !a.isRead).map((a) => a.toJson()).toList();
      final history = alerts.where((a) => a.isRead).map((a) => a.toJson()).toList();
      AppFolderService.scheduleSaveJson(AppFolderService.folderPresent, 'alerts_active.json', unread);
      AppFolderService.scheduleSaveJson(AppFolderService.folderPast, 'alerts_history.json', history.isNotEmpty ? history : payload);
    } catch (_) {}
  }

  static Future<List<StockAlert>> getCachedAlerts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(keyCachedAlerts);
      if (str != null && str.isNotEmpty) {
        final List decoded = jsonDecode(str);
        return decoded.map((e) => StockAlert.fromJson(e)).toList();
      }
      final folderData = await AppFolderService.readJsonData(AppFolderService.folderPast, 'alerts_history.json');
      if (folderData is List && folderData.isNotEmpty) {
        await prefs.setString(keyCachedAlerts, jsonEncode(folderData));
        return folderData.map((e) => StockAlert.fromJson(e)).toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> saveCachedOverview(Map<String, dynamic> overview, {String market = 'INDIA'}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final isUs = market.toUpperCase() == 'US';
      final key = isUs ? '${keyCachedOverview}_US' : '${keyCachedOverview}_INDIA';
      await prefs.setString(key, jsonEncode(overview));
      AppFolderService.scheduleSaveJson(
        AppFolderService.folderPresent,
        isUs ? 'market_overview_us.json' : 'market_overview_india.json',
        overview,
      );
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> getCachedOverview({String market = 'INDIA'}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = market.toUpperCase() == 'US' ? '${keyCachedOverview}_US' : '${keyCachedOverview}_INDIA';
      final str = prefs.getString(key) ?? prefs.getString(keyCachedOverview);
      if (str != null && str.isNotEmpty) {
        return jsonDecode(str);
      }
    } catch (_) {}
    return null;
  }

  static Future<String> getActiveAlgorithm() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyActiveAlgorithm) ?? 'Highest Profit Maximizer (Auto Take Money)';
  }

  static Future<void> setActiveAlgorithm(String algo) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyActiveAlgorithm, algo);
  }

  static Future<bool> getAutoTakeProfit() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(keyAutoTakeProfit) ?? true;
  }

  static const String keyDarkMode = 'user_is_dark_mode';
  static const String keyOnlySellAlerts = 'user_only_sell_alerts';

  static Future<bool> getOnlySellAlerts() async {
    final prefs = await SharedPreferences.getInstance();
    // Default is true (User strictly wants SELL alerts only for bought/marked stocks)
    return prefs.getBool(keyOnlySellAlerts) ?? true;
  }

  static Future<void> setOnlySellAlerts(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(keyOnlySellAlerts, enabled);
  }

  static Future<bool> getIsDarkMode() async {
    final prefs = await SharedPreferences.getInstance();
    // Default is false (White & Blue theme)
    return prefs.getBool(keyDarkMode) ?? false;
  }

  static Future<void> setIsDarkMode(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(keyDarkMode, enabled);
  }

  static Future<void> setAutoTakeProfit(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(keyAutoTakeProfit, enabled);
  }

  // ────────────────────────────────────────────────────────────
  // Dual-Market Architecture: Indian & US Stock Market Settings
  // ────────────────────────────────────────────────────────────
  static const String keyActiveMarket = 'user_selected_market'; // 'INDIA' or 'US'

  static Future<String> getActiveMarket() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyActiveMarket) ?? 'INDIA';
  }

  static Future<void> setActiveMarket(String market) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyActiveMarket, market.toUpperCase());
  }

  static Future<List<String>> getRecentlyAnalyzed(String market) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList('recently_analyzed_${market.toUpperCase()}') ?? [];
  }

  static Future<void> addRecentlyAnalyzed(String symbol, String market) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'recently_analyzed_${market.toUpperCase()}';
      final list = prefs.getStringList(key) ?? [];
      final sym = symbol.toUpperCase().trim();
      list.remove(sym);
      list.insert(0, sym);
      if (list.length > 15) {
        list.removeRange(15, list.length);
      }
      await prefs.setStringList(key, list);
      AppFolderService.scheduleSaveJson(AppFolderService.folderPast, 'recently_analyzed.json', {
        'india': prefs.getStringList('recently_analyzed_INDIA') ?? [],
        'us': prefs.getStringList('recently_analyzed_US') ?? [],
      });
    } catch (_) {}
  }

  static Future<void> syncConfigToFolder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await AppFolderService.saveJsonNow(AppFolderService.folderAppFiles, 'app_config.json', {
        'base_url': prefs.getString(keyBaseUrl) ?? defaultBaseUrl,
        'active_market': prefs.getString(keyActiveMarket) ?? 'INDIA',
        'active_algorithm': prefs.getString(keyActiveAlgorithm) ?? 'Highest Profit Maximizer (Auto Take Money)',
        'auto_take_profit': prefs.getBool(keyAutoTakeProfit) ?? true,
        'only_sell_alerts': prefs.getBool(keyOnlySellAlerts) ?? true,
        'dark_mode': prefs.getBool(keyDarkMode) ?? false,
        'preferred_time_horizon': prefs.getString('user_preferred_time_horizon') ?? '1-DAY',
      });
    } catch (_) {}
  }
}
