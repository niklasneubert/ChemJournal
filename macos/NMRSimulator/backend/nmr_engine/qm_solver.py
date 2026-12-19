"""Exact quantum-mechanical Spin-Hamiltonian solver with M_z block diagonalization and composite-spin symmetry."""

from __future__ import annotations

import itertools
import math
from dataclasses import dataclass

import numpy as np

from .config import NMRConfig
from .couplings import CouplingNetwork
from .molecule import PreparedMolecule
from .schemas import ExperimentType, ShiftPredictionRecord, SpinClusterInfo


@dataclass(frozen=True)
class SpectralTransition:
    """Single quantum-mechanical NMR transition line."""

    freq_hz: float
    delta_ppm: float
    intensity: float
    cluster_id: int
    # Fractional intensity contribution per atom_idx (exact sum == intensity)
    atom_weights: dict[int, float]
    dept_sign: int = 1


@dataclass(frozen=True)
class QMSimulationOutput:
    """Complete set of QM transitions and cluster diagnostics."""

    transitions: list[SpectralTransition]
    clusters: list[SpinClusterInfo]
    used_subclustering: bool
    approximations: list[str]


@dataclass
class _CompositeSpinGroup:
    """Group of magnetically equivalent spin-1/2 nuclei."""

    group_id: int
    atom_indices: tuple[int, ...]
    delta_ppm: float
    nu_hz: float

    @property
    def n_spins(self) -> int:
        return len(self.atom_indices)


def _catalan_degeneracy(n: int, two_s: int) -> int:
    """Multiplicity w(N, S) of total spin S = two_s/2 from N spin-1/2 particles."""
    if two_s < 0 or two_s > n or (n - two_s) % 2 != 0:
        return 0
    k = (n - two_s) // 2
    if k == 0:
        return 1
    return math.comb(n, k) - math.comb(n, k - 1)


def _group_spin_sectors(n: int) -> list[tuple[int, int]]:
    """Return list of (two_s, weight) pairs for N equivalent spin-1/2 particles."""
    sectors: list[tuple[int, int]] = []
    for two_s in range(n, -1, -2):
        w = _catalan_degeneracy(n, two_s)
        if w > 0:
            sectors.append((two_s, w))
    return sectors


def _estimate_max_mz_block(groups: list[_CompositeSpinGroup]) -> int:
    """Upper bound on largest M_z block dimension across composite-spin sectors via 1D DP."""
    if not groups:
        return 1
    # Largest sector is always the stretched state (two_s = n_spins for every group).
    # Exact count of states per M_z via polynomial convolution in O(K * total_spins) instead of 2^K.
    dp: dict[int, int] = {0: 1}
    for g in groups:
        nxt: dict[int, int] = {}
        m_vals = range(-g.n_spins, g.n_spins + 1, 2)
        for s_val, cnt in dp.items():
            for mv in m_vals:
                ns = s_val + mv
                nxt[ns] = nxt.get(ns, 0) + cnt
        dp = nxt
    return max(dp.values()) if dp else 1


