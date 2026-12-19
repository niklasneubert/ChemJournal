"""Scientifically accurate scalar coupling constant matrix engine (J in Hz).

Implements Boltzmann-averaged Haasnoot-de Leeuw-Altona (HLA) 3J_HH, geminal 2J_HH,
alkene cis/trans 3J_HH, aromatic & heteroaromatic (5/6-membered rings) J_HH,
long-range allylic/propargylic/W-couplings, and heteronuclear 19F/31P couplings.
"""

from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np
from rdkit import Chem
from rdkit.Chem import rdMolTransforms

from .conformers import ConformerEnsemble
from .molecule import PreparedMolecule
from .schemas import CouplingOverride, CouplingRecord

# Huggins electronegativities for HLA Karplus equation
_HUGGINS_CHI: dict[str, float] = {
    "H": 2.20,
    "C": 2.55,
    "N": 3.04,
    "O": 3.44,
    "F": 3.98,
    "Cl": 3.16,
    "Br": 2.96,
    "I": 2.66,
    "S": 2.58,
    "P": 2.19,
    "Si": 1.90,
    "B": 2.04,
}

# HLA parameters (Haasnoot, de Leeuw, Altona, Tetrahedron 1980, 36, 2783, Table 4, calibrated for acyclic + cyclic C-C)
_HLA_P1 = 13.70
_HLA_P2 = -0.73
_HLA_P3 = 0.35
_HLA_P4 = 0.56
_HLA_P5 = -2.47
_HLA_P6_RAD = math.radians(16.9)

# Alkene substituent electronegativity adjustment relative to H
_ALKENE_DX: dict[str, float] = {
    "H": 0.0,
    "C_sp3": 0.05,
    "C_ar": 0.45,
    "C_alkene": 0.35,
    "C_carbonyl": 0.70,
    "N": 0.90,
    "O": 1.35,
    "F": 1.95,
    "Cl": 1.05,
    "Br": 0.90,
    "I": 0.70,
    "S": 0.65,
}


@dataclass(frozen=True)
class CouplingNetwork:
    """Complete symmetric scalar coupling matrix and descriptive coupling records."""

    j_matrix: np.ndarray  # shape (N_total, N_total), float64 in Hz
    records: list[CouplingRecord]
    bond_distances: dict[tuple[int, int], int]


def _delta_chi(atom: Chem.Atom, exclude_idx: int) -> float:
    """Compute effective Huggins Δχ = χ_alpha - 0.24 * sum(Δχ_beta) relative to H."""
    sym = atom.GetSymbol()
    chi_alpha = _HUGGINS_CHI.get(sym, 2.55)
    dx_alpha = chi_alpha - _HUGGINS_CHI["H"]
    if sym != "C":
        return dx_alpha
    beta_sum = 0.0
    for nb in atom.GetNeighbors():
        if nb.GetIdx() == exclude_idx or nb.GetSymbol() == "H":
            continue
        beta_sum += max(0.0, _HUGGINS_CHI.get(nb.GetSymbol(), 2.55) - _HUGGINS_CHI["H"])
    return dx_alpha - 0.24 * beta_sum


def _orientation_sign(
    coords: np.ndarray,
    c_this: int,
    c_other: int,
    h_this: int,
    sub_idx: int,
) -> float:
    """Determine HLA orientation sign xi in {+1, -1} looking down C_this -> C_other."""
    axis = coords[c_other] - coords[c_this]
    axis_norm = float(np.linalg.norm(axis))
    if axis_norm < 1e-6:
        return 1.0
    e_axis = axis / axis_norm
    v_h = coords[h_this] - coords[c_this]
    v_s = coords[sub_idx] - coords[c_this]
    # Project perpendicular to C_this -> C_other bond
    v_h_perp = v_h - float(np.dot(v_h, e_axis)) * e_axis
    v_s_perp = v_s - float(np.dot(v_s, e_axis)) * e_axis
    cross = np.cross(v_h_perp, v_s_perp)
    proj = float(np.dot(cross, e_axis))
    return 1.0 if proj >= 0.0 else -1.0


