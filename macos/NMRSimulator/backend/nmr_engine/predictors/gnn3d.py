"""Pure-NumPy 3D-Distance & Anisotropy Message-Passing Graph Neural Network (3D-MPNN) for ¹H / ¹³C NMR shifts."""

from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np
from rdkit import Chem
from rdkit.Chem import rdPartialCharges

NODE_DIM = 112
EDGE_DIM = 18

_ELEMENTS = ("C", "N", "O", "S", "F", "Cl", "Br", "I", "P", "B", "Si")
_HYBRIDS = (
    Chem.HybridizationType.SP3,
    Chem.HybridizationType.SP2,
    Chem.HybridizationType.SP,
)
_RBF_CENTERS = np.array([1.2, 1.65, 2.2, 2.8, 3.5, 4.2], dtype=np.float32)
_RBF_GAMMA = np.float32(1.0 / (0.55 * 0.55))


def _atom_type_bin(atom: Chem.Atom) -> int:
    sym = atom.GetSymbol()
    if sym == "C":
        if atom.GetIsAromatic():
            return 2
        hyb = atom.GetHybridization()
        if hyb == Chem.HybridizationType.SP3:
            return 0
        if hyb == Chem.HybridizationType.SP2:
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


@dataclass(frozen=True)
class Mol3DGraph:
    """Heavy-atom molecular graph with 3D spatial edges and ring/carbonyl anisotropy planes."""

    node_feats: np.ndarray  # (N, NODE_DIM) float32
    src: np.ndarray  # (E,) int32
    dst: np.ndarray  # (E,) int32
    edge_feats: np.ndarray  # (E, EDGE_DIM) float32
    deg_inv_sqrt: np.ndarray  # (N, 1) float32


def _compute_ring_normals(
    mol_heavy: Chem.Mol,
    coords: np.ndarray,
) -> list[tuple[np.ndarray, np.ndarray, set[int]]]:
    """Return (centroid, unit_normal, ring_atom_set) for each 5/6-membered aromatic ring."""
    rings_out: list[tuple[np.ndarray, np.ndarray, set[int]]] = []
    for ring in mol_heavy.GetRingInfo().AtomRings():
        if len(ring) not in (5, 6):
            continue
        if not all(mol_heavy.GetAtomWithIdx(i).GetIsAromatic() for i in ring):
            continue
        pts = coords[list(ring)]
        centroid = np.mean(pts, axis=0)
        centered = pts - centroid
        try:
            _, _, vt = np.linalg.svd(centered, full_matrices=False)
            normal = vt[-1]
            norm = float(np.linalg.norm(normal))
            if norm > 1e-6:
                rings_out.append((centroid, (normal / norm).astype(np.float32), set(ring)))
        except np.linalg.LinAlgError:
            continue
    return rings_out


