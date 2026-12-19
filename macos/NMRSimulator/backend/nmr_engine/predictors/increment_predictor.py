"""Empirical multi-parameter additivity / increment shift predictor for ¹H and ¹³C NMR."""

from __future__ import annotations

from typing import Literal

from rdkit import Chem
from rdkit.Chem import rdPartialCharges

from ..conformers import ConformerEnsemble
from ..molecule import PreparedMolecule
from ..schemas import SolventKey
from ..solvents import SOLVENTS
from .base import ShiftEstimate, ShiftPredictorInterface

# Shoolery / Pretsch alpha and beta increments for ¹H aliphatic CHn
_H1_ALPHA_INC: dict[str, float] = {
    "C_sp3": 0.45,
    "C_ar": 1.25,
    "C_alkene": 1.08,
    "C_carbonyl": 1.45,
    "C_ester": 1.35,
    "C_nitrile": 1.65,
    "C_alkyne": 1.40,
    "O_alcohol": 2.75,
    "O_ether": 2.65,
    "O_ester": 3.15,
    "N_amine": 1.55,
    "N_amide": 2.35,
    "N_het_ar": 2.55,
    "N_nitro": 3.40,
    "F": 3.40,
    "Cl": 2.53,
    "Br": 2.33,
    "I": 2.19,
    "S": 1.65,
    "S_sulfoxide": 2.15,
    "S_sulfonium": 2.65,
    "P": 1.10,
    "Si": -0.75,
    "B": 0.10,
}

_H1_BETA_INC: dict[str, float] = {
    "C_sp3": 0.12,
    "C_ar": 0.30,
    "C_alkene": 0.25,
    "C_carbonyl": 0.32,
    "C_ester": 0.30,
    "O_alcohol": 0.42,
    "O_ether": 0.40,
    "O_ester": 0.55,
    "N_amine": 0.25,
    "N_amide": 0.38,
    "N_het_ar": 0.35,
    "N_nitro": 0.72,
    "F": 0.65,
    "Cl": 0.58,
    "Br": 0.65,
    "I": 0.62,
    "S": 0.35,
    "S_sulfoxide": 0.45,
    "S_sulfonium": 0.55,
}

# Aromatic ¹H increments relative to benzene (7.27 ppm) for (ortho, meta, para)
_AR_H1_INC: dict[str, tuple[float, float, float]] = {
    "C_sp3": (-0.18, -0.10, -0.18),
    "C_ar": (0.30, 0.12, 0.05),
    "C_alkene": (0.12, 0.04, -0.02),
    "C_carbonyl": (0.68, 0.18, 0.28),
    "C_ester": (0.72, 0.16, 0.25),
    "C_nitrile": (0.36, 0.18, 0.28),
    "O_alcohol": (-0.52, -0.14, -0.40),
    "O_ether": (-0.46, -0.10, -0.41),
    "O_ester": (-0.18, 0.06, -0.06),
    "N_amine": (-0.75, -0.25, -0.65),
    "N_amide": (0.22, -0.04, -0.22),
    "N_het_ar": (0.15, 0.05, -0.05),
    "N_nitro": (0.95, 0.26, 0.38),
    "F": (-0.28, 0.02, -0.20),
    "Cl": (0.03, -0.02, -0.09),
    "Br": (0.18, -0.08, -0.04),
    "I": (0.38, -0.22, -0.01),
    "S": (-0.05, -0.05, -0.12),
    "S_sulfoxide": (0.55, 0.20, 0.22),
    "S_sulfonium": (0.85, 0.25, 0.28),
}

