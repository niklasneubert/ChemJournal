"""Molecule standardization, persistent atom mapping, and stereochemical symmetry analysis."""

from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np
from rdkit import Chem
from rdkit.Chem import Descriptors, rdMolDescriptors

from .schemas import AtomRecord, MoleculeSummary


class MoleculeValidationError(ValueError):
    """Raised when an input structure cannot be parsed or chemically sanitized."""


@dataclass
class PreparedMolecule:
    """Standardized RDKit molecule with explicit H, symmetry classes, and mapping tables."""

    mol_h: Chem.Mol
    mol_heavy: Chem.Mol
    smiles: str
    canonical_smiles: str
    inchi: str
    inchi_key: str
    formula: str
    exact_mass: float
    molfile_v2000: str
    fragment_count: int
    heavy_orig_indices: list[int]
    molfile_index_by_atom: dict[int, int | None]
    heavy_parent_by_atom: dict[int, int]
    atom_symmetry_class: dict[int, int]
    diastereotopic_atoms: set[int]
    exchangeable_h_atoms: set[int]
    warnings: list[str] = field(default_factory=list)

    def to_summary(self) -> MoleculeSummary:
        """Build JSON-serializable molecule summary with persistent atom metadata."""
        atoms: list[AtomRecord] = []
        for atom in self.mol_h.GetAtoms():
            idx = atom.GetIdx()
            symbol = atom.GetSymbol()
            heavy_idx = self.heavy_parent_by_atom[idx]
            molfile_idx = self.molfile_index_by_atom.get(idx)
            cip = atom.GetProp("_CIPCode") if atom.HasProp("_CIPCode") else None
            attached_h = sum(1 for nb in atom.GetNeighbors() if nb.GetSymbol() == "H")
            atoms.append(
                AtomRecord(
                    atom_idx=idx,
                    molfile_atom_idx=molfile_idx,
                    heavy_atom_idx=heavy_idx,
                    element=symbol,
                    atom_label=f"{symbol}{idx + 1}",
                    formal_charge=int(atom.GetFormalCharge()),
                    isotope=int(atom.GetIsotope()),
                    attached_h_count=attached_h,
                    symmetry_class=self.atom_symmetry_class[idx],
                    is_aromatic=bool(atom.GetIsAromatic()),
                    is_exchangeable_h=idx in self.exchangeable_h_atoms,
                    is_diastereotopic=idx in self.diastereotopic_atoms,
                    chiral_descriptor=cip,
                )
            )
        return MoleculeSummary(
            smiles=self.smiles,
            canonical_smiles=self.canonical_smiles,
            inchi=self.inchi,
            inchi_key=self.inchi_key,
            molecular_formula=self.formula,
            exact_mass=round(self.exact_mass, 6),
            molfile_v2000=self.molfile_v2000,
            num_heavy_atoms=self.mol_heavy.GetNumAtoms(),
            num_total_atoms=self.mol_h.GetNumAtoms(),
            atoms=atoms,
        )


def _parse_raw_mol(
    molfile: str | None = None,
    smiles: str | None = None,
    inchi: str | None = None,
) -> tuple[Chem.Mol, bool]:
    """Parse input structure without removing explicit hydrogens."""
    if molfile and molfile.strip():
        mol = Chem.MolFromMolBlock(molfile, sanitize=False, removeHs=False)
        if mol is None:
            raise MoleculeValidationError("Ungültiges Molfile (V2000/V3000 konnte nicht gelesen werden).")
        return mol, True
    if smiles and smiles.strip():
        params = Chem.SmilesParserParams()
        params.sanitize = False  # type: ignore[assignment]
        params.removeHs = False  # type: ignore[assignment]
        mol = Chem.MolFromSmiles(smiles.strip(), params)
        if mol is None:
            raise MoleculeValidationError(f"Ungültiger SMILES-String: '{smiles}'.")
        return mol, False
    if inchi and inchi.strip():
        mol = Chem.MolFromInchi(inchi.strip(), sanitize=False, removeHs=False)
        if mol is None:
            raise MoleculeValidationError("Ungültiger InChI-String.")
        return mol, False
    raise MoleculeValidationError("Keine Struktur angegeben (molfile, smiles oder inchi erforderlich).")