def _solve_composite_cluster_h1(
    groups: list[_CompositeSpinGroup],
    j_group: np.ndarray,
    larmor_mhz: float,
    cluster_id: int,
    het_shifts_hz: list[tuple[float, list[float]]],
) -> list[SpectralTransition]:
    """Solve exact isotropic Spin-Hamiltonian for a cluster of composite ¹H groups.

    ``het_shifts_hz`` is a list of ``(stat_weight, per_group_offset_hz)`` configurations
    from weakly coupled ¹⁹F/³¹P spin manifolds (normalized so sum of stat_weights == 1.0).
    """
    n_groups = len(groups)
    total_h_spins = sum(g.n_spins for g in groups)
    norm_factor = float(2 ** max(0, total_h_spins - 1))

    # Build sectors for each composite group: (two_s, weight)
    all_sectors = [_group_spin_sectors(g.n_spins) for g in groups]

    # Pre-aggregate lines by rounded frequency to keep output compact on symmetric spin manifolds
    transitions: list[SpectralTransition] = []

    for het_weight, het_offsets in het_shifts_hz:
        nu_vec = np.array([g.nu_hz + het_offsets[idx] for idx, g in enumerate(groups)], dtype=np.float64)

        for sector_combo in itertools.product(*all_sectors):
            two_s_tuple = tuple(s for s, _ in sector_combo)
            sector_weight = het_weight
            for _, w in sector_combo:
                sector_weight *= w

            # Enumerate basis states |2*m_1, ..., 2*m_K> grouped by total 2*M_z
            m2_ranges = [range(-ts, ts + 1, 2) for ts in two_s_tuple]
            states_by_mz2: dict[int, list[tuple[int, ...]]] = {}
            for state in itertools.product(*m2_ranges):
                mz2 = sum(state)
                states_by_mz2.setdefault(mz2, []).append(state)

            mz2_levels = sorted(states_by_mz2.keys(), reverse=True)
            eig_evals: dict[int, np.ndarray] = {}
            eig_evecs: dict[int, np.ndarray] = {}
            state_index_map: dict[int, dict[tuple[int, ...], int]] = {}

            for mz2 in mz2_levels:
                states = states_by_mz2[mz2]
                dim = len(states)
                state_index_map[mz2] = {st: i for i, st in enumerate(states)}
                h_mat = np.zeros((dim, dim), dtype=np.float64)

                for i, st in enumerate(states):
                    # Diagonal: -sum_g nu_g * m_g + sum_{g<h} J_gh * m_g * m_h
                    diag = 0.0
                    for g in range(n_groups):
                        mg = 0.5 * st[g]
                        diag -= nu_vec[g] * mg
                        for h in range(g + 1, n_groups):
                            if j_group[g, h] != 0.0:
                                diag += j_group[g, h] * mg * (0.5 * st[h])
                    h_mat[i, i] = diag

                    # Off-diagonal flip-flop: 0.5 * J_gh * (I_g+ I_h- + I_g- I_h+)
                    for g in range(n_groups):
                        ts_g = two_s_tuple[g]
                        mg2 = st[g]
                        if mg2 + 2 > ts_g:
                            continue
                        s_g = 0.5 * ts_g
                        m_g = 0.5 * mg2
                        c_plus = math.sqrt(max(0.0, s_g * (s_g + 1.0) - m_g * (m_g + 1.0)))
                        if c_plus == 0.0:
                            continue
                        for h in range(n_groups):
                            if h == g or j_group[g, h] == 0.0:
                                continue
                            ts_h = two_s_tuple[h]
                            mh2 = st[h]
                            if mh2 - 2 < -ts_h:
                                continue
                            s_h = 0.5 * ts_h
                            m_h = 0.5 * mh2
                            c_minus = math.sqrt(max(0.0, s_h * (s_h + 1.0) - m_h * (m_h - 1.0)))
                            if c_minus == 0.0:
                                continue
                            new_st = list(st)
                            new_st[g] = mg2 + 2
                            new_st[h] = mh2 - 2
                            j_idx = state_index_map[mz2].get(tuple(new_st))
                            if j_idx is not None:
                                val = 0.5 * j_group[g, h] * c_plus * c_minus
                                h_mat[i, j_idx] += val

                evals, evecs = np.linalg.eigh(h_mat)
                eig_evals[mz2] = evals
                eig_evecs[mz2] = evecs

            # Transitions |M_z> -> |M_z - 1> (i.e. mz2 -> mz2 - 2) via F_- = sum_g I_{g-}
            for mz2 in mz2_levels:
                next_mz2 = mz2 - 2
                if next_mz2 not in eig_evals:
                    continue
                upper_states = states_by_mz2[mz2]
                lower_idx_map = state_index_map[next_mz2]
                dim_up = len(upper_states)
                dim_lo = len(states_by_mz2[next_mz2])

                f_minus_groups = [np.zeros((dim_lo, dim_up), dtype=np.float64) for _ in range(n_groups)]
                for col, st in enumerate(upper_states):
                    for g in range(n_groups):
                        ts_g = two_s_tuple[g]
                        mg2 = st[g]
                        if mg2 - 2 < -ts_g:
                            continue
                        s_g = 0.5 * ts_g
                        m_g = 0.5 * mg2
                        elem = math.sqrt(max(0.0, s_g * (s_g + 1.0) - m_g * (m_g - 1.0)))
                        if elem == 0.0:
                            continue
                        new_st = list(st)
                        new_st[g] = mg2 - 2
                        row = lower_idx_map.get(tuple(new_st))
                        if row is not None:
                            f_minus_groups[g][row, col] = elem

                c_up = eig_evecs[mz2]
                c_lo = eig_evecs[next_mz2]
                e_up = eig_evals[mz2]
                e_lo = eig_evals[next_mz2]

                # Per-group transition matrices T^(g) = C_lo^T * I_{g-} * C_up
                t_groups = [c_lo.T @ fg @ c_up for fg in f_minus_groups]
                t_total = np.sum(t_groups, axis=0)
                probs = t_total * t_total

                # Transition frequency nu = E(M_z - 1) - E(M_z)
                freq_mat = e_lo[:, None] - e_up[None, :]
                mask = (probs * (sector_weight / norm_factor)) > 1e-8
                rows, cols = np.where(mask)
                if len(rows) == 0:
                    continue
                p_vals = probs[rows, cols]
                freq_vals = freq_mat[rows, cols]
                t_tot_vals = t_total[rows, cols]
                tg_vals = np.stack([tg[rows, cols] for tg in t_groups], axis=1)
                scale = sector_weight / norm_factor
                int_vals = scale * p_vals
                for idx_tr in range(len(rows)):
                    p_tot = float(p_vals[idx_tr])
                    intensity = float(int_vals[idx_tr])
                    freq_hz = float(freq_vals[idx_tr])
                    t_tot_val = float(t_tot_vals[idx_tr])
                    atom_weights: dict[int, float] = {}
                    for g_idx, g_obj in enumerate(groups):
                        contrib_frac = (t_tot_val * float(tg_vals[idx_tr, g_idx])) / p_tot
                        if abs(contrib_frac) > 1e-6:
                            per_atom = intensity * contrib_frac / g_obj.n_spins
                            for a_idx in g_obj.atom_indices:
                                atom_weights[a_idx] = atom_weights.get(a_idx, 0.0) + per_atom
                    transitions.append(
                        SpectralTransition(
                            freq_hz=freq_hz,
                            delta_ppm=freq_hz / larmor_mhz,
                            intensity=intensity,
                            cluster_id=cluster_id,
                            atom_weights=atom_weights,
                            dept_sign=1,
                        )
                    )

    # Merge nearly identical transition frequencies (e.g. from degenerate sectors)
    return _merge_degenerate_transitions(transitions, larmor_mhz=larmor_mhz, tol_hz=1e-4)


