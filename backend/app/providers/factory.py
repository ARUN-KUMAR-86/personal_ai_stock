"""Market Data Provider Factory."""

from functools import lru_cache
from app.core.config import settings
from app.core.logging import logger
from app.providers.base import BaseMarketDataProvider
from app.providers.yahoo_provider import YahooMarketDataProvider
from app.providers.groww_provider import GrowwMarketDataProvider
from app.providers.mock_provider import MockMarketDataProvider
from app.providers.nsepython_provider import NSEPythonMarketDataProvider, NSEPYTHON_AVAILABLE


@lru_cache()
def get_market_data_provider() -> BaseMarketDataProvider:
    """Returns the singleton instance of the configured market data provider."""
    provider_name = settings.MARKET_DATA_PROVIDER.lower().strip()
    logger.info(f"Initializing market data provider: {provider_name}")

    if provider_name in ("hybrid", "nsepython", "nsepythonserver", "realtime"):
        logger.info("Using NSEPythonServer + yfinance hybrid real-time provider.")
        return NSEPythonMarketDataProvider()
    elif provider_name == "yahoo":
        if NSEPYTHON_AVAILABLE:
            logger.info("nsepythonserver detected; activating real-time NSE live monitoring alongside yfinance.")
            return NSEPythonMarketDataProvider()
        return YahooMarketDataProvider()
    elif provider_name == "pure_yahoo":
        return YahooMarketDataProvider()
    elif provider_name == "groww":
        provider = GrowwMarketDataProvider()
        if not provider.is_configured():
            logger.warning("Groww API not fully configured. Using Mock fallback for safety.")
            return MockMarketDataProvider()
        return provider
    elif provider_name in ("mock", "test", "simulated"):
        return MockMarketDataProvider()
    else:
        logger.warning(f"Unknown provider '{provider_name}'. Defaulting to NSEPython/yfinance hybrid provider.")
        return NSEPythonMarketDataProvider() if NSEPYTHON_AVAILABLE else YahooMarketDataProvider()
