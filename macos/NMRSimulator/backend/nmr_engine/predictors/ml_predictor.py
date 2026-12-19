"""Local pure-NumPy neural atom-environment chemical shift predictor (trained on NMRShiftDB2)."""

from __future__ import annotations

from pathlib import Path
from typing import Literal

import numpy as np
from rdkit import Chem
from rdkit.Chem import rdPartialCharges

from ..conformers import ConformerEnsemble
from ..molecule import PreparedMolecule
from ..schemas import SolventKey
from ..solvents import SOLVENTS
from .base import ShiftEstimate, ShiftPredictorInterface
from .gnn3d import PureNumpy3DMPNN, build_mol_3d_graph

FEATURE_DIM = 94

_ELEMENTS = ("C", "N", "O", "S", "F", "Cl", "Br", "I", "P", "B", "Si")
_HYBRIDS = (
    Chem.HybridizationType.SP3,
    Chem.HybridizationType.SP2,
    Chem.HybridizationType.SP,
)


def _atom_type_bin(atom: Chem.Atom) -> int:
    """Map an atom to one of 13 topological shell bins."""
    sym = atom.GetSymbol()
    if sym == "C":
        if atom.GetIsAromatic():
            return 2
        hyb = atom.GetHybridization()
        if hyb == Chem.HybridizationType.SP3:
            return 0
        if hyb == Chem.HybridizationType.SP2:
            # Distinguish carbonyl C=O from alkene C=C
            if any(
                b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(atom).GetSymbol() == "O"
                for b in atom.GetBonds()
            ):
                return 12
            return 1
        return 3
    if sym == "N":
        return 4
    if sym == "O":
        return 6 if atom.GetHybridization() == Chem.HybridizationType.SP2 else 5
    if sym == "S":
        return 7
    if sym == "F":
        return 8
    if sym == "Cl":
        return 9
    if sym == "Br":
        return 10
    if sym == "P":
        return 11
    return 3


def extract_heavy_atom_features(
    mol_heavy: Chem.Mol,
    coords_heavy: np.ndarray | None = None,
) -> np.ndarray:
    """Extract deterministic (N_heavy, FEATURE_DIM) float32 descriptors for ML shift prediction."""
    n_atoms = mol_heavy.GetNumAtoms()
    feats = np.zeros((n_atoms, FEATURE_DIM), dtype=np.float32)
    if n_atoms == 0:
        return feats

    work = Chem.Mol(mol_heavy)
    try:
        rdPartialCharges.ComputeGasteigerCharges(work)
    except Exception:
        pass

    ring_info = work.GetRingInfo()
    charges = np.zeros(n_atoms, dtype=np.float32)
    for i in range(n_atoms):
        a = work.GetAtomWithIdx(i)
        if a.HasProp("_GasteigerCharge"):
            val = float(a.GetProp("_GasteigerCharge"))
            if np.isfinite(val):
                charges[i] = np.clip(val, -2.0, 2.0)

    # Precompute adjacency list
    adj: list[list[tuple[int, Chem.BondType, bool]]] = [[] for _ in range(n_atoms)]
    for b in work.GetBonds():
        u, v = b.GetBeginAtomIdx(), b.GetEndAtomIdx()
        adj[u].append((v, b.GetBondType(), b.GetIsConjugated()))
        adj[v].append((u, b.GetBondType(), b.GetIsConjugated()))

    for idx in range(n_atoms):
        atom = work.GetAtomWithIdx(idx)
        row = feats[idx]
        sym = atom.GetSymbol()

        # 0..11: Element one-hot (11 known + 1 other)
        el_idx = _ELEMENTS.index(sym) if sym in _ELEMENTS else len(_ELEMENTS)
        row[el_idx] = 1.0

        # 12..15: Hybridization + aromaticity
        hyb = atom.GetHybridization()
        if hyb in _HYBRIDS:
            row[12 + _HYBRIDS.index(hyb)] = 1.0
        row[15] = 1.0 if atom.GetIsAromatic() else 0.0

        # 16..22: Local valence / charge / H count / rings
        row[16] = float(atom.GetFormalCharge())
        row[17] = float(atom.GetTotalNumHs(includeNeighbors=True)) / 4.0
        row[18] = float(atom.GetDegree()) / 4.0
        r_sizes = ring_info.AtomRingSizes(idx)
        row[19] = 1.0 if 3 in r_sizes else 0.0
        row[20] = 1.0 if 4 in r_sizes else 0.0
        row[21] = 1.0 if 5 in r_sizes else 0.0
        row[22] = 1.0 if any(s >= 6 for s in r_sizes) else 0.0
        row[23] = charges[idx]
        row[24] = 1.0 if atom.GetChiralTag() != Chem.ChiralType.CHI_UNSPECIFIED else 0.0

        # 25..76: Shells 1..4 atom-type counts (4 * 13 = 52 dims)
        dists = {idx: 0}
        queue = [idx]
        for cur in queue:
            d = dists[cur]
            if d >= 4:
                continue
            for nb_idx, _, _ in adj[cur]:
                if nb_idx not in dists:
                    dists[nb_idx] = d + 1
                    queue.append(nb_idx)
        for other_idx, d in dists.items():
            if 1 <= d <= 4:
                t_bin = _atom_type_bin(work.GetAtomWithIdx(other_idx))
                row[25 + (d - 1) * 13 + t_bin] += 1.0

        # 77..86: Bond orders at hop 1 and hop 2 (10 dims)
        for nb_idx, btype, conj in adj[idx]:
            if btype == Chem.BondType.SINGLE:
                row[77] += 1.0
            elif btype == Chem.BondType.DOUBLE:
                row[78] += 1.0
            elif btype == Chem.BondType.TRIPLE:
                row[79] += 1.0
            elif btype == Chem.BondType.AROMATIC:
                row[80] += 1.0
            if conj:
                row[81] += 1.0
            for nb2_idx, btype2, conj2 in adj[nb_idx]:
                if nb2_idx == idx:
                    continue
                if btype2 == Chem.BondType.SINGLE:
                    row[82] += 1.0
                elif btype2 == Chem.BondType.DOUBLE:
                    row[83] += 1.0
                elif btype2 == Chem.BondType.TRIPLE:
                    row[84] += 1.0
                elif btype2 == Chem.BondType.AROMATIC:
                    row[85] += 1.0
                if conj2:
                    row[86] += 1.0

        # 87..93: 3D electrostatic & geometric neighborhood features (7 dims)
        if coords_heavy is not None and len(coords_heavy) == n_atoms:
            diffs = coords_heavy - coords_heavy[idx]
            r = np.linalg.norm(diffs, axis=1)
            mask = r > 0.2
            if np.any(mask):
                r_m = r[mask]
                q_m = charges[mask]
                row[87] = float(np.sum(q_m / r_m))
                row[88] = float(np.sum(q_m / (r_m * r_m)))
                nb_dists = [float(r[nb_idx]) for nb_idx, _, _ in adj[idx]]
                row[89] = float(np.mean(nb_dists)) if nb_dists else 1.5
                row[90] = float(np.sum(np.exp(-0.5 * r_m)))
                # Aromatic and carbonyl proximity scores
                for o_idx in np.where(mask)[0]:
                    oa = work.GetAtomWithIdx(int(o_idx))
                    d3 = float(r[o_idx])
                    if d3 < 5.0:
                        if oa.GetIsAromatic():
                            row[91] += 1.0 / (d3 * d3)
                        if oa.GetSymbol() == "O" and oa.GetHybridization() == Chem.HybridizationType.SP2:
                            row[92] += 1.0 / (d3 * d3)
        row[93] = float(n_atoms) / 50.0

    return feats