def _merge_degenerate_transitions(
    transitions: list[SpectralTransition], larmor_mhz: float, tol_hz: float = 1e-4
) -> list[SpectralTransition]:
    if not transitions:
        return []
    ordered = sorted(transitions, key=lambda t: t.freq_hz)
    merged: list[SpectralTransition] = []
    cur = ordered[0]
    cur_weights = dict(cur.atom_weights)
    cur_freq_sum = cur.freq_hz * cur.intensity
    cur_int = cur.intensity

    for nxt in ordered[1:]:
        if abs(nxt.freq_hz - (cur_freq_sum / cur_int)) <= tol_hz and nxt.dept_sign == cur.dept_sign:
            cur_freq_sum += nxt.freq_hz * nxt.intensity
            cur_int += nxt.intensity
            for a_idx, w in nxt.atom_weights.items():
                cur_weights[a_idx] = cur_weights.get(a_idx, 0.0) + w
        else:
            avg_freq = cur_freq_sum / cur_int if cur_int > 0 else cur.freq_hz
            merged.append(
                SpectralTransition(
                    freq_hz=avg_freq,
                    delta_ppm=avg_freq / larmor_mhz,
                    intensity=cur_int,
                    cluster_id=cur.cluster_id,
                    atom_weights=cur_weights,
                    dept_sign=cur.dept_sign,
                )
            )
            cur = nxt
            cur_weights = dict(nxt.atom_weights)
            cur_freq_sum = nxt.freq_hz * nxt.intensity
            cur_int = nxt.intensity

    avg_freq = cur_freq_sum / cur_int if cur_int > 0 else cur.freq_hz
    merged.append(
        SpectralTransition(
            freq_hz=avg_freq,
            delta_ppm=avg_freq / larmor_mhz,
            intensity=cur_int,
            cluster_id=cur.cluster_id,
            atom_weights=cur_weights,
            dept_sign=cur.dept_sign,
        )
    )
    return merged


