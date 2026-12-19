"""2D NMR correlation generator (COSY, multiplicity-edited HSQC, and 3D-Karplus HMBC)."""

from __future__ import annotations

import math
from typing import Literal

from rdkit import Chem
from rdkit.Chem import rdMolTransforms

from .conformers import ConformerEnsemble
from .couplings import CouplingNetwork
from .molecule import PreparedMolecule
from .schemas import CrossPeak2D, MultipletSignal, ShiftPredictionRecord


def _group_1h_multiplets(
    h_multiplets: list[MultipletSignal],
) -> list[MultipletSignal]:
    return [m for m in h_multiplets if not m.is_exchangeable and not m.is_solvent_peak]


def _carbon_group_map(
    c_shifts: list[ShiftPredictionRecord],
) -> dict[int, list[ShiftPredictionRecord]]:
    by_sym: dict[int, list[ShiftPredictionRecord]] = {}
    for s in c_shifts:
        by_sym.setdefault(s.symmetry_class, []).append(s)
    return by_sym


def _mean_3j_ch_hz(
    mol_3d: Chem.Mol,
    conformer_ids: tuple[int, ...],
    weights: tuple[float, ...],
    c_idx: int,
    m1_idx: int,
    m2_idx: int,
    h_idx: int,
) -> float:
    """Boltzmann-averaged Tvaroska/Karplus 3J_CH coupling over 3D conformers."""
    mol = mol_3d
    ca = mol.GetAtomWithIdx(c_idx)
    m1a = mol.GetAtomWithIdx(m1_idx)
    m2a = mol.GetAtomWithIdx(m2_idx)
    # Aromatic ring meta 3J_CH is characteristically strong (~6.5-8.0 Hz)
    if ca.GetIsAromatic() and m1a.GetIsAromatic() and m2a.GetIsAromatic():
        return 7.4
    # Planar sp2/carbonyl 3J_CH cis/trans
    j_acc = 0.0
    for cid, w in zip(conformer_ids, weights):
        conf = mol.GetConformer(cid)
        phi = math.radians(rdMolTransforms.GetDihedralDeg(conf, c_idx, m1_idx, m2_idx, h_idx))
        c = math.cos(phi)
        j_val = max(0.3, 5.7 * c * c - 0.6 * c + 0.5)
        j_acc += w * j_val
    return float(j_acc)


