"""Framework-independent local NMR simulation library (nmr_engine)."""

from .config import NMRConfig, PredictorMode
from .engine import MoleculeValidationError, NMREngine
from .predictors import (
    HOSEShiftPredictor,
    HybridShiftPredictor,
    IncrementShiftPredictor,
    MLShiftPredictor,
    ShiftEstimate,
    ShiftPredictorInterface,
)
from .schemas import (
    AtomRecord,
    ConformerSummary,
    CouplingOverride,
    CouplingRecord,
    ExperimentType,
    LineshapeType,
    MoleculeSummary,
    MultipletSignal,
    NMRSimulationRequest,
    NMRSimulationResult,
    ShiftOverride,
    ShiftPredictionRecord,
    SimulationMetadata,
    SolventKey,
    SolventPeakInfo,
    SpectrumData,
    SpinClusterInfo,
)
from .solvents import SOLVENTS, SolventSpec
from .spectrum import export_jcamp_dx

__all__ = [
    "AtomRecord",
    "ConformerSummary",
    "CouplingOverride",
    "CouplingRecord",
    "ExperimentType",
    "HOSEShiftPredictor",
    "HybridShiftPredictor",
    "IncrementShiftPredictor",
    "LineshapeType",
    "MLShiftPredictor",
    "MoleculeSummary",
    "MoleculeValidationError",
    "MultipletSignal",
    "NMRConfig",
    "NMREngine",
    "NMRSimulationRequest",
    "NMRSimulationResult",
    "PredictorMode",
    "SOLVENTS",
    "ShiftEstimate",
    "ShiftOverride",
    "ShiftPredictionRecord",
    "ShiftPredictorInterface",
    "SimulationMetadata",
    "SolventKey",
    "SolventPeakInfo",
    "SolventSpec",
    "SpectrumData",
    "SpinClusterInfo",
    "export_jcamp_dx",
]