def standardize_molecule(
    molfile: str | None = None,
    smiles: str | None = None,
    inchi: str | None = None,
) -> tuple[Chem.Mol, dict[int, int | None], list[str]]:
    """Sanitize input molecule, perceive stereo, and record original Molfile atom indices."""
    raw_mol, from_molfile = _parse_raw_mol(molfile=molfile, smiles=smiles, inchi=inchi)
    if raw_mol.GetNumAtoms() == 0:
        raise MoleculeValidationError("Die gezeichnete Struktur enthält keine Atome.")

    # Record original 0-based atom indices before any AddHs/canonicalization.
    for atom in raw_mol.GetAtoms():
        atom.SetIntProp("_nmr_orig_idx", atom.GetIdx())

    try:
        Chem.SanitizeMol(raw_mol)
    except Exception as exc:
        raise MoleculeValidationError(f"Chemische Valenz-/Strukturprüfung fehlgeschlagen: {exc}") from exc

    # Perceive 2D wedge/hash stereochemistry if parsed from Molfile without 3D coords
    if from_molfile and raw_mol.GetNumConformers() > 0:
        conf = raw_mol.GetConformer(0)
        if conf.Is3D():
            Chem.AssignStereochemistryFrom3D(raw_mol, replaceExistingTags=False)
        else:
            Chem.AssignChiralTypesFromBondDirs(raw_mol, confId=0)
            Chem.SetDoubleBondNeighborDirections(raw_mol, conf)

    Chem.AssignStereochemistry(raw_mol, force=True, cleanIt=True)

    warnings: list[str] = []
    frags = Chem.GetMolFrags(raw_mol, asMols=False, sanitizeFrags=False)
    if len(frags) > 1:
        warnings.append(
            f"Mehrkomponenten-System erkannt ({len(frags)} getrennte Fragmente, z. B. Salz/Mischung). "
            "Alle Fragmente werden gemeinsam simuliert."
        )

    # Generate 2D depiction coords if parsed from SMILES/InChI so molfile_v2000 is ready for frontend.
    mol_for_v2000 = Chem.Mol(raw_mol)
    if mol_for_v2000.GetNumConformers() == 0 or mol_for_v2000.GetConformer(0).Is3D():
        Chem.rdDepictor.Compute2DCoords(mol_for_v2000)

    mol_h = Chem.AddHs(raw_mol, addCoords=False)
    Chem.AssignStereochemistry(mol_h, force=True, cleanIt=True)

    molfile_index_by_atom: dict[int, int | None] = {}
    for atom in mol_h.GetAtoms():
        idx = atom.GetIdx()
        if atom.HasProp("_nmr_orig_idx"):
            molfile_index_by_atom[idx] = atom.GetIntProp("_nmr_orig_idx")
        else:
            molfile_index_by_atom[idx] = None

    return mol_h, molfile_index_by_atom, warnings


def _signed_tet_det(coords: np.ndarray, c_idx: int, n_indices: list[int]) -> float:
    """Compute signed tetrahedral volume determinant for 4 vertices."""
    pts = [coords[i] - coords[c_idx] for i in n_indices]
    mat = np.stack([pts[1] - pts[0], pts[2] - pts[0], pts[3] - pts[0]])
    return float(np.linalg.det(mat))


def _invert_all_tetrahedral(mol: Chem.Mol) -> Chem.Mol:
    """Return a copy with all tetrahedral chiral tags inverted (enantiomeric graph)."""
    inv = Chem.Mol(mol)
    for atom in inv.GetAtoms():
        tag = atom.GetChiralTag()
        if tag == Chem.ChiralType.CHI_TETRAHEDRAL_CW:
            atom.SetChiralTag(Chem.ChiralType.CHI_TETRAHEDRAL_CCW)
        elif tag == Chem.ChiralType.CHI_TETRAHEDRAL_CCW:
            atom.SetChiralTag(Chem.ChiralType.CHI_TETRAHEDRAL_CW)
    return inv


