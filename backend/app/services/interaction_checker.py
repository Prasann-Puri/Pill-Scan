"""Interaction, duplicate-ingredient, allergy, adverse-effect, and timing checker."""

from __future__ import annotations

import re
import sqlite3
from collections import defaultdict
from itertools import combinations
from typing import Any

from app.clients.cdci import NRCeSCDCIClient
from app.clients.interactions import InteractionProvider
from app.clients.openfda import OpenFDAClient
from app.clients.rxnorm import RxNormClient
from app.core.cache import SQLiteCache
from app.core.catalog_repository import CatalogRepository
from app.core.safety import MEDICAL_DISCLAIMER

_SALT_SUFFIXES = (
    "hydrochloride",
    "hcl",
    "sodium",
    "potassium",
    "maleate",
    "tartrate",
    "sulfate",
    "sulphate",
    "phosphate",
    "citrate",
    "acetate",
    "fumarate",
    "mesylate",
    "besylate",
    "monohydrate",
    "dihydrate",
)


def _normalize_ingredient_name(name: str) -> str:
    cleaned = re.sub(r"\s+", " ", name.lower()).strip()
    for suffix in _SALT_SUFFIXES:
        cleaned = re.sub(rf"\b{suffix}\b", "", cleaned).strip()
    return re.sub(r"\s+", " ", cleaned).strip()


def _normalize_severity(raw: str | None) -> str:
    val = (raw or "").strip().lower()
    if val in {"major", "severe", "high", "contraindicated"}:
        return "major"
    if val in {"minor", "mild", "low"}:
        return "minor"
    return "moderate"


def _extract_allergen_name(entry: Any) -> str:
    if isinstance(entry, str):
        return entry.strip()
    if isinstance(entry, dict):
        return str(entry.get("allergen") or "").strip()
    return str(getattr(entry, "allergen", "") or "").strip()


def _detail_to_dict(entry: Any) -> dict[str, Any]:
    if isinstance(entry, dict):
        return entry
    return {
        "medicine_id": getattr(entry, "medicine_id", None),
        "prescribed_dose": getattr(entry, "prescribed_dose", None),
        "frequency": getattr(entry, "frequency", None),
        "usual_time": getattr(entry, "usual_time", None),
        "food_instruction": getattr(entry, "food_instruction", None),
    }


