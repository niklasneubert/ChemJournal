"""Embeddable FastAPI APIRouter exposing the local NMR simulation engine."""

from __future__ import annotations

import asyncio
from functools import partial
from typing import Any

from fastapi import APIRouter, HTTPException, Response
from nmr_engine import (
    SOLVENTS,
    MoleculeSummary,
    MoleculeValidationError,
    NMRConfig,
    NMRSimulationRequest,
    NMRSimulationResult,
)
from pydantic import BaseModel, Field

from .dependencies import NMRRouterContext
from .projects import NMRProjectPayload, NMRProjectRecord, NMRProjectStore


class StructureParseRequest(BaseModel):
    """Input payload for structure validation and atom mapping."""

    molfile: str | None = None
    smiles: str | None = None
    inchi: str | None = None


class HealthResponse(BaseModel):
    """Engine health and local asset readiness report."""

    status: str = "ok"
    schema_version: str = "1.0"
    engine_version: str = "1.0.0"
    predictor_backend: str
    hose_db_available: bool
    ml_model_available: bool
    data_dir: str | None = None


class SolventDescriptor(BaseModel):
    """Metadata for a supported deuterated NMR solvent."""

    key: str
    display_name: str
    formula: str
    water_h1_ppm: float
    is_protic_deuterated: bool
    h1_peaks: list[dict[str, Any]] = Field(default_factory=list)
    c13_peaks: list[dict[str, Any]] = Field(default_factory=list)


def create_nmr_router(
    config: NMRConfig | None = None,
    prefix: str = "/api/nmr",
    max_workers: int = 4,
) -> APIRouter:
    """Create a self-contained FastAPI ``APIRouter`` ready to mount into any backend.

    Example integration into an existing FastAPI application::

        app.include_router(create_nmr_router(NMRConfig.from_env("/path/to/data")))
    """
    ctx = NMRRouterContext(config=config, max_workers=max_workers)
    project_store = NMRProjectStore(ctx.config)
    router = APIRouter(prefix=prefix, tags=["nmr"])

    @router.get("/health", response_model=HealthResponse)
    async def health() -> HealthResponse:
        return HealthResponse(
            status="ok",
            predictor_backend=ctx.engine.predictor.active_backend_description(),
            hose_db_available=ctx.engine.predictor.hose.is_available(),
            ml_model_available=ctx.engine.predictor.ml.is_available(),
            data_dir=str(ctx.config.data_dir) if ctx.config.data_dir else None,
        )

    @router.get("/solvents", response_model=list[SolventDescriptor])
    async def list_solvents() -> list[SolventDescriptor]:
        items: list[SolventDescriptor] = []
        for key, spec in SOLVENTS.items():
            items.append(
                SolventDescriptor(
                    key=key,
                    display_name=spec.display_name,
                    formula=spec.formula,
                    water_h1_ppm=spec.water_h1_ppm,
                    is_protic_deuterated=spec.is_protic_deuterated,
                    h1_peaks=[
                        {
                            "delta_ppm": p[0],
                            "multiplicity": p[1],
                            "j_hz": p[2],
                            "line_count": p[3],
                            "label": p[4],
                        }
                        for p in spec.h1_peaks
                    ],
                    c13_peaks=[
                        {
                            "delta_ppm": p[0],
                            "multiplicity": p[1],
                            "j_hz": p[2],
                            "line_count": p[3],
                            "label": p[4],
                        }
                        for p in spec.c13_peaks
                    ],
                )
            )
        return items

    @router.post("/parse", response_model=MoleculeSummary)
    async def parse_structure(payload: StructureParseRequest) -> MoleculeSummary:
        loop = asyncio.get_running_loop()
        try:
            return await loop.run_in_executor(
                ctx.executor,
                partial(
                    ctx.engine.parse_structure,
                    molfile=payload.molfile,
                    smiles=payload.smiles,
                    inchi=payload.inchi,
                ),
            )
        except MoleculeValidationError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc

    @router.post("/simulate", response_model=NMRSimulationResult)
    async def simulate_spectrum(payload: NMRSimulationRequest) -> NMRSimulationResult:
        loop = asyncio.get_running_loop()
        try:
            return await loop.run_in_executor(
                ctx.executor,
                partial(ctx.engine.simulate, payload),
            )
        except MoleculeValidationError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc
        except Exception as exc:
            raise HTTPException(
                status_code=500,
                detail=f"Interner Simulationsfehler: {exc}",
            ) from exc

    @router.post("/export/jcamp")
    async def export_jcamp(payload: NMRSimulationRequest) -> Response:
        loop = asyncio.get_running_loop()
        try:
            jcamp_str = await loop.run_in_executor(
                ctx.executor,
                partial(ctx.engine.export_jcamp, payload),
            )
        except MoleculeValidationError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc
        return Response(
            content=jcamp_str,
            media_type="chemical/x-jcamp-dx",
            headers={"Content-Disposition": 'attachment; filename="nmr_spectrum.jdx"'},
        )

    @router.get("/projects", response_model=list[NMRProjectRecord])
    async def list_projects() -> list[NMRProjectRecord]:
        return project_store.list_projects()

    @router.post("/projects", response_model=NMRProjectRecord)
    async def save_project(payload: NMRProjectPayload) -> NMRProjectRecord:
        try:
            return project_store.save_project(payload)
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc

    @router.delete("/projects/{project_id}", status_code=204)
    async def delete_project(project_id: str) -> Response:
        if not project_store.delete_project(project_id):
            raise HTTPException(status_code=404, detail="Projekt nicht gefunden.")
        return Response(status_code=204)

    return router