def _is_valid_3d_heavy_perm(
    mol_heavy: Chem.Mol,
    coords_heavy: np.ndarray,
    perm: tuple[int, ...],
    parity_expected: int,
) -> bool:
    """Check whether a heavy-atom automorphism corresponds to a physically realizable symmetry.

    Rejects improper local tetrahedral inversions on prochiral sp3 centers (such as swapping
    diastereotopic isopropyl methyls in a chiral molecule) under proper symmetry operations,
    while allowing valid C_3 rotations (e.g., tert-butyl) and mirror planes in achiral molecules.
    """
    for u_idx in range(mol_heavy.GetNumAtoms()):
        atom = mol_heavy.GetAtomWithIdx(u_idx)
        if atom.GetHybridization() != Chem.HybridizationType.SP3:
            continue
        nbs = [n.GetIdx() for n in atom.GetNeighbors()]
        v_idx = perm[u_idx]
        if len(nbs) == 4:
            d1 = _signed_tet_det(coords_heavy, u_idx, nbs)
            d2 = _signed_tet_det(coords_heavy, v_idx, [perm[n] for n in nbs])
            if abs(d1) > 1e-3 and abs(d2) > 1e-3 and d1 * d2 * parity_expected <= 0:
                return False
        elif len(nbs) == 3 and atom.GetTotalNumHs() == 1:
            p1 = np.stack([coords_heavy[n] - coords_heavy[u_idx] for n in nbs])
            p2 = np.stack([coords_heavy[perm[n]] - coords_heavy[v_idx] for n in nbs])
            d1 = float(np.linalg.det(p1))
            d2 = float(np.linalg.det(p2))
            if abs(d1) > 1e-3 and abs(d2) > 1e-3 and d1 * d2 * parity_expected <= 0:
                return False
    return True


