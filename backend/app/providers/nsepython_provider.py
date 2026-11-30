"""Real-Time NSE Market Data Provider using nsepythonserver & yfinance hybrid engine.

Provides:
- 0-minute real-time live quotes for Indian equities (NSE & BSE) via nsepythonserver
- Live index feeds (NIFTY 50, NIFTY BANK, NIFTY IT, etc.) directly from NSE India
- Real-time Wall Street & Global equity quotes via yfinance
- Historical OHLCV candle streams via yfinance
- Dynamic automatic fallback so monitoring never drops a tick
"""

from datetime import datetime, timezone, timedelta
from typing import List, Dict, Any, Optional
from concurrent.futures import ThreadPoolExecutor
import pandas as pd

from app.core.logging import logger
from app.core.exceptions import MarketDataProviderError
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
    Combines nsepythonserver (direct NSE live stream) with yfinance (global stocks & OHLCV).
    """

    def __init__(self):
        super().__init__(name="NSEPython-Realtime")
        self._yahoo = YahooMarketDataProvider()
        self._quote_cache: Dict[str, tuple[QuoteRead, datetime]] = {}
        self._cache_duration_live = timedelta(seconds=15)  # 15s ultra-fast tick cache
        self._cache_duration_offhours = timedelta(seconds=120)

    def _is_cache_valid(self, cached_at: datetime) -> bool:
        now = datetime.now(timezone.utc)
        # Check market status to decide cache duration
        status = self.get_market_status(exchange="NSE")
        ttl = self._cache_duration_live if status.get("is_open", False) else self._cache_duration_offhours
        return (now - cached_at) < ttl

    def get_supported_universe(self, exchange: str = "ALL") -> List[Dict[str, Any]]:
        """Returns the full supported universe (NSE/BSE Indian equities + US equities)."""
        return self._yahoo.get_supported_universe(exchange=exchange)

    def get_quote(self, symbol: str, exchange: str = "NSE") -> QuoteRead:
        """
        Fetches the latest real-time quote for a given symbol.
        Uses nsepythonserver for Indian stocks (0-min delay), yfinance for US stocks,
        with automatic failover to yfinance if NSE throttles.
        """
        clean_sym = symbol.strip().upper().replace(".NS", "").replace(".BO", "")
        ex_upper = exchange.strip().upper()
        cache_key = f"{clean_sym}:{ex_upper}"
        now = datetime.now(timezone.utc)

        # 1. Check in-memory cache
        if cache_key in self._quote_cache:
            cached_quote, cached_at = self._quote_cache[cache_key]
            if self._is_cache_valid(cached_at):
                return cached_quote

        # 2. For US / Foreign Equities, use yfinance directly
        if ex_upper in ("US", "NASDAQ", "NYSE", "GLOBAL"):
            quote = self._yahoo.get_quote(symbol=clean_sym, exchange="US")
            self._quote_cache[cache_key] = (quote, now)
            return quote

        # 3. For Indian Equities (NSE/BSE), fetch live via nsepythonserver
        if NSEPYTHON_AVAILABLE:
            try:
                # Primary: full quote extraction
                q_data = nse.nse_quote(clean_sym)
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

                # Lightweight LTP fallback
                ltp = nse.nse_quote_ltp(clean_sym)
                if ltp is not None and float(ltp) > 0:
                    ltp_val = float(ltp)
                    # Use existing cached quote or defaults for range if available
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
            except Exception as nse_err:
                logger.debug(f"nsepythonserver live quote note for {clean_sym}: {nse_err}. Using yfinance fallback.")

        # 4. Fallback to yfinance if nsepythonserver is unavailable or encounters throttle
        fallback_quote = self._yahoo.get_quote(symbol=clean_sym, exchange=exchange)
        self._quote_cache[cache_key] = (fallback_quote, now)
        return fallback_quote

    def get_bulk_quotes(self, symbols: List[str], exchange: str = "NSE") -> Dict[str, QuoteRead]:
        """Fetches quotes for multiple symbols in parallel with caching."""
        results: Dict[str, QuoteRead] = {}
        now = datetime.now(timezone.utc)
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
            def _fetch_single(sym: str):
                try:
                    return sym, self.get_quote(sym, exchange)
                except Exception:
                    return sym, None

            # Optimal worker count to balance speed and connection friendliness
            workers = min(12, max(len(to_fetch), 1))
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
        Returns rich market session pulse and status.
        Integrates official NSE marketStatus when available.
        """
        base_status = self._yahoo.get_market_status(exchange=exchange)
        if exchange.upper() in ("NSE", "BSE", "INDIA") and NSEPYTHON_AVAILABLE:
            try:
                ms = nse.nse_marketStatus()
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
                    return base_status
            except Exception as e:
                logger.debug(f"nse_marketStatus note: {e}")

        base_status["realtime_provider"] = "nsepythonserver + yfinance hybrid"
        return base_status

    def get_indices(self, force_refresh: bool = False) -> List[Dict[str, Any]]:
        """
        Fetches real-time benchmark and sector index quotes using nsepythonserver
        with fallback to IndianMarketDataService.
        """
        from app.providers.indian_market_service import IndianMarketDataService, INDIAN_INDICES

        indices_data = []
        if NSEPYTHON_AVAILABLE:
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
                for item in INDIAN_INDICES:
                    sym = item["symbol"]
                    nse_name = index_names.get(sym)
                    if nse_name:
                        try:
                            idx_quote = nse.nse_get_index_quote(nse_name)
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
                                continue
                        except Exception as e:
                            logger.debug(f"nse_get_index_quote note for {nse_name}: {e}")
            except Exception as e:
                logger.debug(f"Direct index fetch error: {e}")

        # If any index wasn't fetched, fallback to yfinance index service
        if not indices_data:
            return IndianMarketDataService.get_indices(force_refresh=force_refresh)
        return indices_data

    def get_top_gainers_and_losers(self) -> Dict[str, Any]:
        """Fetches live top gainers and losers directly from NSE via nsepythonserver."""
        result = {"gainers": [], "losers": []}
        if NSEPYTHON_AVAILABLE:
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
                logger.debug(f"nse_get_top_gainers error: {e}")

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
                logger.debug(f"nse_get_top_losers error: {e}")

        return result
