"""Local NMRShiftDB2 SQLite HOSE-code chemical shift predictor (radius 6 down to 1)."""

from __future__ import annotations

import sqlite3
import threading
from pathlib import Path
from typing import Literal

from ..conformers import ConformerEnsemble
from ..hose import generate_hose_codes
from ..molecule import PreparedMolecule
from ..schemas import SolventKey
from ..solvents import SOLVENTS
from .base import ShiftEstimate, ShiftPredictorInterface

SOLVENT_TO_ID: dict[SolventKey, int] = {
    "CDCl3": 1,
    "DMSO-d6": 2,
    "CD3OD": 3,
    "D2O": 4,
    "Aceton-d6": 5,
    "Benzol-d6": 6,
    "CD2Cl2": 7,
    "CD3CN": 8,
}


class HOSEShiftPredictor(ShiftPredictorInterface):
    """Hierarchical HOSE-code lookup backed by a local SQLite index of NMRShiftDB2."""

    def __init__(self, db_path: Path | None, max_radius: int = 6) -> None:
        self._db_path = db_path
        self._max_radius = max(1, min(6, max_radius))
        self._local = threading.local()

    @property
    def name(self) -> str:
        return "nmrshiftdb2-hose"

    def is_available(self) -> bool:
        return self._db_path is not None and self._db_path.is_file()

    def _get_conn(self) -> sqlite3.Connection | None:
        if not self.is_available() or self._db_path is None:
            return None
        conn: sqlite3.Connection | None = getattr(self._local, "conn", None)
        db_str = str(self._db_path)
        if conn is None or getattr(self._local, "db_str", None) != db_str:
            uri = f"file:{self._db_path.as_posix()}?mode=ro"
            try:
                conn = sqlite3.connect(uri, uri=True, check_same_thread=False)
            except sqlite3.OperationalError:
                conn = sqlite3.connect(db_str, check_same_thread=False)
            self._local.conn = conn
            self._local.db_str = db_str
        return conn

    def _query_hose(
        self,
        conn: sqlite3.Connection,
        nucleus_id: int,
        radius: int,
        solvent_id: int,
        hose_hash: bytes,
    ) -> tuple[int, float, float] | None:
        cur = conn.execute(
            "SELECT count, mean_ppm, std_ppm FROM hose_stats "
            "WHERE nucleus = ? AND radius = ? AND solvent_id = ? AND hose_hash = ?",
            (nucleus_id, radius, solvent_id, hose_hash),
        )
        row = cur.fetchone()
        if row is None:
            return None
        return int(row[0]), float(row[1]), float(row[2])

    def _lookup_heavy_atom(
        self,
        conn: sqlite3.Connection,
        mol_heavy: PreparedMolecule,
        heavy_idx_in_mh: int,
        nucleus_id: int,
        solvent: SolventKey,
        is_aromatic: bool,
        is_exchangeable_parent: bool,
    ) -> ShiftEstimate | None:
        stereo_codes = generate_hose_codes(
            mol_heavy.mol_heavy, heavy_idx_in_mh, max_radius=6, include_stereo=True
        )
        topo_codes = generate_hose_codes(
            mol_heavy.mol_heavy, heavy_idx_in_mh, max_radius=6, include_stereo=False
        )
        sol_id = SOLVENT_TO_ID[solvent]
        sol_spec = SOLVENTS[solvent]

        for radius in range(self._max_radius, 0, -1):
            s_digest = stereo_codes.digest(radius)
            # 1) Exact solvent + stereochemical HOSE
            hit = self._query_hose(conn, nucleus_id, radius, sol_id, s_digest)
            if hit is not None and (hit[0] >= 2 or radius >= 4):
                count, mean_ppm, std_ppm = hit
                conf = min(0.98, 0.48 + 0.08 * radius + 0.02 * min(count, 5))
                return ShiftEstimate(
                    delta_ppm=mean_ppm,
                    std_dev_ppm=std_ppm,
                    source="hose",
                    hose_radius_matched=radius,
                    hose_sample_count=count,
                    confidence=round(conf, 3),
                    solvent_correction_ppm=0.0,
                )

            # 2) Global all-solvent stereochemical HOSE
            hit_global = self._query_hose(conn, nucleus_id, radius, 0, s_digest)
            if hit_global is not None and (hit_global[0] >= 2 or radius >= 4):
                count, mean_ppm, std_ppm = hit_global
                sol_corr = 0.0
                if nucleus_id == 1:
                    if is_exchangeable_parent:
                        sol_corr = sol_spec.h1_polar_offset_ppm * 0.7
                    elif is_aromatic:
                        sol_corr = sol_spec.h1_aromatic_offset_ppm
                conf = min(0.94, 0.44 + 0.08 * radius + 0.02 * min(count, 5))
                return ShiftEstimate(
                    delta_ppm=mean_ppm + sol_corr,
                    std_dev_ppm=std_ppm,
                    source="hose",
                    hose_radius_matched=radius,
                    hose_sample_count=count,
                    confidence=round(conf, 3),
                    solvent_correction_ppm=round(sol_corr, 3),
                )

            # 3) Topological HOSE (when stereochemical tags differ from older 2D DB records)
            t_digest = topo_codes.digest(radius)
            if t_digest != s_digest:
                hit_topo_sol = self._query_hose(conn, nucleus_id, radius, sol_id, t_digest)
                if hit_topo_sol is not None and (hit_topo_sol[0] >= 2 or radius >= 3):
                    count, mean_ppm, std_ppm = hit_topo_sol
                    conf = min(0.91, 0.42 + 0.075 * radius + 0.015 * min(count, 5))
                    return ShiftEstimate(
                        delta_ppm=mean_ppm,
                        std_dev_ppm=std_ppm,
                        source="hose",
                        hose_radius_matched=radius,
                        hose_sample_count=count,
                        confidence=round(conf, 3),
                    )
                hit_topo_global = self._query_hose(conn, nucleus_id, radius, 0, t_digest)
                if hit_topo_global is not None and (hit_topo_global[0] >= 2 or radius >= 3):
                    count, mean_ppm, std_ppm = hit_topo_global
                    sol_corr = (
                        sol_spec.h1_polar_offset_ppm * 0.7
                        if (nucleus_id == 1 and is_exchangeable_parent)
                        else (sol_spec.h1_aromatic_offset_ppm if (nucleus_id == 1 and is_aromatic) else 0.0)
                    )
                    conf = min(0.88, 0.40 + 0.07 * radius + 0.015 * min(count, 5))
                    return ShiftEstimate(
                        delta_ppm=mean_ppm + sol_corr,
                        std_dev_ppm=std_ppm,
                        source="hose",
                        hose_radius_matched=radius,
                        hose_sample_count=count,
                        confidence=round(conf, 3),
                        solvent_correction_ppm=round(sol_corr, 3),
                    )
        return None

    def predict(
        self,
        prepared: PreparedMolecule,
        ensemble: ConformerEnsemble,
        nucleus: Literal["1H", "13C"],
        solvent: SolventKey,
    ) -> dict[int, ShiftEstimate]:
        conn = self._get_conn()
        if conn is None:
            return {}

        orig_to_mh = {orig: mh_i for mh_i, orig in enumerate(prepared.heavy_orig_indices)}
        results: dict[int, ShiftEstimate] = {}
        heavy_cache: dict[int, ShiftEstimate | None] = {}

        if nucleus == "13C":
            for atom in prepared.mol_h.GetAtoms():
                if atom.GetSymbol() != "C":
                    continue
                idx = atom.GetIdx()
                mh_idx = orig_to_mh[idx]
                est = self._lookup_heavy_atom(
                    conn,
                    prepared,
                    mh_idx,
                    nucleus_id=13,
                    solvent=solvent,
                    is_aromatic=bool(atom.GetIsAromatic()),
                    is_exchangeable_parent=False,
                )
                if est is not None:
                    results[idx] = est
        else:
            for atom in prepared.mol_h.GetAtoms():
                if atom.GetSymbol() != "H":
                    continue
                idx = atom.GetIdx()
                parent = atom.GetNeighbors()[0]
                p_idx = parent.GetIdx()
                if p_idx not in heavy_cache:
                    mh_idx = orig_to_mh[p_idx]
                    heavy_cache[p_idx] = self._lookup_heavy_atom(
                        conn,
                        prepared,
                        mh_idx,
                        nucleus_id=1,
                        solvent=solvent,
                        is_aromatic=bool(parent.GetIsAromatic()),
                        is_exchangeable_parent=idx in prepared.exchangeable_h_atoms,
                    )
                est = heavy_cache[p_idx]
                if est is not None:
                    results[idx] = est
        return results