# Aromatic ¹³C increments relative to benzene (128.5 ppm) for (ipso, ortho, meta, para)
_AR_C13_INC: dict[str, tuple[float, float, float, float]] = {
    "C_sp3": (9.2, 0.7, -0.1, -3.1),
    "C_ar": (13.0, -1.1, 0.4, -1.1),
    "C_alkene": (9.5, -2.0, 0.2, -0.5),
    "C_carbonyl": (9.1, 0.1, 0.0, 4.2),
    "C_ester": (2.1, 1.0, 0.0, 4.5),
    "C_nitrile": (-15.4, 3.6, 0.6, 3.9),
    "O_alcohol": (26.9, -12.7, 1.4, -7.3),
    "O_ether": (31.4, -14.4, 1.0, -7.7),
    "O_ester": (23.0, -6.4, 1.3, -2.3),
    "N_amine": (18.0, -13.3, 0.9, -9.8),
    "N_amide": (11.1, -9.9, 0.2, -5.6),
    "N_nitro": (20.0, -4.8, 0.9, 5.8),
    "F": (34.8, -12.9, 1.4, -4.5),
    "Cl": (6.2, 0.4, 1.3, -1.9),
    "Br": (-5.5, 3.4, 1.7, -1.6),
    "I": (-32.2, 9.9, 2.6, -1.4),
    "S": (10.2, -1.0, 0.4, -3.2),
}

# ¹³C aliphatic alpha and beta substituent increments relative to methane/sp3 base
_C13_ALPHA_INC: dict[str, float] = {
    "C_sp3": 9.1,
    "C_ar": 22.1,
    "C_alkene": 20.5,
    "C_carbonyl": 28.0,
    "C_ester": 21.0,
    "C_nitrile": 14.5,
    "C_alkyne": 15.0,
    "O_alcohol": 48.0,
    "O_ether": 57.5,
    "O_ester": 52.0,
    "N_amine": 28.5,
    "N_amide": 29.0,
    "N_nitro": 63.0,
    "F": 68.0,
    "Cl": 31.0,
    "Br": 20.0,
    "I": -6.0,
    "S": 18.0,
    "P": 14.0,
    "Si": -2.5,
}


def _classify_group(atom: Chem.Atom, parent_idx: int | None = None) -> str:
    """Classify a heavy atom into a chemical substituent category."""
    sym = atom.GetSymbol()
    if sym in {"F", "Cl", "Br", "I", "Si", "B"}:
        return sym
    if sym == "P":
        return "P"
    if sym == "S":
        has_o = any(
            nb.GetSymbol() == "O"
            and (
                nb.GetFormalCharge() < 0
                or any(
                    b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(atom).GetIdx() == nb.GetIdx()
                    for b in atom.GetBonds()
                )
            )
            for nb in atom.GetNeighbors()
        )
        if has_o:
            return "S_sulfoxide"
        if atom.GetFormalCharge() > 0:
            return "S_sulfonium"
        return "S"
    if sym == "O":
        for nb in atom.GetNeighbors():
            if nb.GetIdx() == parent_idx:
                continue
            if nb.GetSymbol() == "C":
                # Check if attached to carbonyl carbon -> ester/carboxyl oxygen
                for b in nb.GetBonds():
                    other = b.GetOtherAtom(nb)
                    if other.GetSymbol() == "O" and b.GetBondType() == Chem.BondType.DOUBLE:
                        return "O_ester"
        if atom.GetTotalNumHs() > 0:
            return "O_alcohol"
        return "O_ether"
    if sym == "N":
        if atom.GetIsAromatic():
            return "N_het_ar"
        for nb in atom.GetNeighbors():
            if nb.GetSymbol() == "O" and any(
                b.GetBondType() == Chem.BondType.DOUBLE for b in nb.GetBonds()
            ):
                return "N_nitro"
            if nb.GetSymbol() == "C":
                for b in nb.GetBonds():
                    other = b.GetOtherAtom(nb)
                    if other.GetSymbol() == "O" and b.GetBondType() == Chem.BondType.DOUBLE:
                        return "N_amide"
        return "N_amine"
    if sym == "C":
        if atom.GetIsAromatic():
            return "C_ar"
        for b in atom.GetBonds():
            other = b.GetOtherAtom(atom)
            if b.GetBondType() == Chem.BondType.TRIPLE:
                if other.GetSymbol() == "N":
                    return "C_nitrile"
                return "C_alkyne"
            if b.GetBondType() == Chem.BondType.DOUBLE:
                if other.GetSymbol() == "O":
                    # Distinguish ketone/aldehyde vs ester/acid/amide
                    has_hetero = any(
                        n.GetSymbol() in {"O", "N"} and n.GetIdx() != other.GetIdx()
                        for n in atom.GetNeighbors()
                    )
                    return "C_ester" if has_hetero else "C_carbonyl"
                if other.GetSymbol() == "C":
                    return "C_alkene"
                if other.GetSymbol() == "N":
                    return "C_carbonyl"
        return "C_sp3"
    return "C_sp3"


