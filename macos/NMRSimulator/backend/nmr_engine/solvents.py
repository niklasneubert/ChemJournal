"""Solvent residual NMR constants, multiplicities, and shift corrections (Gottlieb et al. 1997)."""

from __future__ import annotations

from dataclasses import dataclass

from .schemas import SolventKey


@dataclass(frozen=True)
class SolventSpec:
    """Reference NMR parameters for common deuterated solvents (Fulmer / Gottlieb et al., JOC 1997)."""

    key: SolventKey
    display_name: str
    formula: str
    # Residual ¹H signal(s)
    h1_peaks: tuple[tuple[float, str, float, int, str], ...]
    # Residual ¹³C signal(s): (delta_ppm, multiplicity, 1J_CD_hz, line_count, label)
    c13_peaks: tuple[tuple[float, str, float, int, str], ...]
    # Typical H2O/HOD impurity position in ¹H NMR
    water_h1_ppm: float
    # Whether solvent undergoes rapid protic exchange with OH/NH/COOH
    is_protic_deuterated: bool
    # Empirical ¹H chemical shift offset relative to CDCl3 (for OH/NH/polar groups)
    h1_polar_offset_ppm: float
    h1_aromatic_offset_ppm: float
    c13_carbonyl_offset_ppm: float
    # Relative Larmor frequency ratio gamma_13C / gamma_1H
    c13_freq_ratio: float = 0.25144953