def build_mol_3d_graph(
    mol_heavy: Chem.Mol,
    coords_heavy: np.ndarray,
    spatial_cutoff: float = 4.6,
) -> Mol3DGraph:
    """Build node & edge feature tensors for a conformer of ``mol_heavy``."""
    n = mol_heavy.GetNumAtoms()
    feats = np.zeros((n, NODE_DIM), dtype=np.float32)
    coords = np.asarray(coords_heavy, dtype=np.float32)
    if n == 0:
        return Mol3DGraph(
            node_feats=feats,
            src=np.zeros((0,), dtype=np.int32),
            dst=np.zeros((0,), dtype=np.int32),
            edge_feats=np.zeros((0, EDGE_DIM), dtype=np.float32),
            deg_inv_sqrt=np.ones((0, 1), dtype=np.float32),
        )

    work = Chem.Mol(mol_heavy)
    try:
        rdPartialCharges.ComputeGasteigerCharges(work)
    except Exception:
        pass

    charges = np.zeros(n, dtype=np.float32)
    for i in range(n):
        a = work.GetAtomWithIdx(i)
        if a.HasProp("_GasteigerCharge"):
            val = float(a.GetProp("_GasteigerCharge"))
            if np.isfinite(val):
                charges[i] = float(np.clip(val, -2.0, 2.0))

    ring_info = work.GetRingInfo()
    atom_rings = ring_info.AtomRings()
    adj: list[list[tuple[int, Chem.BondType, bool, bool]]] = [[] for _ in range(n)]
    bond_lookup: dict[tuple[int, int], tuple[Chem.BondType, bool, bool]] = {}
    for b in work.GetBonds():
        u, v = b.GetBeginAtomIdx(), b.GetEndAtomIdx()
        bt, conj, ir = b.GetBondType(), b.GetIsConjugated(), b.IsInRing()
        adj[u].append((v, bt, conj, ir))
        adj[v].append((u, bt, conj, ir))
        bond_lookup[(u, v)] = (bt, conj, ir)
        bond_lookup[(v, u)] = (bt, conj, ir)

    # Pairwise 3D distances & topological shortest paths up to 3 hops
    diff_mat = coords[None, :, :] - coords[:, None, :]  # (N, N, 3) vector i -> j
    dist3d = np.linalg.norm(diff_mat, axis=2)  # (N, N)
    ring_planes = _compute_ring_normals(work, coords)

    hop_mats = np.full((n, n), 99, dtype=np.int32)
    for idx in range(n):
        atom = work.GetAtomWithIdx(idx)
        row = feats[idx]
        sym = atom.GetSymbol()

        el_idx = _ELEMENTS.index(sym) if sym in _ELEMENTS else len(_ELEMENTS)
        row[el_idx] = 1.0
        hyb = atom.GetHybridization()
        if hyb in _HYBRIDS:
            row[12 + _HYBRIDS.index(hyb)] = 1.0
        row[15] = 1.0 if atom.GetIsAromatic() else 0.0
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

        # BFS up to 4 hops
        dists = {idx: 0}
        queue = [idx]
        for cur in queue:
            d = dists[cur]
            if d >= 4:
                continue
            for nb_idx, _, _, _ in adj[cur]:
                if nb_idx not in dists:
                    dists[nb_idx] = d + 1
                    queue.append(nb_idx)
        for other_idx, d in dists.items():
            if 1 <= d <= 3:
                hop_mats[idx, other_idx] = d
            if 1 <= d <= 4:
                t_bin = _atom_type_bin(work.GetAtomWithIdx(other_idx))
                row[25 + (d - 1) * 13 + t_bin] += 1.0

        # Bond orders at hop 1 & 2
        for nb_idx, btype, conj, _ in adj[idx]:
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
            for nb2_idx, btype2, conj2, _ in adj[nb_idx]:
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

        # 3D neighborhood electrostatics + ring-current McConnell score
        r_vec = dist3d[idx]
        mask = r_vec > 0.2
        if np.any(mask):
            r_m = r_vec[mask]
            q_m = charges[mask]
            row[87] = float(np.sum(q_m / r_m))
            row[88] = float(np.sum(q_m / (r_m * r_m)))
            nb_dists = [float(r_vec[nb_idx]) for nb_idx, _, _, _ in adj[idx]]
            row[89] = float(np.mean(nb_dists)) if nb_dists else 1.5
            row[90] = float(np.sum(np.exp(-0.5 * r_m)))
            for o_idx in np.where(mask)[0]:
                oa = work.GetAtomWithIdx(int(o_idx))
                d3 = float(r_vec[o_idx])
                if d3 < 5.0:
                    if oa.GetIsAromatic():
                        row[91] += 1.0 / (d3 * d3)
                    if oa.GetSymbol() == "O" and oa.GetHybridization() == Chem.HybridizationType.SP2:
                        row[92] += 1.0 / (d3 * d3)
        row[93] = float(n) / 50.0

        # Extra electronic / heteroatom / anisotropy descriptors (94..111)
        row[94] = 1.0 if (atom.GetIsAromatic() and any(len(r) == 5 and idx in r for r in atom_rings)) else 0.0
        row[95] = 1.0 if (atom.GetIsAromatic() and any(len(r) == 6 and idx in r for r in atom_rings)) else 0.0
        has_ring_n = False
        has_ring_o_s = False
        for r_t in atom_rings:
            if idx in r_t:
                for r_a in r_t:
                    rsym = work.GetAtomWithIdx(r_a).GetSymbol()
                    if r_a != idx:
                        if rsym == "N":
                            has_ring_n = True
                        elif rsym in {"O", "S"}:
                            has_ring_o_s = True
        row[96] = 1.0 if has_ring_n else 0.0
        row[97] = 1.0 if has_ring_o_s else 0.0

        for nb_idx, btype, _, _ in adj[idx]:
            nb = work.GetAtomWithIdx(nb_idx)
            nsym = nb.GetSymbol()
            if nsym == "C" and any(
                b2.GetBondType() == Chem.BondType.DOUBLE and b2.GetOtherAtom(nb).GetSymbol() == "O"
                for b2 in nb.GetBonds()
            ):
                row[98] += 1.0  # alpha-carbonyl
            elif nsym == "C" and any(
                b2.GetBondType() == Chem.BondType.TRIPLE and b2.GetOtherAtom(nb).GetSymbol() == "N"
                for b2 in nb.GetBonds()
            ):
                row[99] += 1.0  # alpha-nitrile
            elif nsym == "N" and nb.GetFormalCharge() > 0:
                row[100] += 1.0  # alpha-nitro / ammonium
            elif nsym in {"F", "Cl", "Br", "I"}:
                row[101] += 1.0  # alpha-halogen
            elif nsym == "S" and (nb.GetFormalCharge() > 0 or any(
                nb2.GetSymbol() == "O" for nb2 in nb.GetNeighbors()
            )):
                row[102] += 1.0  # alpha-sulfonium / sulfoxide / sulfone
            elif nsym == "O" and btype == Chem.BondType.DOUBLE:
                row[103] += 1.0  # carbonyl/sulfoxide oxygen attached directly
            elif nsym == "N" and nb.GetIsAromatic():
                row[104] += 1.0

        # Distance-1/2 to formal charge != 0 (catches [S+], [N+] meta/ortho/alpha)
        for other_idx, d in dists.items():
            if other_idx == idx:
                continue
            oa = work.GetAtomWithIdx(other_idx)
            if oa.GetFormalCharge() != 0 and d <= 3:
                row[105 + d - 1] += float(oa.GetFormalCharge())
            elif oa.GetSymbol() == "S" and d <= 3 and any(nb2.GetSymbol() == "O" for nb2 in oa.GetNeighbors()):
                row[108 + d - 1] += 1.0

        # True 3D Johnson-Bovey-style ring current scalar at heavy atom coords[idx]
        rc_total = 0.0
        for centroid, normal, r_set in ring_planes:
            if idx in r_set:
                continue
            v = coords[idx] - centroid
            dist_c = float(np.linalg.norm(v))
            if 1.0 < dist_c < 6.5:
                cos_th = float(np.dot(v, normal)) / dist_c
                # Positive along ring axis (shielding above/below plane), negative in-plane
                rc_total += (1.0 - 3.0 * cos_th * cos_th) / (dist_c * dist_c * dist_c)
        row[111] = float(np.clip(rc_total * 20.0, -3.0, 3.0))

    # Build directed edges (u -> v) for covalent hops <= 3 OR spatial 3D distance <= spatial_cutoff
    src_list: list[int] = []
    dst_list: list[int] = []
    edge_list: list[np.ndarray] = []
    in_deg = np.zeros(n, dtype=np.float32)

    # Precompute aromatic plane assignment per atom (first aromatic ring it belongs to)
    atom_plane: dict[int, tuple[np.ndarray, np.ndarray]] = {}
    for centroid, normal, r_set in ring_planes:
        for r_a in r_set:
            if r_a not in atom_plane:
                atom_plane[r_a] = (centroid, normal)

    for u in range(n):
        for v in range(n):
            if u == v:
                continue
            hop = int(hop_mats[u, v])
            r3 = float(dist3d[u, v])
            if hop > 3 and r3 > spatial_cutoff:
                continue
            ef = np.zeros(EDGE_DIM, dtype=np.float32)
            if hop == 1:
                ef[0] = 1.0
            elif hop == 2:
                ef[1] = 1.0
            elif hop == 3:
                ef[2] = 1.0
            else:
                ef[3] = 1.0

            if hop == 1 and (u, v) in bond_lookup:
                bt, conj, ir = bond_lookup[(u, v)]
                if bt == Chem.BondType.SINGLE:
                    ef[4] = 1.0
                elif bt == Chem.BondType.DOUBLE:
                    ef[5] = 1.0
                elif bt == Chem.BondType.TRIPLE:
                    ef[6] = 1.0
                elif bt == Chem.BondType.AROMATIC:
                    ef[7] = 1.0
                if conj:
                    ef[8] = 1.0
                if ir:
                    ef[9] = 1.0

            # 6 Gaussian 3D-distance RBFs (10..15)
            d_arr = _RBF_CENTERS - np.float32(r3)
            ef[10:16] = np.exp(-_RBF_GAMMA * (d_arr * d_arr))

            # 3D anisotropy geometry along vector u -> v (16..17)
            if r3 > 0.3 and u in atom_plane:
                _, norm_u = atom_plane[u]
                cos_t = float(np.dot(coords[v] - coords[u], norm_u)) / r3
                ef[16] = float(np.clip((1.0 - 3.0 * cos_t * cos_t) / (r3 * r3), -2.0, 2.0))
            ua = work.GetAtomWithIdx(u)
            if r3 > 0.3 and ua.GetSymbol() == "C" and any(
                b.GetBondType() == Chem.BondType.DOUBLE and b.GetOtherAtom(ua).GetSymbol() == "O"
                for b in ua.GetBonds()
            ):
                # Align along C=O axis
                o_nbs = [b.GetOtherAtomIdx(u) for b in ua.GetBonds() if b.GetOtherAtom(ua).GetSymbol() == "O"]
                if o_nbs:
                    co_vec = coords[o_nbs[0]] - coords[u]
                    co_len = float(np.linalg.norm(co_vec))
                    if co_len > 0.5:
                        cos_co = float(np.dot(coords[v] - coords[u], co_vec)) / (r3 * co_len)
                        ef[17] = float(np.clip((3.0 * cos_co * cos_co - 1.0) / (r3 * r3), -2.0, 2.0))

            src_list.append(u)
            dst_list.append(v)
            edge_list.append(ef)
            in_deg[v] += 1.0

    src_arr = np.array(src_list, dtype=np.int32)
    dst_arr = np.array(dst_list, dtype=np.int32)
    edge_arr = np.stack(edge_list).astype(np.float32) if edge_list else np.zeros((0, EDGE_DIM), dtype=np.float32)
    deg_inv = (1.0 / np.sqrt(in_deg + 1.0)).reshape(-1, 1).astype(np.float32)
    return Mol3DGraph(
        node_feats=feats,
        src=src_arr,
        dst=dst_arr,
        edge_feats=edge_arr,
        deg_inv_sqrt=deg_inv,
    )


