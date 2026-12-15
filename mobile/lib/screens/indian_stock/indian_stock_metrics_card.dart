import 'package:flutter/material.dart';

/// Displays Indian Market-specific fundamentals, NSE/BSE trading session status,
/// and macro benchmarks for Indian equities.
class IndianStockMetricsCard extends StatelessWidget {
  final String symbol;
  final String exchange;
  final Map<String, dynamic>? fundamentals;
  final Map<String, dynamic>? macro;
  final Map<String, dynamic>? indicators;
  final Map<String, dynamic>? latestCandle;

  const IndianStockMetricsCard({
    super.key,
    required this.symbol,
    required this.exchange,
    this.fundamentals,
    this.macro,
    this.indicators,
    this.latestCandle,
  });

  /// Check Indian market session (09:15 - 15:30 IST, Mon-Fri)
  static Map<String, dynamic> getIndianMarketSessionStatus() {
    final nowUtc = DateTime.now().toUtc();
    // Indian Standard Time is UTC+5:30
    final ist = nowUtc.add(const Duration(hours: 5, minutes: 30));
    final weekday = ist.weekday; // 1 = Monday, 7 = Sunday
    final isWeekend = weekday == DateTime.saturday || weekday == DateTime.sunday;
    final totalMinutes = ist.hour * 60 + ist.minute;

    // Normal Trading: 09:15 (555m) to 15:30 (930m)
    // Pre-Open: 09:00 (540m) to 09:15 (555m)
    // Post-Market: 15:40 (940m) to 16:00 (960m)
    if (isWeekend) {
      return {'status': 'CLOSED', 'label': 'Weekend (Closed)', 'color': Colors.grey};
    } else if (totalMinutes >= 555 && totalMinutes < 930) {
      return {'status': 'OPEN', 'label': 'NSE/BSE Open (Live)', 'color': const Color(0xFF10B981)};
    } else if (totalMinutes >= 540 && totalMinutes < 555) {
      return {'status': 'PRE_OPEN', 'label': 'Pre-Open Session', 'color': Colors.amberAccent};
    } else if (totalMinutes >= 930 && totalMinutes < 960) {
      return {'status': 'POST_CLOSE', 'label': 'Post-Market / Closing', 'color': Colors.cyanAccent};
    } else {
      return {'status': 'CLOSED', 'label': 'Market Closed (Reopens 09:15 IST)', 'color': Colors.grey};
    }
  }

  static num? _safeNum(dynamic val) {
    if (val == null) return null;
    if (val is num) return val;
    if (val is String) {
      final sanitized = val.replaceAll(RegExp(r'[^0-9.-]'), '');
      return num.tryParse(sanitized);
    }
    return null;
  }

  static String formatIndianMarketCap(dynamic mcap) {
    if (mcap == null) return 'N/A';
    if (mcap is String) {
      final trimmed = mcap.trim();
      if (trimmed.isEmpty || trimmed.toLowerCase() == 'null' || trimmed.toLowerCase() == 'none') {
        return 'N/A';
      }
      final parsed = _safeNum(trimmed);
      if (parsed == null || parsed <= 0) {
        return trimmed; // E.g. "Large Cap", "Mid Cap"
      }
      mcap = parsed;
    }
    final val = (mcap as num).toDouble();
    if (val <= 0) return 'N/A';
    // Format in ₹ Crores (1 Crore = 10,000,000)
    final crores = val / 1e7;
    if (crores >= 100000) {
      return '₹${(crores / 100000).toStringAsFixed(2)} Lakh Cr';
    } else if (crores >= 1) {
      return '₹${crores.toStringAsFixed(0)} Cr';
    }
    return '₹${val.toStringAsFixed(0)}';
  }

