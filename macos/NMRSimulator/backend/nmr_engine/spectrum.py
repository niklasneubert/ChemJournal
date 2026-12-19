"""Lineshape synthesis, multiplet analysis, solvent peak rendering, ACS/ChemJournal formatting, and JCAMP-DX export."""

from __future__ import annotations

import math
from collections import Counter

import numpy as np

from .couplings import CouplingNetwork
from .molecule import PreparedMolecule
from .qm_solver import QMSimulationOutput
from .schemas import (
    ExperimentType,
    LineshapeType,
    MultipletSignal,
    ShiftPredictionRecord,
    SolventKey,
    SolventPeakInfo,
    SpectrumData,
)
from .solvents import SOLVENTS

_SQRT_2_LN_2 = math.sqrt(2.0 * math.log(2.0))
_SQRT_2_PI = math.sqrt(2.0 * math.pi)

_SOLVENT_DISPLAY_TEXT: dict[SolventKey, str] = {
    "CDCl3": "CDCl₃",
    "DMSO-d6": "DMSO-d₆",
    "CD3OD": "CD₃OD",
    "D2O": "D₂O",
    "Aceton-d6": "Aceton-d₆",
    "Benzol-d6": "C₆D₆",
    "CD2Cl2": "CD₂Cl₂",
    "CD3CN": "CD₃CN",
}

_MULT_WORD = {1: "s", 2: "d", 3: "t", 4: "q", 5: "quin", 6: "sext", 7: "sept", 8: "oct", 9: "non"}


def _solvent_multiplet_lines(
    delta_ppm: float,
    multiplicity: str,
    j_hz: float,
    larmor_mhz: float,
    amplitude: float,
) -> list[tuple[float, float]]:
    """Generate spectral lines for deuterated solvent residual peaks (spin-1 2H splitting)."""
    if multiplicity == "s" or j_hz <= 0.0:
        return [(delta_ppm, amplitude)]
    # Spin-1 coupling multiplicities: 1:1:1 (t), 1:2:3:2:1 (quin), 1:3:6:7:6:3:1 (sept)
    ratios_map = {
        "t": [1, 1, 1],
        "quin": [1, 2, 3, 2, 1],
        "sept": [1, 3, 6, 7, 6, 3, 1],
    }
    ratios = ratios_map.get(multiplicity, [1])
    total = float(sum(ratios))
    n_lines = len(ratios)
    center_idx = 0.5 * (n_lines - 1)
    j_ppm = j_hz / larmor_mhz
    return [
        (delta_ppm + (idx - center_idx) * j_ppm, amplitude * (w / total))
        for idx, w in enumerate(ratios)
    ]


def _add_lineshape(
    ppm_axis: np.ndarray,
    y_acc: np.ndarray,
    center_ppm: float,
    area_weight: float,
    fwhm_hz: float,
    larmor_mhz: float,
    lineshape: LineshapeType,
    voigt_gauss_frac: float,
) -> None:
    """Evaluate normalized Lorentzian / Gaussian / Voigt peak onto ``y_acc`` inside a ±200*FWHM window."""
    fwhm_ppm = max(fwhm_hz / larmor_mhz, 1e-6)
    half_win = max(200.0 * fwhm_ppm, 0.50)

    # ppm_axis is ascending internally, reversed on export
    lo = int(np.searchsorted(ppm_axis, center_ppm - half_win, side="left"))
    hi = int(np.searchsorted(ppm_axis, center_ppm + half_win, side="right"))
    if hi <= lo:
        return

    dx_hz = (ppm_axis[lo:hi] - center_ppm) * larmor_mhz
    gamma = 0.5 * fwhm_hz
    # Multiply by larmor_mhz so integral over ppm equals area_weight / larmor_mhz * larmor_mhz = area_weight
    scale = area_weight * larmor_mhz

    if lineshape == "lorentzian":
        prof = (gamma / math.pi) / (dx_hz * dx_hz + gamma * gamma)
    elif lineshape == "gaussian":
        sigma = fwhm_hz / (2.0 * _SQRT_2_LN_2)
        prof = np.exp(-0.5 * (dx_hz / sigma) ** 2) / (sigma * _SQRT_2_PI)
    else:
        eta = float(np.clip(voigt_gauss_frac, 0.0, 1.0))
        l_prof = (gamma / math.pi) / (dx_hz * dx_hz + gamma * gamma)
        sigma = fwhm_hz / (2.0 * _SQRT_2_LN_2)
        g_prof = np.exp(-0.5 * (dx_hz / sigma) ** 2) / (sigma * _SQRT_2_PI)
        prof = (1.0 - eta) * l_prof + eta * g_prof

    y_acc[lo:hi] += scale * prof