def _bfs_distances(mol: Chem.Mol, start_idx: int, max_dist: int = 4) -> dict[int, int]:
    """Shortest topological bond distances on heavy graph up to max_dist."""
    dists = {start_idx: 0}
    queue = [start_idx]
    for cur in queue:
        d = dists[cur]
        if d >= max_dist:
            continue
        for nb in mol.GetAtomWithIdx(cur).GetNeighbors():
            if nb.GetSymbol() == "H":
                continue
            nidx = nb.GetIdx()
            if nidx not in dists:
                dists[nidx] = d + 1
                queue.append(nidx)
    return dists


def _predict_h1_for_heavy(mol_h: Chem.Mol, heavy_idx: int, solvent: SolventKey) -> float:
    """Estimate baseline ¹H shift (ppm) for protons attached to heavy atom ``heavy_idx``."""
    atom = mol_h.GetAtomWithIdx(heavy_idx)
    sym = atom.GetSymbol()
    sol = SOLVENTS[solvent]

    # Exchangeable OH / NH / SH protons
    if sym == "O":
        is_carboxyl = any(
            nb.GetSymbol() == "C"
            and any(
                b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(nb).GetSymbol() == "O"
                for b in nb.GetBonds()
            )
            for nb in atom.GetNeighbors()
        )
        if is_carboxyl:
            return 11.4 + (0.6 if solvent == "DMSO-d6" else 0.0)
        is_phenol = any(nb.GetIsAromatic() for nb in atom.GetNeighbors())
        if is_phenol:
            return 5.4 + sol.h1_polar_offset_ppm
        return 2.1 + sol.h1_polar_offset_ppm * 0.85

    if sym == "N":
        is_amide = any(
            nb.GetSymbol() == "C"
            and any(
                b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(nb).GetSymbol() == "O"
                for b in nb.GetBonds()
            )
            for nb in atom.GetNeighbors()
        )
        if is_amide:
            return 6.8 + sol.h1_polar_offset_ppm * 0.7
        if any(nb.GetIsAromatic() for nb in atom.GetNeighbors()):
            return 3.8 + sol.h1_polar_offset_ppm * 0.65
        return 1.5 + sol.h1_polar_offset_ppm * 0.6

    if sym == "S":
        return 1.6 + sol.h1_polar_offset_ppm * 0.4

    if sym != "C":
        return 2.0

    # Carbon-bound ¹H
    heavy_nbs = [n for n in atom.GetNeighbors() if n.GetSymbol() != "H"]

    # Aromatic C-H
    if atom.GetIsAromatic():
        base = 7.27 + sol.h1_aromatic_offset_ppm
        # Heteroatom in aromatic ring (pyridine, pyrrole, furan, thiophene)
        ring_info = mol_h.GetRingInfo()
        rings = [r for r in ring_info.AtomRings() if heavy_idx in r]
        if rings:
            ring = rings[0]
            ring_len = len(ring)
            pos = ring.index(heavy_idx)
            for other_pos, other_idx in enumerate(ring):
                if other_idx == heavy_idx:
                    continue
                ring_dist = min((pos - other_pos) % ring_len, (other_pos - pos) % ring_len)
                o_sym = mol_h.GetAtomWithIdx(other_idx).GetSymbol()
                if o_sym == "N" and ring_len == 6:
                    base += {1: 1.30, 2: -0.05, 3: 0.40}.get(ring_dist, 0.0)
                elif o_sym == "O" and ring_len == 5:
                    base += {1: 0.15, 2: -0.90}.get(ring_dist, 0.0)
                elif o_sym == "S" and ring_len == 5:
                    base += {1: 0.02, 2: -0.18}.get(ring_dist, 0.0)
                elif o_sym == "N" and ring_len == 5:
                    base += {1: -0.55, 2: -1.05}.get(ring_dist, 0.0)
        dists = _bfs_distances(mol_h, heavy_idx, max_dist=4)
        for other_idx, dist in dists.items():
            if other_idx == heavy_idx:
                continue
            other = mol_h.GetAtomWithIdx(other_idx)
            if not other.GetIsAromatic():
                continue
            # Check exocyclic substituents attached directly to aromatic ring atom other_idx
            for sub in other.GetNeighbors():
                if sub.GetSymbol() == "H" or sub.GetIsAromatic():
                    continue
                grp = _classify_group(sub, other_idx)
                inc = _AR_H1_INC.get(grp)
                if inc is not None and dist in (1, 2, 3):
                    base += inc[dist - 1]
        return float(max(5.5, min(9.8, base)))

    # Aldehyde C(=O)H
    if atom.GetHybridization() == Chem.HybridizationType.SP2:
        has_co = any(
            b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(atom).GetSymbol() == "O"
            for b in atom.GetBonds()
        )
        if has_co:
            is_ester = any(n.GetSymbol() == "O" and n.GetIdx() != heavy_idx for n in heavy_nbs if any(
                b.GetBondType() == Chem.BondType.SINGLE for b in atom.GetBonds() if b.GetOtherAtomIdx(heavy_idx) == n.GetIdx()
            ))
            return 8.05 if is_ester else 9.75

        # Alkene C=C-H (base 5.25 ppm)
        shift = 5.25
        for b in atom.GetBonds():
            nb = b.GetOtherAtom(atom)
            if nb.GetSymbol() == "H":
                continue
            grp = _classify_group(nb, heavy_idx)
            if b.GetBondType() == Chem.BondType.SINGLE:
                shift += {
                    "C_sp3": 0.45,
                    "C_ar": 1.38,
                    "C_alkene": 1.00,
                    "C_carbonyl": 1.05,
                    "C_ester": 0.80,
                    "O_ether": 1.22,
                    "O_ester": 2.11,
                    "N_amine": 0.80,
                    "Cl": 1.08,
                    "Br": 1.07,
                    "F": 1.54,
                }.get(grp, 0.35)
            elif b.GetBondType() == Chem.BondType.DOUBLE and nb.GetSymbol() == "C":
                for sub in nb.GetNeighbors():
                    if sub.GetIdx() == heavy_idx or sub.GetSymbol() == "H":
                        continue
                    sub_grp = _classify_group(sub, nb.GetIdx())
                    shift += {
                        "C_sp3": -0.25,
                        "C_ar": 0.42,
                        "C_alkene": 0.30,
                        "C_carbonyl": 0.90,
                        "C_ester": 0.65,
                        "O_ether": -1.10,
                        "O_ester": -0.35,
                        "Cl": 0.15,
                        "Br": 0.45,
                    }.get(sub_grp, 0.0)
        return float(max(3.8, min(8.8, shift)))

    # Alkyne C#C-H
    if atom.GetHybridization() == Chem.HybridizationType.SP:
        return 2.45

    # Aliphatic sp3 C-H (Shoolery / Curphy-Morrison base + alpha/beta increments)
    n_hs = atom.GetTotalNumHs(includeNeighbors=True)
    # Base shifts for CH3 (0.88), CH2 (1.25), CH (1.50) adjusted when substituted
    if n_hs == 3:
        shift = 0.35
    elif n_hs == 2:
        shift = 0.50
    else:
        shift = 0.72

    alpha_sum = 0.0
    for nb in heavy_nbs:
        grp = _classify_group(nb, heavy_idx)
        alpha_sum += _H1_ALPHA_INC.get(grp, 0.45)
        for nb2 in nb.GetNeighbors():
            if nb2.GetIdx() == heavy_idx or nb2.GetSymbol() == "H":
                continue
            grp2 = _classify_group(nb2, nb.GetIdx())
            shift += _H1_BETA_INC.get(grp2, 0.10) * 0.45

    # Dampen multi-substitution non-additivity (Curphy-Morrison)
    if len(heavy_nbs) >= 2:
        alpha_sum *= 0.92 if len(heavy_nbs) == 2 else 0.85
    shift += alpha_sum

    # Ring strain adjustment for cyclopropane / epoxide
    ring_info = mol_h.GetRingInfo()
    ring_sizes = ring_info.AtomRingSizes(heavy_idx)
    if 3 in ring_sizes:
        shift -= 0.70

    return float(max(0.1, min(7.5, shift)))