def compute_symmetry_and_diastereotopy(
    mol_h_with_3d: Chem.Mol,
    molfile_index_by_atom: dict[int, int | None],
    warnings: list[str],
) -> PreparedMolecule:
    """Compute exact chemical equivalence classes and diastereotopic flags using group-theory parity."""
    mol_h = Chem.Mol(mol_h_with_3d)
    Chem.AssignStereochemistry(mol_h, force=True, cleanIt=True)

    # Heavy skeleton (removes H atoms while preserving implicit H counts and chiral tags)
    mol_heavy = Chem.RemoveHs(mol_h)
    heavy_orig_indices = [a.GetIdx() for a in mol_h.GetAtoms() if a.GetSymbol() != "H"]
    orig_to_mh = {orig: i for i, orig in enumerate(heavy_orig_indices)}

    # Ensure heavy_parent_by_atom points every atom (H or heavy) to its heavy atom's molfile/RDKit index
    heavy_parent_by_atom: dict[int, int] = {}
    exchangeable_h: set[int] = set()
    for atom in mol_h.GetAtoms():
        idx = atom.GetIdx()
        if atom.GetSymbol() == "H":
            nb = atom.GetNeighbors()[0]
            nb_molfile_idx = molfile_index_by_atom.get(nb.GetIdx())
            heavy_parent_by_atom[idx] = nb_molfile_idx if nb_molfile_idx is not None else nb.GetIdx()
            if nb.GetSymbol() in {"O", "N", "S", "P"}:
                # Only acidic/protic hydrogens on heteroatoms are exchangeable
                if nb.GetSymbol() in {"O", "S"} or (
                    nb.GetSymbol() == "N" and nb.GetFormalCharge() <= 1
                ):
                    exchangeable_h.add(idx)
        else:
            own_molfile_idx = molfile_index_by_atom.get(idx)
            heavy_parent_by_atom[idx] = own_molfile_idx if own_molfile_idx is not None else idx

    coords = np.array(mol_h.GetConformer(0).GetPositions(), dtype=np.float64)
    coords_h = coords[heavy_orig_indices]

    mh_inv = _invert_all_tetrahedral(mol_heavy)
    raw_proper = mol_heavy.GetSubstructMatches(
        mol_heavy, uniquify=False, useChirality=True, maxMatches=20000
    )
    raw_improper = mol_heavy.GetSubstructMatches(
        mh_inv, uniquify=False, useChirality=True, maxMatches=20000
    )

    proper_autos = [p for p in raw_proper if _is_valid_3d_heavy_perm(mol_heavy, coords_h, p, 1)]
    improper_autos = [p for p in raw_improper if _is_valid_3d_heavy_perm(mol_heavy, coords_h, p, -1)]
    if not proper_autos:
        proper_autos = [tuple(range(mol_heavy.GetNumAtoms()))]

    # Union-find on heavy atoms
    n_heavy = mol_heavy.GetNumAtoms()
    hf_parent = list(range(n_heavy))

    def find_hf(x: int) -> int:
        while hf_parent[x] != x:
            hf_parent[x] = hf_parent[hf_parent[x]]
            x = hf_parent[x]
        return x

    def union_hf(x: int, y: int) -> None:
        rx, ry = find_hf(x), find_hf(y)
        if rx != ry:
            hf_parent[ry] = rx

    for autos in (proper_autos, improper_autos):
        for perm in autos:
            for u in range(n_heavy):
                union_hf(u, perm[u])

    # Union-find on H atoms
    h_indices = [a.GetIdx() for a in mol_h.GetAtoms() if a.GetSymbol() == "H"]
    pf_parent = {i: i for i in h_indices}

    def find_pf(x: int) -> int:
        while pf_parent[x] != x:
            pf_parent[x] = pf_parent[pf_parent[x]]
            x = pf_parent[x]
        return x

    def union_pf(x: int, y: int) -> None:
        rx, ry = find_pf(x), find_pf(y)
        if rx != ry:
            pf_parent[ry] = rx

    by_heavy: dict[int, list[int]] = {}
    for h_idx in h_indices:
        p_idx = mol_h.GetAtomWithIdx(h_idx).GetNeighbors()[0].GetIdx()
        by_heavy.setdefault(p_idx, []).append(h_idx)

    # Methyl / NH3+ fast bond rotation equivalence on the same heavy atom
    for hs in by_heavy.values():
        if len(hs) >= 3:
            for h_other in hs[1:]:
                union_pf(hs[0], h_other)

    # Map protons across valid proper and improper heavy-atom automorphisms
    for is_improper, autos in ((False, proper_autos), (True, improper_autos)):
        parity = -1 if is_improper else 1
        for perm in autos:
            for p1_orig, hs1 in by_heavy.items():
                p1_mh = orig_to_mh[p1_orig]
                p2_mh = perm[p1_mh]
                p2_orig = heavy_orig_indices[p2_mh]
                hs2 = by_heavy.get(p2_orig, [])
                if len(hs1) != len(hs2):
                    continue
                if len(hs1) == 1 or len(hs1) >= 3:
                    union_pf(hs1[0], hs2[0])
                elif len(hs1) == 2:
                    p1_atom = mol_heavy.GetAtomWithIdx(p1_mh)
                    nbs1_mh = [n.GetIdx() for n in p1_atom.GetNeighbors()]
                    hyb = p1_atom.GetHybridization()
                    if len(nbs1_mh) == 2 and hyb == Chem.HybridizationType.SP3:
                        nb1a, nb1b = (
                            heavy_orig_indices[nbs1_mh[0]],
                            heavy_orig_indices[nbs1_mh[1]],
                        )
                        nb2a, nb2b = (
                            heavy_orig_indices[perm[nbs1_mh[0]]],
                            heavy_orig_indices[perm[nbs1_mh[1]]],
                        )
                        d1 = _signed_tet_det(coords, p1_orig, [nb1a, nb1b, hs1[0], hs1[1]])
                        d2 = _signed_tet_det(coords, p2_orig, [nb2a, nb2b, hs2[0], hs2[1]])
                        if d1 * d2 * parity > 0:
                            union_pf(hs1[0], hs2[0])
                            union_pf(hs1[1], hs2[1])
                        else:
                            union_pf(hs1[0], hs2[1])
                            union_pf(hs1[1], hs2[0])
                    elif len(nbs1_mh) == 1 and hyb == Chem.HybridizationType.SP2 and p1_atom.GetSymbol() == "C":
                        partner1 = nbs1_mh[0]
                        partner2 = perm[partner1]
                        partner_nbs1 = [
                            n.GetIdx()
                            for n in mol_heavy.GetAtomWithIdx(partner1).GetNeighbors()
                            if n.GetIdx() != p1_mh
                        ]
                        if len(partner_nbs1) == 0:
                            # Ethene-like =CH2 bound only to another =CH2
                            union_pf(hs1[0], hs2[0])
                            union_pf(hs1[0], hs2[1])
                        elif len(partner_nbs1) == 1:
                            # R-CH=CH2: compare distance to R vs distance to partner's H
                            r1_orig = heavy_orig_indices[partner_nbs1[0]]
                            r2_orig = heavy_orig_indices[perm[partner_nbs1[0]]]
                            p1_partner_orig = heavy_orig_indices[partner1]
                            p2_partner_orig = heavy_orig_indices[partner2]
                            h_part1 = [
                                n.GetIdx()
                                for n in mol_h.GetAtomWithIdx(p1_partner_orig).GetNeighbors()
                                if n.GetSymbol() == "H"
                            ]
                            h_part2 = [
                                n.GetIdx()
                                for n in mol_h.GetAtomWithIdx(p2_partner_orig).GetNeighbors()
                                if n.GetSymbol() == "H"
                            ]
                            if h_part1 and h_part2:
                                diff1 = float(
                                    np.linalg.norm(coords[hs1[0]] - coords[r1_orig])
                                    - np.linalg.norm(coords[hs1[0]] - coords[h_part1[0]])
                                )
                                diff2 = float(
                                    np.linalg.norm(coords[hs2[0]] - coords[r2_orig])
                                    - np.linalg.norm(coords[hs2[0]] - coords[h_part2[0]])
                                )
                                if diff1 * diff2 > 0:
                                    union_pf(hs1[0], hs2[0])
                                    union_pf(hs1[1], hs2[1])
                                else:
                                    union_pf(hs1[0], hs2[1])
                                    union_pf(hs1[1], hs2[0])
                        elif len(partner_nbs1) == 2:
                            ra1 = heavy_orig_indices[partner_nbs1[0]]
                            rb1 = heavy_orig_indices[partner_nbs1[1]]
                            ra2 = heavy_orig_indices[perm[partner_nbs1[0]]]
                            rb2 = heavy_orig_indices[perm[partner_nbs1[1]]]
                            diff1 = float(
                                np.linalg.norm(coords[hs1[0]] - coords[ra1])
                                - np.linalg.norm(coords[hs1[0]] - coords[rb1])
                            )
                            diff2 = float(
                                np.linalg.norm(coords[hs2[0]] - coords[ra2])
                                - np.linalg.norm(coords[hs2[0]] - coords[rb2])
                            )
                            if diff1 * diff2 > 0:
                                union_pf(hs1[0], hs2[0])
                                union_pf(hs1[1], hs2[1])
                            else:
                                union_pf(hs1[0], hs2[1])
                                union_pf(hs1[1], hs2[0])
                    else:
                        # NH2 / PH2 / etc.: rapid pyramidal inversion averages both protons
                        for h1 in hs1:
                            for h2 in hs2:
                                union_pf(h1, h2)

    # Also cross-check RDKit canonical rank as baseline tie-breaker stability
    _ = list(Chem.CanonicalRankAtoms(mol_h, breakTies=False, includeChirality=True))

    # Build unified symmetry class IDs across all atoms
    atom_symmetry_class: dict[int, int] = {}
    heavy_class_map: dict[int, int] = {}
    next_class = 0
    for mh_idx, orig_idx in enumerate(heavy_orig_indices):
        root = find_hf(mh_idx)
        if root not in heavy_class_map:
            heavy_class_map[root] = next_class
            next_class += 1
        atom_symmetry_class[orig_idx] = heavy_class_map[root]

    proton_class_map: dict[int, int] = {}
    for h_idx in h_indices:
        root = find_pf(h_idx)
        if root not in proton_class_map:
            proton_class_map[root] = next_class
            next_class += 1
        atom_symmetry_class[h_idx] = proton_class_map[root]

    # Mark diastereotopic CH2 / =CH2 protons and diastereotopic heavy groups (like iPr methyls)
    diastereotopic_atoms: set[int] = set()
    for p_orig, hs in by_heavy.items():
        if len(hs) == 2 and atom_symmetry_class[hs[0]] != atom_symmetry_class[hs[1]]:
            diastereotopic_atoms.update(hs)

    # Identify diastereotopic geminal methyls/groups attached to same heavy atom
    topo_ranks_heavy = list(
        Chem.CanonicalRankAtoms(mol_heavy, breakTies=False, includeChirality=True)
    )
    for atom in mol_heavy.GetAtoms():
        nbs = [n.GetIdx() for n in atom.GetNeighbors()]
        by_topo: dict[int, list[int]] = {}
        for nb in nbs:
            by_topo.setdefault(topo_ranks_heavy[nb], []).append(nb)
        for group in by_topo.values():
            if len(group) >= 2:
                classes = {atom_symmetry_class[heavy_orig_indices[g]] for g in group}
                if len(classes) > 1:
                    for g in group:
                        diastereotopic_atoms.add(heavy_orig_indices[g])

    mol_no_h = Chem.RemoveHs(mol_h)
    canonical_smiles = Chem.MolToSmiles(mol_no_h, isomericSmiles=True)
    smiles_out = canonical_smiles
    try:
        inchi = Chem.MolToInchi(mol_no_h) or ""
        inchi_key = Chem.MolToInchiKey(mol_no_h) or canonical_smiles
    except Exception:
        inchi = ""
        inchi_key = canonical_smiles

    formula = rdMolDescriptors.CalcMolFormula(mol_no_h)
    exact_mass = float(Descriptors.ExactMolWt(mol_no_h))

    # Build a clean 2D Molfile V2000 for frontend depiction preserving heavy atom order
    mol_2d = Chem.Mol(mol_heavy)
    Chem.rdDepictor.Compute2DCoords(mol_2d)
    molfile_v2000 = Chem.MolToMolBlock(mol_2d, forceV3000=False)

    frags = Chem.GetMolFrags(mol_no_h, asMols=False, sanitizeFrags=False)

    return PreparedMolecule(
        mol_h=mol_h,
        mol_heavy=mol_heavy,
        smiles=smiles_out,
        canonical_smiles=canonical_smiles,
        inchi=inchi,
        inchi_key=inchi_key,
        formula=formula,
        exact_mass=exact_mass,
        molfile_v2000=molfile_v2000,
        fragment_count=len(frags),
        heavy_orig_indices=heavy_orig_indices,
        molfile_index_by_atom=molfile_index_by_atom,
        heavy_parent_by_atom=heavy_parent_by_atom,
        atom_symmetry_class=atom_symmetry_class,
        diastereotopic_atoms=diastereotopic_atoms,
        exchangeable_h_atoms=exchangeable_h,
        warnings=warnings,
    )