def _build_heteronuclear_manifolds(
    groups: list[_CompositeSpinGroup],
    het_atoms: list[int],
    prepared: PreparedMolecule,
    j_matrix: np.ndarray,
    j_cutoff: float,
) -> list[tuple[float, list[float]]]:
    """Build exact high-field ¹⁹F / ³¹P spin-state manifolds coupled to a ¹H cluster.

    Groups magnetically equivalent ¹⁹F/³¹P nuclei (e.g. CF₃) into Pascal manifolds
    for exponential speedup without sacrificing exactness.
    """
    coupled_het = [
        x
        for x in het_atoms
        if any(abs(float(j_matrix[x, h])) >= j_cutoff for g in groups for h in g.atom_indices)
    ]
    if not coupled_het:
        return [(1.0, [0.0] * len(groups))]

    # Group heteronuclei that share identical coupling vectors to all proton groups
    het_bins: dict[tuple[float, ...], list[int]] = {}
    for x in coupled_het:
        sig = tuple(round(float(j_matrix[x, g.atom_indices[0]]), 3) for g in groups)
        het_bins.setdefault(sig, []).append(x)

    # Cap extreme heteronuclear combinations cleanly if molecule has many fluorines
    bin_list = list(het_bins.items())
    if sum(len(v) for _, v in bin_list) > 10:
        # Keep only strongest heteronuclear couplings up to 8 total heteronuclei
        scored = sorted(
            bin_list,
            key=lambda kv: max(abs(val) for val in kv[0]) * len(kv[1]),
            reverse=True,
        )
        kept: list[tuple[tuple[float, ...], list[int]]] = []
        count_x = 0
        for sig, xs in scored:
            if count_x + len(xs) <= 8 or not kept:
                kept.append((sig, xs))
                count_x += len(xs)
        bin_list = kept

    # For a bin of n equivalent spin-1/2 heteronuclei, total M_z in {-n/2, ..., +n/2}
    # has exact binomial probability comb(n, k) / 2^n
    per_bin_states: list[list[tuple[float, float, tuple[float, ...]]]] = []
    for sig, xs in bin_list:
        n_x = len(xs)
        states_x: list[tuple[float, float, tuple[float, ...]]] = []
        denom = float(2**n_x)
        for k in range(n_x + 1):
            prob = float(math.comb(n_x, k)) / denom
            m_tot = 0.5 * (n_x - 2 * k)
            offsets = tuple(m_tot * j_val for j_val in sig)
            states_x.append((prob, m_tot, offsets))
        per_bin_states.append(states_x)

    manifolds: list[tuple[float, list[float]]] = []
    n_g = len(groups)
    for combo in itertools.product(*per_bin_states):
        w = 1.0
        tot_off = [0.0] * n_g
        for prob, _, offsets in combo:
            w *= prob
            for gi in range(n_g):
                tot_off[gi] += offsets[gi]
        manifolds.append((w, tot_off))
    return manifolds