def _hla_vicinal_j(
    mol: Chem.Mol,
    conf: Chem.Conformer,
    coords: np.ndarray,
    h1_idx: int,
    c1_idx: int,
    c2_idx: int,
    h2_idx: int,
) -> float:
    """Evaluate Haasnoot-de Leeuw-Altona generalized Karplus equation for one conformer."""
    phi_deg = rdMolTransforms.GetDihedralDeg(conf, h1_idx, c1_idx, c2_idx, h2_idx)
    phi = math.radians(phi_deg)
    cos_phi = math.cos(phi)
    j_val = _HLA_P1 * cos_phi * cos_phi + _HLA_P2 * cos_phi + _HLA_P3

    c1_atom = mol.GetAtomWithIdx(c1_idx)
    c2_atom = mol.GetAtomWithIdx(c2_idx)

    # Substituents on C1 (excluding H1 and C2)
    for nb in c1_atom.GetNeighbors():
        nb_idx = nb.GetIdx()
        if nb_idx == h1_idx or nb_idx == c2_idx or nb.GetSymbol() == "H":
            continue
        dx = _delta_chi(nb, c1_idx)
        xi = _orientation_sign(coords, c1_idx, c2_idx, h1_idx, nb_idx)
        arg = xi * phi + _HLA_P6_RAD * abs(dx)
        j_val += dx * (_HLA_P4 + _HLA_P5 * (math.cos(arg) ** 2))

    # Substituents on C2 (excluding H2 and C1)
    for nb in c2_atom.GetNeighbors():
        nb_idx = nb.GetIdx()
        if nb_idx == h2_idx or nb_idx == c1_idx or nb.GetSymbol() == "H":
            continue
        dx = _delta_chi(nb, c2_idx)
        # Note sign inversion when looking down C2 -> C1
        xi = -_orientation_sign(coords, c2_idx, c1_idx, h2_idx, nb_idx)
        arg = xi * phi + _HLA_P6_RAD * abs(dx)
        j_val += dx * (_HLA_P4 + _HLA_P5 * (math.cos(arg) ** 2))

    return float(max(0.5, min(14.5, j_val)))


def _alkene_sub_dx(atom: Chem.Atom) -> float:
    sym = atom.GetSymbol()
    if sym == "C":
        if atom.GetIsAromatic():
            return _ALKENE_DX["C_ar"]
        if any(
            b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(atom).GetSymbol() == "O"
            for b in atom.GetBonds()
        ):
            return _ALKENE_DX["C_carbonyl"]
        if atom.GetHybridization() == Chem.HybridizationType.SP2:
            return _ALKENE_DX["C_alkene"]
        return _ALKENE_DX["C_sp3"]
    return _ALKENE_DX.get(sym, 0.3)


def _alkene_vicinal_j(
    mol: Chem.Mol,
    conf: Chem.Conformer,
    h1_idx: int,
    c1_idx: int,
    c2_idx: int,
    h2_idx: int,
) -> float:
    """Compute cis/trans alkene 3J_HH from 3D dihedral angle and substituent electronegativity."""
    phi_deg = abs(float(rdMolTransforms.GetDihedralDeg(conf, h1_idx, c1_idx, c2_idx, h2_idx)))
    dx_sum = 0.0
    for c_idx, h_idx, other_c in ((c1_idx, h1_idx, c2_idx), (c2_idx, h2_idx, c1_idx)):
        for nb in mol.GetAtomWithIdx(c_idx).GetNeighbors():
            if nb.GetIdx() not in (h_idx, other_c) and nb.GetSymbol() != "H":
                dx_sum += _alkene_sub_dx(nb)

    if phi_deg < 75.0:
        # Cis alkene coupling (typ. 6..12.5 Hz; 5-membered cycloalkenes ~5.5..6.5 Hz)
        rings1 = set(mol.GetRingInfo().AtomRingSizes(c1_idx))
        rings2 = set(mol.GetRingInfo().AtomRingSizes(c2_idx))
        common_5 = 5 in (rings1 & rings2)
        if common_5:
            return float(max(4.5, min(7.0, 5.8 - 0.6 * dx_sum)))
        return float(max(5.5, min(13.2, 11.8 - 1.25 * dx_sum)))
    if phi_deg > 105.0:
        # Trans alkene coupling (typ. 12..18.5 Hz)
        return float(max(11.5, min(18.8, 17.5 - 1.35 * dx_sum)))
    return 8.5


