"""Pydantic models aligned with the canonical PillSafe Flutter API contract (README §13)."""

from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, Field


class SourceAttribution(BaseModel):
    """Attribution and dataset provenance metadata."""

    source_name: str
    dataset_version: str | None = None
    dataset_date: str | None = None
    url: str | None = None
    notes: str | None = None


class SourceStatus(BaseModel):
    """Availability status of an upstream or local medicine data source."""

    source_name: str
    configured: bool
    available: bool
    dataset_version: str | None = None
    dataset_date: str | None = None
    message: str | None = None


class HealthResponse(BaseModel):
    """Service health, SQLite cache stats, database backend status, and data-source availability."""

    status: str
    app_name: str
    version: str
    environment: str
    repository_backend: str = "sqlite"
    database_available: bool = True
    database: dict[str, Any] = Field(default_factory=dict)
    cache: dict[str, Any]
    sources: list[SourceStatus] = Field(default_factory=list)
    disclaimer: str


class SaltResponse(BaseModel):
    """Active pharmaceutical ingredient matching Flutter Salt.fromJson."""

    id: int
    name: str
    strength_text: str | None = None


class MedicineSearchCandidate(BaseModel):
    """Candidate medicine matching Flutter MedicineSearchResult.fromJson."""

    medicine_id: int
    brand_name: str
    salts: list[SaltResponse] = Field(default_factory=list)
    match_score: float = Field(..., ge=0.0, le=1.0)


class MedicineSearchResponse(BaseModel):
    """Response envelope for GET /api/v1/medicines/search."""

    query: str
    results: list[MedicineSearchCandidate] = Field(default_factory=list)


class ActiveIngredient(BaseModel):
    """Normalized active pharmaceutical ingredient for detail/legacy responses."""

    name: str
    rxcui: str | None = None
    strength: str | None = None
    source: str


class MedicineLabelInfo(BaseModel):
    """Official regulatory drug label sections (e.g., from openFDA SPL)."""

    warnings: list[str] = Field(default_factory=list)
    boxed_warning: list[str] = Field(default_factory=list)
    contraindications: list[str] = Field(default_factory=list)
    dosage_and_administration: list[str] = Field(default_factory=list)
    drug_interactions_label_text: list[str] = Field(default_factory=list)
    source_attribution: SourceAttribution


class MedicineDetailResponse(BaseModel):
    """Detailed medicine record assembled from verified sources."""

    id: str
    source: str
    source_id: str
    display_name: str
    generic_name: str | None = None
    brand_name: str | None = None
    dosage_form: str | None = None
    strength: str | None = None
    manufacturer: str | None = None
    active_ingredients: list[ActiveIngredient] = Field(default_factory=list)
    rxcui: str | None = None
    cdci_code: str | None = None
    rxnorm_properties: dict[str, Any] = Field(default_factory=dict)
    fda_label: MedicineLabelInfo | None = None
    attributions: list[SourceAttribution] = Field(default_factory=list)
    requires_confirmation: bool = True
    disclaimer: str


class ConfirmMedicineRequest(BaseModel):
    """Explicit confirmation payload before adding a medicine to the user's list."""

    medicine_id: str = Field(..., min_length=1)
    confirmed: bool = Field(..., description="Must be true to add the medicine to the user's list.")
    user_dosage_note: str | None = Field(default=None, max_length=250)


class ConfirmedMedicineEntry(BaseModel):
    """A medicine verified from real sources and confirmed by the user."""

    id: str
    source: str
    source_id: str
    display_name: str
    generic_name: str | None = None
    brand_name: str | None = None
    dosage_form: str | None = None
    strength: str | None = None
    active_ingredients: list[ActiveIngredient] = Field(default_factory=list)
    rxcui: str | None = None
    cdci_code: str | None = None
    source_attribution: SourceAttribution
    confirmed_at: str
    user_dosage_note: str | None = None


