"""OCR-compatible medicine search backed by CatalogRepository integer IDs."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any

from app.clients.abdm import ABDMDrugRegistryClient, ABDMDrugRegistryError
from app.clients.cdci import CDCIRecord, NRCeSCDCIClient
from app.clients.rxnorm import RxNormClient, RxNormClientError
from app.core.cache import SQLiteCache
from app.core.catalog_repository import CatalogRepository
from app.services.ocr_normalizer import normalize_ocr_text


class UpstreamSearchError(RuntimeError):
    """Raised when all enabled medicine search sources fail."""


class MedicineSearchService:
    """Searches local catalog, CDCI, ABDM, and RxNorm and returns integer catalog IDs."""

    def __init__(
        self,
        *,
        rxnorm: RxNormClient,
        cdci: NRCeSCDCIClient,
        abdm: ABDMDrugRegistryClient,
        cache: SQLiteCache,
        catalog: CatalogRepository,
    ) -> None:
        self.rxnorm = rxnorm
        self.cdci = cdci
        self.abdm = abdm
        self.cache = cache
        self.catalog = catalog

    async def search(
        self,
        *,
        query: str,
        is_ocr: bool = False,
        limit: int = 5,
    ) -> dict[str, Any]:
        """Search medicine sources and return canonical Flutter-compatible results."""
        use_ocr = is_ocr or ("\n" in query)
        ocr_info = normalize_ocr_text(query, is_ocr=use_ocr)
        normalized_query = str(ocr_info["normalized_query"])
        search_terms: list[str] = list(ocr_info["search_terms"]) or (
            [query.strip()] if query.strip() else []
        )

        if not search_terms:
            return {"query": query, "results": []}

        by_medicine_id: dict[int, dict[str, Any]] = {}
        local_source_available = self.cdci.is_available
        upstream_failed = False

        def _record_candidate(med: dict[str, Any], raw_score: float) -> None:
            mid = int(med["medicine_id"])
            scaled_score = round(min(100.0, max(0.0, raw_score)) / 100.0, 4)
            salts = [
                {
                    "id": int(s["salt_id"]),
                    "name": str(s["normalized_name"]),
                    "strength_text": s.get("strength_text"),
                }
                for s in med.get("salts", [])
            ]
            existing = by_medicine_id.get(mid)
            if existing is None or scaled_score > existing["match_score"]:
                by_medicine_id[mid] = {
                    "medicine_id": mid,
                    "brand_name": str(med["brand_name"]),
                    "salts": salts,
                    "match_score": scaled_score,
                }

        # 0. Local catalog lookup (verified PostgreSQL views or seeded SQLite)
        for term in search_terms[:4]:
            for med, score in self.catalog.search_medicines_by_name(term, limit=limit):
                local_source_available = True
                _record_candidate(med, score)

        # Read-only production PostgreSQL mode never auto-writes unreviewed upstream candidates.
        if getattr(self.catalog, "is_read_only", False):
            results = sorted(
                by_medicine_id.values(),
                key=lambda c: (-c["match_score"], c["brand_name"].lower()),
            )[:limit]
            return {"query": query, "results": results}

        # 1. Local NRCeS CDCI Indian medicine lookup
        if self.cdci.is_available:
            for term in search_terms[:4]:
                for record, score in self.cdci.search(term, limit=limit):
                    med = self._persist_cdci_record(record)
                    _record_candidate(med, score)

        # Return early if local catalog / CDCI already satisfied the query limit.
        if len(by_medicine_id) >= limit:
            results = sorted(
                by_medicine_id.values(),
                key=lambda c: (-c["match_score"], c["brand_name"].lower()),
            )[:limit]
            return {"query": query, "results": results}

        # 2. ABDM Drug Registry lookup (if configured)
        if self.abdm.is_configured:
            try:
                abdm_items = await self.abdm.search_drugs(
                    normalized_query or query,
                    limit=limit,
                )
                for item in abdm_items:
                    code = str(
                        item.get("id") or item.get("code") or item.get("drugCode") or ""
                    )
                    name = str(
                        item.get("name")
                        or item.get("brandName")
                        or item.get("genericName")
                        or ""
                    )
                    if not code or not name:
                        continue
                    substances = item.get("substances") or item.get("ingredients") or []
                    if isinstance(substances, str):
                        substances = [s.strip() for s in substances.split("+") if s.strip()]
                    med = self.catalog.upsert_medicine(
                        brand_name=name,
                        generic_name=item.get("genericName"),
                        dosage_form=item.get("dosageForm"),
                        external_source="abdm",
                        external_id=code,
                        source=self.abdm.SOURCE_NAME,
                        salts=[
                            {
                                "normalized_name": str(s),
                                "display_name": str(s),
                                "strength_text": item.get("strength"),
                            }
                            for s in substances
                            if str(s).strip()
                        ],
                    )
                    _record_candidate(med, 85.0)
            except ABDMDrugRegistryError:
                upstream_failed = True

        # 3. NLM RxNorm live REST API
        try:
            for term in search_terms[:4]:
                drugs = await self.rxnorm.get_drugs(term)
                for drug in drugs[:limit]:
                    rxcui = str(drug.get("rxcui") or "")
                    name = str(drug.get("name") or "").strip()
                    if not rxcui or not name:
                        continue
                    med = await self._persist_rxnorm_candidate(rxcui=rxcui, display_name=name)
                    _record_candidate(med, 90.0)

                approx = await self.rxnorm.approximate_term(term, max_entries=min(limit, 8))
                for cand in approx:
                    rxcui = str(cand.get("rxcui") or "")
                    if not rxcui:
                        continue
                    props = await self.rxnorm.get_rxcui_properties(rxcui)
                    display_name = (props or {}).get("name") or cand.get("name")
                    if not display_name:
                        continue
                    med = await self._persist_rxnorm_candidate(
                        rxcui=rxcui,
                        display_name=str(display_name),
                    )
                    raw_score = float(cand.get("score") or 50.0)
                    _record_candidate(med, raw_score)
                    if len(by_medicine_id) >= limit * 2:
                        break
        except RxNormClientError as exc:
            upstream_failed = True
            if not local_source_available and not by_medicine_id:
                raise UpstreamSearchError(str(exc)) from exc

        if upstream_failed and not local_source_available and not by_medicine_id:
            raise UpstreamSearchError("All configured medicine search sources failed.")

        results = sorted(
            by_medicine_id.values(),
            key=lambda c: (-c["match_score"], c["brand_name"].lower()),
        )[:limit]

        return {
            "query": query,
            "results": results,
        }

    def _persist_cdci_record(self, record: CDCIRecord) -> dict[str, Any]:
        return self.catalog.upsert_medicine(
            brand_name=record.brand_name or record.display_name,
            generic_name=record.generic_name,
            dosage_form=record.dosage_form,
            external_source="cdci",
            external_id=record.code,
            source=self.cdci.SOURCE_NAME,
            salts=[
                {
                    "normalized_name": sub,
                    "display_name": sub,
                    "strength_text": record.strength,
                }
                for sub in record.substances
                if sub.strip()
            ],
        )

    async def _persist_rxnorm_candidate(
        self,
        *,
        rxcui: str,
        display_name: str,
    ) -> dict[str, Any]:
        try:
            raw_ingredients = await self.rxnorm.get_ingredients(rxcui)
        except RxNormClientError:
            raw_ingredients = []

        return self.catalog.upsert_medicine(
            brand_name=display_name,
            generic_name=", ".join(i["name"] for i in raw_ingredients) or None,
            external_source="rxnorm",
            external_id=rxcui,
            source=self.rxnorm.SOURCE_NAME,
            salts=[
                {
                    "normalized_name": ing["name"],
                    "display_name": ing["name"],
                    "strength_text": None,
                }
                for ing in raw_ingredients
                if str(ing.get("name", "")).strip()
            ],
        )

    async def confirm_and_add(
        self,
        *,
        medicine_id: str,
        confirmed: bool,
        user_dosage_note: str | None = None,
    ) -> dict[str, Any]:
        """Legacy helper preserved for /api/v1/medicines/confirm."""
        if not confirmed:
            raise ValueError("Explicit user confirmation (confirmed=true) is required.")
        if medicine_id.startswith("cdci:"):
            code = medicine_id.split(":", 1)[1]
            record = self.cdci.get_by_code(code)
            if record is None:
                raise LookupError(f"CDCI medicine '{medicine_id}' not found.")
            payload = {
                "id": medicine_id,
                "source": self.cdci.SOURCE_NAME,
                "source_id": record.code,
                "display_name": record.display_name,
                "generic_name": record.generic_name,
                "brand_name": record.brand_name,
                "dosage_form": record.dosage_form,
                "strength": record.strength,
                "active_ingredients": [
                    {"name": s, "rxcui": None, "strength": record.strength, "source": self.cdci.SOURCE_NAME}
                    for s in record.substances
                ],
                "rxcui": None,
                "cdci_code": record.code,
                "source_attribution": self.cdci.attribution(),
                "confirmed_at": datetime.now(timezone.utc).isoformat(),
                "user_dosage_note": user_dosage_note,
            }
            return self.cache.add_confirmed_medicine(payload)

        if medicine_id.isdigit():
            try:
                med = self.catalog.get_medicine_by_id(int(medicine_id))
            except Exception as exc:
                raise ConnectionError(f"Catalog database unavailable: {exc}") from exc
            if med is not None:
                salts = med.get("salts") or []
                src_name = str(med.get("source") or "PillSafe Catalog")
                payload = {
                    "id": str(med["medicine_id"]),
                    "source": src_name,
                    "source_id": str(med.get("cdci_brand_id") or med["medicine_id"]),
                    "display_name": str(med["brand_name"]),
                    "generic_name": med.get("generic_name"),
                    "brand_name": str(med["brand_name"]),
                    "dosage_form": med.get("dosage_form"),
                    "strength": salts[0].get("strength_text") if len(salts) == 1 else None,
                    "active_ingredients": [
                        {
                            "name": str(s.get("display_name") or s["normalized_name"]),
                            "rxcui": None,
                            "strength": s.get("strength_text"),
                            "source": src_name,
                        }
                        for s in salts
                    ],
                    "rxcui": None,
                    "cdci_code": med.get("cdci_brand_id"),
                    "source_attribution": {
                        "source_name": src_name,
                        "notes": "Verified production catalog",
                    },
                    "confirmed_at": datetime.now(timezone.utc).isoformat(),
                    "user_dosage_note": user_dosage_note,
                }
                return self.cache.add_confirmed_medicine(payload)
            if getattr(self.catalog, "is_read_only", False):
                raise LookupError(f"Medicine '{medicine_id}' was not found.")

        rxcui = medicine_id.split(":", 1)[1] if medicine_id.startswith("rxcui:") else medicine_id
        if not rxcui.isdigit():
            raise LookupError(f"Medicine '{medicine_id}' was not found.")
        props = await self.rxnorm.get_rxcui_properties(rxcui)
        if not props:
            raise LookupError(f"RxNorm medicine '{medicine_id}' not found.")
        raw_ings = await self.rxnorm.get_ingredients(rxcui)
        payload = {
            "id": f"rxcui:{rxcui}",
            "source": self.rxnorm.SOURCE_NAME,
            "source_id": rxcui,
            "display_name": str(props.get("name") or f"RxCUI {rxcui}"),
            "generic_name": ", ".join(i["name"] for i in raw_ings) or None,
            "brand_name": None,
            "dosage_form": None,
            "strength": None,
            "active_ingredients": [
                {"name": i["name"], "rxcui": i.get("rxcui"), "strength": None, "source": self.rxnorm.SOURCE_NAME}
                for i in raw_ings
            ],
            "rxcui": rxcui,
            "cdci_code": None,
            "source_attribution": self.rxnorm.attribution(),
            "confirmed_at": datetime.now(timezone.utc).isoformat(),
            "user_dosage_note": user_dosage_note,
        }
        return self.cache.add_confirmed_medicine(payload)