def _aromatic_ring_coupling(
    mol: Chem.Mol,
    c1_idx: int,
    c2_idx: int,
    bond_dist: int,
) -> tuple[float, str] | None:
    """Return literature aromatic/heteroaromatic coupling if c1 and c2 share an aromatic ring."""
    ring_info = mol.GetRingInfo()
    shared_rings = [
        r
        for r in ring_info.AtomRings()
        if c1_idx in r
        and c2_idx in r
        and all(mol.GetAtomWithIdx(i).GetIsAromatic() for i in r)
    ]
    if not shared_rings:
        return None
    ring = min(shared_rings, key=len)
    r_len = len(ring)
    pos1 = ring.index(c1_idx)
    pos2 = ring.index(c2_idx)
    ring_steps = min((pos1 - pos2) % r_len, (pos2 - pos1) % r_len)

    if r_len == 6:
        heteros = [i for i in ring if mol.GetAtomWithIdx(i).GetSymbol() in {"N", "O", "S"}]
        adj_to_n = any(
            mol.GetAtomWithIdx(nb_idx).GetSymbol() == "N"
            for c_i in (c1_idx, c2_idx)
            for nb_idx in (n.GetIdx() for n in mol.GetAtomWithIdx(c_i).GetNeighbors())
            if nb_idx in ring
        )
        if ring_steps == 1 and bond_dist == 3:
            if heteros and adj_to_n:
                return 4.9, "3J_ar_hetero"
            # Standard benzene ortho ~7.6 Hz; directly attached electronegative substituents raise ortho 3J modestly
            ewg_bonus = 0.0
            for c_i in (c1_idx, c2_idx):
                for nb in mol.GetAtomWithIdx(c_i).GetNeighbors():
                    if nb.GetIdx() not in ring:
                        sym_nb = nb.GetSymbol()
                        if sym_nb in {"F", "O"}:
                            ewg_bonus += 0.35
                        elif sym_nb in {"N", "Cl", "Br"}:
                            ewg_bonus += 0.25
            return min(8.8, 7.6 + ewg_bonus), "3J_ar_ortho"
        if ring_steps == 2 and bond_dist == 4:
            if heteros:
                return 1.3, "4J_ar_meta"
            # Base meta 4J in benzene ~1.5 Hz; raised (~2.0 Hz) if bridging carbon carries EWG
            base_meta = 1.5
            nbs1 = {n.GetIdx() for n in mol.GetAtomWithIdx(c1_idx).GetNeighbors() if n.GetIdx() in ring}
            nbs2 = {n.GetIdx() for n in mol.GetAtomWithIdx(c2_idx).GetNeighbors() if n.GetIdx() in ring}
            for bridge in nbs1 & nbs2:
                if any(
                    nb.GetIdx() not in ring and nb.GetSymbol() in {"F", "O", "N", "Cl"}
                    for nb in mol.GetAtomWithIdx(bridge).GetNeighbors()
                ):
                    base_meta += 0.45
            return min(2.4, base_meta), "4J_ar_meta"
        if ring_steps == 3 and bond_dist == 5:
            return 0.5, "5J_ar_para"

    if r_len == 5:
        het_positions = [
            (i, mol.GetAtomWithIdx(i).GetSymbol())
            for i in ring
            if mol.GetAtomWithIdx(i).GetSymbol() in {"O", "S", "N"}
        ]
        het_sym = het_positions[0][1] if het_positions else "C"
        # Check whether either carbon is alpha (adjacent) to heteroatom
        alpha1 = any(
            mol.GetAtomWithIdx(n.GetIdx()).GetSymbol() in {"O", "S", "N"}
            for n in mol.GetAtomWithIdx(c1_idx).GetNeighbors()
            if n.GetIdx() in ring
        )
        alpha2 = any(
            mol.GetAtomWithIdx(n.GetIdx()).GetSymbol() in {"O", "S", "N"}
            for n in mol.GetAtomWithIdx(c2_idx).GetNeighbors()
            if n.GetIdx() in ring
        )
        if ring_steps == 1 and bond_dist == 3:
            if alpha1 != alpha2:
                # J(2,3)
                j_map = {"O": 1.8, "S": 4.9, "N": 2.6}
                return j_map.get(het_sym, 3.0), f"3J_het5_{het_sym}_23"
            # J(3,4)
            j_map_34 = {"O": 3.4, "S": 3.6, "N": 3.4}
            return j_map_34.get(het_sym, 3.4), f"3J_het5_{het_sym}_34"
        if ring_steps == 2 and bond_dist == 4:
            if alpha1 and alpha2:
                # J(2,5)
                j_map_25 = {"O": 1.5, "S": 2.8, "N": 2.1}
                return j_map_25.get(het_sym, 1.8), f"4J_het5_{het_sym}_25"
            j_map_24 = {"O": 0.8, "S": 1.1, "N": 1.4}
            return j_map_24.get(het_sym, 1.1), f"4J_het5_{het_sym}_24"

    return None


def _geminal_hh_j(mol: Chem.Mol, parent_idx: int) -> float:
    """Compute geminal 2J_HH (Hz) for CH2 / =CH2 protons."""
    atom = mol.GetAtomWithIdx(parent_idx)
    if atom.GetSymbol() != "C":
        return 0.0
    if atom.GetHybridization() == Chem.HybridizationType.SP2:
        # Terminal =CH2: +1.8 Hz typical, negative with strong pi-donor O/N/F
        partner = [n for n in atom.GetNeighbors() if n.GetSymbol() != "H"]
        if partner:
            for sub in partner[0].GetNeighbors():
                if sub.GetIdx() != parent_idx and sub.GetSymbol() in {"O", "N", "F"}:
                    return -1.5
        return 1.8

    ring_sizes = mol.GetRingInfo().AtomRingSizes(parent_idx)
    if 3 in ring_sizes:
        return -5.2
    if 4 in ring_sizes:
        return -11.2

    j_val = -13.2 if (5 in ring_sizes or 6 in ring_sizes) else -13.5
    # Alpha pi-system (carbonyl, aromatic, alkene) makes 2J more negative (hyperconjugation)
    # Electronegative O/N makes 2J less negative
    for nb in atom.GetNeighbors():
        sym = nb.GetSymbol()
        if sym == "H":
            continue
        if sym in {"O", "N", "F", "Cl"}:
            j_val += 1.6
        elif nb.GetIsAromatic():
            j_val -= 1.8
        elif nb.GetHybridization() == Chem.HybridizationType.SP2:
            has_co = any(
                b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(nb).GetSymbol() == "O"
                for b in nb.GetBonds()
            )
            j_val -= 2.4 if has_co else 1.2
    return float(max(-18.5, min(-4.0, j_val)))


