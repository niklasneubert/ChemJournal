"""Versioned, persistence-agnostic Pydantic v2 data contracts (schema_version='1.0')."""

from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field

SolventKey = Literal[
    "CDCl3",
    "DMSO-d6",
    "CD3OD",
    "D2O",
    "Aceton-d6",
    "Benzol-d6",
    "CD2Cl2",
    "CD3CN",
]

ExperimentType = Literal["1H", "13C", "DEPT-135", "COSY", "HSQC", "HMBC"]
LineshapeType = Literal["lorentzian", "gaussian", "voigt"]


class ShiftOverride(BaseModel):
    """Manual user override for an individual atom or equivalence group."""

    atom_idx: int
    delta_ppm: float


class CouplingOverride(BaseModel):
    """Manual user override for a scalar coupling constant between two atoms (Hz)."""

    atom_i: int
    atom_j: int
    j_hz: float


class NMRSimulationRequest(BaseModel):
    """Input payload for simulating ¹H, ¹³C{¹H}, or DEPT-135 NMR spectra."""

    molfile: str | None = Field(
        default=None,
        description="MDL Molfile V2000 or V3000 preserving drawn atom indices.",
    )
    smiles: str | None = Field(
        default=None,
        description="SMILES string used when molfile is not provided.",
    )
    inchi: str | None = Field(
        default=None,
        description="InChI string used when neither molfile nor smiles is provided.",
    )

    experiment: ExperimentType = "1H"
    solvent: SolventKey = "CDCl3"
    frequency_mhz: float = Field(default=400.0, ge=40.0, le=1200.0)
    fwhm_hz: float = Field(default=0.8, ge=0.05, le=20.0)
    lineshape: LineshapeType = "lorentzian"
    voigt_gaussian_fraction: float = Field(default=0.25, ge=0.0, le=1.0)
    num_points: int = Field(default=32768, ge=4096, le=65536)

    ppm_min: float | None = None
    ppm_max: float | None = None

    d2o_shake: bool = False
    include_solvent_peaks: bool = True
    noise_level: float = Field(default=0.0, ge=0.0, le=0.05)
    exchange_broadening_hz: float = Field(default=4.5, ge=0.5, le=30.0)
    couple_exchangeable_in_dmso: bool = False

    shift_overrides: list[ShiftOverride] = Field(default_factory=list)
    coupling_overrides: list[CouplingOverride] = Field(default_factory=list)


class AtomRecord(BaseModel):
    """Persistent atom metadata bridging frontend drawing indices and RDKit indices."""

    atom_idx: int
    molfile_atom_idx: int | None
    heavy_atom_idx: int
    element: str
    atom_label: str
    formal_charge: int = 0
    isotope: int = 0
    attached_h_count: int = 0
    symmetry_class: int
    is_aromatic: bool = False
    is_exchangeable_h: bool = False
    is_diastereotopic: bool = False
    chiral_descriptor: str | None = None


class ShiftPredictionRecord(BaseModel):
    """Predicted chemical shift and provenance for an NMR-active atom."""

    atom_idx: int
    heavy_atom_idx: int
    element: str
    symmetry_class: int
    delta_ppm: float
    base_delta_ppm: float
    anisotropy_correction_ppm: float = 0.0
    solvent_correction_ppm: float = 0.0
    std_dev_ppm: float | None = None
    source: Literal["hose", "ml", "hybrid", "increment", "override"]
    hose_radius_matched: int | None = None
    hose_sample_count: int = 0
    confidence: float = Field(ge=0.0, le=1.0)
    is_exchangeable: bool = False
    is_suppressed_by_d2o: bool = False
    is_diastereotopic: bool = False
    ch_multiplicity_13c: Literal["CH3", "CH2", "CH", "C"] | None = None


class CouplingRecord(BaseModel):
    """Non-zero scalar coupling constant J_ij (Hz) in the molecular spin network."""

    atom_i: int
    atom_j: int
    heavy_i: int
    heavy_j: int
    element_i: str
    element_j: str
    j_hz: float
    bond_distance: int
    mechanism: str
    is_override: bool = False


