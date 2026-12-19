"""Persistent JSON project storage for saved NMR structures and simulation settings."""

from __future__ import annotations

import json
import os
import threading
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from nmr_engine import NMRConfig
from pydantic import BaseModel, Field


class NMRProjectPayload(BaseModel):
    """Input payload for creating or updating a named NMR project."""

    id: str | None = None
    name: str = Field(..., min_length=1, max_length=200)
    molfile: str = ""
    smiles: str = ""
    formula: str = ""
    experiment: str = "1H"
    solvent: str = "CDCl3"
    frequency_mhz: float = 400.0
    fwhm_hz: float = 0.8
    lineshape: str = "lorentzian"
    d2o_shake: bool = False
    include_solvent_peaks: bool = True
    shift_overrides: list[dict[str, Any]] = Field(default_factory=list)
    coupling_overrides: list[dict[str, Any]] = Field(default_factory=list)


class NMRProjectRecord(NMRProjectPayload):
    """Persisted NMR project entry returned by the API."""

    id: str
    created_at: str
    updated_at: str


def _resolve_projects_file(config: NMRConfig) -> Path:
    env_path = os.environ.get("NMR_PROJECTS_FILE", "").strip()
    if env_path:
        return Path(env_path).expanduser().resolve()
    if config.data_dir is not None:
        return config.data_dir / "nmr_projects.json"
    return Path.home() / ".nmr_simulator" / "projects.json"


class NMRProjectStore:
    """Thread-safe atomic JSON file store for NMR simulation projects."""

    def __init__(self, config: NMRConfig) -> None:
        self._path = _resolve_projects_file(config)
        self._lock = threading.Lock()

    def list_projects(self) -> list[NMRProjectRecord]:
        with self._lock:
            records = self._load_unlocked()
            return sorted(records, key=lambda r: r.updated_at, reverse=True)

    def save_project(self, payload: NMRProjectPayload) -> NMRProjectRecord:
        clean_name = payload.name.strip()
        if not clean_name:
            raise ValueError("Projektname darf nicht leer sein.")
        now = datetime.now(timezone.utc).isoformat()
        with self._lock:
            records = self._load_unlocked()
            existing_idx = (
                next((i for i, r in enumerate(records) if r.id == payload.id), None)
                if payload.id
                else None
            )
            if existing_idx is not None:
                prev = records[existing_idx]
                record = NMRProjectRecord(
                    **{
                        **payload.model_dump(),
                        "id": prev.id,
                        "name": clean_name,
                        "created_at": prev.created_at,
                        "updated_at": now,
                    }
                )
                records[existing_idx] = record
            else:
                record = NMRProjectRecord(
                    **{
                        **payload.model_dump(),
                        "id": uuid.uuid4().hex[:12],
                        "name": clean_name,
                        "created_at": now,
                        "updated_at": now,
                    }
                )
                records.append(record)
            self._save_unlocked(records)
            return record

    def delete_project(self, project_id: str) -> bool:
        with self._lock:
            records = self._load_unlocked()
            filtered = [r for r in records if r.id != project_id]
            if len(filtered) == len(records):
                return False
            self._save_unlocked(filtered)
            return True

    def _load_unlocked(self) -> list[NMRProjectRecord]:
        if not self._path.is_file():
            return []
        try:
            raw = json.loads(self._path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return []
        if not isinstance(raw, list):
            return []
        out: list[NMRProjectRecord] = []
        for item in raw:
            if isinstance(item, dict):
                try:
                    out.append(NMRProjectRecord.model_validate(item))
                except Exception:
                    continue
        return out

    def _save_unlocked(self, records: list[NMRProjectRecord]) -> None:
        self._path.parent.mkdir(parents=True, exist_ok=True)
        tmp_path = self._path.with_suffix(".tmp")
        payload = [r.model_dump(mode="json") for r in records]
        tmp_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
        os.replace(tmp_path, self._path)
