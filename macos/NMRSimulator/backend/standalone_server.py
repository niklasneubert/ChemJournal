"""Thin standalone FastAPI server wrapping the mountable ``nmr_api`` router."""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

import uvicorn
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

# Allow direct execution without prior editable pip install
BACKEND_DIR = Path(__file__).resolve().parent
ROOT_DIR = BACKEND_DIR.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from nmr_api import create_nmr_router  # noqa: E402
from nmr_engine import NMRConfig  # noqa: E402


def create_app(
    config: NMRConfig | None = None,
    serve_static: bool = True,
) -> FastAPI:
    """Build standalone FastAPI application with CORS and optional static frontend."""
    resolved_config = config if config is not None else NMRConfig.from_env()
    app = FastAPI(
        title="Local QM NMR Simulator",
        version="1.0.0",
        description="100% offline quantum-mechanical ¹H / ¹³C NMR simulation server.",
    )

    cors_env = os.environ.get("NMR_CORS_ORIGINS", "*")
    origins = [o.strip() for o in cors_env.split(",") if o.strip()] or ["*"]
    app.add_middleware(
        CORSMiddleware,
        allow_origins=origins,
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    app.include_router(create_nmr_router(config=resolved_config, prefix="/api/nmr"))

    @app.get("/healthz")
    async def healthz() -> dict[str, str]:
        return {"status": "ok"}

    if serve_static:
        dist_dir = ROOT_DIR / "frontend" / "dist"
        if dist_dir.is_dir():
            app.mount("/", StaticFiles(directory=str(dist_dir), html=True), name="frontend")

    return app


def main() -> None:
    parser = argparse.ArgumentParser(description="Run standalone local NMR simulator backend.")
    parser.add_argument("--host", default="127.0.0.1", help="Bind host (default 127.0.0.1).")
    parser.add_argument("--port", type=int, default=8765, help="Bind port (default 8765).")
    parser.add_argument(
        "--data-dir",
        type=Path,
        default=None,
        help="Path to NMR_DATA_DIR containing nmrshiftdb_hose.sqlite and ml_shift_model.npz.",
    )
    parser.add_argument("--reload", action="store_true", help="Enable dev auto-reload.")
    args = parser.parse_args()

    cfg = NMRConfig.from_env(data_dir=args.data_dir)
    if args.reload:
        if args.data_dir is not None:
            os.environ["NMR_DATA_DIR"] = str(args.data_dir.resolve())
        uvicorn.run(
            "standalone_server:create_app",
            factory=True,
            host=args.host,
            port=args.port,
            reload=True,
        )
    else:
        app = create_app(config=cfg)
        uvicorn.run(app, host=args.host, port=args.port)


if __name__ == "__main__":
    main()