class SpinClusterInfo(BaseModel):
    """Diagnostic metadata for one QM spin cluster."""

    cluster_id: int
    atom_indices: list[int]
    effective_spin_count: int
    max_mz_block_dim: int
    was_subclustered: bool = False
    dropped_edges: list[tuple[int, int, float]] = Field(default_factory=list)


class MultipletSignal(BaseModel):
    """Analyzed NMR signal / multiplet with bidirectional atom mapping."""

    signal_id: str
    nucleus: Literal["1H", "13C"]
    delta_ppm: float
    delta_range_ppm: tuple[float, float]
    multiplicity: str
    j_values_hz: list[float]
    integral: float
    proton_count: int
    atom_indices: list[int]
    heavy_atom_indices: list[int]
    symmetry_classes: list[int]
    assignment_label: str
    dept_sign: Literal[1, -1, 0] = 1
    is_second_order: bool = False
    is_exchangeable: bool = False
    is_solvent_peak: bool = False


class SolventPeakInfo(BaseModel):
    """Solvent residual peak included in the rendered spectrum."""

    name: str
    delta_ppm: float
    multiplicity: str
    j_hd_or_cd_hz: float
    line_count: int


class CrossPeak2D(BaseModel):
    """Single 2D NMR correlation cross peak (or COSY diagonal peak)."""

    peak_id: str
    experiment: Literal["COSY", "HSQC", "HMBC"]
    f2_ppm: float
    f1_ppm: float
    f2_atom_indices: list[int]
    f1_atom_indices: list[int]
    f2_label: str
    f1_label: str
    intensity: float
    phase: Literal[1, -1] = 1
    coupling_hz: float | None = None
    bond_distance: int
    is_diagonal: bool = False


class SpectrumData(BaseModel):
    """1D spectral trace, integrals, and peak positions."""

    experiment: ExperimentType
    nucleus: Literal["1H", "13C"]
    larmor_frequency_mhz: float
    ppm_axis: list[float]
    intensities: list[float]
    integral_curve: list[float]
    ppm_min: float
    ppm_max: float
    total_integral: float


class ConformerSummary(BaseModel):
    """3D conformer ensemble statistics."""

    num_generated: int
    num_retained: int
    force_field: str
    lowest_energy_kcal_mol: float
    boltzmann_weights: list[float]
    temperature_kelvin: float


class SimulationMetadata(BaseModel):
    """Deterministic provenance, timings, and scientific transparency flags."""

    schema_version: Literal["1.0"] = "1.0"
    engine_version: str = "1.0.0"
    predictor_backend: str
    hose_db_available: bool
    ml_model_available: bool
    used_subclustering: bool = False
    approximations: list[str] = Field(default_factory=list)
    warnings: list[str] = Field(default_factory=list)
    elapsed_ms: float
    cache_hit_conformers: bool = False
    fragment_count: int = 1


class MoleculeSummary(BaseModel):
    """Standardized molecular identity and persistent atom tables."""

    smiles: str
    canonical_smiles: str
    inchi: str
    inchi_key: str
    molecular_formula: str
    exact_mass: float
    molfile_v2000: str
    num_heavy_atoms: int
    num_total_atoms: int
    atoms: list[AtomRecord]


class NMRSimulationResult(BaseModel):
    """Complete JSON-serializable NMR simulation result (schema_version='1.0')."""

    schema_version: Literal["1.0"] = "1.0"
    request: NMRSimulationRequest
    molecule: MoleculeSummary
    conformers: ConformerSummary
    shifts: list[ShiftPredictionRecord]
    couplings: list[CouplingRecord]
    spin_clusters: list[SpinClusterInfo]
    multiplets: list[MultipletSignal]
    solvent_peaks: list[SolventPeakInfo]
    spectrum: SpectrumData
    cross_peaks: list[CrossPeak2D] = Field(default_factory=list)
    f1_nucleus: Literal["1H", "13C"] | None = None
    f1_ppm_min: float | None = None
    f1_ppm_max: float | None = None
    f1_multiplets: list[MultipletSignal] = Field(default_factory=list)
    experimental_text: str
    chemjournal_data_text: str
    metadata: SimulationMetadata
