"""Hybrid shift predictor combining HOSE, local Neural MLP, Increment fallback, and 3D anisotropy."""

from __future__ import annotations

from typing import Literal

import numpy as np
from rdkit import Chem

from ..config import NMRConfig
from ..conformers import ConformerEnsemble
from ..molecule import PreparedMolecule
from ..schemas import ShiftPredictionRecord, SolventKey
from .base import ShiftEstimate
from .hose_predictor import HOSEShiftPredictor
from .increment_predictor import IncrementShiftPredictor
from .ml_predictor import MLShiftPredictor

_DIPOLE_STRENGTH: dict[str, float] = {
    "O": 1.6,
    "N": 1.1,
    "F": 1.8,
    "Cl": 1.5,
    "Br": 1.4,
    "I": 1.2,
    "S": 0.9,
}


def _find_carbonyl_bonds(mol_h: Chem.Mol) -> list[tuple[int, int]]:
    """Return (c_idx, o_idx) pairs for C=O bonds."""
    pairs: list[tuple[int, int]] = []
    for bond in mol_h.GetBonds():
        if bond.GetBondType() == Chem.BondType.DOUBLE:
            a1, a2 = bond.GetBeginAtom(), bond.GetEndAtom()
            if a1.GetSymbol() == "C" and a2.GetSymbol() == "O":
                pairs.append((a1.GetIdx(), a2.GetIdx()))
            elif a1.GetSymbol() == "O" and a2.GetSymbol() == "C":
                pairs.append((a2.GetIdx(), a1.GetIdx()))
    return pairs


def _find_aromatic_rings(mol_h: Chem.Mol) -> list[tuple[int, ...]]:
    """Return 5- and 6-membered aromatic rings."""
    ring_info = mol_h.GetRingInfo()
    rings: list[tuple[int, ...]] = []
    for ring in ring_info.AtomRings():
        if 5 <= len(ring) <= 6 and all(mol_h.GetAtomWithIdx(i).GetIsAromatic() for i in ring):
            rings.append(tuple(ring))
    return rings