class _PureNumpyMLP:
    """Inference-only residual MLP loaded from an .npz weights archive."""

    def __init__(self, weights: dict[str, np.ndarray], prefix: str) -> None:
        xm_key = f"{prefix}_mlp_x_mean" if f"{prefix}_mlp_x_mean" in weights else f"{prefix}_x_mean"
        xs_key = f"{prefix}_mlp_x_std" if f"{prefix}_mlp_x_std" in weights else f"{prefix}_x_std"
        ym_key = f"{prefix}_mlp_y_mean" if f"{prefix}_mlp_y_mean" in weights else f"{prefix}_y_mean"
        ys_key = f"{prefix}_mlp_y_std" if f"{prefix}_mlp_y_std" in weights else f"{prefix}_y_std"
        self.x_mean = weights[xm_key].astype(np.float32)
        self.x_std = np.maximum(weights[xs_key].astype(np.float32), 1e-5)
        self.w1 = weights[f"{prefix}_w1"].astype(np.float32)
        self.b1 = weights[f"{prefix}_b1"].astype(np.float32)
        self.w2 = weights[f"{prefix}_w2"].astype(np.float32)
        self.b2 = weights[f"{prefix}_b2"].astype(np.float32)
        self.w3 = weights[f"{prefix}_w3"].astype(np.float32)
        self.b3 = weights[f"{prefix}_b3"].astype(np.float32)
        self.y_mean = float(weights[ym_key])
        self.y_std = float(weights[ys_key])

    def predict(self, x: np.ndarray) -> np.ndarray:
        xn = (x - self.x_mean) / self.x_std
        h1 = np.maximum(0.0, xn @ self.w1 + self.b1)  # ReLU
        h2 = np.maximum(0.0, h1 @ self.w2 + self.b2) + h1  # Residual connection
        out = (h2 @ self.w3 + self.b3).reshape(-1)
        return np.asarray(out * self.y_std + self.y_mean, dtype=np.float64)


