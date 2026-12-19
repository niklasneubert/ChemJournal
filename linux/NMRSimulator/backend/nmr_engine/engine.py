"""Main framework-independent orchestrator ``NMREngine``."""

from __future__ import annotations

import math
import threading
import time
from collections import OrderedDict

from .config import NMRConfig
from .conformers import ConformerCache, ConformerEnsemble, generate_conformer_ensemble
from .correlations_2d import build_2d_correlations
from .couplings import CouplingNetwork, compute_coupling_network
from .molecule import (
    MoleculeValidationError,
    PreparedMolecule,
    compute_symmetry_and_diastereotopy,
    standardize_molecule,
)
from .predictors import HybridShiftPredictor
from .qm_solver import solve_c13_spin_system, solve_h1_spin_system
from .schemas import (
    ConformerSummary,
    MoleculeSummary,
    NMRSimulationRequest,
    NMRSimulationResult,
    SimulationMetadata,
)
from .spectrum import (
    analyze_multiplets,
    export_jcamp_dx,
    format_experimental_text,
    synthesize_spectrum,
)


class NMREngine:
    """Stateless-friendly, thread-safe NMR simulation orchestrator.

    Zero dependencies on FastAPI, HTTP, or global environment variables outside
    the injected ``NMRConfig``. Multiple independent instances can coexist cleanly.
    """

    def __init__(self, config: NMRConfig | None = None) -> None:
        self.config = config if config is not None else NMRConfig.from_env()
        self.conformer_cache = ConformerCache(max_size=self.config.conformer_cache_size)
        self.predictor = HybridShiftPredictor(self.config)
        self._prep_lock = threading.RLock()
        self._prep_cache: OrderedDict[str, tuple[PreparedMolecule, ConformerEnsemble]] = OrderedDict()

    def _prepare_molecule_and_conformers(
        self,
        molfile: str | None = None,
        smiles: str | None = None,
        inchi: str | None = None,
    ) -> tuple[PreparedMolecule, ConformerEnsemble, bool]:
        mol_h, molfile_idx_map, warnings = standardize_molecule(
            molfile=molfile, smiles=smiles, inchi=inchi
        )
        # Cache key preserves atom order when molfile is given, or canonical structure otherwise
        from rdkit import Chem

        mol_no_h = Chem.RemoveHs(mol_h)
        try:
            inchi_key = Chem.MolToInchiKey(mol_no_h) or Chem.MolToSmiles(mol_no_h, isomericSmiles=True)
        except Exception:
            inchi_key = Chem.MolToSmiles(mol_no_h, isomericSmiles=True)

        # Conformer ensemble cached strictly by InChIKey (shared even across re-drawn atom orders)
        ensemble, cache_hit = generate_conformer_ensemble(
            mol_h=mol_h,
            config=self.config,
            inchi_key=inchi_key,
            cache=self.conformer_cache,
        )

        # If molfile order matches cached preparation, reuse symmetry calculation
        molfile_sig = f"{inchi_key}::{len(molfile_idx_map)}::{molfile or smiles or inchi}"
        with self._prep_lock:
            cached_prep = self._prep_cache.get(molfile_sig)
            if cached_prep is not None:
                self._prep_cache.move_to_end(molfile_sig)
                return cached_prep[0], cached_prep[1], True

        # Transfer cached 3D conformers onto this molecule's exact atom order if atom indices differ
        if ensemble.mol_3d.GetNumAtoms() == mol_h.GetNumAtoms():
            # Map atoms cleanly if cached ensemble came from another atom permutation of same InChIKey
            if (
                Chem.MolToSmiles(Chem.RemoveHs(ensemble.mol_3d), canonical=False)
                != Chem.MolToSmiles(mol_no_h, canonical=False)
            ):
                # Re-embed deterministically in current atom order so 3D coords align 1-to-1 with molfile_idx_map
                ensemble, cache_hit = generate_conformer_ensemble(
                    mol_h=mol_h, config=self.config, inchi_key=None, cache=None
                )
        else:
            ensemble, cache_hit = generate_conformer_ensemble(
                mol_h=mol_h, config=self.config, inchi_key=None, cache=None
            )

        prepared = compute_symmetry_and_diastereotopy(
            mol_h_with_3d=ensemble.mol_3d,
            molfile_index_by_atom=molfile_idx_map,
            warnings=warnings,
        )

        with self._prep_lock:
            self._prep_cache[molfile_sig] = (prepared, ensemble)
            self._prep_cache.move_to_end(molfile_sig)
            while len(self._prep_cache) > self.config.prediction_cache_size:
                self._prep_cache.popitem(last=False)

        return prepared, ensemble, cache_hit

    def parse_structure(
        self,
        molfile: str | None = None,
        smiles: str | None = None,
        inchi: str | None = None,
    ) -> MoleculeSummary:
        """Validate, standardize, and return persistent atom metadata without running full simulation."""
        prepared, _, _ = self._prepare_molecule_and_conformers(
            molfile=molfile, smiles=smiles, inchi=inchi
        )
        return prepared.to_summary()

    def simulate(self, request: NMRSimulationRequest) -> NMRSimulationResult:
        """Execute full local NMR pipeline: 3D conformers -> shifts -> J-matrix -> QM solver -> spectrum."""
        t0 = time.perf_counter()

        prepared, ensemble, cache_hit = self._prepare_molecule_and_conformers(
            molfile=request.molfile,
            smiles=request.smiles,
            inchi=request.inchi,
        )

        is_2d = request.experiment in ("COSY", "HSQC", "HMBC")
        nucleus = "1H" if (request.experiment == "1H" or is_2d) else "13C"
        shift_override_map = {ov.atom_idx: ov.delta_ppm for ov in request.shift_overrides}

        shifts = self.predictor.predict_shifts(
            prepared=prepared,
            ensemble=ensemble,
            nucleus=nucleus,  # type: ignore[arg-type]
            solvent=request.solvent,
            d2o_shake=request.d2o_shake,
            shift_overrides=shift_override_map,
        )

        is_dmso = request.solvent == "DMSO-d6"
        couplings: CouplingNetwork = compute_coupling_network(
            prepared=prepared,
            ensemble=ensemble,
            couple_exchangeable_in_dmso=request.couple_exchangeable_in_dmso,
            is_dmso=is_dmso,
            coupling_overrides=request.coupling_overrides,
        )

        from .solvents import SOLVENTS

        sol_spec = SOLVENTS[request.solvent]
        larmor_mhz = (
            request.frequency_mhz
            if nucleus == "1H"
            else request.frequency_mhz * sol_spec.c13_freq_ratio
        )

        if nucleus == "1H":
            qm_out = solve_h1_spin_system(
                prepared=prepared,
                shifts=shifts,
                couplings=couplings,
                larmor_mhz=larmor_mhz,
                config=self.config,
            )
        else:
            qm_out = solve_c13_spin_system(
                prepared=prepared,
                shifts=shifts,
                couplings=couplings,
                larmor_mhz_13c=larmor_mhz,
                experiment=request.experiment,
                config=self.config,
            )

        multiplets = analyze_multiplets(
            prepared=prepared,
            shifts=shifts,
            couplings=couplings,
            qm_output=qm_out,
            experiment="1H" if is_2d else request.experiment,
            larmor_mhz=larmor_mhz,
            d2o_shake=request.d2o_shake,
            couple_exch_in_dmso=request.couple_exchangeable_in_dmso,
            is_dmso=is_dmso,
        )

        spectrum, solvent_peaks = synthesize_spectrum(
            qm_output=qm_out,
            shifts=shifts,
            experiment=request.experiment,
            solvent=request.solvent,
            frequency_mhz_1h=request.frequency_mhz,
            fwhm_hz=request.fwhm_hz,
            lineshape=request.lineshape,
            voigt_gauss_frac=request.voigt_gaussian_fraction,
            num_points=request.num_points,
            ppm_min_req=request.ppm_min,
            ppm_max_req=request.ppm_max,
            include_solvent_peaks=request.include_solvent_peaks,
            noise_level=request.noise_level,
            exchange_broadening_hz=request.exchange_broadening_hz,
            couple_exch_in_dmso=request.couple_exchangeable_in_dmso,
            seed=self.config.conformer_seed,
        )

        cross_peaks = []
        f1_nucleus: str | None = None
        f1_ppm_min: float | None = None
        f1_ppm_max: float | None = None
        f1_multiplets = []
        if is_2d:
            if request.experiment == "COSY":
                f1_nucleus = "1H"
                f1_ppm_min = spectrum.ppm_min
                f1_ppm_max = spectrum.ppm_max
                f1_multiplets = list(multiplets)
                c_shifts = []
                c_multiplets = []
            else:
                f1_nucleus = "13C"
                c_shifts = self.predictor.predict_shifts(
                    prepared=prepared,
                    ensemble=ensemble,
                    nucleus="13C",
                    solvent=request.solvent,
                    d2o_shake=False,
                    shift_overrides=shift_override_map,
                )
                larmor_13c = request.frequency_mhz * sol_spec.c13_freq_ratio
                qm_c13 = solve_c13_spin_system(
                    prepared=prepared,
                    shifts=c_shifts,
                    couplings=couplings,
                    larmor_mhz_13c=larmor_13c,
                    experiment="13C",
                    config=self.config,
                )
                c_multiplets = analyze_multiplets(
                    prepared=prepared,
                    shifts=c_shifts,
                    couplings=couplings,
                    qm_output=qm_c13,
                    experiment="13C",
                    larmor_mhz=larmor_13c,
                    d2o_shake=False,
                    couple_exch_in_dmso=False,
                    is_dmso=is_dmso,
                )
                if c_multiplets:
                    f1_ppm_min = min(-5.0, math.floor(min(m.delta_ppm for m in c_multiplets) - 10.0))
                    f1_ppm_max = max(210.0, math.ceil(max(m.delta_ppm for m in c_multiplets) + 12.0))
                else:
                    f1_ppm_min, f1_ppm_max = -5.0, 210.0
                f1_multiplets = c_multiplets

            cross_peaks = build_2d_correlations(
                experiment=request.experiment,  # type: ignore[arg-type]
                prepared=prepared,
                ensemble=ensemble,
                h_shifts=shifts,
                c_shifts=c_shifts,
                h_multiplets=multiplets,
                c_multiplets=c_multiplets,
                couplings=couplings,
            )

        experimental_text, chemjournal_text = format_experimental_text(
            multiplets=multiplets,
            experiment=request.experiment,
            larmor_mhz=larmor_mhz,
            solvent=request.solvent,
        )
        if is_2d:
            cp_desc = [
                f"({cp.f2_ppm:.2f}, {cp.f1_ppm:.2f})"
                for cp in cross_peaks
                if not cp.is_diagonal
            ][:18]
            suffix = (
                f" {len([c for c in cross_peaks if not c.is_diagonal])} Korrelationen: "
                + ", ".join(cp_desc)
                + (" …" if len(cross_peaks) > 18 else "")
                if cp_desc
                else " Keine Kreuzpeaks."
            )
            experimental_text = f"{request.experiment} ({int(round(request.frequency_mhz))} MHz, {request.solvent}):{suffix}"

        warnings = list(prepared.warnings)
        if not self.predictor.hose.is_available():
            warnings.append(
                "Lokale NMRShiftDB2-HOSE-Datenbank nicht geladen – Vorhersage nutzt ML/Inkrement-Modell."
            )
        if qm_out.used_subclustering:
            warnings.extend(qm_out.approximations)

        elapsed_ms = round((time.perf_counter() - t0) * 1000.0, 2)

        return NMRSimulationResult(
            schema_version="1.0",
            request=request,
            molecule=prepared.to_summary(),
            conformers=ConformerSummary(
                num_generated=ensemble.num_generated,
                num_retained=ensemble.num_retained,
                force_field=ensemble.force_field,
                lowest_energy_kcal_mol=round(ensemble.lowest_energy, 3),
                boltzmann_weights=[round(w, 4) for w in ensemble.boltzmann_weights],
                temperature_kelvin=ensemble.temperature_kelvin,
            ),
            shifts=shifts,
            couplings=couplings.records,
            spin_clusters=qm_out.clusters,
            multiplets=multiplets,
            solvent_peaks=solvent_peaks,
            spectrum=spectrum,
            cross_peaks=cross_peaks,
            f1_nucleus=f1_nucleus,  # type: ignore[arg-type]
            f1_ppm_min=f1_ppm_min,
            f1_ppm_max=f1_ppm_max,
            f1_multiplets=f1_multiplets,
            experimental_text=experimental_text,
            chemjournal_data_text=chemjournal_text,
            metadata=SimulationMetadata(
                schema_version="1.0",
                engine_version="1.0.0",
                predictor_backend=self.predictor.active_backend_description(),
                hose_db_available=self.predictor.hose.is_available(),
                ml_model_available=self.predictor.ml.is_available(),
                used_subclustering=qm_out.used_subclustering,
                approximations=qm_out.approximations,
                warnings=warnings,
                elapsed_ms=elapsed_ms,
                cache_hit_conformers=cache_hit,
                fragment_count=prepared.fragment_count,
            ),
        )

    def export_jcamp(self, request: NMRSimulationRequest) -> str:
        """Simulate and export JCAMP-DX string."""
        res = self.simulate(request)
        return export_jcamp_dx(
            spectrum=res.spectrum,
            title=res.molecule.canonical_smiles,
            mol_formula=res.molecule.molecular_formula,
            solvent=request.solvent,
        )


__all__ = ["NMREngine", "MoleculeValidationError"]