SOLVENTS: dict[SolventKey, SolventSpec] = {
    "CDCl3": SolventSpec(
        key="CDCl3",
        display_name="Chloroform-d (CDCl₃)",
        formula="CDCl3",
        h1_peaks=((7.26, "s", 0.0, 1, "CHCl₃"),),
        c13_peaks=((77.16, "t", 32.0, 3, "CDCl₃"),),
        water_h1_ppm=1.56,
        is_protic_deuterated=False,
        h1_polar_offset_ppm=0.0,
        h1_aromatic_offset_ppm=0.0,
        c13_carbonyl_offset_ppm=0.0,
    ),
    "DMSO-d6": SolventSpec(
        key="DMSO-d6",
        display_name="Dimethylsulfoxid-d₆ (DMSO-d₆)",
        formula="(CD3)2SO",
        # CHD2-SO-CD3: quintet (1:2:3:2:1) with 2J_HD = 1.9 Hz
        h1_peaks=((2.50, "quin", 1.9, 5, "DMSO-d₅"),),
        # Septet (1:3:6:7:6:3:1) with 1J_CD = 21.0 Hz
        c13_peaks=((39.52, "sept", 21.0, 7, "DMSO-d₆"),),
        water_h1_ppm=3.33,
        is_protic_deuterated=False,
        # DMSO is strong H-bond acceptor: deshields OH/NH strongly (+1.5..+2.8 ppm)
        h1_polar_offset_ppm=1.65,
        h1_aromatic_offset_ppm=0.06,
        c13_carbonyl_offset_ppm=0.45,
    ),
    "CD3OD": SolventSpec(
        key="CD3OD",
        display_name="Methanol-d₄ (CD₃OD)",
        formula="CD3OD",
        # CHD2OD quintet (1:2:3:2:1) with 2J_HD = 1.7 Hz; residual HOD/MeOH-d3 OH at 4.87
        h1_peaks=((3.31, "quin", 1.7, 5, "CHD₂OD"), (4.87, "s", 0.0, 1, "HOD / MeOH")),
        c13_peaks=((49.00, "sept", 21.4, 7, "CD₃OD"),),
        water_h1_ppm=4.87,
        is_protic_deuterated=True,
        h1_polar_offset_ppm=0.35,
        h1_aromatic_offset_ppm=0.02,
        c13_carbonyl_offset_ppm=0.60,
    ),
    "D2O": SolventSpec(
        key="D2O",
        display_name="Deuteriumoxid (D₂O)",
        formula="D2O",
        h1_peaks=((4.79, "s", 0.0, 1, "HDO"),),
        c13_peaks=(),
        water_h1_ppm=4.79,
        is_protic_deuterated=True,
        h1_polar_offset_ppm=0.40,
        h1_aromatic_offset_ppm=-0.04,
        c13_carbonyl_offset_ppm=1.20,
    ),
    "Aceton-d6": SolventSpec(
        key="Aceton-d6",
        display_name="Aceton-d₆ ((CD₃)₂CO)",
        formula="(CD3)2CO",
        h1_peaks=((2.05, "quin", 2.2, 5, "Aceton-d₅"),),
        c13_peaks=((29.84, "sept", 19.4, 7, "CD₃ (Aceton-d₆)"), (206.26, "s", 0.0, 1, "C=O (Aceton-d₆)")),
        water_h1_ppm=2.84,
        is_protic_deuterated=False,
        h1_polar_offset_ppm=0.80,
        h1_aromatic_offset_ppm=0.04,
        c13_carbonyl_offset_ppm=0.25,
    ),
    "Benzol-d6": SolventSpec(
        key="Benzol-d6",
        display_name="Benzol-d₆ (C₆D₆)",
        formula="C6D6",
        h1_peaks=((7.16, "s", 0.0, 1, "C₆D₅H"),),
        c13_peaks=((128.06, "t", 24.3, 3, "C₆D₆"),),
        water_h1_ppm=0.40,
        is_protic_deuterated=False,
        # ASIS (aromatic solvent-induced shift): mild upfield shielding on polar aliphatics
        h1_polar_offset_ppm=-0.25,
        h1_aromatic_offset_ppm=-0.12,
        c13_carbonyl_offset_ppm=-0.30,
    ),
    "CD2Cl2": SolventSpec(
        key="CD2Cl2",
        display_name="Dichlormethan-d₂ (CD₂Cl₂)",
        formula="CD2Cl2",
        h1_peaks=((5.32, "t", 1.1, 3, "CHDCl₂"),),
        c13_peaks=((53.84, "quin", 27.2, 5, "CD₂Cl₂"),),
        water_h1_ppm=1.52,
        is_protic_deuterated=False,
        h1_polar_offset_ppm=-0.05,
        h1_aromatic_offset_ppm=0.01,
        c13_carbonyl_offset_ppm=-0.10,
    ),
    "CD3CN": SolventSpec(
        key="CD3CN",
        display_name="Acetonitril-d₃ (CD₃CN)",
        formula="CD3CN",
        h1_peaks=((1.94, "quin", 2.5, 5, "CHD₂CN"),),
        c13_peaks=((1.32, "sept", 21.0, 7, "CD₃CN"), (118.26, "s", 0.0, 1, "CN (CD₃CN)")),
        water_h1_ppm=2.13,
        is_protic_deuterated=False,
        h1_polar_offset_ppm=0.45,
        h1_aromatic_offset_ppm=0.03,
        c13_carbonyl_offset_ppm=0.30,
    ),
}


def normalize_nmrshiftdb_solvent(raw_solvent: str) -> SolventKey | None:
    """Map an NMRShiftDB2 solvent description string onto canonical ``SolventKey``."""
    s = raw_solvent.lower()
    if "cdcl3" in s or "chloroform" in s:
        return "CDCl3"
    if "dmso" in s or "dimethylsulphoxide" in s or "dimethylsulfoxide" in s:
        return "DMSO-d6"
    if "cd3od" in s or "methanol" in s:
        return "CD3OD"
    if "d2o" in s or "water" in s or "deuterium oxide" in s:
        return "D2O"
    if "acetone" in s or "aceton" in s or "(cd3)2co" in s:
        return "Aceton-d6"
    if "benzene" in s or "benzol" in s or "c6d6" in s:
        return "Benzol-d6"
    if "cd2cl2" in s or "dichloromethane" in s or "methylene chloride" in s:
        return "CD2Cl2"
    if "cd3cn" in s or "acetonitrile" in s:
        return "CD3CN"
    return None
