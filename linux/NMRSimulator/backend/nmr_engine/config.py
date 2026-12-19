"""Configuration for the framework-independent NMR simulation engine."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

PredictorMode = Literal["hybrid", "hose", "ml", "increment"]


@dataclass(frozen=True)
class NMRConfig:
    """Injectable configuration controlling asset resolution and simulation limits.

    All external asset paths (SQLite HOSE index, ML weights) are resolved exclusively
    from this configuration object or the ``NMR_DATA_DIR`` environment variable,
    never from hardcoded relative working-directory assumptions.
    """

    data_dir: Path | None = None
    hose_db_filename: str = "nmrshiftdb_hose.sqlite"
    ml_weights_filename: str = "ml_shift_model.npz"
    predictor_mode: PredictorMode = "hybrid"
    hose_max_radius: int = 6

    # Thermodynamics & conformer sampling
    temperature_kelvin: float = 298.15
    conformer_seed: int = 20250101
    min_conformers: int = 10
    max_conformers: int = 50
    rmsd_prune_threshold: float = 0.50

    # QM spin-system thresholds
    j_coupling_cutoff_hz: float = 0.08
    max_exact_cluster_spins: int = 10
    max_mz_block_dim: int = 260

    # Caches
    conformer_cache_size: int = 128
    prediction_cache_size: int = 256

    @classmethod
    def from_env(cls, data_dir: str | Path | None = None, **overrides: object) -> "NMRConfig":
        """Create a config resolving ``NMR_DATA_DIR`` when ``data_dir`` is omitted."""
        resolved_dir: Path | None = None
        if data_dir is not None:
            resolved_dir = Path(data_dir).expanduser().resolve()
        elif env_dir := os.environ.get("NMR_DATA_DIR"):
            resolved_dir = Path(env_dir).expanduser().resolve()
        else:
            # Default fallback relative to package root if present on disk
            candidate = Path(__file__).resolve().parents[2] / "data"
            if candidate.exists():
                resolved_dir = candidate
        return cls(data_dir=resolved_dir, **overrides)  # type: ignore[arg-type]

    @property
    def hose_db_path(self) -> Path | None:
        if self.data_dir is None:
            return None
        path = self.data_dir / self.hose_db_filename
        return path if path.is_file() else None

    @property
    def ml_weights_path(self) -> Path | None:
        if self.data_dir is None:
            return None
        path = self.data_dir / self.ml_weights_filename
        return path if path.is_file() else None