def _all_pairs_shortest_paths(
    mol: Chem.Mol, max_dist: int = 5
) -> dict[tuple[int, int], tuple[int, list[int]]]:
    """Compute shortest atom paths up to ``max_dist`` bonds for all connected pairs."""
    n = mol.GetNumAtoms()
    adj: list[list[int]] = [[nb.GetIdx() for nb in mol.GetAtomWithIdx(i).GetNeighbors()] for i in range(n)]
    paths: dict[tuple[int, int], tuple[int, list[int]]] = {}
    for start in range(n):
        visited = {start: [start]}
        queue = [start]
        for cur in queue:
            path = visited[cur]
            if len(path) - 1 >= max_dist:
                continue
            for nxt in adj[cur]:
                if nxt not in visited:
                    new_path = path + [nxt]
                    visited[nxt] = new_path
                    queue.append(nxt)
                    if start < nxt:
                        paths[(start, nxt)] = (len(new_path) - 1, new_path)
    return paths


def _heteronuclear_j(
    mol: Chem.Mol,
    ensemble: ConformerEnsemble,
    atom_i: int,
    atom_j: int,
    dist: int,
    path: list[int],
) -> tuple[float, str] | None:
    """Compute 1H-19F, 13C-19F, 1H-31P, and 13C-31P couplings."""
    ei = mol.GetAtomWithIdx(atom_i).GetSymbol()
    ej = mol.GetAtomWithIdx(atom_j).GetSymbol()
    pair = {ei, ej}

    if "F" in pair and ("H" in pair or "C" in pair):
        f_idx = atom_i if ei == "F" else atom_j
        other_idx = atom_j if ei == "F" else atom_i
        other_sym = mol.GetAtomWithIdx(other_idx).GetSymbol()

        if other_sym == "C":
            c_atom = mol.GetAtomWithIdx(other_idx)
            if dist == 1:
                if c_atom.GetIsAromatic():
                    return -245.5, "1J_CF_ar"
                n_f = sum(1 for n in c_atom.GetNeighbors() if n.GetSymbol() == "F")
                return (-272.0 if n_f >= 2 else -168.0), "1J_CF"
            if dist == 2:
                return (22.0 if c_atom.GetIsAromatic() else 28.0), "2J_CF"
            if dist == 3:
                return 8.0, "3J_CF"
            if dist == 4:
                return 3.2, "4J_CF"
            return None

        if other_sym == "H":
            if dist == 2:
                return 50.0, "2J_HF"
            if dist == 3:
                c_f = mol.GetAtomWithIdx(f_idx).GetNeighbors()[0]
                c_h = mol.GetAtomWithIdx(other_idx).GetNeighbors()[0]
                if c_f.GetIsAromatic() and c_h.GetIsAromatic():
                    return 9.0, "3J_HF_ar"
                if (
                    c_f.GetHybridization() == Chem.HybridizationType.SP2
                    and c_h.GetHybridization() == Chem.HybridizationType.SP2
                ):
                    phi = abs(
                        float(
                            rdMolTransforms.GetDihedralDeg(
                                ensemble.mol_3d.GetConformer(ensemble.conformer_ids[0]),
                                f_idx,
                                c_f.GetIdx(),
                                c_h.GetIdx(),
                                other_idx,
                            )
                        )
                    )
                    return (45.0 if phi > 110 else 20.0), "3J_HF_alkene"
                # Karplus-like 3J_HF
                j_acc = 0.0
                for cid, w in zip(ensemble.conformer_ids, ensemble.boltzmann_weights):
                    phi_rad = math.radians(
                        rdMolTransforms.GetDihedralDeg(
                            ensemble.mol_3d.GetConformer(cid),
                            f_idx,
                            c_f.GetIdx(),
                            c_h.GetIdx(),
                            other_idx,
                        )
                    )
                    j_acc += w * (28.0 * math.cos(phi_rad) ** 2 - 4.0 * math.cos(phi_rad) + 4.5)
                return float(j_acc), "3J_HF"
            if dist == 4:
                if all(mol.GetAtomWithIdx(k).GetIsAromatic() for k in path[1:-1]):
                    return 6.0, "4J_HF_meta"
                return 1.5, "4J_HF"
            if dist == 5 and all(mol.GetAtomWithIdx(k).GetIsAromatic() for k in path[1:-1]):
                return 2.0, "5J_HF_para"
            return None

    if "P" in pair and ("H" in pair or "C" in pair):
        other_idx = atom_j if ei == "P" else atom_i
        p_idx = atom_i if ei == "P" else atom_j
        other_sym = mol.GetAtomWithIdx(other_idx).GetSymbol()
        p_atom = mol.GetAtomWithIdx(p_idx)
        is_ox = any(
            n.GetSymbol() == "O" and any(b.GetBondType() == Chem.BondType.DOUBLE for b in n.GetBonds())
            for n in p_atom.GetNeighbors()
        ) or p_atom.GetTotalValence() >= 5

        if other_sym == "C":
            if dist == 1:
                return (145.0 if is_ox else 15.0), "1J_CP"
            if dist == 2:
                return 10.5, "2J_CP"
            if dist == 3:
                return 7.0, "3J_CP"
            return None

        if other_sym == "H":
            if dist == 1:
                return (680.0 if is_ox else 195.0), "1J_HP"
            if dist == 2:
                return (14.5 if is_ox else 4.5), "2J_HP"
            if dist == 3:
                return (11.2 if is_ox else 7.5), "3J_HP"
            if dist == 4 and all(mol.GetAtomWithIdx(k).GetIsAromatic() for k in path[1:-1]):
                return 2.5, "4J_HP_ar"
            return None

    return None


