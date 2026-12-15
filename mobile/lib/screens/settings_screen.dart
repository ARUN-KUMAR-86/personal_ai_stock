import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../services/storage_service.dart';
import '../services/app_folder_service.dart';
import '../widgets/zed_logo.dart';
import 'trading_control_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _urlController = TextEditingController();
  bool isSaving = false;
  String? connectionStatus;
  bool isTestingPush = false;
  bool isSyncingFolder = false;
  Map<String, dynamic> folderStats = {};

  String preferredHorizon = '1-DAY'; // '1-DAY', '1-MONTH', 'ALL'

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadFolderStats();
    _autoCheckCloudStatus();
  }

  Future<void> _loadFolderStats() async {
    final stats = await AppFolderService.getFolderStats();
    if (!mounted) return;
    setState(() {
      folderStats = stats;
    });
  }

  Future<void> _syncAllToFolder() async {
    setState(() => isSyncingFolder = true);
    final stats = await context.read<AppState>().syncAllDataToPhoneFolder();
    if (!mounted) return;
    setState(() {
      isSyncingFolder = false;
      if (stats.isNotEmpty) {
        folderStats = stats;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Synced Past, Present, Future & App files to ${folderStats['publicFolderPath'] ?? 'Documents/ZedAIStock'}',
        ),
        backgroundColor: const Color(0xFF10B981),
      ),
    );
  }

  Future<void> _autoCheckCloudStatus() async {
    final state = context.read<AppState>();
    if (state.isOnline) {
      if (mounted) {
        setState(() {
          connectionStatus = '🟢 Connected to 24/7 Cloud (Online • Always Active)';
        });
      }
    } else {
      if (mounted) {
        setState(() {
          connectionStatus = 'Cloud waking up... Auto-connecting in background.';
        });
      }
      final healthy = await state.api.checkHealth();
      if (!mounted) return;
      setState(() {
        connectionStatus = healthy
            ? '🟢 Connected to 24/7 Cloud (Online • Always Active)'
            : 'Cloud waking up... Auto-connecting in background.';
      });
      if (healthy) {
        state.refreshAll();
      }
    }
  }

  Future<void> _loadSettings() async {
    final url = await StorageService.getBaseUrl();
    if (!mounted) return;
    setState(() {
      _urlController.text = url;
    });
    _fetchCloudSettings();
  }

  Future<void> _fetchCloudSettings() async {
    try {
      final baseUrl = await StorageService.getBaseUrl();
      final res = await http.get(Uri.parse('$baseUrl/api/v1/settings')).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = res.body;
        if (data.contains('PREFERRED_HORIZON')) {
          if (data.contains('"PREFERRED_HORIZON":"1-MONTH"')) {
            setState(() => preferredHorizon = '1-MONTH');
          } else if (data.contains('"PREFERRED_HORIZON":"ALL"')) {
            setState(() => preferredHorizon = 'ALL');
          } else {
            setState(() => preferredHorizon = '1-DAY');
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveHorizonPreference(String horizon) async {
    setState(() => preferredHorizon = horizon);
    try {
      final baseUrl = await StorageService.getBaseUrl();
      await http.post(
        Uri.parse('$baseUrl/api/v1/settings'),
        headers: {'Content-Type': 'application/json'},
        body: '{"key":"PREFERRED_HORIZON","value":"$horizon"}',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Preference updated: ${horizon == "1-DAY" ? "1-Day Short Term" : (horizon == "1-MONTH" ? "1-Month Long Term" : "All Horizons")}'),
          backgroundColor: const Color(0xFF2563EB),
        ),
      );
    } catch (_) {}
  }

  Future<void> _connectToLocal() async {
    setState(() {
      isSaving = true;
      connectionStatus = 'Connecting to Local Dev (http://127.0.0.1:8000)...';
    });
    _urlController.text = StorageService.localDevUrl;
    await StorageService.setBaseUrl(StorageService.localDevUrl);
    if (!mounted) return;
    final api = context.read<AppState>().api;
    final ok = await api.checkHealth();
    if (!mounted) return;
    setState(() {
      isSaving = false;
      if (ok) {
        connectionStatus = 'Connected to Local Dev Backend (Online)';
      } else {
        connectionStatus = 'Local server unreachable. Run run_backend.sh and adb reverse tcp:8000 tcp:8000';
      }
    });
    if (ok) {
      context.read<AppState>().refreshAll();
    }
  }

  Future<void> _saveCustomUrl() async {
    final custom = _urlController.text.trim();
    if (custom.isEmpty) return;
    setState(() {
      isSaving = true;
      connectionStatus = 'Testing custom endpoint: $custom...';
    });
    await StorageService.setBaseUrl(custom);
    if (!mounted) return;
    final api = context.read<AppState>().api;
    final ok = await api.checkHealth();
    if (!mounted) return;
    setState(() {
      isSaving = false;
      if (ok) {
        connectionStatus = 'Connected to $custom (Online)';
      } else {
        connectionStatus = 'Failed to reach $custom. Check address and network.';
      }
    });
    if (ok) {
      context.read<AppState>().refreshAll();
    }
  }

  Future<void> _connectToCloud() async {
    setState(() {
      isSaving = true;
      connectionStatus = 'Connecting to Render Cloud 24/7 backend...';
    });
    _urlController.text = StorageService.cloudProductionUrl;
    await StorageService.setBaseUrl(StorageService.cloudProductionUrl);
    if (!mounted) return;
    final api = context.read<AppState>().api;
    final ok = await api.checkHealth();
    if (!mounted) return;
    setState(() {
      isSaving = false;
      if (ok) {
        connectionStatus = 'Connected to 24/7 Cloud (Online)';
      } else {
        connectionStatus = 'Cloud waking up... Please wait 15s and test again.';
      }
    });
    if (ok) {
      context.read<AppState>().refreshAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);
    final isDark = state.isDarkMode;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Row(
          children: [
            const ZedLogo(size: 24),
            const SizedBox(width: 8),
            Text(
              'ZED SETTINGS',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 17,
                letterSpacing: 0.5,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withOpacity(0.18),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: const Color(0xFFF59E0B), width: 1.0),
              ),
              child: const Text(
                'DEV',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFF59E0B),
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1. APPEARANCE & THEME (White & Blue vs Dark Mode)
          _buildCard(
            context,
            title: 'THEME & APPEARANCE',
            icon: Icons.palette_outlined,
            iconColor: const Color(0xFF2563EB),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(
                          isDark ? Icons.dark_mode : Icons.light_mode,
                          color: isDark ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B),
                          size: 22,
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isDark ? 'Dark Mode' : 'White & Blue Theme',
                              style: TextStyle(
                                color: theme.colorScheme.onSurface,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              isDark ? 'OLED / Slate contrast' : 'Clean crisp white & royal blue',
                              style: TextStyle(
                                color: isDark ? Colors.grey.shade400 : const Color(0xFF64748B),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    Switch(
                      value: isDark,
                      activeColor: const Color(0xFF38BDF8),
                      activeTrackColor: const Color(0xFF0369A1),
                      inactiveThumbColor: const Color(0xFF2563EB),
                      inactiveTrackColor: const Color(0xFFDBEAFE),
                      onChanged: (val) => state.toggleDarkMode(val),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // TRADING CONTROL & GROWW BROKER SESSION
          _buildCard(
            context,
            title: 'TRADING CONTROLS & GROWW SESSION',
            icon: Icons.account_balance_wallet_outlined,
            iconColor: const Color(0xFF10B981),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Manage trading budget, Option B Hybrid Guard (Auto Stop-Loss), daily loss limits, and 1-tap Groww TOTP session renewal:',
                  style: TextStyle(
                    color: isDark ? Colors.grey.shade400 : const Color(0xFF64748B),
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.tune, size: 18),
                    label: const Text(
                      'Open Trading Controls & Budget',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const TradingControlScreen()),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 2. TIME HORIZON PREFERENCE
          _buildCard(
            context,
            title: 'TIME HORIZON PREFERENCE',
            icon: Icons.hourglass_top_rounded,
            iconColor: const Color(0xFFD97706),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Select your preferred trade duration for stock notifications:',
                  style: TextStyle(
                    color: isDark ? Colors.grey.shade400 : const Color(0xFF64748B),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 12),
                _buildHorizonOption(
                  context,
                  title: '⚡ 1-Day Short Term (Preferred)',
                  subtitle: 'Intraday & swing breakouts (24-48 hours, quick +4% to +8% targets)',
                  key: '1-DAY',
                  selectedKey: preferredHorizon,
                  onSelect: () => _saveHorizonPreference('1-DAY'),
                ),
                const SizedBox(height: 8),
                _buildHorizonOption(
                  context,
                  title: '📅 1-Month Long Term',
                  subtitle: 'Positional multi-week trend holdings (~30 days, +15% to +25% targets)',
                  key: '1-MONTH',
                  selectedKey: preferredHorizon,
                  onSelect: () => _saveHorizonPreference('1-MONTH'),
                ),
                const SizedBox(height: 8),
                _buildHorizonOption(
                  context,
                  title: '🌐 Both Horizons (All Notifications)',
                  subtitle: 'Receive both 1-Day momentum surges and 1-Month positional setups',
                  key: 'ALL',
                  selectedKey: preferredHorizon,
                  onSelect: () => _saveHorizonPreference('ALL'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 3. GEMINI PRO AI RESEARCH ENGINE
          _buildCard(
            context,
            title: 'GEMINI PRO AI RESEARCH ENGINE',
            icon: Icons.psychology_outlined,
            iconColor: const Color(0xFF7C3AED),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'AI Research Engine',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF16A34A).withOpacity(0.15),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF16A34A).withOpacity(0.4)),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.check_circle, size: 12, color: Color(0xFF16A34A)),
                          SizedBox(width: 4),
                          Text(
                            'ACTIVE & VERIFIED',
                            style: TextStyle(color: Color(0xFF16A34A), fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Model: Gemini 3.5 Flash-Lite (Google AI Studio)\nInstitutional 5-Dimension Research automatically attached to every position for continuous monitoring and stepped profit/loss sell notifications.',
                  style: TextStyle(
                    color: isDark ? Colors.grey.shade400 : const Color(0xFF64748B),
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 4. BACKEND CONNECTION & ENVIRONMENT
          _buildCard(
            context,
            title: 'BACKEND SERVER CONNECTION',
            icon: Icons.cloud_done_outlined,
            iconColor: const Color(0xFF2563EB),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Active Backend Endpoint:',
                  style: TextStyle(color: isDark ? Colors.grey.shade400 : const Color(0xFF64748B), fontSize: 12),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF0B0F19) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.dividerColor),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        state.isOnline ? Icons.bolt : Icons.cloud_queue,
                        color: state.isOnline ? const Color(0xFF16A34A) : Colors.amber,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _urlController.text.isNotEmpty ? _urlController.text : StorageService.cloudProductionUrl,
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                if (connectionStatus != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    connectionStatus!,
                    style: TextStyle(
                      color: connectionStatus!.contains('Online') ? const Color(0xFF16A34A) : Colors.amber,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                // Quick Presets: 24/7 Cloud vs Local USB Debug
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.cloud_outlined, size: 16),
                        label: const Text('24/7 Cloud', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5)),
                        onPressed: isSaving ? null : _connectToCloud,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: isDark ? Colors.white70 : const Color(0xFF334155),
                          side: BorderSide(color: theme.dividerColor),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.usb, size: 16),
                        label: const Text('Local USB', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5)),
                        onPressed: isSaving ? null : _connectToLocal,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                // Custom Endpoint Input
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _urlController,
                        style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                        decoration: InputDecoration(
                          hintText: 'http://127.0.0.1:8000',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: isSaving ? null : _saveCustomUrl,
                      child: const Text('Connect', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '⚡ Auto-Failover Active: The app automatically uses the 24/7 Cloud whenever local development is unreachable or disconnected.',
                  style: TextStyle(
                    color: isDark ? Colors.grey.shade400 : const Color(0xFF64748B),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          // 5. PERSISTENT PHONE STORAGE FOLDER (PAST / PRESENT / FUTURE / APP FILES)
          const SizedBox(height: 16),
          _buildCard(
            context,
            title: 'PHONE STORAGE FOLDER (${folderStats['rootFolderName'] ?? 'ZedAIStock'})',
            icon: Icons.folder_copy_outlined,
            iconColor: const Color(0xFF10B981),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'All app-required data for Past, Present & Future is automatically created and saved on your phone:',
                  style: TextStyle(
                    color: isDark ? Colors.grey.shade400 : const Color(0xFF64748B),
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF0B0F19) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.dividerColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Phone Documents: ${folderStats['publicFolderPath'] ?? AppFolderService.publicFolderPath ?? 'Documents/ZedAIStock'}',
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 10.5, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'App Vault: ${folderStats['appFolderPath'] ?? AppFolderService.appFolderPath ?? 'Android/data/.../ZedAIStock'}',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          color: isDark ? Colors.grey.shade400 : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _folderCountBadge('past/', (folderStats['subfolderCounts']?['past'] ?? 0).toString(), Colors.amber),
                    _folderCountBadge('present/', (folderStats['subfolderCounts']?['present'] ?? 0).toString(), const Color(0xFF10B981)),
                    _folderCountBadge('future/', (folderStats['subfolderCounts']?['future'] ?? 0).toString(), const Color(0xFF2563EB)),
                    _folderCountBadge('app_files/', (folderStats['subfolderCounts']?['app_files'] ?? 0).toString(), Colors.purpleAccent),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: isSyncingFolder
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.save_alt_rounded, size: 18),
                    label: Text(
                      isSyncingFolder ? 'Syncing Past / Present / Future...' : 'Sync All Data to Folder Now',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                    ),
                    onPressed: isSyncingFolder ? null : _syncAllToFolder,
                  ),
                ),
              ],
            ),
          ),

          // 6. ZED SYSTEM & APP INFORMATION
          const SizedBox(height: 16),
          _buildCard(
            context,
            title: 'ZED SYSTEM INFORMATION',
            icon: Icons.info_outline,
            iconColor: const Color(0xFF38BDF8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const ZedLogo(size: 38),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Zed AI Stock Intelligence',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                        Text(
                          'Version 2.1.0 • Institutional Confluence',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(),
                const SizedBox(height: 6),
                _buildSystemStatRow('Live Monitoring', '24/7 Tick Active', Colors.green),
                _buildSystemStatRow('Confluence Engine', 'Supertrend + ADX + BB + RSI', const Color(0xFF2563EB)),
                _buildSystemStatRow('AI Model', 'Gemini Pro / Flash Confluence', Colors.teal),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _folderCountBadge(String folder, String count, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.45)),
      ),
      child: Text(
        '$folder ($count files)',
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace',
        ),
      ),
    );
  }

  Widget _buildSystemStatRow(String label, String value, Color valueColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCard(
    BuildContext context, {
    required String title,
    required IconData icon,
    required Color iconColor,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: isDark ? Colors.black.withOpacity(0.3) : const Color(0x0A0F172A),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: iconColor, size: 18),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF334155),
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _buildHorizonOption(
    BuildContext context, {
    required String title,
    required String subtitle,
    required String key,
    required String selectedKey,
    required VoidCallback onSelect,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isSelected = key == selectedKey;

    return InkWell(
      onTap: onSelect,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark ? const Color(0xFF1E293B) : const Color(0xFFEFF6FF))
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? const Color(0xFF2563EB) : theme.dividerColor,
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(
              isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: isSelected ? const Color(0xFF2563EB) : Colors.grey,
              size: 18,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                      fontSize: 13,
                      color: isSelected ? const Color(0xFF2563EB) : theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? Colors.grey.shade400 : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

}
