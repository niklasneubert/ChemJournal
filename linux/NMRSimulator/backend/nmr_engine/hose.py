"""Canonical, stereochemistry- and hybridization-aware HOSE code generator (radii 1..6)."""

from __future__ import annotations

import hashlib
from dataclasses import dataclass

from rdkit import Chem

_HYBRID_CODE: dict[Chem.HybridizationType, str] = {
    Chem.HybridizationType.SP3: "3",
    Chem.HybridizationType.SP2: "2",
    Chem.HybridizationType.SP: "1",
    Chem.HybridizationType.SP3D: "d",
    Chem.HybridizationType.SP3D2: "o",
}

_BOND_SYMBOL: dict[Chem.BondType, str] = {
    Chem.BondType.SINGLE: "-",
    Chem.BondType.DOUBLE: "=",
    Chem.BondType.TRIPLE: "#",
    Chem.BondType.AROMATIC: "*",
}

_BOND_PRIORITY: dict[str, int] = {
    "*": 0,
    "#": 1,
    "=": 2,
    "-": 3,
}


@dataclass(frozen=True)
class HOSECodeSet:
    """Hierarchical HOSE codes from radius 1 up to max_radius."""

    radii: dict[int, str]

    def digest(self, radius: int) -> bytes:
        """Return deterministic 16-byte blake2b digest for compact DB indexing."""
        return hashlib.blake2b(self.radii[radius].encode("ascii"), digest_size=16).digest()


def _relative_cip_map(mol_heavy: Chem.Mol) -> dict[int, str]:
    """Map chiral center atom indices to enantiomer-invariant relative stereo labels ('@A' / '@B').

    Enantiomers produce identical relative tags so (R) and (S) match the same NMRShiftDB2
    entries, while diastereomers (e.g. R,R vs R,S) remain cleanly separated.
    """
    chiral_atoms = [a.GetIdx() for a in mol_heavy.GetAtoms() if a.HasProp("_CIPCode")]
    if not chiral_atoms:
        return {}
    ranks = list(Chem.CanonicalRankAtoms(mol_heavy, breakTies=False, includeChirality=False))
    ordered = sorted(chiral_atoms, key=lambda idx: (ranks[idx], idx))
    orig_seq = tuple(mol_heavy.GetAtomWithIdx(idx).GetProp("_CIPCode") for idx in ordered)
    swap = {"R": "S", "S": "R", "r": "s", "s": "r"}
    inv_seq = tuple(swap.get(c, c) for c in orig_seq)
    chosen = inv_seq if inv_seq < orig_seq else orig_seq
    tag_map = {"R": "@A", "S": "@B", "r": "@a", "s": "@b"}
    return {idx: tag_map.get(code, "") for idx, code in zip(ordered, chosen)}


def _atom_descriptor(
    atom: Chem.Atom,
    ring_info: Chem.RingInfo,
    rel_stereo: dict[int, str],
) -> str:
    """Encode local atomic state: symbol, hybridization, aromaticity, H-count, charge, rings, stereo."""
    sym = atom.GetSymbol()
    arom = "a" if atom.GetIsAromatic() else _HYBRID_CODE.get(atom.GetHybridization(), "x")
    n_hs = int(atom.GetTotalNumHs(includeNeighbors=True))
    chg = int(atom.GetFormalCharge())
    chg_str = f"+{chg}" if chg > 0 else (str(chg) if chg < 0 else "")

    ring_sizes = sorted(ring_info.AtomRingSizes(atom.GetIdx()))
    ring_tag = f"r{''.join(str(s) for s in ring_sizes[:2])}" if ring_sizes else ""
    stereo_tag = rel_stereo.get(atom.GetIdx(), "")

    return f"{sym}{arom}h{n_hs}{chg_str}{ring_tag}{stereo_tag}"


def _bond_descriptor(bond: Chem.Bond) -> str:
    """Encode bond order and E/Z double-bond stereochemistry."""
    if bond.GetIsAromatic():
        return "*"
    b_sym = _BOND_SYMBOL.get(bond.GetBondType(), "-")
    if b_sym == "=":
        stereo = bond.GetStereo()
        if stereo in (Chem.BondStereo.STEREOE, Chem.BondStereo.STEREOTRANS):
            return "=E"
        if stereo in (Chem.BondStereo.STEREOZ, Chem.BondStereo.STEREOCIS):
            return "=Z"
    return b_sym