def _analyze_multiplet_label(
    group_atoms: list[ShiftPredictionRecord],
    all_shifts_by_atom: dict[int, ShiftPredictionRecord],
    couplings: CouplingNetwork,
    larmor_mhz: float,
    d2o_shake: bool,
    couple_exch_in_dmso: bool,
    is_dmso: bool,
) -> tuple[str, list[float], bool]:
    """Determine IUPAC multiplet notation (s, d, t, q, dd, dt, m, br s) and J-values."""
    rep = group_atoms[0]
    if rep.is_exchangeable and not (couple_exch_in_dmso and is_dmso):
        return "br s", [], False

    group_set = {a.atom_idx for a in group_atoms}
    j_mat = couplings.j_matrix
    n_tot = j_mat.shape[0]

    # Collect external coupling partners for representative atom
    # Group partners by (symmetry_class, rounded_J)
    partner_couplings: list[tuple[int, float, float | None]] = []
    for k in range(n_tot):
        if k in group_set:
            continue
        j_val = float(j_mat[rep.atom_idx, k])
        if abs(j_val) < 0.35:
            continue
        partner_rec = all_shifts_by_atom.get(k)
        if partner_rec is not None and d2o_shake and partner_rec.is_suppressed_by_d2o:
            continue
        partner_delta = partner_rec.delta_ppm if partner_rec is not None else None
        partner_sym = partner_rec.symmetry_class if partner_rec is not None else (100000 + k)
        partner_couplings.append((partner_sym, abs(j_val), partner_delta))

    if not partner_couplings:
        return "s", [], False

    # Group by (partner_sym, rounded J to 0.15 Hz) so magnetically non-equivalent pairs stay separate
    bins: list[tuple[int, float, int, float | None]] = []
    for p_sym, j_abs, p_delta in partner_couplings:
        placed = False
        for idx_b, (b_sym, b_j, b_cnt, b_delta) in enumerate(bins):
            if b_sym == p_sym and abs(b_j - j_abs) <= 0.2:
                bins[idx_b] = (b_sym, (b_j * b_cnt + j_abs) / (b_cnt + 1), b_cnt + 1, b_delta)
                placed = True
                break
        if not placed:
            bins.append((p_sym, j_abs, 1, p_delta))

    # Check second-order strength |Delta nu / J| < 4.5 or magnetic non-equivalence (AA'BB')
    is_second_order = False
    for p_sym, j_abs, cnt, p_delta in bins:
        if p_delta is not None:
            delta_nu = abs(rep.delta_ppm - p_delta) * larmor_mhz
            if j_abs > 0.4 and delta_nu / j_abs < 4.5:
                is_second_order = True
                break

    # Check if the same symmetry class splits into multiple distinct J values (AA'BB' hallmark)
    sym_counts = Counter(b[0] for b in bins)
    if any(c > 1 for c in sym_counts.values()):
        is_second_order = True

    bins.sort(key=lambda b: b[1], reverse=True)
    j_vals = [round(b[1], 1) for b in bins if b[1] >= 0.4]

    if is_second_order and len(bins) >= 2:
        # Clean AB / AA'BB' vs full multiplet
        if len(bins) == 2 and bins[0][2] == 1 and bins[1][2] == 1 and abs(bins[0][1] - bins[1][1]) > 4.0:
            # AA'BB' para-aromatic pseudo-doublet vs genuine complex multiplet
            return "m", j_vals[:3], True
        if len(bins) == 1 and bins[0][2] == 1:
            return "d", j_vals, True
        return "m", j_vals[:3], True

    if len(bins) > 3:
        return "m", j_vals[:3], is_second_order

    parts = []
    for _, _, cnt, _ in bins:
        n_peaks = cnt + 1
        parts.append(_MULT_WORD.get(n_peaks, f"({n_peaks})"))
    if all(p == "d" for p in parts):
        label = "d" * len(parts)
    elif len(parts) == 1:
        label = parts[0]
    elif len(parts) == 2 and parts[0] != "m" and parts[1] != "m":
        label = f"{parts[0]}{parts[1]}"
    else:
        label = "m"

    return label, j_vals, is_second_order