def _sigmoid(x: np.ndarray) -> np.ndarray:
    xc = np.clip(x, -30.0, 30.0)
    return np.asarray(1.0 / (1.0 + np.exp(-xc)), dtype=x.dtype)


class PureNumpy3DMPNN:
    """3-layer Edge-Conditioned Gated Residual Message-Passing Neural Network in pure NumPy."""

    def __init__(
        self,
        hidden_dim: int = 96,
        n_layers: int = 3,
        seed: int = 42,
    ) -> None:
        self.hidden_dim = hidden_dim
        self.n_layers = n_layers
        self.x_mean = np.zeros((1, NODE_DIM), dtype=np.float32)
        self.x_std = np.ones((1, NODE_DIM), dtype=np.float32)
        self.y_mean = 0.0
        self.y_std = 1.0

        rng = np.random.default_rng(seed)
        h = hidden_dim

        def _lin(d_in: int, d_out: int) -> np.ndarray:
            return (rng.standard_normal((d_in, d_out)).astype(np.float32)) * math.sqrt(2.0 / d_in)

        self.params: dict[str, np.ndarray] = {
            "W_in": _lin(NODE_DIM, h),
            "b_in": np.zeros((1, h), dtype=np.float32),
            "W_e": _lin(EDGE_DIM, h),
            "b_e": np.zeros((1, h), dtype=np.float32),
            "W_out": _lin(h, 1) * np.float32(0.5),
            "b_out": np.zeros((1, 1), dtype=np.float32),
        }
        for l_idx in range(n_layers):
            self.params[f"W_src_{l_idx}"] = _lin(h, h)
            self.params[f"W_dst_{l_idx}"] = _lin(h, h)
            self.params[f"W_edge_{l_idx}"] = _lin(h, h)
            self.params[f"b_msg_{l_idx}"] = np.zeros((1, h), dtype=np.float32)
            self.params[f"w_gate_{l_idx}"] = _lin(h, 1)
            self.params[f"b_gate_{l_idx}"] = np.zeros((1, 1), dtype=np.float32)
            self.params[f"W_upd_{l_idx}"] = _lin(h, h) * np.float32(0.5)
            self.params[f"b_upd_{l_idx}"] = np.zeros((1, h), dtype=np.float32)

    @classmethod
    def from_npz(cls, data: dict[str, np.ndarray], prefix: str) -> PureNumpy3DMPNN:
        hidden_dim = int(data[f"{prefix}_W_in"].shape[1])
        n_layers = int(data[f"{prefix}_n_layers"])
        obj = cls(hidden_dim=hidden_dim, n_layers=n_layers, seed=0)
        obj.x_mean = data[f"{prefix}_x_mean"].astype(np.float32)
        obj.x_std = np.maximum(data[f"{prefix}_x_std"].astype(np.float32), 1e-5)
        obj.y_mean = float(data[f"{prefix}_y_mean"])
        obj.y_std = float(data[f"{prefix}_y_std"])
        for k in list(obj.params.keys()):
            obj.params[k] = data[f"{prefix}_{k}"].astype(np.float32)
        return obj

    def to_npz(self, prefix: str) -> dict[str, np.ndarray]:
        out: dict[str, np.ndarray] = {
            f"{prefix}_n_layers": np.array(self.n_layers, dtype=np.int32),
            f"{prefix}_x_mean": self.x_mean.astype(np.float32),
            f"{prefix}_x_std": self.x_std.astype(np.float32),
            f"{prefix}_y_mean": np.array(self.y_mean, dtype=np.float32),
            f"{prefix}_y_std": np.array(self.y_std, dtype=np.float32),
        }
        for k, v in self.params.items():
            out[f"{prefix}_{k}"] = v.astype(np.float32)
        return out

    def forward_with_cache(
        self,
        node_feats: np.ndarray,
        src: np.ndarray,
        dst: np.ndarray,
        edge_feats: np.ndarray,
        deg_inv_sqrt: np.ndarray,
    ) -> tuple[np.ndarray, dict[str, object]]:
        p = self.params
        xn = (node_feats - self.x_mean) / self.x_std
        z_in = xn @ p["W_in"] + p["b_in"]
        sig_in = _sigmoid(z_in)
        h = z_in * sig_in  # SiLU

        z_e = edge_feats @ p["W_e"] + p["b_e"]
        sig_e = _sigmoid(z_e)
        e_emb = z_e * sig_e  # SiLU

        cache: dict[str, object] = {
            "xn": xn,
            "z_in": z_in,
            "sig_in": sig_in,
            "z_e": z_e,
            "sig_e": sig_e,
            "e_emb": e_emb,
            "src": src,
            "dst": dst,
            "deg_inv_sqrt": deg_inv_sqrt,
            "edge_feats": edge_feats,
            "layers": [],
        }

        layer_caches: list[dict[str, np.ndarray]] = []
        n_nodes = node_feats.shape[0]
        h_dim = self.hidden_dim

        for l_idx in range(self.n_layers):
            h_prev = h
            proj_src = h_prev @ p[f"W_src_{l_idx}"]
            proj_dst = h_prev @ p[f"W_dst_{l_idx}"]
            proj_e = e_emb @ p[f"W_edge_{l_idx}"]
            z_msg = proj_src[src] + proj_dst[dst] + proj_e + p[f"b_msg_{l_idx}"]
            sig_msg = _sigmoid(z_msg)
            m = z_msg * sig_msg  # (E, H)

            z_gate = m @ p[f"w_gate_{l_idx}"] + p[f"b_gate_{l_idx}"]
            gate = _sigmoid(z_gate)  # (E, 1)
            gated_m = m * gate  # (E, H)

            agg_raw = np.zeros((n_nodes, h_dim), dtype=h_prev.dtype)
            if len(dst) > 0:
                np.add.at(agg_raw, dst, gated_m)
            agg = agg_raw * deg_inv_sqrt

            upd = agg @ p[f"W_upd_{l_idx}"] + p[f"b_upd_{l_idx}"]
            h = h_prev + upd.dtype.type(0.5) * upd
            layer_caches.append(
                {
                    "h_prev": h_prev,
                    "z_msg": z_msg,
                    "sig_msg": sig_msg,
                    "m": m,
                    "gate": gate,
                    "agg_raw": agg_raw,
                    "agg": agg,
                }
            )

        cache["layers"] = layer_caches
        cache["h_final"] = h
        out_norm = h @ p["W_out"] + p["b_out"]
        return out_norm, cache

    def backward(self, d_out_norm: np.ndarray, cache: dict[str, object]) -> dict[str, np.ndarray]:
        p = self.params
        grads: dict[str, np.ndarray] = {}
        src: np.ndarray = cache["src"]  # type: ignore[assignment]
        dst: np.ndarray = cache["dst"]  # type: ignore[assignment]
        deg_inv_sqrt: np.ndarray = cache["deg_inv_sqrt"]  # type: ignore[assignment]
        e_emb: np.ndarray = cache["e_emb"]  # type: ignore[assignment]
        h_final: np.ndarray = cache["h_final"]  # type: ignore[assignment]
        layer_caches: list[dict[str, np.ndarray]] = cache["layers"]  # type: ignore[assignment]

        grads["W_out"] = h_final.T @ d_out_norm
        grads["b_out"] = np.sum(d_out_norm, axis=0, keepdims=True)
        dh = d_out_norm @ p["W_out"].T

        de_emb = np.zeros_like(e_emb)
        for l_idx in range(self.n_layers - 1, -1, -1):
            lc = layer_caches[l_idx]
            dupd = dh.dtype.type(0.5) * dh
            grads[f"W_upd_{l_idx}"] = lc["agg"].T @ dupd
            grads[f"b_upd_{l_idx}"] = np.sum(dupd, axis=0, keepdims=True)
            dagg = dupd @ p[f"W_upd_{l_idx}"].T
            dagg_raw = dagg * deg_inv_sqrt

            if len(dst) > 0:
                dgated_m = dagg_raw[dst]
                dm_direct = dgated_m * lc["gate"]
                dgate = np.sum(dgated_m * lc["m"], axis=1, keepdims=True)
                dz_gate = dgate * lc["gate"] * (1.0 - lc["gate"])
                grads[f"w_gate_{l_idx}"] = lc["m"].T @ dz_gate
                grads[f"b_gate_{l_idx}"] = np.sum(dz_gate, axis=0, keepdims=True)
                dm = dm_direct + dz_gate @ p[f"w_gate_{l_idx}"].T

                sig_m = lc["sig_msg"]
                dz_msg = dm * sig_m * (1.0 + lc["z_msg"] * (1.0 - sig_m))

                h_prev = lc["h_prev"]
                dh_src_proj = np.zeros_like(h_prev)
                dh_dst_proj = np.zeros_like(h_prev)
                np.add.at(dh_src_proj, src, dz_msg)
                np.add.at(dh_dst_proj, dst, dz_msg)

                grads[f"W_src_{l_idx}"] = h_prev.T @ dh_src_proj
                grads[f"W_dst_{l_idx}"] = h_prev.T @ dh_dst_proj
                grads[f"W_edge_{l_idx}"] = e_emb.T @ dz_msg
                grads[f"b_msg_{l_idx}"] = np.sum(dz_msg, axis=0, keepdims=True)

                de_emb += dz_msg @ p[f"W_edge_{l_idx}"].T
                dh = dh + dh_src_proj @ p[f"W_src_{l_idx}"].T + dh_dst_proj @ p[f"W_dst_{l_idx}"].T
            else:
                h_prev = lc["h_prev"]
                grads[f"w_gate_{l_idx}"] = np.zeros_like(p[f"w_gate_{l_idx}"])
                grads[f"b_gate_{l_idx}"] = np.zeros_like(p[f"b_gate_{l_idx}"])
                grads[f"W_src_{l_idx}"] = np.zeros_like(p[f"W_src_{l_idx}"])
                grads[f"W_dst_{l_idx}"] = np.zeros_like(p[f"W_dst_{l_idx}"])
                grads[f"W_edge_{l_idx}"] = np.zeros_like(p[f"W_edge_{l_idx}"])
                grads[f"b_msg_{l_idx}"] = np.zeros_like(p[f"b_msg_{l_idx}"])

        sig_e: np.ndarray = cache["sig_e"]  # type: ignore[assignment]
        z_e: np.ndarray = cache["z_e"]  # type: ignore[assignment]
        edge_feats: np.ndarray = cache["edge_feats"]  # type: ignore[assignment]
        dz_e = de_emb * sig_e * (1.0 + z_e * (1.0 - sig_e))
        grads["W_e"] = edge_feats.T @ dz_e
        grads["b_e"] = np.sum(dz_e, axis=0, keepdims=True)

        sig_in: np.ndarray = cache["sig_in"]  # type: ignore[assignment]
        z_in: np.ndarray = cache["z_in"]  # type: ignore[assignment]
        xn: np.ndarray = cache["xn"]  # type: ignore[assignment]
        dz_in = dh * sig_in * (1.0 + z_in * (1.0 - sig_in))
        grads["W_in"] = xn.T @ dz_in
        grads["b_in"] = np.sum(dz_in, axis=0, keepdims=True)
        return grads

    def predict(self, graph: Mol3DGraph) -> np.ndarray:
        if graph.node_feats.shape[0] == 0:
            return np.zeros((0,), dtype=np.float64)
        out_norm, _ = self.forward_with_cache(
            graph.node_feats, graph.src, graph.dst, graph.edge_feats, graph.deg_inv_sqrt
        )
        return np.asarray(out_norm.reshape(-1) * self.y_std + self.y_mean, dtype=np.float64)