def _predict_c13_for_carbon(mol_h: Chem.Mol, c_idx: int, solvent: SolventKey) -> float:
    """Estimate baseline ¹³C shift (ppm) using Grant-Paul / aromatic / carbonyl additivity."""
    atom = mol_h.GetAtomWithIdx(c_idx)
    sol = SOLVENTS[solvent]
    heavy_nbs = [n for n in atom.GetNeighbors() if n.GetSymbol() != "H"]

    # Aromatic carbon
    if atom.GetIsAromatic():
        base = 128.5
        ring_info = mol_h.GetRingInfo()
        rings = [r for r in ring_info.AtomRings() if c_idx in r]
        if rings:
            ring = rings[0]
            ring_len = len(ring)
            pos = ring.index(c_idx)
            for other_pos, other_idx in enumerate(ring):
                if other_idx == c_idx:
                    continue
                ring_dist = min((pos - other_pos) % ring_len, (other_pos - pos) % ring_len)
                o_sym = mol_h.GetAtomWithIdx(other_idx).GetSymbol()
                if o_sym == "N" and ring_len == 6:
                    base += {1: 21.3, 2: -4.8, 3: 7.5}.get(ring_dist, 0.0)
                elif o_sym == "O" and ring_len == 5:
                    base += {1: 14.0, 2: -19.0}.get(ring_dist, 0.0)
                elif o_sym == "S" and ring_len == 5:
                    base += {1: -3.5, 2: -1.5}.get(ring_dist, 0.0)
                elif o_sym == "N" and ring_len == 5:
                    base += {1: -10.5, 2: -21.0}.get(ring_dist, 0.0)
        dists = _bfs_distances(mol_h, c_idx, max_dist=4)
        for other_idx, dist in dists.items():
            other = mol_h.GetAtomWithIdx(other_idx)
            if not other.GetIsAromatic():
                continue
            for sub in other.GetNeighbors():
                if sub.GetSymbol() == "H" or sub.GetIsAromatic():
                    continue
                grp = _classify_group(sub, other_idx)
                inc = _AR_C13_INC.get(grp)
                if inc is not None and dist <= 3:
                    base += inc[dist]
        return float(max(90.0, min(178.0, base)))

    # Carbonyl / Imine / Alkene / sp2 carbon
    if atom.GetHybridization() == Chem.HybridizationType.SP2:
        dbl_o = any(
            b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(atom).GetSymbol() == "O"
            for b in atom.GetBonds()
        )
        if dbl_o:
            n_hetero = sum(1 for n in heavy_nbs if n.GetSymbol() in {"O", "N", "S", "Cl"})
            if n_hetero >= 1:
                if any(n.GetSymbol() == "N" for n in heavy_nbs):
                    return 170.5 + sol.c13_carbonyl_offset_ppm
                return 173.0 + sol.c13_carbonyl_offset_ppm
            n_hs = atom.GetTotalNumHs(includeNeighbors=True)
            if n_hs >= 1:
                return 198.0 + sol.c13_carbonyl_offset_ppm
            return 207.0 + sol.c13_carbonyl_offset_ppm

        dbl_n = any(
            b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(atom).GetSymbol() == "N"
            for b in atom.GetBonds()
        )
        if dbl_n:
            return 158.0

        # Alkene C=C
        shift = 123.3
        for b in atom.GetBonds():
            nb = b.GetOtherAtom(atom)
            if nb.GetSymbol() == "H":
                continue
            grp = _classify_group(nb, c_idx)
            if b.GetBondType() == Chem.BondType.SINGLE:
                shift += {
                    "C_sp3": 10.6,
                    "C_ar": 12.5,
                    "C_alkene": 13.6,
                    "C_carbonyl": 15.0,
                    "C_ester": 5.5,
                    "O_ether": 29.0,
                    "O_ester": 18.0,
                    "Cl": 2.6,
                    "Br": -7.9,
                }.get(grp, 6.0)
            elif b.GetBondType() == Chem.BondType.DOUBLE and nb.GetSymbol() == "C":
                for sub in nb.GetNeighbors():
                    if sub.GetIdx() == c_idx or sub.GetSymbol() == "H":
                        continue
                    sub_grp = _classify_group(sub, nb.GetIdx())
                    shift += {
                        "C_sp3": -7.9,
                        "C_ar": -11.0,
                        "C_carbonyl": 6.0,
                        "C_ester": 4.0,
                        "O_ether": -39.0,
                        "O_ester": -27.0,
                        "Cl": -6.1,
                    }.get(sub_grp, -4.0)
        return float(max(75.0, min(168.0, shift)))

    # sp carbon (alkyne, nitrile)
    if atom.GetHybridization() == Chem.HybridizationType.SP:
        if any(n.GetSymbol() == "N" for n in heavy_nbs):
            return 118.0
        n_hs = atom.GetTotalNumHs(includeNeighbors=True)
        return 71.0 if n_hs > 0 else 81.5

    # sp3 aliphatic carbon (Grant & Paul + heteroatoms)
    shift = -2.3
    for nb in heavy_nbs:
        grp = _classify_group(nb, c_idx)
        shift += _C13_ALPHA_INC.get(grp, 9.1)
        for nb2 in nb.GetNeighbors():
            if nb2.GetIdx() == c_idx or nb2.GetSymbol() == "H":
                continue
            grp2 = _classify_group(nb2, nb.GetIdx())
            if grp2 == "C_sp3":
                shift += 9.4
            elif grp2 in {"O_alcohol", "O_ether", "O_ester"}:
                shift += 10.0
            elif grp2 in {"N_amine", "N_amide"}:
                shift += 11.0
            elif grp2 in {"F", "Cl", "Br"}:
                shift += 10.5
            else:
                shift += 7.5
            for nb3 in nb2.GetNeighbors():
                if nb3.GetIdx() == nb.GetIdx() or nb3.GetSymbol() == "H":
                    continue
                shift -= 2.2  # gamma-gauche steric shielding

    # Steric crowding damping
    if len(heavy_nbs) >= 3:
        shift -= 3.5 * (len(heavy_nbs) - 2)

    return float(max(-5.0, min(125.0, shift)))