def _group_magnetically_equivalent(
    atom_indices: list[int],
    shift_by_atom: dict[int, ShiftPredictionRecord],
    j_matrix: np.ndarray,
    larmor_mhz: float,
) -> list[_CompositeSpinGroup]:
    """Partition cluster spins into magnetically equivalent composite groups."""
    ordered = sorted(atom_indices)
    ext_indices = sorted(set(range(j_matrix.shape[0])) - set(ordered))
    groups_raw: list[list[int]] = []

    for a in ordered:
        delta_a = shift_by_atom[a].delta_ppm
        sym_a = shift_by_atom[a].symmetry_class
        placed = False
        for grp in groups_raw:
            rep = grp[0]
            if shift_by_atom[rep].symmetry_class != sym_a:
                continue
            if abs(shift_by_atom[rep].delta_ppm - delta_a) > 1e-5:
                continue
            # Check identical J couplings to all spins outside {a, rep}
            other_idx = [k for k in ordered + ext_indices if k != a and k != rep]
            if all(abs(float(j_matrix[a, k] - j_matrix[rep, k])) < 1e-3 for k in other_idx):
                grp.append(a)
                placed = True
                break
        if not placed:
            groups_raw.append([a])

    return [
        _CompositeSpinGroup(
            group_id=gi,
            atom_indices=tuple(grp),
            delta_ppm=shift_by_atom[grp[0]].delta_ppm,
            nu_hz=shift_by_atom[grp[0]].delta_ppm * larmor_mhz,
        )
        for gi, grp in enumerate(groups_raw)
    ]


def _build_group_j_matrix(groups: list[_CompositeSpinGroup], j_matrix: np.ndarray) -> np.ndarray:
    k = len(groups)
    mat = np.zeros((k, k), dtype=np.float64)
    for i in range(k):
        for j in range(i + 1, k):
            vals = [float(j_matrix[a, b]) for a in groups[i].atom_indices for b in groups[j].atom_indices]
            mean_j = sum(vals) / len(vals)
            mat[i, j] = mat[j, i] = mean_j
    return mat


def _partition_oversized_cluster(
    component: list[int],
    shift_by_atom: dict[int, ShiftPredictionRecord],
    j_matrix: np.ndarray,
    larmor_mhz: float,
    config: NMRConfig,
) -> tuple[list[list[int]], list[tuple[int, int, float]]]:
    """Controlled minimum-weight edge pruning when a cluster exceeds QM matrix budget."""
    edges: list[tuple[float, int, int, float]] = []
    for idx_i, u in enumerate(component):
        for v in component[idx_i + 1 :]:
            j_val = float(j_matrix[u, v])
            if abs(j_val) >= config.j_coupling_cutoff_hz:
                edges.append((abs(j_val), u, v, j_val))
    edges.sort(key=lambda e: e[0])

    active_edges = {(min(u, v), max(u, v)): j_val for _, u, v, j_val in edges}
    dropped: list[tuple[int, int, float]] = []

    def components_from_edges() -> list[list[int]]:
        adj: dict[int, list[int]] = {u: [] for u in component}
        for (u, v) in active_edges:
            adj[u].append(v)
            adj[v].append(u)
        seen: set[int] = set()
        comps: list[list[int]] = []
        for start in component:
            if start in seen:
                continue
            stack = [start]
            seen.add(start)
            comp: list[int] = []
            while stack:
                cur = stack.pop()
                comp.append(cur)
                for nxt in adj[cur]:
                    if nxt not in seen:
                        seen.add(nxt)
                        stack.append(nxt)
            comps.append(sorted(comp))
        return comps

    while True:
        comps = components_from_edges()
        oversized_comp: list[int] | None = None
        for comp in comps:
            # Build sub-J with only active edges
            sub_j = j_matrix.copy()
            for idx_a, u in enumerate(comp):
                for v in comp[idx_a + 1 :]:
                    if (min(u, v), max(u, v)) not in active_edges:
                        sub_j[u, v] = sub_j[v, u] = 0.0
            grps = _group_magnetically_equivalent(comp, shift_by_atom, sub_j, larmor_mhz)
            eff_spins = len(grps)
            if eff_spins > config.max_exact_cluster_spins:
                oversized_comp = comp
                break
            max_mz = _estimate_max_mz_block(grps)
            if max_mz > config.max_mz_block_dim:
                oversized_comp = comp
                break

        if oversized_comp is None:
            return comps, dropped

        # Drop weakest remaining edge inside the oversized component
        oversized_set = set(oversized_comp)
        candidate = None
        for abs_j, u, v, j_val in edges:
            key = (min(u, v), max(u, v))
            if u in oversized_set and v in oversized_set and key in active_edges:
                candidate = (key, j_val)
                break
        if candidate is None:
            return comps, dropped
        del active_edges[candidate[0]]
        dropped.append((candidate[0][0], candidate[0][1], round(candidate[1], 2)))