def analyze_multiplets(
    prepared: PreparedMolecule,
    shifts: list[ShiftPredictionRecord],
    couplings: CouplingNetwork,
    qm_output: QMSimulationOutput,
    experiment: ExperimentType,
    larmor_mhz: float,
    d2o_shake: bool,
    couple_exch_in_dmso: bool,
    is_dmso: bool,
) -> list[MultipletSignal]:
    """Build analyzed multiplet table linking spectral peaks directly to atom IDs."""
    shift_by_atom = {s.atom_idx: s for s in shifts}
    nucleus = "1H" if experiment == "1H" else "13C"

    by_sym: dict[int, list[ShiftPredictionRecord]] = {}
    for rec in shifts:
        if experiment == "1H" and rec.is_suppressed_by_d2o:
            continue
        if experiment == "DEPT-135" and rec.ch_multiplicity_13c == "C":
            continue
        by_sym.setdefault(rec.symmetry_class, []).append(rec)

    multiplets: list[MultipletSignal] = []

    for sym_cls, group_atoms in by_sym.items():
        atom_set = {a.atom_idx for a in group_atoms}
        heavy_indices = sorted({a.heavy_atom_idx for a in group_atoms})
        atom_indices = sorted(atom_set)

        # Gather transitions where this equivalence class contributes meaningfully (>= 25% of line intensity)
        # and at least 0.2% of the group's tallest line so tiny forbidden combination bands do not inflate delta_range_ppm.
        primary_trans: list[tuple[float, float]] = []
        fallback_trans: list[tuple[float, float]] = []
        for tr in qm_output.transitions:
            w_sum = sum(w for a_i, w in tr.atom_weights.items() if a_i in atom_set)
            if abs(w_sum) > 1e-5 and tr.intensity > 0.0:
                fallback_trans.append((tr.delta_ppm, w_sum))
                if (w_sum / tr.intensity) >= 0.25:
                    primary_trans.append((tr.delta_ppm, w_sum))

        if primary_trans:
            max_w = max(w for _, w in primary_trans)
            threshold = max(1e-5, 0.002 * max_w)
            relevant_trans = [(p, w) for p, w in primary_trans if w >= threshold] or primary_trans
        else:
            relevant_trans = fallback_trans
        if relevant_trans:
            tot_w = sum(abs(w) for _, w in relevant_trans)
            center_ppm = sum(p * abs(w) for p, w in relevant_trans) / tot_w
            min_ppm = min(p for p, _ in relevant_trans)
            max_ppm = max(p for p, _ in relevant_trans)
        else:
            center_ppm = group_atoms[0].delta_ppm
            min_ppm = max_ppm = center_ppm

        if experiment == "1H":
            mult_label, j_vals, is_2nd = _analyze_multiplet_label(
                group_atoms,
                shift_by_atom,
                couplings,
                larmor_mhz,
                d2o_shake,
                couple_exch_in_dmso,
                is_dmso,
            )
            proton_count = len(group_atoms)
            integral = float(proton_count)
            dept_sign = 1
        else:
            # 13C / DEPT-135: check F/P splitting
            rep = group_atoms[0]
            j_mat = couplings.j_matrix
            fp_couplings = [
                abs(float(j_mat[rep.atom_idx, x.GetIdx()]))
                for x in prepared.mol_h.GetAtoms()
                if x.GetSymbol() in {"F", "P"} and abs(float(j_mat[rep.atom_idx, x.GetIdx()])) >= 0.5
            ]
            fp_couplings.sort(reverse=True)
            if not fp_couplings:
                mult_label = "s"
            elif len(fp_couplings) == 1:
                mult_label = "d"
            else:
                mult_label = "m"
            j_vals = [round(v, 1) for v in fp_couplings]
            proton_count = len(group_atoms)
            integral = float(len(group_atoms))
            if experiment == "DEPT-135":
                dept_sign = -1 if rep.ch_multiplicity_13c == "CH2" else 1
            else:
                dept_sign = 1
            is_2nd = False

        # Human-readable chemical assignment label
        if experiment == "1H":
            parent_syms = {
                prepared.mol_h.GetAtomWithIdx(a.atom_idx).GetNeighbors()[0].GetSymbol()
                for a in group_atoms
            }
            p_sym = next(iter(parent_syms))
            heavy_labels = ", ".join(f"{p_sym}{hi + 1}" for hi in heavy_indices)
            if group_atoms[0].is_exchangeable:
                assign = f"{p_sym}H ({heavy_labels})"
            elif group_atoms[0].is_diastereotopic:
                assign = f"CH₂* ({heavy_labels})"
            else:
                n_on_one = len(
                    [
                        n
                        for n in prepared.mol_h.GetAtomWithIdx(
                            prepared.mol_h.GetAtomWithIdx(atom_indices[0]).GetNeighbors()[0].GetIdx()
                        ).GetNeighbors()
                        if n.GetSymbol() == "H"
                    ]
                )
                grp_tag = {3: "CH₃", 2: "CH₂", 1: "CH"}.get(n_on_one, p_sym + "H")
                assign = f"{grp_tag} ({heavy_labels})"
        else:
            c_mult_raw = group_atoms[0].ch_multiplicity_13c or "C"
            c_mult = {"CH3": "CH₃", "CH2": "CH₂", "CH": "CH", "C": "C_q"}.get(c_mult_raw, c_mult_raw)
            heavy_labels = ", ".join(f"C{hi + 1}" for hi in heavy_indices)
            assign = f"{c_mult} ({heavy_labels})"

        multiplets.append(
            MultipletSignal(
                signal_id=f"{nucleus}_sym_{sym_cls}",
                nucleus=nucleus,  # type: ignore[arg-type]
                delta_ppm=round(center_ppm, 3),
                delta_range_ppm=(round(min_ppm, 4), round(max_ppm, 4)),
                multiplicity=mult_label,
                j_values_hz=j_vals,
                integral=round(integral, 2),
                proton_count=proton_count,
                atom_indices=atom_indices,
                heavy_atom_indices=heavy_indices,
                symmetry_classes=[sym_cls],
                assignment_label=assign,
                dept_sign=dept_sign,  # type: ignore[arg-type]
                is_second_order=is_2nd,
                is_exchangeable=group_atoms[0].is_exchangeable,
                is_solvent_peak=False,
            )
        )

    multiplets.sort(key=lambda m: m.delta_ppm, reverse=True)
    return multiplets