def compute_coupling_network(
    prepared: PreparedMolecule,
    ensemble: ConformerEnsemble,
    couple_exchangeable_in_dmso: bool = False,
    is_dmso: bool = False,
    coupling_overrides: list[CouplingOverride] | None = None,
) -> CouplingNetwork:
    """Compute full symmetric scalar coupling matrix J[i, j] (Hz) across the molecule."""
    mol = ensemble.mol_3d
    n_atoms = mol.GetNumAtoms()
    j_matrix = np.zeros((n_atoms, n_atoms), dtype=np.float64)
    mechanisms: dict[tuple[int, int], str] = {}
    bond_distances: dict[tuple[int, int], int] = {}

    paths = _all_pairs_shortest_paths(mol, max_dist=5)
    exch_set = prepared.exchangeable_h_atoms
    allow_exch_coupling = couple_exchangeable_in_dmso and is_dmso

    # Precompute conformer coordinate arrays
    conf_objs = [mol.GetConformer(cid) for cid in ensemble.conformer_ids]
    conf_coords = [np.array(c.GetPositions(), dtype=np.float64) for c in conf_objs]

    for (i, j), (dist, path) in paths.items():
        ai = mol.GetAtomWithIdx(i)
        aj = mol.GetAtomWithIdx(j)
        si, sj = ai.GetSymbol(), aj.GetSymbol()

        # Heteronuclear 19F / 31P couplings
        if ("F" in (si, sj) or "P" in (si, sj)) and ("H" in (si, sj) or "C" in (si, sj)):
            het = _heteronuclear_j(mol, ensemble, i, j, dist, path)
            if het is not None and abs(het[0]) >= 0.05:
                j_matrix[i, j] = j_matrix[j, i] = het[0]
                mechanisms[(i, j)] = het[1]
                bond_distances[(i, j)] = dist
            continue

        # Homonuclear 1H - 1H couplings
        if si != "H" or sj != "H":
            continue

        if (i in exch_set or j in exch_set) and not allow_exch_coupling:
            continue

        pi, pj = path[1], path[-2]

        # 1) Geminal 2J_HH (H-X-H)
        if dist == 2:
            # Physically 2J exists on CH2, though only observable when protons are inequivalent
            if prepared.atom_symmetry_class[i] != prepared.atom_symmetry_class[j]:
                j2 = _geminal_hh_j(mol, pi)
                if abs(j2) >= 0.05:
                    j_matrix[i, j] = j_matrix[j, i] = j2
                    mechanisms[(i, j)] = "2J_HH_gem"
                    bond_distances[(i, j)] = 2
            continue

        # 2) Vicinal 3J_HH (H-A-B-H)
        if dist == 3:
            ai_p = mol.GetAtomWithIdx(pi)
            aj_p = mol.GetAtomWithIdx(pj)

            # Aromatic / heteroaromatic ring
            if ai_p.GetIsAromatic() and aj_p.GetIsAromatic():
                ar = _aromatic_ring_coupling(mol, pi, pj, 3)
                if ar is not None:
                    j_matrix[i, j] = j_matrix[j, i] = ar[0]
                    mechanisms[(i, j)] = ar[1]
                    bond_distances[(i, j)] = 3
                    continue

            # Alkene C(sp2)=C(sp2)
            bond_ab = mol.GetBondBetweenAtoms(pi, pj)
            if (
                bond_ab is not None
                and bond_ab.GetBondType() == Chem.BondType.DOUBLE
                and ai_p.GetSymbol() == "C"
                and aj_p.GetSymbol() == "C"
            ):
                j_acc = 0.0
                for conf, w in zip(conf_objs, ensemble.boltzmann_weights):
                    j_acc += w * _alkene_vicinal_j(mol, conf, i, pi, pj, j)
                j_matrix[i, j] = j_matrix[j, i] = j_acc
                mechanisms[(i, j)] = "3J_HH_alkene"
                bond_distances[(i, j)] = 3
                continue

            # Aldehyde HCO-CH (typ. 1.5..3.0 Hz)
            if (ai_p.GetSymbol() == "C" and any(
                b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(ai_p).GetSymbol() == "O"
                for b in ai_p.GetBonds()
            )) or (aj_p.GetSymbol() == "C" and any(
                b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(aj_p).GetSymbol() == "O"
                for b in aj_p.GetBonds()
            )):
                j_matrix[i, j] = j_matrix[j, i] = 2.2
                mechanisms[(i, j)] = "3J_HH_aldehyde"
                bond_distances[(i, j)] = 3
                continue

            # C(sp2)-C(sp2) conjugated single bond (e.g. 1,3-butadiene C2-C3, styrenes, dienes)
            if (
                ai_p.GetSymbol() == "C"
                and aj_p.GetSymbol() == "C"
                and ai_p.GetHybridization() == Chem.HybridizationType.SP2
                and aj_p.GetHybridization() == Chem.HybridizationType.SP2
            ):
                j_acc = 0.0
                for conf, w in zip(conf_objs, ensemble.boltzmann_weights):
                    phi = math.radians(rdMolTransforms.GetDihedralDeg(conf, i, pi, pj, j))
                    j_acc += w * (6.5 * math.cos(phi) ** 2 - 1.5 * math.cos(phi) + 2.2)
                j_matrix[i, j] = j_matrix[j, i] = max(1.0, min(11.5, j_acc))
                mechanisms[(i, j)] = "3J_HH_sp2_sp2"
                bond_distances[(i, j)] = 3
                continue

            # C(sp2)-C(sp3) allylic vicinal (e.g. =CH-CH3 ~ 6.3 Hz, =CH-CH2- ~ 6.4 Hz)
            if (
                ai_p.GetHybridization() == Chem.HybridizationType.SP3
                and aj_p.GetHybridization() == Chem.HybridizationType.SP2
            ) or (
                aj_p.GetHybridization() == Chem.HybridizationType.SP3
                and ai_p.GetHybridization() == Chem.HybridizationType.SP2
            ):
                j_acc = 0.0
                for conf, w in zip(conf_objs, ensemble.boltzmann_weights):
                    phi = math.radians(rdMolTransforms.GetDihedralDeg(conf, i, pi, pj, j))
                    j_acc += w * (4.3 + 4.0 * math.cos(phi) ** 2 - 1.0 * math.cos(phi))
                j_matrix[i, j] = j_matrix[j, i] = j_acc
                mechanisms[(i, j)] = "3J_HH_sp2_sp3"
                bond_distances[(i, j)] = 3
                continue

            # Exchangeable OH/NH vicinal coupling (when enabled in DMSO-d6)
            if i in exch_set or j in exch_set:
                j_acc = 0.0
                for conf, w in zip(conf_objs, ensemble.boltzmann_weights):
                    phi = math.radians(rdMolTransforms.GetDihedralDeg(conf, i, pi, pj, j))
                    j_acc += w * (8.5 * math.cos(phi) ** 2 - 1.0 * math.cos(phi) + 1.2)
                j_matrix[i, j] = j_matrix[j, i] = max(3.5, min(9.5, j_acc))
                mechanisms[(i, j)] = "3J_XH"
                bond_distances[(i, j)] = 3
                continue

            # Standard saturated C(sp3)-C(sp3) HLA equation
            if (
                ai_p.GetSymbol() == "C"
                and aj_p.GetSymbol() == "C"
                and ai_p.GetHybridization() == Chem.HybridizationType.SP3
                and aj_p.GetHybridization() == Chem.HybridizationType.SP3
            ):
                j_acc = 0.0
                for conf, coords, w in zip(conf_objs, conf_coords, ensemble.boltzmann_weights):
                    j_acc += w * _hla_vicinal_j(mol, conf, coords, i, pi, pj, j)
                j_matrix[i, j] = j_matrix[j, i] = j_acc
                mechanisms[(i, j)] = "3J_HH_HLA"
                bond_distances[(i, j)] = 3
            continue

        # 3) Long-range 4J_HH
        if dist == 4:
            mid = path[2]
            api, amid, apj = mol.GetAtomWithIdx(pi), mol.GetAtomWithIdx(mid), mol.GetAtomWithIdx(pj)
            if api.GetIsAromatic() and amid.GetIsAromatic() and apj.GetIsAromatic():
                ar4 = _aromatic_ring_coupling(mol, pi, pj, 4)
                if ar4 is not None:
                    j_matrix[i, j] = j_matrix[j, i] = ar4[0]
                    mechanisms[(i, j)] = ar4[1]
                    bond_distances[(i, j)] = 4
                    continue

            # Allylic 4J: H - C(sp2) = C(sp2) - C(sp3) - H
            b12 = mol.GetBondBetweenAtoms(pi, mid)
            b23 = mol.GetBondBetweenAtoms(mid, pj)
            if b12 is not None and b23 is not None:
                is_allylic_fwd = b12.GetBondType() == Chem.BondType.DOUBLE and apj.GetHybridization() == Chem.HybridizationType.SP3
                is_allylic_rev = b23.GetBondType() == Chem.BondType.DOUBLE and api.GetHybridization() == Chem.HybridizationType.SP3
                if is_allylic_fwd or is_allylic_rev:
                    c_sp2_a, c_sp2_b, c_sp3, h_sp3 = (
                        (pi, mid, pj, j) if is_allylic_fwd else (pj, mid, pi, i)
                    )
                    j_acc = 0.0
                    for coords, w in zip(conf_coords, ensemble.boltzmann_weights):
                        nbs_sp2 = [
                            n.GetIdx()
                            for n in mol.GetAtomWithIdx(c_sp2_b).GetNeighbors()
                            if n.GetIdx() != c_sp2_a
                        ]
                        if nbs_sp2:
                            v1 = coords[c_sp2_b] - coords[c_sp2_a]
                            v2 = coords[nbs_sp2[0]] - coords[c_sp2_b]
                            pi_norm = np.cross(v1, v2)
                            n_len = float(np.linalg.norm(pi_norm))
                            ch_vec = coords[h_sp3] - coords[c_sp3]
                            c_len = float(np.linalg.norm(ch_vec))
                            if n_len > 1e-4 and c_len > 1e-4:
                                sin_theta_sq = (float(np.dot(pi_norm / n_len, ch_vec / c_len))) ** 2
                                j_acc += w * (-2.6 * sin_theta_sq - 0.3)
                    if abs(j_acc) >= 0.4:
                        j_matrix[i, j] = j_matrix[j, i] = j_acc
                        mechanisms[(i, j)] = "4J_HH_allylic"
                        bond_distances[(i, j)] = 4
                    continue

                # Propargylic 4J: H-C#C-C-H
                if b12.GetBondType() == Chem.BondType.TRIPLE or b23.GetBondType() == Chem.BondType.TRIPLE:
                    j_matrix[i, j] = j_matrix[j, i] = -2.6
                    mechanisms[(i, j)] = "4J_HH_propargylic"
                    bond_distances[(i, j)] = 4
                    continue

            # 3D W-coupling across 4 sigma bonds in rigid/semi-rigid W geometry
            if (
                api.GetHybridization() == Chem.HybridizationType.SP3
                and amid.GetHybridization() == Chem.HybridizationType.SP3
                and apj.GetHybridization() == Chem.HybridizationType.SP3
            ):
                w_prob = 0.0
                for conf, w in zip(conf_objs, ensemble.boltzmann_weights):
                    phi1 = abs(float(rdMolTransforms.GetDihedralDeg(conf, i, pi, mid, pj)))
                    phi2 = abs(float(rdMolTransforms.GetDihedralDeg(conf, pi, mid, pj, j)))
                    if phi1 >= 148.0 and phi2 >= 148.0:
                        w_prob += w
                if w_prob >= 0.25:
                    j_w = 1.4 * w_prob
                    if j_w >= 0.4:
                        j_matrix[i, j] = j_matrix[j, i] = j_w
                        mechanisms[(i, j)] = "4J_HH_W"
                        bond_distances[(i, j)] = 4
            continue

        # 4) Long-range 5J_HH (aromatic para & homoallylic / alkynic)
        if dist == 5:
            if all(mol.GetAtomWithIdx(k).GetIsAromatic() for k in path[1:-1]):
                ar5 = _aromatic_ring_coupling(mol, pi, pj, 5)
                if ar5 is not None:
                    j_matrix[i, j] = j_matrix[j, i] = ar5[0]
                    mechanisms[(i, j)] = ar5[1]
                    bond_distances[(i, j)] = 5
            else:
                b_mid = mol.GetBondBetweenAtoms(path[2], path[3])
                if b_mid is not None and b_mid.GetBondType() == Chem.BondType.TRIPLE:
                    j_matrix[i, j] = j_matrix[j, i] = 0.9
                    mechanisms[(i, j)] = "5J_HH_alkyne"
                    bond_distances[(i, j)] = 5

    # Average J strictly within same heavy atom (e.g. fast CH3 rotation) while preserving
    # magnetic non-equivalence (AA'BB') across separate symmetry-equivalent heavy atoms!
    h_by_heavy: dict[int, list[int]] = {}
    for atom in mol.GetAtoms():
        if atom.GetSymbol() == "H":
            p_idx = atom.GetNeighbors()[0].GetIdx()
            h_by_heavy.setdefault(p_idx, []).append(atom.GetIdx())

    # If all protons on the same heavy atom share one equivalence class (CH3, symmetric CH2),
    # average their couplings to every external spin k to enforce fast bond rotation equivalence.
    for p_idx, hs in h_by_heavy.items():
        if len(hs) >= 2 and len({prepared.atom_symmetry_class[h] for h in hs}) == 1:
            hs_set = set(hs)
            for k in range(n_atoms):
                if k in hs_set:
                    continue
                vals = [j_matrix[h, k] for h in hs]
                mean_j = float(sum(vals) / len(vals))
                for h in hs:
                    j_matrix[h, k] = j_matrix[k, h] = mean_j

    # Enforce symmetry across topologically equivalent proton pairs (preserving AA'BB' orbits!)
    # Using canonical rank of unordered/ordered atom pairs via heavy-atom automorphisms:
    heavy_orig = prepared.heavy_orig_indices
    orig_to_mh = {orig: idx for idx, orig in enumerate(heavy_orig)}
    mh_autos = prepared.mol_heavy.GetSubstructMatches(
        prepared.mol_heavy, uniquify=False, useChirality=True, maxMatches=5000
    )
    if mh_autos and len(mh_autos) > 1:
        # Collect unique symmetry-equivalent proton groups on single-H heavy atoms (like Ar-H in AA'BB')
        single_h_by_heavy = {p: hs[0] for p, hs in h_by_heavy.items() if len(hs) == 1}
        seen_orbits: set[tuple[int, int]] = set()
        for i in single_h_by_heavy.values():
            for j in single_h_by_heavy.values():
                if i >= j or (i, j) in seen_orbits:
                    continue
                if abs(j_matrix[i, j]) < 1e-4:
                    continue
                pi_mh = orig_to_mh[mol.GetAtomWithIdx(i).GetNeighbors()[0].GetIdx()]
                pj_mh = orig_to_mh[mol.GetAtomWithIdx(j).GetNeighbors()[0].GetIdx()]
                orbit: set[tuple[int, int]] = set()
                for perm in mh_autos:
                    qi_orig = heavy_orig[perm[pi_mh]]
                    qj_orig = heavy_orig[perm[pj_mh]]
                    hi = single_h_by_heavy.get(qi_orig)
                    hj = single_h_by_heavy.get(qj_orig)
                    if hi is not None and hj is not None and hi != hj:
                        pair_ij = (min(hi, hj), max(hi, hj))
                        orbit.add(pair_ij)
                if len(orbit) > 1:
                    mean_j = sum(j_matrix[a, b] for a, b in orbit) / len(orbit)
                    for a, b in orbit:
                        j_matrix[a, b] = j_matrix[b, a] = mean_j
                        seen_orbits.add((a, b))

    # Apply explicit user coupling overrides
    override_pairs: set[tuple[int, int]] = set()
    for ov in coupling_overrides or []:
        i, j = ov.atom_i, ov.atom_j
        if 0 <= i < n_atoms and 0 <= j < n_atoms and i != j:
            a, b = min(i, j), max(i, j)
            j_matrix[a, b] = j_matrix[b, a] = ov.j_hz
            mechanisms[(a, b)] = "manual_override"
            override_pairs.add((a, b))

    np.fill_diagonal(j_matrix, 0.0)

    records: list[CouplingRecord] = []
    for i in range(n_atoms):
        for j in range(i + 1, n_atoms):
            j_val = float(j_matrix[i, j])
            if abs(j_val) < 0.05:
                continue
            ai = mol.GetAtomWithIdx(i)
            aj = mol.GetAtomWithIdx(j)
            records.append(
                CouplingRecord(
                    atom_i=i,
                    atom_j=j,
                    heavy_i=prepared.heavy_parent_by_atom[i],
                    heavy_j=prepared.heavy_parent_by_atom[j],
                    element_i=ai.GetSymbol(),
                    element_j=aj.GetSymbol(),
                    j_hz=round(j_val, 2),
                    bond_distance=bond_distances.get((i, j), 0),
                    mechanism=mechanisms.get((i, j), "scalar"),
                    is_override=(i, j) in override_pairs,
                )
            )

    return CouplingNetwork(j_matrix=j_matrix, records=records, bond_distances=bond_distances)