  @override
  Widget build(BuildContext context) {
    final session = getIndianMarketSessionStatus();
    final funds = fundamentals ?? {};
    final mcapStr = formatIndianMarketCap(funds['market_cap']);
    final peNum = _safeNum(funds['pe_ratio']);
    final pe = peNum != null ? peNum.toStringAsFixed(1) : (funds['pe_ratio']?.toString() ?? 'N/A');
    final pbNum = _safeNum(funds['price_to_book']);
    final pb = pbNum != null ? pbNum.toStringAsFixed(1) : (funds['price_to_book']?.toString() ?? 'N/A');
    final roeNum = _safeNum(funds['return_on_equity']);
    final roe = roeNum != null ? '${(roeNum * (roeNum.abs() < 1 ? 100 : 1)).toStringAsFixed(1)}%' : (funds['return_on_equity']?.toString() ?? 'N/A');
    final netMarginNum = _safeNum(funds['profit_margins']);
    final netMargin = netMarginNum != null ? '${(netMarginNum * (netMarginNum.abs() < 1 ? 100 : 1)).toStringAsFixed(1)}%' : (funds['profit_margins']?.toString() ?? 'N/A');
    final epsNum = _safeNum(funds['earnings_per_share']);
    final eps = epsNum != null ? '₹${epsNum.toStringAsFixed(2)}' : (funds['earnings_per_share']?.toString() ?? 'N/A');
    final rbiStance = macro?['monetary_policy'] ?? 'Calibrated Tightening / Stable';
    final benchmark = macro?['benchmark_index'] ?? 'NIFTY 50 / SENSEX';

    final rsiNum = _safeNum(indicators?['rsi_14']);
    final rvolNum = _safeNum(indicators?['rvol']);
    final ema21Num = _safeNum(indicators?['ema_21']);
    final candleHigh = _safeNum(latestCandle?['high']);
    final candleLow = _safeNum(latestCandle?['low']);
    final candleVol = _safeNum(latestCandle?['volume']);
    final hasFundamentals = mcapStr != 'N/A' || pe != 'N/A' || eps != 'N/A' || pb != 'N/A';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E222D),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.tealAccent.withOpacity(0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.tealAccent.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.show_chart, color: Colors.tealAccent, size: 18),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'INDIAN MARKET & NSE/BSE METRICS',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              letterSpacing: 0.5,
                            ),
                          ),
                          Text(
                            '$symbol • $exchange • 09:15 - 15:30 IST',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.grey.shade400, fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: (session['color'] as Color).withOpacity(0.15),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: (session['color'] as Color).withOpacity(0.4)),
                  ),
                  child: Text(
                    session['label'] as String,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: session['color'] as Color,
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Indian Fundamentals / Live Technicals Grid
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: hasFundamentals
                ? [
                    _metricChip('Market Cap (NSE)', mcapStr, Colors.tealAccent),
                    _metricChip('P/E Ratio', pe != 'N/A' ? '${pe}x' : 'N/A', Colors.white),
                    _metricChip('EPS (TTM)', eps, Colors.greenAccent),
                    _metricChip('P/B Ratio', pb != 'N/A' ? '${pb}x' : 'N/A', Colors.white70),
                    _metricChip('ROE', roe, Colors.amberAccent),
                    _metricChip('Net Margin', netMargin, Colors.cyanAccent),
                  ]
                : [
                    _metricChip('RSI (14)', rsiNum != null ? rsiNum.toStringAsFixed(1) : 'N/A', Colors.tealAccent),
                    _metricChip('EMA (21)', ema21Num != null ? '₹${ema21Num.toStringAsFixed(1)}' : 'N/A', Colors.white),
                    _metricChip('Rel. Volume', rvolNum != null ? '${rvolNum.toStringAsFixed(2)}x' : 'N/A', Colors.amberAccent),
                    _metricChip('Session High', candleHigh != null ? '₹${candleHigh.toStringAsFixed(2)}' : 'N/A', Colors.greenAccent),
                    _metricChip('Session Low', candleLow != null ? '₹${candleLow.toStringAsFixed(2)}' : 'N/A', Colors.redAccent),
                    _metricChip('Volume', candleVol != null ? _formatCompactVolume(candleVol.toDouble()) : 'N/A', Colors.cyanAccent),
                  ],
          ),
          const SizedBox(height: 12),

          // Macro & RBI Framework
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF131722),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(
              children: [
                const Icon(Icons.account_balance, color: Colors.tealAccent, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Reserve Bank of India (RBI) & Domestic Liquidity:',
                        style: TextStyle(color: Colors.grey, fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$rbiStance • Benchmark: $benchmark',
                        style: const TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _formatCompactVolume(double vol) {
    if (vol >= 1e7) return '${(vol / 1e7).toStringAsFixed(2)} Cr';
    if (vol >= 1e5) return '${(vol / 1e5).toStringAsFixed(2)} L';
    if (vol >= 1e3) return '${(vol / 1e3).toStringAsFixed(1)}K';
    return vol.toStringAsFixed(0);
  }

  Widget _metricChip(String label, String value, Color valColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF131722),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.grey, fontSize: 9.5)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(color: valColor, fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
