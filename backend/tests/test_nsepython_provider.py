"""Unit tests for NSEPythonServer and yfinance hybrid real-time provider."""

import pytest
from app.providers.nsepython_provider import NSEPythonMarketDataProvider, NSEPYTHON_AVAILABLE
from app.schemas.candle import QuoteRead


def test_nsepython_provider_initialization():
    provider = NSEPythonMarketDataProvider()
    assert provider.name == "NSEPython-Realtime"
    assert provider._yahoo is not None


@pytest.mark.skipif(not NSEPYTHON_AVAILABLE, reason="nsepythonserver not installed")
def test_nsepython_indian_quote_live():
    provider = NSEPythonMarketDataProvider()
    quote = provider.get_quote("RELIANCE", exchange="NSE")
    assert isinstance(quote, QuoteRead)
    assert quote.symbol == "RELIANCE"
    assert quote.price > 0.0
    assert quote.data_source in ("NSE-Live-nsepythonserver", "NSE-LTP-nsepythonserver", "YahooFinance-Delayed", "Fallback-Safe")


def test_nsepython_us_quote_delegation():
    provider = NSEPythonMarketDataProvider()
    quote = provider.get_quote("AAPL", exchange="US")
    assert isinstance(quote, QuoteRead)
    assert quote.symbol == "AAPL"
    assert quote.price > 0.0


def test_nsepython_indices_live():
    provider = NSEPythonMarketDataProvider()
    indices = provider.get_indices()
    assert isinstance(indices, list)
    assert len(indices) > 0
    names = [idx["name"] for idx in indices]
    assert "NIFTY 50" in names


def test_nsepython_market_status():
    provider = NSEPythonMarketDataProvider()
    status = provider.get_market_status("NSE")
    assert "status" in status
    assert "is_open" in status
    assert "realtime_provider" in status