class IncrementShiftPredictor(ShiftPredictorInterface):
    """Rule- and increment-based shift predictor (fallback for sparse/novel motifs)."""

    @property
    def name(self) -> str:
        return "additivity-increment"

    def is_available(self) -> bool:
        return True

    def predict(
        self,
        prepared: PreparedMolecule,
        ensemble: ConformerEnsemble,
        nucleus: Literal["1H", "13C"],
        solvent: SolventKey,
    ) -> dict[int, ShiftEstimate]:
        mol_h = prepared.mol_h
        try:
            rdPartialCharges.ComputeGasteigerCharges(mol_h)
        except Exception:
            pass

        estimates: dict[int, ShiftEstimate] = {}
        if nucleus == "13C":
            for atom in mol_h.GetAtoms():
                if atom.GetSymbol() == "C":
                    idx = atom.GetIdx()
                    delta = _predict_c13_for_carbon(mol_h, idx, solvent)
                    estimates[idx] = ShiftEstimate(
                        delta_ppm=round(delta, 3),
                        std_dev_ppm=4.5,
                        source="increment",
                        confidence=0.45,
                    )
        else:
            heavy_cache: dict[int, float] = {}
            for atom in mol_h.GetAtoms():
                if atom.GetSymbol() == "H":
                    idx = atom.GetIdx()
                    nb_idx = atom.GetNeighbors()[0].GetIdx()
                    if nb_idx not in heavy_cache:
                        heavy_cache[nb_idx] = _predict_h1_for_heavy(mol_h, nb_idx, solvent)
                    estimates[idx] = ShiftEstimate(
                        delta_ppm=round(heavy_cache[nb_idx], 3),
                        std_dev_ppm=0.35,
                        source="increment",
                        confidence=0.45,
                    )
        return estimates
