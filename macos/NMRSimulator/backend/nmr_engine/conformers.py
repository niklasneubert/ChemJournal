"""ETKDGv3 3D conformer ensemble generation, MMFF94s/UFF optimization, RMSD pruning, and Boltzmann weighting."""

from __future__ import annotations

import math
import threading
from collections import OrderedDict
from dataclasses import dataclass

import numpy as np
from rdkit import Chem
from rdkit.Chem import AllChem, rdMolAlign, rdMolDescriptors

from .config import NMRConfig

# Gas constant in kcal / (mol * K)
R_KCAL_PER_MOL_K = 0.00198720425864083


@dataclass(frozen=True)
class ConformerEnsemble:
    """Boltzmann-weighted 3D conformer ensemble."""

    mol_3d: Chem.Mol
    conformer_ids: tuple[int, ...]
    energies_kcal: tuple[float, ...]
    boltzmann_weights: tuple[float, ...]
    force_field: str
    num_generated: int
    num_retained: int
    temperature_kelvin: float

    @property
    def lowest_energy(self) -> float:
        return min(self.energies_kcal) if self.energies_kcal else 0.0


class ConformerCache:
    """Thread-safe bounded LRU cache keyed by (inchi_key, temperature_kelvin)."""

    def __init__(self, max_size: int = 128) -> None:
        self._max_size = max(1, max_size)
        self._lock = threading.RLock()
        self._data: OrderedDict[tuple[str, float], ConformerEnsemble] = OrderedDict()

    def get(self, key: tuple[str, float]) -> ConformerEnsemble | None:
        with self._lock:
            val = self._data.get(key)
            if val is not None:
                self._data.move_to_end(key)
            return val

    def put(self, key: tuple[str, float], value: ConformerEnsemble) -> None:
        with self._lock:
            self._data[key] = value
            self._data.move_to_end(key)
            while len(self._data) > self._max_size:
                self._data.popitem(last=False)

    def clear(self) -> None:
        with self._lock:
            self._data.clear()


def _optimize_conformers(mol: Chem.Mol) -> tuple[list[tuple[int, float]], str]:
    """Optimize all embedded conformers with MMFF94s, falling back to UFF if unsupported."""
    conf_ids = [c.GetId() for c in mol.GetConformers()]
    if AllChem.MMFFHasAllMoleculeParams(mol):
        results = AllChem.MMFFOptimizeMoleculeConfs(
            mol, maxIters=400, mmffVariant="MMFF94s", numThreads=0
        )
        energies: list[tuple[int, float]] = []
        valid = True
        for cid, (not_converged, energy) in zip(conf_ids, results):
            if not math.isfinite(energy) or not_converged == -1:
                valid = False
                break
            energies.append((cid, float(energy)))
        if valid and energies:
            return energies, "MMFF94s"

    # Fallback to UFF (e.g., for organoboron, organosilicon, or unusual heteroatoms)
    try:
        uff_results = AllChem.UFFOptimizeMoleculeConfs(mol, maxIters=500, numThreads=0)
        uff_energies: list[tuple[int, float]] = []
        for cid, (not_converged, energy) in zip(conf_ids, uff_results):
            if math.isfinite(energy) and not_converged != -1:
                uff_energies.append((cid, float(energy)))
        if uff_energies:
            return uff_energies, "UFF"
    except Exception:
        pass

    return [(cid, 0.0) for cid in conf_ids], "ETKDGv3-unrelaxed"


def _prune_conformers_by_rmsd(
    mol: Chem.Mol,
    sorted_pairs: list[tuple[int, float]],
    threshold_angstrom: float,
) -> list[tuple[int, float]]:
    """Keep lowest-energy diverse conformers separated by at least ``threshold_angstrom`` heavy-atom RMSD."""
    if len(sorted_pairs) <= 1 or threshold_angstrom <= 0:
        return sorted_pairs

    heavy_mol = Chem.RemoveHs(mol)
    retained: list[tuple[int, float]] = []
    for cid, energy in sorted_pairs:
        is_duplicate = False
        for kept_id, _ in retained:
            try:
                rmsd = float(rdMolAlign.GetBestRMS(heavy_mol, heavy_mol, prbId=cid, refId=kept_id))
            except Exception:
                # Fallback direct coordinate RMSD without symmetry alignment
                c1 = np.array(mol.GetConformer(cid).GetPositions())
                c2 = np.array(mol.GetConformer(kept_id).GetPositions())
                rmsd = float(np.sqrt(np.mean(np.sum((c1 - c2) ** 2, axis=1))))
            if rmsd < threshold_angstrom:
                is_duplicate = True
                break
        if not is_duplicate:
            retained.append((cid, energy))
    return retained