def solve_h1_spin_system(
    prepared: PreparedMolecule,
    shifts: list[ShiftPredictionRecord],
    couplings: CouplingNetwork,
    larmor_mhz: float,
    config: NMRConfig,
) -> QMSimulationOutput:
    """Solve all ¹H spin clusters quantum-mechanically (exact up to budget, safe sub-clustering beyond)."""
    shift_by_atom = {s.atom_idx: s for s in shifts}
    active_h = [s.atom_idx for s in shifts if not s.is_suppressed_by_d2o]
    if not active_h:
        return QMSimulationOutput(transitions=[], clusters=[], used_subclustering=False, approximations=[])

    het_atoms = [
        a.GetIdx()
        for a in prepared.mol_h.GetAtoms()
        if a.GetSymbol() in {"F", "P"}
    ]

    j_mat = couplings.j_matrix
    j_cut = config.j_coupling_cutoff_hz

    # Build adjacency on active ¹H atoms
    adj: dict[int, list[int]] = {h: [] for h in active_h}
    for i_pos, u in enumerate(active_h):
        for v in active_h[i_pos + 1 :]:
            if abs(float(j_mat[u, v])) >= j_cut:
                adj[u].append(v)
                adj[v].append(u)

    visited: set[int] = set()
    raw_components: list[list[int]] = []
    for start in active_h:
        if start in visited:
            continue
        stack = [start]
        visited.add(start)
        comp: list[int] = []
        while stack:
            cur = stack.pop()
            comp.append(cur)
            for nxt in adj[cur]:
                if nxt not in visited:
                    visited.add(nxt)
                    stack.append(nxt)
        raw_components.append(sorted(comp))

    all_transitions: list[SpectralTransition] = []
    cluster_infos: list[SpinClusterInfo] = []
    used_subclustering = False
    approximations: list[str] = []

    cluster_counter = 0
    for comp in raw_components:
        sub_comps, dropped = _partition_oversized_cluster(
            comp, shift_by_atom, j_mat, larmor_mhz, config
        )
        was_split = len(dropped) > 0
        if was_split:
            used_subclustering = True
            approximations.append(
                f"Großes ¹H-Spin-System ({len(comp)} gekoppelte Protonen) wurde durch Entfernen von "
                f"{len(dropped)} schwachen Fernkopplung(en) (max |J| = "
                f"{max(abs(d[2]) for d in dropped):.2f} Hz) kontrolliert in {len(sub_comps)} "
                "Sub-Cluster zerlegt."
            )

        sub_j = j_mat.copy()
        for u, v, _ in dropped:
            sub_j[u, v] = sub_j[v, u] = 0.0

        for sub_comp in sub_comps:
            cid = cluster_counter
            cluster_counter += 1
            groups = _group_magnetically_equivalent(sub_comp, shift_by_atom, sub_j, larmor_mhz)
            j_grp = _build_group_j_matrix(groups, sub_j)
            het_manifolds = _build_heteronuclear_manifolds(
                groups, het_atoms, prepared, j_mat, j_cut
            )
            max_mz = _estimate_max_mz_block(groups)

            trans = _solve_composite_cluster_h1(
                groups=groups,
                j_group=j_grp,
                larmor_mhz=larmor_mhz,
                cluster_id=cid,
                het_shifts_hz=het_manifolds,
            )
            all_transitions.extend(trans)
            cluster_infos.append(
                SpinClusterInfo(
                    cluster_id=cid,
                    atom_indices=sub_comp,
                    effective_spin_count=len(groups),
                    max_mz_block_dim=max_mz,
                    was_subclustered=was_split,
                    dropped_edges=dropped if was_split else [],
                )
            )

    return QMSimulationOutput(
        transitions=all_transitions,
        clusters=cluster_infos,
        used_subclustering=used_subclustering,
        approximations=approximations,
    )