def _compute_3d_anisotropy_per_proton(
    prepared: PreparedMolecule,
    ensemble: ConformerEnsemble,
) -> dict[int, float]:
    """Compute Boltzmann-weighted 3D magnetic anisotropy + electric-field + ring-axial effects (ppm)."""
    mol_h = prepared.mol_h
    h_indices = [a.GetIdx() for a in mol_h.GetAtoms() if a.GetSymbol() == "H"]
    if not h_indices:
        return {}

    carbonyls = _find_carbonyl_bonds(mol_h)
    ar_rings = _find_aromatic_rings(mol_h)
    polar_atoms = [
        a.GetIdx() for a in mol_h.GetAtoms() if a.GetSymbol() in _DIPOLE_STRENGTH
    ]

    # Identify 6-membered saturated/aliphatic rings for axial vs equatorial C-H anisotropy
    ring_info = mol_h.GetRingInfo()
    aliphatic_6rings = [
        tuple(r)
        for r in ring_info.AtomRings()
        if len(r) == 6 and not all(mol_h.GetAtomWithIdx(i).GetIsAromatic() for i in r)
    ]

    # Precompute aromatic ring normals & centroids and carbonyl/dipole contributions per conformer
    totals = {h: 0.0 for h in h_indices}

    for cid, w in zip(ensemble.conformer_ids, ensemble.boltzmann_weights):
        coords = np.array(ensemble.mol_3d.GetConformer(cid).GetPositions(), dtype=np.float64)

        # Carbonyl cones
        co_data: list[tuple[np.ndarray, np.ndarray]] = []
        for c_i, o_i in carbonyls:
            mid = 0.5 * (coords[c_i] + coords[o_i])
            axis = coords[o_i] - coords[c_i]
            norm = float(np.linalg.norm(axis))
            if norm > 1e-4:
                co_data.append((mid, axis / norm))

        # Aromatic ring centroids & normals
        ring_data: list[tuple[np.ndarray, np.ndarray, set[int]]] = []
        for ring in ar_rings:
            pts = coords[list(ring)]
            centroid = np.mean(pts, axis=0)
            v1 = pts[1] - pts[0]
            v2 = pts[2] - pts[0]
            normal = np.cross(v1, v2)
            n_norm = float(np.linalg.norm(normal))
            if n_norm > 1e-4:
                ring_data.append((centroid, normal / n_norm, set(ring)))

        # Aliphatic 6-ring mean plane normals
        aliph_ring_normals: dict[int, np.ndarray] = {}
        for ring in aliphatic_6rings:
            pts = coords[list(ring)]
            centered = pts - np.mean(pts, axis=0)
            _, _, vt = np.linalg.svd(centered)
            normal = vt[-1]
            for atom_i in ring:
                aliph_ring_normals[atom_i] = normal

        for h_idx in h_indices:
            parent = mol_h.GetAtomWithIdx(h_idx).GetNeighbors()[0]
            p_idx = parent.GetIdx()
            pos = coords[h_idx]
            delta_3d = 0.0

            # 1) Carbonyl McConnell cone (deshields in-plane, shields perpendicular cone)
            for mid, axis in co_data:
                vec = pos - mid
                r = float(np.linalg.norm(vec))
                if 1.6 < r < 6.5:
                    cos_theta = float(np.dot(vec, axis)) / r
                    # Positive cos^2(theta) near C=O axis -> deshielded; perpendicular (pi-cloud) -> shielded
                    delta_3d += 1.8 * (3.0 * cos_theta * cos_theta - 1.0) / (r ** 3)

            # 2) Aromatic ring current (above ring face shields, in-plane deshields)
            for centroid, normal, ring_set in ring_data:
                if p_idx in ring_set:
                    continue
                vec = pos - centroid
                r = float(np.linalg.norm(vec))
                if 1.8 < r < 7.0:
                    cos_theta = float(np.dot(vec, normal)) / r
                    delta_3d += 18.0 * (1.0 - 3.0 * cos_theta * cos_theta) / (r ** 3)

            # 3) Through-space polar C-X electric field
            ch_vec = pos - coords[p_idx]
            ch_norm = float(np.linalg.norm(ch_vec))
            if ch_norm > 1e-4:
                ch_unit = ch_vec / ch_norm
                for x_idx in polar_atoms:
                    if x_idx == p_idx:
                        continue
                    x_atom = mol_h.GetAtomWithIdx(x_idx)
                    # Skip atoms bonded to p_idx (already covered by alpha HOSE/increments)
                    if any(nb.GetIdx() == p_idx for nb in x_atom.GetNeighbors()):
                        continue
                    vec_hx = pos - coords[x_idx]
                    r = float(np.linalg.norm(vec_hx))
                    if 1.8 < r < 5.2:
                        strength = _DIPOLE_STRENGTH[x_atom.GetSymbol()]
                        # Projection of X->H dipole onto C-H bond
                        cos_dip = float(np.dot(vec_hx / r, ch_unit))
                        delta_3d += 0.65 * strength * cos_dip / (r * r)

            # 4) Axial vs equatorial 6-ring C-H σ-bond anisotropy
            if p_idx in aliph_ring_normals and ch_norm > 1e-4:
                normal = aliph_ring_normals[p_idx]
                cos_ax = abs(float(np.dot(ch_vec / ch_norm, normal)))
                # Axial C-H (cos_ax ~ 0.85..1.0) is upfield (~ -0.28 ppm) vs equatorial (~ +0.28 ppm)
                delta_3d += -0.60 * (cos_ax - 0.55)

            totals[h_idx] += w * delta_3d

    # Terminal =CH2 cis/trans Tobey-Simon substituent correction
    c0_coords = np.array(ensemble.mol_3d.GetConformer(ensemble.conformer_ids[0]).GetPositions())
    for atom in mol_h.GetAtoms():
        if atom.GetSymbol() == "C" and atom.GetHybridization() == Chem.HybridizationType.SP2:
            hs = [n.GetIdx() for n in atom.GetNeighbors() if n.GetSymbol() == "H"]
            heavy_nbs = [n for n in atom.GetNeighbors() if n.GetSymbol() != "H"]
            if len(hs) == 2 and len(heavy_nbs) == 1:
                partner = heavy_nbs[0]
                if partner.GetSymbol() == "C":
                    partner_subs = [
                        n for n in partner.GetNeighbors() if n.GetIdx() != atom.GetIdx() and n.GetSymbol() != "H"
                    ]
                    if len(partner_subs) == 1:
                        sub = partner_subs[0]
                        d0 = float(np.linalg.norm(c0_coords[hs[0]] - c0_coords[sub.GetIdx()]))
                        d1 = float(np.linalg.norm(c0_coords[hs[1]] - c0_coords[sub.GetIdx()]))
                        # Cis proton is closer to substituent
                        cis_h, trans_h = (hs[0], hs[1]) if d0 < d1 else (hs[1], hs[0])
                        sym_s = sub.GetSymbol()
                        is_ewg = sym_s in {"O", "N", "F", "Cl", "Br"} or any(
                            b.GetBondType() in (Chem.BondType.DOUBLE, Chem.BondType.TRIPLE)
                            for b in sub.GetBonds()
                        )
                        split = 0.35 if is_ewg else -0.09
                        totals[cis_h] += split
                        totals[trans_h] -= split

    return totals