def synthesize_spectrum(
    qm_output: QMSimulationOutput,
    shifts: list[ShiftPredictionRecord],
    experiment: ExperimentType,
    solvent: SolventKey,
    frequency_mhz_1h: float,
    fwhm_hz: float,
    lineshape: LineshapeType,
    voigt_gauss_frac: float,
    num_points: int,
    ppm_min_req: float | None,
    ppm_max_req: float | None,
    include_solvent_peaks: bool,
    noise_level: float,
    exchange_broadening_hz: float,
    couple_exch_in_dmso: bool,
    seed: int = 42,
) -> tuple[SpectrumData, list[SolventPeakInfo]]:
    """Synthesize discrete 1D spectrum array, integral trace, and solvent peaks."""
    sol = SOLVENTS[solvent]
    nucleus = "1H" if experiment in ("1H", "COSY", "HSQC", "HMBC") else "13C"
    larmor_mhz = frequency_mhz_1h if nucleus == "1H" else frequency_mhz_1h * sol.c13_freq_ratio

    if nucleus == "1H":
        default_min, default_max = -0.5, 12.5
        if qm_output.transitions:
            max_d = max(t.delta_ppm for t in qm_output.transitions)
            min_d = min(t.delta_ppm for t in qm_output.transitions)
            default_max = max(default_max, math.ceil(max_d + 1.0))
            default_min = min(default_min, math.floor(min_d - 0.5))
    else:
        default_min, default_max = -5.0, 220.0
        if qm_output.transitions:
            max_d = max(t.delta_ppm for t in qm_output.transitions)
            default_max = max(default_max, math.ceil(max_d + 10.0))

    ppm_min = float(ppm_min_req if ppm_min_req is not None else default_min)
    ppm_max = float(ppm_max_req if ppm_max_req is not None else default_max)
    if ppm_max <= ppm_min:
        ppm_max = ppm_min + 10.0

    # Build ascending grid for fast binary search, then reverse at end (high ppm left -> low ppm right)
    ppm_asc = np.linspace(ppm_min, ppm_max, num_points, dtype=np.float64)
    y_mol = np.zeros(num_points, dtype=np.float64)

    exch_atoms = {s.atom_idx for s in shifts if s.is_exchangeable}
    is_dmso = solvent == "DMSO-d6"

    for tr in qm_output.transitions:
        is_exch_line = bool(tr.atom_weights) and all(a in exch_atoms for a in tr.atom_weights)
        line_fwhm = (
            exchange_broadening_hz
            if (nucleus == "1H" and is_exch_line and not (couple_exch_in_dmso and is_dmso))
            else fwhm_hz
        )
        _add_lineshape(
            ppm_axis=ppm_asc,
            y_acc=y_mol,
            center_ppm=tr.delta_ppm,
            area_weight=tr.intensity * float(tr.dept_sign),
            fwhm_hz=line_fwhm,
            larmor_mhz=larmor_mhz,
            lineshape=lineshape,
            voigt_gauss_frac=voigt_gauss_frac,
        )

    # Integral curve computed strictly from molecular peaks (excluding solvent residuals)
    # Integrate in NMR convention from high ppm down to low ppm (right-to-left cumulative)
    d_ppm = (ppm_max - ppm_min) / max(1, num_points - 1)
    y_mol_desc = y_mol[::-1]
    integral_desc = np.cumsum(np.maximum(0.0, y_mol_desc) if experiment != "DEPT-135" else y_mol_desc) * d_ppm
    total_integral = float(integral_desc[-1]) if len(integral_desc) > 0 else 0.0

    # Add solvent residual peaks onto displayed spectrum trace
    y_total = y_mol.copy()
    solvent_peaks_info: list[SolventPeakInfo] = []
    if include_solvent_peaks and experiment != "DEPT-135":
        raw_sol_peaks = sol.h1_peaks if nucleus == "1H" else sol.c13_peaks
        # Scale solvent peak modestly relative to molecular signals
        peak_area = 0.25 if nucleus == "1H" else 0.70
        sol_fwhm = max(fwhm_hz, 0.9)
        for d_ppm_sol, mult, j_hd, n_lines, label in raw_sol_peaks:
            solvent_peaks_info.append(
                SolventPeakInfo(
                    name=label,
                    delta_ppm=d_ppm_sol,
                    multiplicity=mult,
                    j_hd_or_cd_hz=j_hd,
                    line_count=n_lines,
                )
            )
            for l_ppm, l_amp in _solvent_multiplet_lines(d_ppm_sol, mult, j_hd, larmor_mhz, peak_area):
                _add_lineshape(
                    ppm_axis=ppm_asc,
                    y_acc=y_total,
                    center_ppm=l_ppm,
                    area_weight=l_amp,
                    fwhm_hz=sol_fwhm,
                    larmor_mhz=larmor_mhz,
                    lineshape=lineshape,
                    voigt_gauss_frac=voigt_gauss_frac,
                )

    y_desc = y_total[::-1]
    if noise_level > 0.0:
        rng = np.random.default_rng(seed)
        max_amp = float(np.max(np.abs(y_desc))) or 1.0
        y_desc = y_desc + rng.normal(0.0, noise_level * max_amp, size=num_points)

    ppm_desc = ppm_asc[::-1]

    # Normalize integral curve to total proton count (in ¹H) for crisp display
    return (
        SpectrumData(
            experiment=experiment,
            nucleus=nucleus,  # type: ignore[arg-type]
            larmor_frequency_mhz=round(larmor_mhz, 3),
            ppm_axis=[round(float(x), 5) for x in ppm_desc],
            intensities=[round(float(y), 6) for y in y_desc],
            integral_curve=[round(float(v), 5) for v in integral_desc],
            ppm_min=ppm_min,
            ppm_max=ppm_max,
            total_integral=round(total_integral, 4),
        ),
        solvent_peaks_info,
    )