class MLShiftPredictor(ShiftPredictorInterface):
    """Local neural shift predictor (3D-MPNN graph network or residual MLP, pure NumPy CPU-native)."""

    def __init__(self, weights_path: Path | None) -> None:
        self._weights_path = weights_path
        self._models: dict[str, _PureNumpyMLP] | None = None
        self._gnn_models: dict[str, PureNumpy3DMPNN] | None = None
        if weights_path is not None and weights_path.is_file():
            self._load(weights_path)

    def _load(self, path: Path) -> None:
        with np.load(path, allow_pickle=False) as data:
            loaded: dict[str, np.ndarray] = {k: data[k] for k in data.files}
        gnns: dict[str, PureNumpy3DMPNN] = {}
        for prefix in ("h1", "c13"):
            if f"{prefix}_W_in" in loaded:
                gnns[prefix] = PureNumpy3DMPNN.from_npz(loaded, prefix)
        models: dict[str, _PureNumpyMLP] = {}
        for prefix in ("h1", "c13"):
            if f"{prefix}_w1" in loaded:
                models[prefix] = _PureNumpyMLP(loaded, prefix)
        self._gnn_models = gnns if gnns else None
        self._models = models if models else None

    @property
    def name(self) -> str:
        if self._gnn_models is not None:
            return "nmrshiftdb2-3d-gnn"
        return "nmrshiftdb2-neural-mlp"

    def is_available(self) -> bool:
        return self._gnn_models is not None or self._models is not None

    def predict(
        self,
        prepared: PreparedMolecule,
        ensemble: ConformerEnsemble,
        nucleus: Literal["1H", "13C"],
        solvent: SolventKey,
    ) -> dict[int, ShiftEstimate]:
        prefix = "h1" if nucleus == "1H" else "c13"
        gnn_model = self._gnn_models.get(prefix) if self._gnn_models is not None else None
        mlp_model = self._models.get(prefix) if self._models is not None else None
        if gnn_model is None and mlp_model is None:
            return {}

        # Boltzmann-averaged heavy-atom features / 3D graphs over retained conformers
        heavy_idx_list = prepared.heavy_orig_indices
        orig_to_mh = {orig: mh_i for mh_i, orig in enumerate(heavy_idx_list)}
        coords_all = [
            np.array(ensemble.mol_3d.GetConformer(cid).GetPositions())[heavy_idx_list]
            for cid in ensemble.conformer_ids
        ]
        gnn_preds = np.zeros(len(heavy_idx_list), dtype=np.float64)
        mlp_preds = np.zeros(len(heavy_idx_list), dtype=np.float64)
        for coords_h, w in zip(coords_all, ensemble.boltzmann_weights):
            if gnn_model is not None:
                graph = build_mol_3d_graph(prepared.mol_heavy, coords_h)
                gnn_preds += w * gnn_model.predict(graph)
            if mlp_model is not None:
                feats = extract_heavy_atom_features(prepared.mol_heavy, coords_h)
                mlp_preds += w * mlp_model.predict(feats)

        if gnn_model is not None and mlp_model is not None:
            w_gnn = 0.95 if nucleus == "1H" else 0.25
            weighted_preds = w_gnn * gnn_preds + (1.0 - w_gnn) * mlp_preds
        elif gnn_model is not None:
            weighted_preds = gnn_preds
        else:
            weighted_preds = mlp_preds

        sol_spec = SOLVENTS[solvent]
        estimates: dict[int, ShiftEstimate] = {}
        if nucleus == "13C":
            for atom in prepared.mol_h.GetAtoms():
                if atom.GetSymbol() == "C":
                    idx = atom.GetIdx()
                    mh_i = orig_to_mh[idx]
                    delta = float(np.clip(weighted_preds[mh_i], -20.0, 250.0))
                    estimates[idx] = ShiftEstimate(
                        delta_ppm=round(delta, 3),
                        std_dev_ppm=2.8,
                        source="ml",
                        confidence=0.72,
                    )
        else:
            for atom in prepared.mol_h.GetAtoms():
                if atom.GetSymbol() == "H":
                    idx = atom.GetIdx()
                    parent = atom.GetNeighbors()[0]
                    p_idx = parent.GetIdx()
                    mh_i = orig_to_mh[p_idx]
                    sol_corr = 0.0
                    if idx in prepared.exchangeable_h_atoms:
                        sol_corr = sol_spec.h1_polar_offset_ppm * 0.7
                    elif parent.GetIsAromatic():
                        sol_corr = sol_spec.h1_aromatic_offset_ppm
                    delta = float(np.clip(weighted_preds[mh_i] + sol_corr, -2.0, 16.0))
                    estimates[idx] = ShiftEstimate(
                        delta_ppm=round(delta, 3),
                        std_dev_ppm=0.30,
                        source="ml",
                        confidence=0.70,
                        solvent_correction_ppm=round(sol_corr, 3),
                    )
        return estimates