class HybridShiftPredictor:
    """Unified shift prediction pipeline coordinating HOSE, ML, Increment, and 3D effects."""

    def __init__(self, config: NMRConfig) -> None:
        self._config = config
        self.hose = HOSEShiftPredictor(config.hose_db_path, max_radius=config.hose_max_radius)
        self.ml = MLShiftPredictor(config.ml_weights_path)
        self.increment = IncrementShiftPredictor()

    def active_backend_description(self) -> str:
        mode = self._config.predictor_mode
        parts: list[str] = []
        if mode in ("hybrid", "hose") and self.hose.is_available():
            parts.append("NMRShiftDB2-HOSE")
        if mode in ("hybrid", "ml") and self.ml.is_available():
            parts.append("3D-GNN" if self.ml.name == "nmrshiftdb2-3d-gnn" else "Neural-MLP")
        if not parts or mode in ("hybrid", "increment"):
            parts.append("Additivity-3D")
        return " + ".join(parts)

    def _has_charged_or_sulfoxide_neighbor(self, mol: Chem.Mol, atom_idx: int) -> bool:
        """Return True if atom is within 2 bonds of a charged heteroatom or S=O/SO2."""
        start = mol.GetAtomWithIdx(atom_idx)
        for nb1 in start.GetNeighbors():
            if nb1.GetFormalCharge() != 0 and nb1.GetSymbol() not in {"C", "H"}:
                return True
            for nb2 in nb1.GetNeighbors():
                if nb2.GetIdx() == atom_idx:
                    continue
                if nb2.GetFormalCharge() != 0 and nb2.GetSymbol() not in {"C", "H"}:
                    return True
                if nb2.GetSymbol() == "S" and any(
                    o.GetSymbol() == "O" for o in nb2.GetNeighbors()
                ):
                    return True
        return False

    def _blend_estimates(
        self,
        hose_est: ShiftEstimate | None,
        ml_est: ShiftEstimate | None,
        inc_est: ShiftEstimate,
        nucleus: Literal["1H", "13C"] = "1H",
        cap_shallow_hose: bool = False,
    ) -> ShiftEstimate:
        mode = self._config.predictor_mode
        if mode == "increment":
            return inc_est
        if mode == "ml" and ml_est is not None:
            return ml_est
        if mode == "hose" and hose_est is not None:
            return hose_est

        # Hybrid blending (for 1H, smoothly down-weight ML if it diverges >0.85 ppm from additivity)
        if ml_est is not None:
            w_ml = 0.75
            if nucleus == "1H":
                diff = abs(ml_est.delta_ppm - inc_est.delta_ppm)
                if diff > 0.85:
                    w_ml = max(0.25, 0.75 - 0.50 * (diff - 0.85) / 0.85)
            fallback = ShiftEstimate(
                delta_ppm=w_ml * ml_est.delta_ppm + (1.0 - w_ml) * inc_est.delta_ppm,
                std_dev_ppm=ml_est.std_dev_ppm,
                source="hybrid",
                confidence=0.70,
                solvent_correction_ppm=ml_est.solvent_correction_ppm,
            )
        else:
            fallback = inc_est
        if hose_est is None:
            return fallback

        r = hose_est.hose_radius_matched or 1
        cnt = hose_est.hose_sample_count
        if nucleus == "13C":
            if r >= 5 or (r == 4 and cnt >= 2):
                w_hose = 0.94 if ml_est is not None else 1.0
            elif r == 4 or (r == 3 and cnt >= 2):
                w_hose = 0.85
            elif r == 3:
                w_hose = 0.72
            else:
                w_hose = 0.52
        else:
            if r >= 5 or (r == 4 and cnt >= 2):
                w_hose = 0.94 if ml_est is not None else 1.0
            elif r == 4:
                w_hose = 0.80
            elif r == 3 and cnt >= 2:
                w_hose = 0.72
            elif r == 3:
                w_hose = 0.58
            elif r == 2:
                w_hose = 0.40
            else:
                w_hose = 0.22
            if cap_shallow_hose and r <= 2:
                w_hose = min(w_hose, 0.15)

        if w_hose >= 0.99:
            return hose_est

        blended_delta = w_hose * hose_est.delta_ppm + (1.0 - w_hose) * fallback.delta_ppm
        return ShiftEstimate(
            delta_ppm=round(blended_delta, 4),
            std_dev_ppm=hose_est.std_dev_ppm,
            source="hybrid" if ml_est is not None else "hose",
            hose_radius_matched=hose_est.hose_radius_matched,
            hose_sample_count=hose_est.hose_sample_count,
            confidence=round(max(hose_est.confidence, fallback.confidence), 3),
            solvent_correction_ppm=hose_est.solvent_correction_ppm,
        )

    def predict_shifts(
        self,
        prepared: PreparedMolecule,
        ensemble: ConformerEnsemble,
        nucleus: Literal["1H", "13C"],
        solvent: SolventKey,
        d2o_shake: bool = False,
        shift_overrides: dict[int, float] | None = None,
    ) -> list[ShiftPredictionRecord]:
        """Predict chemical shifts with 3D diastereotopic refinement and symmetry averaging."""
        overrides = shift_overrides or {}
        inc_preds = self.increment.predict(prepared, ensemble, nucleus, solvent)
        hose_preds = (
            self.hose.predict(prepared, ensemble, nucleus, solvent)
            if self.hose.is_available() and self._config.predictor_mode in ("hybrid", "hose")
            else {}
        )
        ml_preds = (
            self.ml.predict(prepared, ensemble, nucleus, solvent)
            if self.ml.is_available() and self._config.predictor_mode in ("hybrid", "ml")
            else {}
        )

        # Combine baseline estimates per NMR-active atom
        combined: dict[int, ShiftEstimate] = {}
        for idx, inc_est in inc_preds.items():
            cap = nucleus == "1H" and self._has_charged_or_sulfoxide_neighbor(prepared.mol_h, idx)
            combined[idx] = self._blend_estimates(
                hose_preds.get(idx), ml_preds.get(idx), inc_est, nucleus=nucleus, cap_shallow_hose=cap
            )

        # Apply 3D anisotropy corrections to ¹H (and enforce diastereotopic vs equivalent rules)
        anis_corr: dict[int, float] = (
            _compute_3d_anisotropy_per_proton(prepared, ensemble) if nucleus == "1H" else {}
        )

        raw_deltas: dict[int, float] = {}
        applied_anis: dict[int, float] = {}

        if nucleus == "1H":
            # Group H atoms by parent heavy atom so non-diastereotopic protons keep baseline
            by_parent: dict[int, list[int]] = {}
            for idx in combined:
                p_idx = prepared.mol_h.GetAtomWithIdx(idx).GetNeighbors()[0].GetIdx()
                by_parent.setdefault(p_idx, []).append(idx)

            for p_idx, hs in by_parent.items():
                if len(hs) == 2 and prepared.atom_symmetry_class[hs[0]] != prepared.atom_symmetry_class[hs[1]]:
                    # Diastereotopic pair: center 3D anisotropy around pair mean so relative Δδ is physical
                    a0, a1 = anis_corr.get(hs[0], 0.0), anis_corr.get(hs[1], 0.0)
                    mean_a = 0.5 * (a0 + a1)
                    d0 = float(np.clip(a0 - mean_a, -0.55, 0.55))
                    d1 = float(np.clip(a1 - mean_a, -0.55, 0.55))
                    # If 3D symmetry happened to cancel out completely on a genuine diastereotopic CH2,
                    # preserve a minimal physical conformational split (>= 0.06 ppm) so AB splitting manifests.
                    if abs(d0 - d1) < 0.05:
                        sign = 1.0 if hs[0] < hs[1] else -1.0
                        d0, d1 = 0.04 * sign, -0.04 * sign
                    applied_anis[hs[0]] = round(d0, 4)
                    applied_anis[hs[1]] = round(d1, 4)
                    raw_deltas[hs[0]] = combined[hs[0]].delta_ppm + d0
                    raw_deltas[hs[1]] = combined[hs[1]].delta_ppm + d1
                else:
                    for h in hs:
                        applied_anis[h] = 0.0
                        raw_deltas[h] = combined[h].delta_ppm
        else:
            for idx, est in combined.items():
                applied_anis[idx] = 0.0
                raw_deltas[idx] = est.delta_ppm

        # Average shifts strictly across chemically equivalent atoms (identical symmetry_class)
        by_sym: dict[int, list[int]] = {}
        for idx in combined:
            sym_cls = prepared.atom_symmetry_class[idx]
            by_sym.setdefault(sym_cls, []).append(idx)

        final_deltas: dict[int, float] = {}
        for sym_cls, members in by_sym.items():
            # If user manually overrode one member of an equivalence class (or specific atom),
            # check if all members or single atom override applies
            member_overrides = [overrides[m] for m in members if m in overrides]
            if member_overrides:
                avg_val = sum(member_overrides) / len(member_overrides)
                for m in members:
                    final_deltas[m] = avg_val
            else:
                avg_val = sum(raw_deltas[m] for m in members) / len(members)
                for m in members:
                    final_deltas[m] = avg_val

        records: list[ShiftPredictionRecord] = []
        for idx in sorted(combined):
            est = combined[idx]
            atom = prepared.mol_h.GetAtomWithIdx(idx)
            sym = atom.GetSymbol()
            sym_cls = prepared.atom_symmetry_class[idx]
            is_override = any(m in overrides for m in by_sym[sym_cls])
            is_exch = idx in prepared.exchangeable_h_atoms
            suppressed = bool(d2o_shake and is_exch and nucleus == "1H")

            mult_13c: Literal["CH3", "CH2", "CH", "C"] | None = None
            if nucleus == "13C":
                n_h = sum(1 for nb in atom.GetNeighbors() if nb.GetSymbol() == "H")
                mult_13c = (
                    "CH3" if n_h >= 3 else ("CH2" if n_h == 2 else ("CH" if n_h == 1 else "C"))
                )

            records.append(
                ShiftPredictionRecord(
                    atom_idx=idx,
                    heavy_atom_idx=prepared.heavy_parent_by_atom[idx],
                    element=sym,
                    symmetry_class=sym_cls,
                    delta_ppm=round(final_deltas[idx], 4),
                    base_delta_ppm=round(est.delta_ppm, 4),
                    anisotropy_correction_ppm=round(applied_anis.get(idx, 0.0), 4),
                    solvent_correction_ppm=round(est.solvent_correction_ppm, 4),
                    std_dev_ppm=round(est.std_dev_ppm, 3) if est.std_dev_ppm is not None else None,
                    source="override" if is_override else est.source,
                    hose_radius_matched=est.hose_radius_matched,
                    hose_sample_count=est.hose_sample_count,
                    confidence=1.0 if is_override else est.confidence,
                    is_exchangeable=is_exch,
                    is_suppressed_by_d2o=suppressed,
                    is_diastereotopic=idx in prepared.diastereotopic_atoms,
                    ch_multiplicity_13c=mult_13c,
                )
            )
        return records