def format_experimental_text(
    multiplets: list[MultipletSignal],
    experiment: ExperimentType,
    larmor_mhz: float,
    solvent: SolventKey,
) -> tuple[str, str]:
    """Generate ACS/RSC-compliant experimental NMR string and ChemJournal signal-field text."""
    sol_label = _SOLVENT_DISPLAY_TEXT[solvent]
    freq_int = int(round(larmor_mhz))

    if experiment in ("COSY", "HSQC", "HMBC"):
        parts_2d: list[str] = []
        for m in multiplets:
            if m.is_solvent_peak:
                continue
            parts_2d.append(f"{m.delta_ppm:.2f}")
        body_2d = ", ".join(parts_2d)
        acs_2d = (
            f"{experiment} NMR ({freq_int} MHz, {sol_label}): ¹H δ {body_2d}."
            if body_2d
            else f"{experiment} NMR ({freq_int} MHz, {sol_label}): keine Signale."
        )
        return acs_2d, body_2d

    if experiment == "1H":
        parts: list[str] = []
        for m in multiplets:
            if m.is_solvent_peak:
                continue
            d_str = f"{m.delta_ppm:.2f}"
            if m.multiplicity == "m" and (m.delta_range_ppm[1] - m.delta_range_ppm[0]) > 0.03:
                d_str = f"{m.delta_range_ppm[1]:.2f}–{m.delta_range_ppm[0]:.2f}"
            inner: list[str] = [m.multiplicity]
            if m.j_values_hz:
                j_str = ", ".join(f"{j:.1f}" for j in m.j_values_hz)
                inner.append(f"J = {j_str} Hz")
            inner.append(f"{m.proton_count}H")
            parts.append(f"{d_str} ({', '.join(inner)})")
        body = ", ".join(parts)
        acs = f"¹H NMR ({freq_int} MHz, {sol_label}) δ {body}." if body else f"¹H NMR ({freq_int} MHz, {sol_label}): keine Signale."
        return acs, body

    # ¹³C or DEPT-135
    parts_c: list[str] = []
    for m in multiplets:
        if m.is_solvent_peak:
            continue
        if m.j_values_hz:
            j_str = ", ".join(f"{j:.1f}" for j in m.j_values_hz)
            suffix = f" ({m.multiplicity}, J = {j_str} Hz)"
        elif experiment == "DEPT-135":
            phase = "+" if m.dept_sign > 0 else "−"
            suffix = f" ({phase})"
        else:
            suffix = ""
        parts_c.append(f"{m.delta_ppm:.2f}{suffix}")
    body_c = ", ".join(parts_c)
    header = "¹³C DEPT-135 NMR" if experiment == "DEPT-135" else "¹³C{¹H} NMR"
    acs_c = f"{header} ({freq_int} MHz, {sol_label}) δ {body_c}." if body_c else f"{header} ({freq_int} MHz, {sol_label}): keine Signale."
    return acs_c, body_c