def generate_conformer_ensemble(
    mol_h: Chem.Mol,
    config: NMRConfig,
    inchi_key: str | None = None,
    cache: ConformerCache | None = None,
) -> tuple[ConformerEnsemble, bool]:
    """Generate a deterministic, Boltzmann-weighted 3D conformer ensemble."""
    temp_k = config.temperature_kelvin
    cache_key = (inchi_key, temp_k) if inchi_key else None
    if cache is not None and cache_key is not None:
        cached = cache.get(cache_key)
        if cached is not None:
            return cached, True

    work_mol = Chem.Mol(mol_h)
    n_heavy = work_mol.GetNumHeavyAtoms()
    n_rot = int(rdMolDescriptors.CalcNumRotatableBonds(Chem.RemoveHs(work_mol)))
    num_confs = min(config.max_conformers, max(config.min_conformers, 10 + 5 * n_rot))

    # For very small rigid molecules (e.g. benzene, ethanol), 12 conformers is plenty and fast.
    # For large macro/polycyclic systems (> 40 heavy atoms), cap embedding count to keep < 2s latency.
    if n_heavy <= 6 and n_rot <= 2:
        num_confs = min(num_confs, 12)
    elif n_heavy >= 40:
        num_confs = min(num_confs, 18)

    params = AllChem.ETKDGv3()
    params.randomSeed = config.conformer_seed
    params.numThreads = 0
    params.maxIterations = 60
    params.useSmallRingTorsions = True
    params.useMacrocycleTorsions = True
    params.pruneRmsThresh = -1.0  # Prune post-optimization so energies determine representatives

    conf_ids = list(AllChem.EmbedMultipleConfs(work_mol, numConfs=num_confs, params=params))
    if not conf_ids:
        # Fallback with random coords for strained/polycyclic molecules
        params.useRandomCoords = True
        params.maxIterations = 60
        conf_ids = list(
            AllChem.EmbedMultipleConfs(work_mol, numConfs=max(4, num_confs // 2), params=params)
        )

    if not conf_ids:
        # Fallback if user drew physically impossible strained chiral constraints
        params.enforceChirality = False
        conf_ids = list(
            AllChem.EmbedMultipleConfs(work_mol, numConfs=max(4, num_confs // 2), params=params)
        )

    if not conf_ids:
        # Final fallback: 2D->3D single conformer embedding
        AllChem.Compute2DCoords(work_mol)
        conf_ids = [0]

    energies, ff_name = _optimize_conformers(work_mol)
    energies.sort(key=lambda item: item[1])
    retained = _prune_conformers_by_rmsd(work_mol, energies, config.rmsd_prune_threshold)

    # Prune excessive high-energy conformers (> 6 kcal/mol above minimum -> weight < 4e-5 at 298 K)
    e_min = retained[0][1]
    retained_filtered = [pair for pair in retained if (pair[1] - e_min) <= 6.0] or [retained[0]]

    # Build clean molecule containing only retained conformers ordered by energy
    clean_mol = Chem.Mol(work_mol)
    clean_mol.RemoveAllConformers()
    new_cids: list[int] = []
    new_energies: list[float] = []
    for old_cid, energy in retained_filtered:
        conf = Chem.Conformer(work_mol.GetConformer(old_cid))
        conf.SetId(len(new_cids))
        clean_mol.AddConformer(conf, assignId=True)
        new_cids.append(conf.GetId())
        new_energies.append(energy)

    # Boltzmann weights w_k = exp(-(E_k - E_min) / (R * T)) / sum(...)
    rt = R_KCAL_PER_MOL_K * temp_k
    raw_weights = [math.exp(-(e - e_min) / rt) for e in new_energies]
    w_sum = sum(raw_weights) or 1.0
    weights = tuple(w / w_sum for w in raw_weights)

    ensemble = ConformerEnsemble(
        mol_3d=clean_mol,
        conformer_ids=tuple(new_cids),
        energies_kcal=tuple(new_energies),
        boltzmann_weights=weights,
        force_field=ff_name,
        num_generated=len(conf_ids),
        num_retained=len(new_cids),
        temperature_kelvin=temp_k,
    )
    if cache is not None and cache_key is not None:
        cache.put(cache_key, ensemble)
    return ensemble, False
