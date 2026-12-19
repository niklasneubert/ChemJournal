"""Abstract interface and common data types for chemical shift predictors."""

from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass
from typing import Literal

from ..conformers import ConformerEnsemble
from ..molecule import PreparedMolecule
from ..schemas import SolventKey


@dataclass(frozen=True)
class ShiftEstimate:
    """Raw chemical shift estimate produced by a single predictor backend."""

    delta_ppm: float
    std_dev_ppm: float | None
    source: Literal["hose", "ml", "hybrid", "increment"]
    hose_radius_matched: int | None = None
    hose_sample_count: int = 0
    confidence: float = 0.5
    solvent_correction_ppm: float = 0.0


class ShiftPredictorInterface(ABC):
    """Plugin interface for local ¹H and ¹³C chemical shift prediction backends."""

    @property
    @abstractmethod
    def name(self) -> str:
        """Human-readable identifier of this predictor."""

    @abstractmethod
    def is_available(self) -> bool:
        """Whether required local assets (DB / model weights) are ready."""

    @abstractmethod
    def predict(
        self,
        prepared: PreparedMolecule,
        ensemble: ConformerEnsemble,
        nucleus: Literal["1H", "13C"],
        solvent: SolventKey,
    ) -> dict[int, ShiftEstimate]:
        """Predict chemical shifts (ppm) keyed by RDKit atom index in ``prepared.mol_h``."""