def build_2d_correlations(
    experiment: Literal["COSY", "HSQC", "HMBC"],
    prepared: PreparedMolecule,
    ensemble: ConformerEnsemble,
    h_shifts: list[ShiftPredictionRecord],
    c_shifts: list[ShiftPredictionRecord],
    h_multiplets: list[MultipletSignal],
    c_multiplets: list[MultipletSignal],
    couplings: CouplingNetwork,
    j_cosy_cutoff_hz: float = 0.4,
    j_hmbc_cutoff_hz: float = 1.2,
) -> list[CrossPeak2D]:
    """Generate physics-based 2D correlation cross peaks from simulated shifts & J network."""
    mol = prepared.mol_h
    active_h_mults = _group_1h_multiplets(h_multiplets)
    c_by_atom = {s.atom_idx: s for s in c_shifts}
    c_mult_by_atom = {a: m for m in c_multiplets for a in m.atom_indices}

    peaks: list[CrossPeak2D] = []
    if experiment == "COSY":
        j_mat = couplings.j_matrix
        for i_idx, mi in enumerate(active_h_mults):
            # Diagonal auto-peak
            peaks.append(
                CrossPeak2D(
                    peak_id=f"cosy_diag_{i_idx}",
                    experiment="COSY",
                    f2_ppm=round(mi.delta_ppm, 4),
                    f1_ppm=round(mi.delta_ppm, 4),
                    f2_atom_indices=list(mi.atom_indices),
                    f1_atom_indices=list(mi.atom_indices),
                    f2_label=mi.assignment_label,
                    f1_label=mi.assignment_label,
                    intensity=0.85,
                    phase=1,
                    coupling_hz=None,
                    bond_distance=0,
                    is_diagonal=True,
                )
            )
            for j_idx in range(i_idx + 1, len(active_h_mults)):
                mj = active_h_mults[j_idx]
                best_j = 0.0
                best_dist = 99
                for a in mi.atom_indices:
                    for b in mj.atom_indices:
                        jv = abs(float(j_mat[a, b]))
                        if jv > best_j:
                            best_j = jv
                            try:
                                best_dist = len(Chem.GetShortestPath(mol, a, b)) - 1
                            except Exception:
                                best_dist = 3
                if best_j < j_cosy_cutoff_hz:
                    continue
                rel_int = float(min(1.0, max(0.20, abs(math.sin(math.pi * best_j * 0.045)))))
                for suf, (f2_m, f1_m) in (("ab", (mi, mj)), ("ba", (mj, mi))):
                    peaks.append(
                        CrossPeak2D(
                            peak_id=f"cosy_{i_idx}_{j_idx}_{suf}",
                            experiment="COSY",
                            f2_ppm=round(f2_m.delta_ppm, 4),
                            f1_ppm=round(f1_m.delta_ppm, 4),
                            f2_atom_indices=list(f2_m.atom_indices),
                            f1_atom_indices=list(f1_m.atom_indices),
                            f2_label=f2_m.assignment_label,
                            f1_label=f1_m.assignment_label,
                            intensity=round(rel_int, 3),
                            phase=1,
                            coupling_hz=round(best_j, 2),
                            bond_distance=best_dist,
                            is_diagonal=False,
                        )
                    )
        return peaks

    if experiment == "HSQC":
        # Group equivalent H multiplets mapped to their directly bonded C
        for idx, hm in enumerate(active_h_mults):
            parent_cs: list[int] = []
            for h_idx in hm.atom_indices:
                h_atom = mol.GetAtomWithIdx(h_idx)
                for nb in h_atom.GetNeighbors():
                    if nb.GetSymbol() == "C":
                        parent_cs.append(nb.GetIdx())
            unique_cs = sorted(set(parent_cs))
            if not unique_cs:
                continue
            rep_c = unique_cs[0]
            cm = c_mult_by_atom.get(rep_c)
            c_rec = c_by_atom.get(rep_c)
            if c_rec is None:
                continue
            mult_kind = c_rec.ch_multiplicity_13c
            if mult_kind == "C":
                continue
            # Multiplicity-edited HSQC: CH / CH3 = positive (+1), CH2 = negative (-1)
            phase: Literal[1, -1] = -1 if mult_kind == "CH2" else 1
            f1_atoms = list(cm.atom_indices) if cm is not None else unique_cs
            f1_label = cm.assignment_label if cm is not None else f"{mult_kind or 'C'} (C{rep_c + 1})"
            is_arom = mol.GetAtomWithIdx(rep_c).GetIsAromatic()
            peaks.append(
                CrossPeak2D(
                    peak_id=f"hsqc_{idx}_{rep_c}",
                    experiment="HSQC",
                    f2_ppm=round(hm.delta_ppm, 4),
                    f1_ppm=round(c_rec.delta_ppm, 4),
                    f2_atom_indices=list(hm.atom_indices),
                    f1_atom_indices=f1_atoms,
                    f2_label=hm.assignment_label,
                    f1_label=f1_label,
                    intensity=round(min(1.0, 0.55 + 0.15 * len(hm.atom_indices)), 3),
                    phase=phase,
                    coupling_hz=158.0 if is_arom else 138.0,
                    bond_distance=1,
                    is_diagonal=False,
                )
            )
        return peaks

    # HMBC: 2-bond and 3-bond H -> C correlations (including quaternary carbons!)
    c_groups = _carbon_group_map(c_shifts)
    for h_i, hm in enumerate(active_h_mults):
        for c_sym, c_recs in sorted(c_groups.items(), key=lambda kv: -kv[1][0].delta_ppm):
            cm = c_mult_by_atom.get(c_recs[0].atom_idx)
            f1_atoms = list(cm.atom_indices) if cm is not None else [r.atom_idx for r in c_recs]
            f1_label = (
                cm.assignment_label
                if cm is not None
                else f"{c_recs[0].ch_multiplicity_13c or 'C'} (C{c_recs[0].atom_idx + 1})"
            )
            best_j_ch = 0.0
            best_dist = 99
            for h_idx in hm.atom_indices:
                for c_rec in c_recs:
                    c_idx = c_rec.atom_idx
                    try:
                        path = Chem.GetShortestPath(mol, h_idx, c_idx)
                    except Exception:
                        continue
                    dist = len(path) - 1
                    if dist == 2:
                        # 2J_CH: strong for carbonyl / sp2-alpha (2.5-5 Hz), moderate for sp3 (2-4 Hz), weak in benzene (~1.1 Hz)
                        ca = mol.GetAtomWithIdx(c_idx)
                        mid = mol.GetAtomWithIdx(path[1])
                        if ca.GetIsAromatic() and mid.GetIsAromatic():
                            j_ch = 1.3  # weak aromatic 2J_CH
                        elif any(
                            b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(ca).GetSymbol() == "O"
                            for b in ca.GetBonds()
                        ):
                            j_ch = 4.8  # strong 2J_CH to C=O
                        else:
                            j_ch = 2.6
                    elif dist == 3:
                        # Compute Boltzmann-averaged 3J_CH over C-M1-M2-H path (Wait: path is H -> M1 -> C_parent -> C_target? No, length 4 = H, C_parent, M2, C_target)
                        j_ch = _mean_3j_ch_hz(
                            ensemble.mol_3d,
                            ensemble.conformer_ids,
                            ensemble.boltzmann_weights,
                            c_idx=path[3],
                            m1_idx=path[2],
                            m2_idx=path[1],
                            h_idx=path[0],
                        )
                    else:
                        continue
                    if j_ch > best_j_ch:
                        best_j_ch = j_ch
                        best_dist = dist
            if best_j_ch >= j_hmbc_cutoff_hz:
                rel_int = float(min(1.0, max(0.20, best_j_ch / 8.0)))
                peaks.append(
                    CrossPeak2D(
                        peak_id=f"hmbc_{h_i}_{c_sym}",
                        experiment="HMBC",
                        f2_ppm=round(hm.delta_ppm, 4),
                        f1_ppm=round(c_recs[0].delta_ppm, 4),
                        f2_atom_indices=list(hm.atom_indices),
                        f1_atom_indices=f1_atoms,
                        f2_label=hm.assignment_label,
                        f1_label=f1_label,
                        intensity=round(rel_int, 3),
                        phase=1,
                        coupling_hz=round(best_j_ch, 2),
                        bond_distance=best_dist,
                        is_diagonal=False,
                    )
                )
    return peaks