def solve_c13_spin_system(
    prepared: PreparedMolecule,
    shifts: list[ShiftPredictionRecord],
    couplings: CouplingNetwork,
    larmor_mhz_13c: float,
    experiment: ExperimentType,
    config: NMRConfig,
) -> QMSimulationOutput:
    """Solve ¹³C{¹H} and DEPT-135 transitions including ¹³C–¹⁹F / ¹³C–³¹P heteronuclear splitting."""
    het_atoms = [
        a.GetIdx()
        for a in prepared.mol_h.GetAtoms()
        if a.GetSymbol() in {"F", "P"}
    ]
    j_mat = couplings.j_matrix
    j_cut = max(0.3, config.j_coupling_cutoff_hz)

    transitions: list[SpectralTransition] = []
    cluster_infos: list[SpinClusterInfo] = []

    # Group carbons by symmetry class so equivalent carbons combine cleanly
    by_sym: dict[int, list[ShiftPredictionRecord]] = {}
    for rec in shifts:
        by_sym.setdefault(rec.symmetry_class, []).append(rec)

    for cid, (_, c_group) in enumerate(sorted(by_sym.items())):
        rep = c_group[0]
        n_carbons = len(c_group)
        mult_13c = rep.ch_multiplicity_13c or "C"

        dept_sign = 1
        if experiment == "DEPT-135":
            if mult_13c == "C":
                dept_sign = 0
                continue
            if mult_13c == "CH2":
                dept_sign = -1
            else:
                dept_sign = 1

        # Realistic C13 intensity weighting (quaternary carbons weaker due to T1/NOE)
        base_int = float(n_carbons) * (0.55 if mult_13c == "C" else 1.0)
        nu_center = rep.delta_ppm * larmor_mhz_13c

        # Heteronuclear couplings to F / P for this carbon
        c_idx = rep.atom_idx
        coupled_x = [x for x in het_atoms if abs(float(j_mat[c_idx, x])) >= j_cut]
        lines: list[tuple[float, float]] = [(nu_center, base_int)]

        # Group equivalent F/P spins by identical J_CX
        x_bins: dict[float, int] = {}
        for x in coupled_x:
            j_val = round(float(j_mat[c_idx, x]), 2)
            x_bins[j_val] = x_bins.get(j_val, 0) + 1

        for j_val, count_x in x_bins.items():
            next_lines: list[tuple[float, float]] = []
            denom = float(2**count_x)
            for freq_0, int_0 in lines:
                for k in range(count_x + 1):
                    m_x = 0.5 * (count_x - 2 * k)
                    w = float(math.comb(count_x, k)) / denom
                    next_lines.append((freq_0 + m_x * j_val, int_0 * w))
            lines = next_lines

        for freq_hz, line_int in lines:
            per_c = line_int / n_carbons
            transitions.append(
                SpectralTransition(
                    freq_hz=freq_hz,
                    delta_ppm=freq_hz / larmor_mhz_13c,
                    intensity=line_int,
                    cluster_id=cid,
                    atom_weights={c.atom_idx: per_c for c in c_group},
                    dept_sign=dept_sign,
                )
            )
        cluster_infos.append(
            SpinClusterInfo(
                cluster_id=cid,
                atom_indices=[c.atom_idx for c in c_group],
                effective_spin_count=1 + len(coupled_x),
                max_mz_block_dim=1,
                was_subclustered=False,
            )
        )

    return QMSimulationOutput(
        transitions=transitions,
        clusters=cluster_infos,
        used_subclustering=False,
        approximations=[],
    )