def generate_hose_codes(
    mol_heavy: Chem.Mol,
    atom_idx: int,
    max_radius: int = 6,
    include_stereo: bool = True,
) -> HOSECodeSet:
    """Generate canonical hierarchical HOSE codes for radii 1..max_radius around ``atom_idx``.

    The molecule should be sanitized with stereochemistry perceived and implicit/explicit
    hydrogens folded into ``GetTotalNumHs()`` on heavy atoms (or explicit H supported via
    parent heavy atom).
    """
    ring_info = mol_heavy.GetRingInfo()
    rel_stereo = _relative_cip_map(mol_heavy) if include_stereo else {}
    center_atom = mol_heavy.GetAtomWithIdx(atom_idx)
    sphere_0 = _atom_descriptor(center_atom, ring_info, rel_stereo)

    visited: set[int] = {atom_idx}
    # Each node in the current frontier is (atom_idx, canonical_path_rank)
    frontier: list[int] = [atom_idx]
    sphere_strings: list[str] = [sphere_0]
    radii: dict[int, str] = {}

    ring_closure_id = 0
    assigned_closures: dict[frozenset[int], int] = {}

    for r in range(1, max_radius + 1):
        next_frontier_items: list[tuple[tuple[int, str, int], int, str]] = []
        parent_groups: list[str] = []

        for parent_idx in frontier:
            parent_atom = mol_heavy.GetAtomWithIdx(parent_idx)
            branch_tokens: list[tuple[tuple[int, str, int], int | None, str]] = []
            for bond in parent_atom.GetBonds():
                nb = bond.GetOtherAtom(parent_atom)
                nb_idx = nb.GetIdx()
                b_desc = _bond_descriptor(bond)
                b_prio = _BOND_PRIORITY.get(b_desc[0], 4)

                # Skip backwards edge to immediate parent already visited in earlier sphere
                if nb_idx in visited:
                    # Emit ring closure if this edge is NOT from the immediate parent sphere
                    edge_key = frozenset((parent_idx, nb_idx))
                    if nb_idx not in frontier:
                        # Might be parent in previous sphere — only mark closure if not already tree edge
                        if edge_key not in assigned_closures:
                            continue
                    else:
                        # Cross-link within same sphere -> ring closure
                        if edge_key not in assigned_closures:
                            ring_closure_id += 1
                            assigned_closures[edge_key] = ring_closure_id
                        cid = assigned_closures[edge_key]
                        tok = f"{b_desc}&{cid}"
                        branch_tokens.append(((b_prio, tok, nb_idx), None, tok))
                    continue

                a_desc = _atom_descriptor(nb, ring_info, rel_stereo)
                # Lookahead 1-hop degree/neighbor summary for deterministic canonical tie-breaking
                lookahead = ",".join(
                    sorted(
                        f"{_bond_descriptor(b2)}{b2.GetOtherAtom(nb).GetSymbol()}"
                        for b2 in nb.GetBonds()
                        if b2.GetOtherAtomIdx(nb_idx) != parent_idx
                    )
                )
                tok = f"{b_desc}{a_desc}"
                sort_key = (b_prio, f"{tok}[{lookahead}]", -nb.GetAtomicNum())
                branch_tokens.append((sort_key, nb_idx, tok))

            # Track tree edges for ring-closure detection on later spheres
            branch_tokens.sort(key=lambda item: (item[0][0], item[0][1], item[0][2]))
            group_strs: list[str] = []
            for sort_key, nb_idx, tok in branch_tokens:
                group_strs.append(tok)
                if nb_idx is not None:
                    assigned_closures[frozenset((parent_idx, nb_idx))] = -1
                    next_frontier_items.append((sort_key, nb_idx, tok))

            parent_groups.append(",".join(group_strs) if group_strs else "")

        sphere_str = ";".join(parent_groups)
        sphere_strings.append(sphere_str)
        radii[r] = "/".join(sphere_strings)

        # Deduplicate next frontier while preserving canonical order
        new_frontier: list[int] = []
        seen_in_frontier: set[int] = set()
        for _, nb_idx, _ in next_frontier_items:
            if nb_idx not in seen_in_frontier:
                seen_in_frontier.add(nb_idx)
                new_frontier.append(nb_idx)
            visited.add(nb_idx)
        frontier = new_frontier

    return HOSECodeSet(radii=radii)