class InteractionCheckerService:
    """Stateless, deterministic safety-check engine backed by CatalogRepository."""

    def __init__(
        self,
        *,
        rxnorm: RxNormClient,
        openfda: OpenFDAClient,
        cdci: NRCeSCDCIClient,
        interaction_provider: InteractionProvider,
        cache: SQLiteCache,
        catalog: CatalogRepository,
    ) -> None:
        self.rxnorm = rxnorm
        self.openfda = openfda
        self.cdci = cdci
        self.interaction_provider = interaction_provider
        self.cache = cache
        self.catalog = catalog

    async def check(
        self,
        *,
        medicine_ids: list[int],
        allergies: list[Any] | None = None,
        medicine_details: list[Any] | None = None,
    ) -> dict[str, Any]:
        """Run multi-medicine safety check for integer medicine_ids."""
        unique_ids = list(dict.fromkeys(medicine_ids))
        details_by_id: dict[int, dict[str, Any]] = {}
        for item in medicine_details or []:
            d = _detail_to_dict(item)
            if d.get("medicine_id") is not None:
                details_by_id[int(d["medicine_id"])] = d

        unchecked_by_id: dict[int, str] = {}
        resolved_meds: list[dict[str, Any]] = []
        medicines_evaluated: list[dict[str, Any]] = []
        meds_by_id: dict[int, dict[str, Any]] = {}

        for mid in unique_ids:
            med = self.catalog.get_medicine_by_id(mid)
            if med is None:
                unchecked_by_id[mid] = "Medicine not found in catalog"
                continue
            meds_by_id[mid] = med
            detail = details_by_id.get(mid, {})
            medicines_evaluated.append(
                {
                    "medicine_id": mid,
                    "brand_name": med["brand_name"],
                    "salts": [str(s["normalized_name"]) for s in med.get("salts") or []],
                    "prescribed_dose": detail.get("prescribed_dose"),
                    "frequency": detail.get("frequency"),
                    "usual_time": detail.get("usual_time"),
                    "food_instruction": detail.get("food_instruction"),
                }
            )
            if not med.get("salts"):
                unchecked_by_id[mid] = "Active ingredient not found"
                continue
            resolved_meds.append(med)

        # 1. Duplicate active-ingredient detection (ADR-001: independent precaution)
        salt_to_med_ids: dict[str, list[int]] = defaultdict(list)
        salt_id_to_med_ids: dict[int, list[int]] = defaultdict(list)
        salt_id_to_name: dict[int, str] = {}
        for med in resolved_meds:
            mid = int(med["medicine_id"])
            seen_salts: set[str] = set()
            for salt in med["salts"]:
                sid = int(salt["salt_id"])
                salt_id_to_name[sid] = str(salt["normalized_name"])
                if mid not in salt_id_to_med_ids[sid]:
                    salt_id_to_med_ids[sid].append(mid)

                canonical = self.catalog.resolve_salt_by_name_or_alias(
                    str(salt["normalized_name"])
                )
                canonical_name = (
                    str(canonical["normalized_name"])
                    if canonical is not None
                    else _normalize_ingredient_name(str(salt["normalized_name"]))
                )
                norm = _normalize_ingredient_name(canonical_name)
                if norm and norm not in seen_salts:
                    seen_salts.add(norm)
                    salt_to_med_ids[norm].append(mid)

        duplicates: list[dict[str, Any]] = []
        precautions: list[str] = []
        for salt_name, med_ids in salt_to_med_ids.items():
            if len(med_ids) >= 2:
                msg = (
                    f"More than one of your medicines contains {salt_name}. "
                    "Please ask your doctor."
                )
                duplicates.append(
                    {
                        "salt": salt_name,
                        "medicine_ids": med_ids,
                        "severity": "precaution",
                        "message": msg,
                    }
                )
                precautions.append(msg)

        # 2. Pairwise interaction checks across DIFFERENT medicines with ingredient-level coverage
        provider_available = bool(self.interaction_provider.status().get("available"))
        ddi_dataset_present = self._has_complete_local_ddi_coverage()
        ddi_any_records = self._has_any_local_ddi_dataset()
        covered_salt_ids: set[int] = set()
        if ddi_dataset_present:
            try:
                covered_salt_ids = self.catalog.get_ddi_covered_salt_ids()
            except sqlite3.Error:
                ddi_dataset_present = False
                covered_salt_ids = set()
        has_any_ddi_source = provider_available or ddi_dataset_present

        def _canonical_salt_info(salt: dict[str, Any]) -> tuple[int, str]:
            raw_name = str(salt["normalized_name"])
            resolved = self.catalog.resolve_salt_by_name_or_alias(raw_name)
            if resolved is not None:
                return int(resolved["salt_id"]), str(resolved["normalized_name"])
            return int(salt["salt_id"]), raw_name

        def _lookup_local_pair(
            id_a: int, id_b: int, canon_a: int, canon_b: int
        ) -> dict[str, Any] | None:
            record = self.catalog.get_interaction_by_salt_pair(canon_a, canon_b)
            if record is None and (canon_a != id_a or canon_b != id_b):
                record = self.catalog.get_interaction_by_salt_pair(id_a, id_b)
            return record

        interactions: list[dict[str, Any]] = []
        seen_pair_keys: set[tuple[str, str, tuple[int, ...]]] = set()

        if not has_any_ddi_source and resolved_meds:
            reason = (
                "DDI dataset completeness could not be verified"
                if ddi_any_records
                else "No verified interaction dataset configured"
            )
            for med in resolved_meds:
                mid = int(med["medicine_id"])
                unchecked_by_id.setdefault(mid, reason)
            if ddi_any_records and len(resolved_meds) >= 2:
                for med_a, med_b in combinations(resolved_meds, 2):
                    mid_a = int(med_a["medicine_id"])
                    mid_b = int(med_b["medicine_id"])
                    for salt_a in med_a["salts"]:
                        for salt_b in med_b["salts"]:
                            id_a = int(salt_a["salt_id"])
                            id_b = int(salt_b["salt_id"])
                            canon_a, name_a = _canonical_salt_info(salt_a)
                            canon_b, name_b = _canonical_salt_info(salt_b)
                            if canon_a == canon_b:
                                continue
                            record = _lookup_local_pair(id_a, id_b, canon_a, canon_b)
                            if record is None:
                                continue
                            pair_names = (name_a, name_b) if name_a <= name_b else (name_b, name_a)
                            med_pair = tuple(sorted((mid_a, mid_b)))
                            dedup_key = (pair_names[0], pair_names[1], med_pair)
                            if dedup_key in seen_pair_keys:
                                continue
                            seen_pair_keys.add(dedup_key)
                            interactions.append(
                                {
                                    "salt_a": pair_names[0],
                                    "salt_b": pair_names[1],
                                    "medicine_ids": list(med_pair),
                                    "severity": _normalize_severity(record.get("severity")),
                                    "description": str(record["description"]),
                                    "source": str(record["source"]),
                                    "source_date": record.get("source_date"),
                                }
                            )
        elif has_any_ddi_source and len(resolved_meds) == 1 and not provider_available:
            med = resolved_meds[0]
            mid = int(med["medicine_id"])
            for salt in med["salts"]:
                canon_id, _ = _canonical_salt_info(salt)
                if canon_id not in covered_salt_ids:
                    unchecked_by_id.setdefault(
                        mid, "Ingredient DDI coverage could not be verified"
                    )
                    break
        elif has_any_ddi_source and len(resolved_meds) >= 2:
            for med_a, med_b in combinations(resolved_meds, 2):
                mid_a = int(med_a["medicine_id"])
                mid_b = int(med_b["medicine_id"])
                for salt_a in med_a["salts"]:
                    for salt_b in med_b["salts"]:
                        id_a = int(salt_a["salt_id"])
                        id_b = int(salt_b["salt_id"])
                        canon_a, name_a = _canonical_salt_info(salt_a)
                        canon_b, name_b = _canonical_salt_info(salt_b)
                        if canon_a == canon_b:
                            continue

                        both_covered = (
                            ddi_dataset_present
                            and canon_a in covered_salt_ids
                            and canon_b in covered_salt_ids
                        )
                        record = None
                        if both_covered:
                            record = _lookup_local_pair(id_a, id_b, canon_a, canon_b)
                        elif provider_available:
                            provider_payload = await self.interaction_provider.check_pair(
                                ingredient_a=name_a,
                                ingredient_b=name_b,
                            )
                            if provider_payload is None:
                                unchecked_by_id.setdefault(
                                    mid_a, "Pair could not be verified in interaction source"
                                )
                                unchecked_by_id.setdefault(
                                    mid_b, "Pair could not be verified in interaction source"
                                )
                                continue
                            items = provider_payload.get("interactions") or []
                            if items:
                                first = items[0]
                                record = {
                                    "severity": first.get("severity"),
                                    "description": first.get("description")
                                    or "Interaction reported by verified source.",
                                    "source": self.interaction_provider.status().get("source_name")
                                    or "DrugBank",
                                    "source_date": None,
                                }
                        else:
                            unchecked_by_id.setdefault(
                                mid_a, "Ingredient DDI coverage could not be verified"
                            )
                            unchecked_by_id.setdefault(
                                mid_b, "Ingredient DDI coverage could not be verified"
                            )
                            continue

                        if record is None:
                            continue

                        pair_names = (name_a, name_b) if name_a <= name_b else (name_b, name_a)
                        med_pair = tuple(sorted((mid_a, mid_b)))
                        dedup_key = (pair_names[0], pair_names[1], med_pair)
                        if dedup_key in seen_pair_keys:
                            continue
                        seen_pair_keys.add(dedup_key)

                        interactions.append(
                            {
                                "salt_a": pair_names[0],
                                "salt_b": pair_names[1],
                                "medicine_ids": list(med_pair),
                                "severity": _normalize_severity(record.get("severity")),
                                "description": str(record["description"]),
                                "source": str(record["source"]),
                                "source_date": record.get("source_date"),
                            }
                        )

        # 3. Allergy conflict checking (Phase G)
        allergy_conflicts: list[dict[str, Any]] = []
        clean_allergies = [
            name for name in (_extract_allergen_name(a) for a in (allergies or [])) if name
        ]
        if clean_allergies:
            precautions.append(
                "Allergy checking compares declared allergies against verified active "
                "ingredients only; absence of a match does not rule out reactions to "
                "unmapped excipients or cross-reactive drugs."
            )
            for allergen in clean_allergies:
                resolved_allergen = self.catalog.resolve_salt_by_name_or_alias(allergen)
                allergen_norm = _normalize_ingredient_name(
                    str(resolved_allergen["normalized_name"])
                    if resolved_allergen is not None
                    else allergen
                )
                for mid in unique_ids:
                    med = meds_by_id.get(mid)
                    if med is None:
                        allergy_conflicts.append(
                            {
                                "allergen": allergen,
                                "matched_salt": None,
                                "medicine_id": mid,
                                "brand_name": f"Medicine #{mid}",
                                "status": "uncertain",
                                "message": (
                                    f"Medicine #{mid} could not be resolved to verify your "
                                    f"declared allergy to {allergen}."
                                ),
                            }
                        )
                        continue
                    salts = med.get("salts") or []
                    if not salts:
                        allergy_conflicts.append(
                            {
                                "allergen": allergen,
                                "matched_salt": None,
                                "medicine_id": mid,
                                "brand_name": med["brand_name"],
                                "status": "uncertain",
                                "message": (
                                    f"Active ingredients for {med['brand_name']} are missing, "
                                    f"so your allergy to {allergen} could not be ruled out."
                                ),
                            }
                        )
                        continue
                    matched_for_med = False
                    for salt in salts:
                        canon_salt_id, canon_salt_name = _canonical_salt_info(salt)
                        salt_norm = _normalize_ingredient_name(canon_salt_name)
                        same_id = (
                            resolved_allergen is not None
                            and int(resolved_allergen["salt_id"]) == canon_salt_id
                        )
                        if same_id or (allergen_norm and salt_norm == allergen_norm):
                            matched_for_med = True
                            allergy_conflicts.append(
                                {
                                    "allergen": allergen,
                                    "matched_salt": str(salt["normalized_name"]),
                                    "medicine_id": mid,
                                    "brand_name": med["brand_name"],
                                    "status": "exact_match",
                                    "message": (
                                        f"{med['brand_name']} contains {salt['normalized_name']}, "
                                        f"which matches your declared allergy to {allergen}."
                                    ),
                                }
                            )
                    if not matched_for_med and resolved_allergen is None:
                        allergy_conflicts.append(
                            {
                                "allergen": allergen,
                                "matched_salt": None,
                                "medicine_id": mid,
                                "brand_name": med["brand_name"],
                                "status": "uncertain",
                                "message": (
                                    f"Your declared allergy '{allergen}' could not be mapped "
                                    f"to a verified catalog ingredient, so a reaction with "
                                    f"{med['brand_name']} cannot be ruled out."
                                ),
                            }
                        )

        # 4. Verified adverse effects (Phase F)
        adverse_effects: list[dict[str, Any]] = []
        seen_effects: set[tuple[str, str, str | None, str, str]] = set()
        present_salt_ids = set(salt_id_to_med_ids.keys())
        for sid in sorted(present_salt_ids):
            salt_name = salt_id_to_name[sid]
            for row in self.catalog.get_adverse_effects_for_salt(sid):
                scope = str(row.get("effect_scope") or "individual")
                rel_id = row.get("related_salt_id")
                rel_name: str | None = None
                if scope == "interaction":
                    if rel_id is None or int(rel_id) not in present_salt_ids:
                        continue
                    rel_name = salt_id_to_name.get(int(rel_id))
                med_ids = list(salt_id_to_med_ids[sid])
                if rel_id is not None and int(rel_id) in salt_id_to_med_ids:
                    for m in salt_id_to_med_ids[int(rel_id)]:
                        if m not in med_ids:
                            med_ids.append(m)
                key = (
                    salt_name,
                    scope,
                    rel_name,
                    str(row["reaction_text"]),
                    str(row["source"]),
                )
                if key in seen_effects:
                    continue
                seen_effects.add(key)
                adverse_effects.append(
                    {
                        "salt": salt_name,
                        "medicine_ids": med_ids,
                        "effect_scope": scope,
                        "related_salt": rel_name,
                        "reaction_text": str(row["reaction_text"]),
                        "source": str(row["source"]),
                        "source_date": row.get("source_date"),
                        "attribution_note": row.get("attribution_note"),
                    }
                )

        # 5. Evidence-based timing guidance (Phase H)
        timing_guidance: list[dict[str, Any]] = []
        for row in self.catalog.get_timing_guidance_for_salts(list(present_salt_ids)):
            sid_a = int(row["salt_a_id"])
            sid_b = int(row["salt_b_id"]) if row.get("salt_b_id") is not None else None
            med_ids = list(salt_id_to_med_ids.get(sid_a, []))
            if sid_b is not None:
                for m in salt_id_to_med_ids.get(sid_b, []):
                    if m not in med_ids:
                        med_ids.append(m)
            timing_guidance.append(
                {
                    "salt_a": salt_id_to_name.get(sid_a, str(sid_a)),
                    "salt_b": salt_id_to_name.get(sid_b, str(sid_b)) if sid_b is not None else None,
                    "medicine_ids": med_ids,
                    "separation_minutes": row.get("separation_minutes"),
                    "food_instruction": row.get("food_instruction"),
                    "explanation": str(row["explanation"]),
                    "resolves_interaction": bool(row.get("resolves_interaction")),
                    "interaction_mechanism": str(row.get("interaction_mechanism") or "unknown"),
                    "source": str(row["source"]),
                }
            )

        if interactions and not any(t["resolves_interaction"] for t in timing_guidance):
            precautions.append(
                "Taking medicines at different times does not resolve systemic interactions; "
                "ask your doctor or pharmacist before changing your schedule."
            )
        if resolved_meds and not timing_guidance:
            precautions.append(
                "No verified timing or food-separation guidance is available in the current catalog."
            )

        unchecked = [
            {"medicine_id": mid, "reason": reason}
            for mid, reason in unchecked_by_id.items()
        ]

        # 6. Four-state overall status & plain-language summary (never says "safe")
        has_exact_allergy = any(c["status"] == "exact_match" for c in allergy_conflicts)
        has_uncertain_allergy = any(c["status"] == "uncertain" for c in allergy_conflicts)

        if has_exact_allergy or any(item["severity"] == "major" for item in interactions):
            overall = "red"
            summary = (
                "A serious allergy conflict or major interaction was found. "
                "Please ask your doctor before taking these together."
                if has_exact_allergy
                else "Two of your medicines should not be taken together without asking your doctor."
            )
        elif interactions or has_uncertain_allergy:
            overall = "yellow"
            summary = (
                "An ingredient allergy could not be ruled out for one of your medicines. "
                "Please ask your doctor or pharmacist."
                if has_uncertain_allergy and not interactions
                else "A potential interaction was found between your medicines. Please ask your doctor."
            )
        elif unchecked or (resolved_meds and not has_any_ddi_source):
            overall = "grey"
            summary = (
                "One or more medicines could not be checked. "
                "Please ask your doctor or pharmacist."
            )
        else:
            overall = "green"
            if duplicates:
                summary = (
                    "No drug interaction was found, but duplicate active ingredients were "
                    "detected. Please review the precaution below and ask your doctor."
                )
            else:
                summary = (
                    "No known problem found with your medicines. "
                    "Please confirm with your doctor or pharmacist."
                )

        attributions = [
            {
                "dataset_id": str(v["dataset_id"]),
                "source": str(v["source"]),
                "version": str(v["version"]),
                "license_reference": v.get("license_reference"),
                "retrieval_date": v.get("retrieval_date"),
            }
            for v in self.catalog.list_dataset_versions()
        ]

        return {
            "overall": overall,
            "summary": summary,
            "duplicates": duplicates,
            "interactions": interactions,
            "unchecked": unchecked,
            "medicines_evaluated": medicines_evaluated,
            "adverse_effects": adverse_effects,
            "allergy_conflicts": allergy_conflicts,
            "timing_guidance": timing_guidance,
            "precautions": precautions,
            "attributions": attributions,
            "data_version": self._resolve_data_version(),
            "disclaimer": MEDICAL_DISCLAIMER,
        }

    def _has_any_local_ddi_dataset(self) -> bool:
        versions = self.catalog.list_dataset_versions()
        return any(
            (v.get("metadata") or {}).get("kind") == "ddi" or v.get("dataset_id") == "ddinter"
            for v in versions
        )

    def _has_complete_local_ddi_coverage(self) -> bool:
        versions = self.catalog.list_dataset_versions()
        return any(
            ((v.get("metadata") or {}).get("kind") == "ddi" or v.get("dataset_id") == "ddinter")
            and (v.get("metadata") or {}).get("complete") is True
            for v in versions
        )

    def _resolve_data_version(self) -> str:
        versions = self.catalog.list_dataset_versions()
        if not versions:
            return "catalog-unseeded"
        latest = versions[0]
        return str(latest.get("retrieval_date") or latest.get("version") or "catalog-unseeded")
