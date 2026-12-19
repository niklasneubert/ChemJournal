"""Lifecycle and dependency container for the mountable FastAPI NMR router."""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor

from nmr_engine import NMRConfig, NMREngine


class NMRRouterContext:
    """Per-router container holding an isolated NMREngine and worker pool."""

    def __init__(self, config: NMRConfig | None = None, max_workers: int = 4) -> None:
        self.config = config if config is not None else NMRConfig.from_env()
        self.engine = NMREngine(self.config)
        self.executor = ThreadPoolExecutor(max_workers=max_workers, thread_name_prefix="nmr-worker")

    def shutdown(self) -> None:
        self.executor.shutdown(wait=False)
