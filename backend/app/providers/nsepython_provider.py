"""Real-Time NSE Market Data Provider using nsepythonserver & yfinance hybrid engine.

Provides:
- 0-minute real-time live quotes for Indian equities (NSE & BSE) via nsepythonserver
- Live index feeds (NIFTY 50, NIFTY BANK, NIFTY IT, etc.) directly from NSE India
- Real-time Wall Street & Global equity quotes via yfinance
- Historical OHLCV candle streams via yfinance
- Fast NSE circuit-breaker failover so cloud/Render containers never hang 20s per symbol
"""

from datetime import datetime, timezone, timedelta
from typing import List, Dict, Any, Optional
from concurrent.futures import ThreadPoolExecutor
import threading
import pandas as pd

from app.core.logging import logger
from app.providers.base import BaseMarketDataProvider
from app.providers.yahoo_provider import YahooMarketDataProvider
from app.schemas.candle import QuoteRead

try:
    import nsepythonserver as nse
    NSEPYTHON_AVAILABLE = True
except ImportError:
    nse = None
    NSEPYTHON_AVAILABLE = False
    logger.warning("nsepythonserver not installed; falling back to yfinance exclusively.")


class NSEPythonMarketDataProvider(BaseMarketDataProvider):
    """
    High-Performance Real-Time Market Data Provider.
    Combines nsepythonserver (direct NSE live stream) with yfinance (global stocks & OHLCV),
    protected by a thread-safe circuit breaker so Render/cloud deploys never stall.
    """

    def __init__(self):
        super().__init__(name="NSEPython-Realtime")
        self._yahoo = YahooMarketDataProvider()
        self._quote_cache: Dict[str, tuple[QuoteRead, datetime]] = {}
        self._cache_duration_live = timedelta(seconds=15)  # 15s ultra-fast tick cache
        self._cache_duration_offhours = timedelta(seconds=120)

        # Thread-safe circuit breaker for NSE direct requests (avoids 20s curl timeouts x 50 symbols)
        self._nse_lock = threading.Lock()
        self._nse_backoff_until: Optional[datetime] = None
        self._nse_backoff_duration = timedelta(seconds=180)

        # Short-lived cache for get_market_status()
        self._market_status_cache: Dict[str, tuple[Dict[str, Any], datetime]] = {}
        # Non-blocking pool for bounded-timeout NSE network probes
        self._nse_probe_pool = ThreadPoolExecutor(max_workers=4)

    def _call_nse_bounded(self, fn, timeout_sec: float = 6.0):
        """Executes a blocking nsepythonserver call with a hard wall-clock timeout."""
        fut = self._nse_probe_pool.submit(fn)
        return fut.result(timeout=timeout_sec)

    @staticmethod
    def _is_nse_session_open_ist() -> bool:
        """Determines locally in 0ms whether NSE equity session is currently open (IST)."""
        now_ist = datetime.now(timezone.utc) + timedelta(hours=5, minutes=30)
        if now_ist.weekday() >= 5:
            return False
        total_min = now_ist.hour * 60 + now_ist.minute
        return (9 * 60 + 15) <= total_min <= (15 * 60 + 30)

    def _is_nse_backoff_active(self) -> bool:
        with self._nse_lock:
            if self._nse_backoff_until is None:
                return False
            if datetime.now(timezone.utc) < self._nse_backoff_until:
                return True
            self._nse_backoff_until = None
            return False

    def _trip_nse_backoff(self, reason: str = "") -> None:
        with self._nse_lock:
            already_tripped = (
                self._nse_backoff_until is not None
                and datetime.now(timezone.utc) < self._nse_backoff_until
            )
            self._nse_backoff_until = datetime.now(timezone.utc) + self._nse_backoff_duration
        if not already_tripped:
            logger.info(f"NSE direct circuit breaker active for 180s ({reason}); failing over to yfinance.")

    def _is_cache_valid(self, cached_at: datetime) -> bool:
        now = datetime.now(timezone.utc)
        ttl = self._cache_duration_live if self._is_nse_session_open_ist() else self._cache_duration_offhours
        return (now - cached_at) < ttl

    def get_supported_universe(self, exchange: str = "ALL") -> List[Dict[str, Any]]:
        """Returns the full supported universe (NSE/BSE Indian equities + US equities)."""
        return self._yahoo.get_supported_universe(exchange=exchange)

    def get_quote(self, symbol: str, exchange: str = "NSE") -> QuoteRead:
        """
        Fetches the latest real-time quote for a given symbol.
        Uses nsepythonserver for Indian stocks (0-min delay), yfinance for US stocks,
        with instant circuit-breaker failover to yfinance if NSE throttles or times out.
        """
        clean_sym = symbol.strip().upper().replace(".NS", "").replace(".BO", "")
        ex_upper = exchange.strip().upper()
        cache_key = f"{clean_sym}:{ex_upper}"
        now = datetime.now(timezone.utc)

        # 1. Check in-memory cache (0ms, zero network calls)
        if cache_key in self._quote_cache:
            cached_quote, cached_at = self._quote_cache[cache_key]
            if self._is_cache_valid(cached_at):
                return cached_quote

        # 2. For US / Foreign Equities, use yfinance directly
        if ex_upper in ("US", "NASDAQ", "NYSE", "GLOBAL"):
            quote = self._yahoo.get_quote(symbol=clean_sym, exchange="US")
            self._quote_cache[cache_key] = (quote, now)
            return quote

        # 3. For Indian Equities (NSE/BSE), fetch live via nsepythonserver unless circuit breaker is tripped
        if NSEPYTHON_AVAILABLE and not self._is_nse_backoff_active():
            try:
                q_data = self._call_nse_bounded(lambda: nse.nse_quote(clean_sym), timeout_sec=6.0)
                eq_list = q_data.get("equityResponse") if isinstance(q_data, dict) else None
                if eq_list and isinstance(eq_list, list) and len(eq_list) > 0:
                    eq0 = eq_list[0]
                    trade = eq0.get("tradeInfo") or {}
                    meta = eq0.get("metaData") or {}

                    last_p = trade.get("lastPrice") or meta.get("closePrice") or meta.get("lastPrice")
                    if last_p is not None and float(last_p) > 0:
                        price = float(last_p)
                        open_p = float(meta.get("open") or price)
                        high_p = float(meta.get("dayHigh") or price)
                        low_p = float(meta.get("dayLow") or price)
                        prev_close = float(meta.get("previousClose") or meta.get("basePrice") or price)
                        change = float(meta.get("change") if meta.get("change") is not None else (price - prev_close))
                        pct_change = float(meta.get("pChange") if meta.get("pChange") is not None else ((change / prev_close) * 100 if prev_close else 0.0))
                        volume = float(trade.get("totalTradedVolume") or trade.get("quantitytraded") or 0.0)

                        live_quote = QuoteRead(
                            symbol=clean_sym,
                            exchange="NSE",
                            price=round(price, 2),
                            change=round(change, 2),
                            percent_change=round(pct_change, 2),
                            open=round(open_p, 2),
                            high=round(high_p, 2),
                            low=round(low_p, 2),
                            previous_close=round(prev_close, 2),
                            volume=round(volume, 0),
                            timestamp=now,
                            is_live=True,
                            is_delayed=False,
                            data_source="NSE-Live-nsepythonserver",
                        )
                        self._quote_cache[cache_key] = (live_quote, now)
                        return live_quote

                # Lightweight LTP fallback only when response succeeded without exception
                if isinstance(q_data, dict):
                    ltp = nse.nse_quote_ltp(clean_sym)
                    if ltp is not None and float(ltp) > 0:
                        ltp_val = float(ltp)
                        prev_q = self._quote_cache.get(cache_key, (None, None))[0]
                        prev_close = prev_q.previous_close if prev_q else ltp_val
                        change = ltp_val - prev_close
                        pct_change = (change / prev_close) * 100 if prev_close else 0.0

                        live_quote = QuoteRead(
                            symbol=clean_sym,
                            exchange="NSE",
                            price=round(ltp_val, 2),
                            change=round(change, 2),
                            percent_change=round(pct_change, 2),
                            open=round(prev_q.open if prev_q else ltp_val, 2),
                            high=round(max(prev_q.high if prev_q else ltp_val, ltp_val), 2),
                            low=round(min(prev_q.low if prev_q else ltp_val, ltp_val), 2),
                            previous_close=round(prev_close, 2),
                            volume=round(prev_q.volume if prev_q else 0.0, 0),
                            timestamp=now,
                            is_live=True,
                            is_delayed=False,
                            data_source="NSE-LTP-nsepythonserver",
                        )
                        self._quote_cache[cache_key] = (live_quote, now)
                        return live_quote
                else:
                    self._trip_nse_backoff("empty or throttled NSE quote response")
            except Exception as nse_err:
                self._trip_nse_backoff(str(nse_err))
                logger.debug(f"nsepythonserver live quote note for {clean_sym}: {nse_err}. Using yfinance fallback.")

        # 4. Fallback to yfinance if nsepythonserver is unavailable or tripped
        fallback_quote = self._yahoo.get_quote(symbol=clean_sym, exchange=exchange)
        self._quote_cache[cache_key] = (fallback_quote, now)
        return fallback_quote

    def get_bulk_quotes(self, symbols: List[str], exchange: str = "NSE") -> Dict[str, QuoteRead]:
        """Fetches quotes for multiple symbols in parallel with caching."""
        results: Dict[str, QuoteRead] = {}
        to_fetch = []

        for s in symbols:
            clean_s = s.strip().upper().replace(".NS", "").replace(".BO", "")
            ck = f"{clean_s}:{exchange.upper()}"
            if ck in self._quote_cache:
                q, t = self._quote_cache[ck]
                if self._is_cache_valid(t):
                    results[clean_s] = q
                    continue
            to_fetch.append(clean_s)

        if to_fetch:
            # Probe the first symbol when NSE direct is active so a blocked/timed-out NSE host trips the circuit breaker once instead of stalling 12 parallel workers for 20s each
            if (
                exchange.strip().upper() not in ("US", "NASDAQ", "NYSE", "GLOBAL")
                and NSEPYTHON_AVAILABLE
                and not self._is_nse_backoff_active()
                and len(to_fetch) > 1
            ):
                first_sym = to_fetch[0]
                try:
                    results[first_sym] = self.get_quote(first_sym, exchange)
                except Exception:
                    pass
                to_fetch = to_fetch[1:]

            if to_fetch:
                def _fetch_single(sym: str):
                    try:
                        return sym, self.get_quote(sym, exchange)
                    except Exception:
                        return sym, None

                workers = min(8, max(len(to_fetch), 1))
                with ThreadPoolExecutor(max_workers=workers) as pool:
                    fetched_items = list(pool.map(_fetch_single, to_fetch))
                    for sym, q in fetched_items:
                        if q:
                            results[sym] = q

        return results

    def get_historical_ohlcv(
        self,
        symbol: str,
        exchange: str = "NSE",
        timeframe: str = "1d",
        period: str = "1y",
        start: Optional[datetime] = None,
        end: Optional[datetime] = None,
    ) -> pd.DataFrame:
        """
        Fetches historical OHLCV candles as a pandas DataFrame.
        Delegates to yfinance for high-quality, standardized multi-timeframe candles.
        """
        return self._yahoo.get_historical_ohlcv(
            symbol=symbol,
            exchange=exchange,
            timeframe=timeframe,
            period=period,
            start=start,
            end=end,
        )

    def search_stocks(self, query: str, exchange: str = "NSE") -> List[Dict[str, Any]]:
        """Dynamically searches stock universe via yfinance search engine."""
        return self._yahoo.search_stocks(query=query, exchange=exchange)

    def get_market_status(self, exchange: str = "NSE") -> Dict[str, Any]:
        """
        Returns rich market session pulse and status (cached for 120s).
        Integrates official NSE marketStatus when reachable.
        """
        ex_key = exchange.strip().upper()
        now = datetime.now(timezone.utc)
        if ex_key in self._market_status_cache:
            cached_status, cached_at = self._market_status_cache[ex_key]
            if (now - cached_at) < timedelta(seconds=120):
                return dict(cached_status)

        base_status = self._yahoo.get_market_status(exchange=exchange)
        if ex_key in ("NSE", "BSE", "INDIA") and NSEPYTHON_AVAILABLE and not self._is_nse_backoff_active():
            try:
                ms = self._call_nse_bounded(nse.nse_marketStatus, timeout_sec=5.0)
                if isinstance(ms, dict) and "marketState" in ms:
                    for item in ms["marketState"]:
                        if item.get("market") == "Capital Market":
                            is_open = item.get("marketStatus", "").lower() == "open"
                            base_status["is_open"] = is_open
                            base_status["status"] = "OPEN" if is_open else "CLOSED"
                            base_status["nse_message"] = item.get("marketStatusMessage")
                            break
                    if "indicativenifty50" in ms:
                        nifty_info = ms["indicativenifty50"]
                        base_status["nifty_50_close"] = nifty_info.get("closingValue")
                        base_status["nifty_50_change_pct"] = nifty_info.get("perChange")
                    if "giftnifty" in ms:
                        base_status["gift_nifty_last"] = ms["giftnifty"].get("LASTPRICE")
                    base_status["realtime_provider"] = "nsepythonserver (NSE Direct)"
                    self._market_status_cache[ex_key] = (dict(base_status), now)
                    return base_status
            except Exception as e:
                self._trip_nse_backoff(str(e))
                logger.debug(f"nse_marketStatus note: {e}")

        base_status["realtime_provider"] = "nsepythonserver + yfinance hybrid"
        self._market_status_cache[ex_key] = (dict(base_status), now)
        return base_status

    def get_indices(self, force_refresh: bool = False) -> List[Dict[str, Any]]:
        """
        Fetches real-time benchmark and sector index quotes using nsepythonserver
        with fast circuit-breaker failover to IndianMarketDataService (yfinance).
        """
        from app.providers.indian_market_service import IndianMarketDataService, INDIAN_INDICES

        indices_data = []
        if NSEPYTHON_AVAILABLE and not self._is_nse_backoff_active():
            index_names = {
                "^NSEI": "NIFTY 50",
                "^NSEBANK": "NIFTY BANK",
                "^CNXIT": "NIFTY IT",
                "^CNXAUTO": "NIFTY AUTO",
                "^CNXPHARMA": "NIFTY PHARMA",
                "^CNXFMCG": "NIFTY FMCG",
                "^CNXMETAL": "NIFTY METAL",
            }
            try:
                # Probe NIFTY 50 first so a blocked NSE host fails over in <=5s instead of 7x 20s
                first_idx = self._call_nse_bounded(lambda: nse.nse_get_index_quote("NIFTY 50"), timeout_sec=5.0)
                if not (isinstance(first_idx, dict) and first_idx.get("last") is not None):
                    self._trip_nse_backoff("NIFTY 50 index quote unavailable")
                else:
                    for item in INDIAN_INDICES:
                        sym = item["symbol"]
                        nse_name = index_names.get(sym)
                        if nse_name:
                            try:
                                idx_quote = first_idx if sym == "^NSEI" else nse.nse_get_index_quote(nse_name)
                                if isinstance(idx_quote, dict) and idx_quote.get("last") is not None:
                                    price = float(idx_quote["last"])
                                    change = float(idx_quote.get("variation") or 0.0)
                                    pct_change = float(idx_quote.get("percentChange") or 0.0)
                                    indices_data.append({
                                        "symbol": sym,
                                        "name": item["name"],
                                        "category": item["category"],
                                        "price": round(price, 2),
                                        "change": round(change, 2),
                                        "percent_change": round(pct_change, 2),
                                        "currency": "INR",
                                        "currency_symbol": "₹",
                                        "is_positive": pct_change >= 0,
                                        "is_live": True,
                                        "data_source": "NSE-Direct-nsepythonserver",
                                    })
                            except Exception as e:
                                logger.debug(f"nse_get_index_quote note for {nse_name}: {e}")
            except Exception as e:
                self._trip_nse_backoff(str(e))
                logger.debug(f"Direct index fetch error: {e}")

        if not indices_data:
            return IndianMarketDataService.get_indices(
                force_refresh=force_refresh,
                skip_nse=self._is_nse_backoff_active(),
            )
        return indices_data

    def get_top_gainers_and_losers(self) -> Dict[str, Any]:
        """Fetches live top gainers and losers directly from NSE via nsepythonserver."""
        result = {"gainers": [], "losers": []}
        if NSEPYTHON_AVAILABLE and not self._is_nse_backoff_active():
            try:
                gainers_df = nse.nse_get_top_gainers()
                if isinstance(gainers_df, pd.DataFrame) and not gainers_df.empty:
                    for _, row in gainers_df.head(8).iterrows():
                        result["gainers"].append({
                            "symbol": str(row.get("symbol", "")),
                            "price": float(row.get("lastPrice", 0.0)),
                            "percent_change": float(row.get("pChange", 0.0)),
                            "volume": float(row.get("totalTradedVolume", 0.0)),
                        })
            except Exception as e:
                self._trip_nse_backoff(str(e))
                logger.debug(f"nse_get_top_gainers error: {e}")

            if not self._is_nse_backoff_active():
                try:
                    losers_df = nse.nse_get_top_losers()
                    if isinstance(losers_df, pd.DataFrame) and not losers_df.empty:
                        for _, row in losers_df.head(8).iterrows():
                            result["losers"].append({
                                "symbol": str(row.get("symbol", "")),
                                "price": float(row.get("lastPrice", 0.0)),
                                "percent_change": float(row.get("pChange", 0.0)),
                                "volume": float(row.get("totalTradedVolume", 0.0)),
                            })
                except Exception as e:
                    self._trip_nse_backoff(str(e))
                    logger.debug(f"nse_get_top_losers error: {e}")

        return result