def export_jcamp_dx(
    spectrum: SpectrumData,
    title: str,
    mol_formula: str,
    solvent: SolventKey,
) -> str:
    """Serialize simulated 1D spectrum into a standard JCAMP-DX 5.01 text file."""
    n_pts = len(spectrum.ppm_axis)
    first_x = spectrum.ppm_axis[0] if n_pts else spectrum.ppm_max
    last_x = spectrum.ppm_axis[-1] if n_pts else spectrum.ppm_min
    min_y = min(spectrum.intensities) if n_pts else 0.0
    max_y = max(spectrum.intensities) if n_pts else 1.0
    delta_x = (last_x - first_x) / max(1, n_pts - 1)

    header = [
        f"##TITLE={title}",
        "##JCAMP-DX=5.01",
        "##DATA TYPE=NMR SPECTRUM",
        "##DATA CLASS=XYDATA",
        "##ORIGIN=nmr-engine local QM simulator",
        f"##MOLFORM={mol_formula}",
        f"##.OBSERVE FREQUENCY={spectrum.larmor_frequency_mhz}",
        f"##.OBSERVE NUCLEUS=^{spectrum.nucleus}",
        f"##.SOLVENT NAME={solvent}",
        "##XUNITS=PPM",
        "##YUNITS=ARBITRARY UNITS",
        f"##FIRSTX={first_x:.5f}",
        f"##LASTX={last_x:.5f}",
        f"##DELTAX={delta_x:.7f}",
        f"##NPOINTS={n_pts}",
        "##XFACTOR=1.0",
        "##YFACTOR=1.0",
        f"##MINY={min_y:.6f}",
        f"##MAXY={max_y:.6f}",
        "##XYDATA=(X++(Y..Y))",
    ]
    rows: list[str] = []
    # Emit 6 y-values per row for clean JCAMP-DX readability
    step = 6
    for i in range(0, n_pts, step):
        x_val = spectrum.ppm_axis[i]
        ys = " ".join(f"{y:.5f}" for y in spectrum.intensities[i : i + step])
        rows.append(f"{x_val:.5f} {ys}")
    rows.append("##END=")
    return "\n".join(header + rows)