class MedicineDetailInput(BaseModel):
    """Optional patient-provided administration details for a confirmed medicine."""

    medicine_id: int
    prescribed_dose: str | None = None
    frequency: str | None = None
    usual_time: str | None = None
    food_instruction: str | None = None


class AllergyInput(BaseModel):
    """Patient-declared allergy entry."""

    allergen: str
    reaction: str | None = None
    severity: str | None = None


class CheckRequest(BaseModel):
    """Request body for POST /api/v1/check matching Flutter MedicineRepository.check."""

    medicine_ids: list[int] = Field(..., min_length=1)
    allergies: list[AllergyInput | str] = Field(default_factory=list)
    medicine_details: list[MedicineDetailInput] = Field(default_factory=list)


class DuplicateFindingResponse(BaseModel):
    """Duplicate active ingredient finding matching Flutter DuplicateFinding.fromJson."""

    salt: str
    medicine_ids: list[int]
    severity: str
    message: str


class InteractionFindingResponse(BaseModel):
    """Pairwise interaction finding matching Flutter InteractionFinding.fromJson."""

    salt_a: str
    salt_b: str
    medicine_ids: list[int]
    severity: Literal["minor", "moderate", "major"]
    description: str
    source: str
    source_date: str | None = None


class UncheckedMedicineResponse(BaseModel):
    """Unchecked medicine entry matching Flutter UncheckedMedicine.fromJson."""

    medicine_id: int
    reason: str


class EvaluatedMedicineResponse(BaseModel):
    """Medicine evaluated during the safety check, including optional patient schedule."""

    medicine_id: int
    brand_name: str
    salts: list[str] = Field(default_factory=list)
    prescribed_dose: str | None = None
    frequency: str | None = None
    usual_time: str | None = None
    food_instruction: str | None = None


class AdverseEffectFindingResponse(BaseModel):
    """Documented adverse effect from verified medical labels/datasets."""

    salt: str
    medicine_ids: list[int]
    effect_scope: Literal["individual", "interaction"] = "individual"
    related_salt: str | None = None
    reaction_text: str
    source: str
    source_date: str | None = None
    attribution_note: str | None = None


class AllergyConflictResponse(BaseModel):
    """Allergy conflict or uncertain ingredient-mapping flag."""

    allergen: str
    matched_salt: str | None = None
    medicine_id: int
    brand_name: str
    status: Literal["exact_match", "uncertain"]
    message: str


class TimingGuidanceResponse(BaseModel):
    """Evidence-based administration and separation guidance."""

    salt_a: str
    salt_b: str | None = None
    medicine_ids: list[int] = Field(default_factory=list)
    separation_minutes: int | None = None
    food_instruction: str | None = None
    explanation: str
    resolves_interaction: bool = False
    interaction_mechanism: Literal["absorption", "systemic", "unknown"] = "unknown"
    source: str


class AttributionResponse(BaseModel):
    """Dataset source and license attribution entry."""

    dataset_id: str
    source: str
    version: str
    license_reference: str | None = None
    retrieval_date: str | None = None


class CheckResponse(BaseModel):
    """Response for POST /api/v1/check matching Flutter CheckResult.fromJson."""

    overall: Literal["green", "yellow", "red", "grey"]
    summary: str
    duplicates: list[DuplicateFindingResponse] = Field(default_factory=list)
    interactions: list[InteractionFindingResponse] = Field(default_factory=list)
    unchecked: list[UncheckedMedicineResponse] = Field(default_factory=list)
    medicines_evaluated: list[EvaluatedMedicineResponse] = Field(default_factory=list)
    adverse_effects: list[AdverseEffectFindingResponse] = Field(default_factory=list)
    allergy_conflicts: list[AllergyConflictResponse] = Field(default_factory=list)
    timing_guidance: list[TimingGuidanceResponse] = Field(default_factory=list)
    precautions: list[str] = Field(default_factory=list)
    attributions: list[AttributionResponse] = Field(default_factory=list)
    data_version: str
    disclaimer: str
