"""Global User Pydantic Schemas."""

from __future__ import annotations

import uuid
from datetime import datetime

from pydantic import BaseModel, EmailStr, Field, field_validator

from app.global_users.models import GlobalUserStatus
from app.global_users.password_sync import strip_sensitive_metadata
from app.global_users.phone import validate_phone


class GlobalUserCreate(BaseModel):
    """Payload to create a new Global User."""

    display_name: str = Field(..., min_length=1, max_length=200)
    primary_email: EmailStr
    phone: str = Field(
        ...,
        min_length=6,
        max_length=30,
        description="Compulsory mobile/phone number used for login and synced to provisioned ERPs.",
    )
    external_identity_id: str | None = Field(default=None, max_length=255)
    metadata: dict | None = None

    @field_validator("phone", mode="before")
    @classmethod
    def _validate_required_phone(cls, value: str) -> str:
        return validate_phone(value)


class GlobalUserUpdate(BaseModel):
    """
    Payload to update Global User metadata.

    `primary_email` IS updatable here (unlike an ERP's `key`, an email is
    not meant to be a permanent identifier) -- but status is changed only
    via the dedicated status-transition endpoints, not this general
    update, keeping status changes auditable as a distinct action.
    """

    display_name: str | None = Field(default=None, min_length=1, max_length=200)
    primary_email: EmailStr | None = None
    phone: str | None = Field(default=None, min_length=6, max_length=30)
    external_identity_id: str | None = Field(default=None, max_length=255)
    metadata: dict | None = None

    @field_validator("phone", mode="before")
    @classmethod
    def _validate_optional_phone(cls, value: str | None) -> str | None:
        if value is None:
            return None
        return validate_phone(value)


class GlobalUserStatusUpdate(BaseModel):
    """Payload for the dedicated status-change endpoint."""

    status: GlobalUserStatus


class GlobalUserRead(BaseModel):
    """A Global User as returned by the API."""

    id: uuid.UUID
    display_name: str
    primary_email: str
    phone: str | None = None
    status: GlobalUserStatus
    external_identity_id: str | None
    metadata: dict | None = Field(validation_alias="metadata_json", serialization_alias="metadata")
    created_at: datetime
    updated_at: datetime

    @field_validator("metadata", mode="before")
    @classmethod
    def _strip_secret_metadata(cls, value: dict | None) -> dict | None:
        if isinstance(value, dict):
            return strip_sensitive_metadata(value)
        return value

    model_config = {"from_attributes": True, "populate_by_name": True}
