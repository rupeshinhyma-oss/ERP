"""Platform Admin Pydantic Schemas."""

from __future__ import annotations

import uuid
from datetime import datetime

from pydantic import BaseModel, EmailStr, Field, field_validator, model_validator

from app.global_users.phone import validate_phone
from app.platform_auth.models import PlatformAdminRole


class PlatformLoginRequest(BaseModel):
    """Login payload for a platform administrator (accepts email or phone number)."""

    identifier: str | None = Field(default=None, min_length=1, max_length=255)
    email: str | None = Field(default=None, min_length=1, max_length=255)
    password: str = Field(..., min_length=1)

    @model_validator(mode="after")
    def _ensure_identifier(self) -> "PlatformLoginRequest":
        clean = (self.identifier or self.email or "").strip()
        if not clean:
            raise ValueError("Email or phone number is required.")
        self.identifier = clean
        if not self.email:
            self.email = clean
        return self

    @property
    def resolved_identifier(self) -> str:
        return (self.identifier or self.email or "").strip()


class PlatformLoginResponse(BaseModel):
    """Issued session token plus its expiry, returned on successful login."""

    access_token: str
    token_type: str = "bearer"
    expires_at: datetime
    session_id: str | None = None  # the central session id of THIS login (kept in the browser, put in every token)


class PlatformAdminCreate(BaseModel):
    """
    Payload to create a new platform admin.

    There is deliberately no public self-registration route for this --
    every route that creates a `PlatformAdmin` requires an existing
    SUPER_ADMIN caller (see `routes.py`), so the very first admin account
    must be created out-of-band (see `scripts/seed_platform_admin.py`).
    """

    email: EmailStr
    display_name: str = Field(..., min_length=1, max_length=200)
    phone: str | None = Field(default=None, min_length=6, max_length=30)
    password: str = Field(..., min_length=8, max_length=200)
    role: PlatformAdminRole = PlatformAdminRole.PLATFORM_ADMIN

    @field_validator("phone", mode="before")
    @classmethod
    def _validate_optional_phone(cls, value: str | None) -> str | None:
        if value is None:
            return None
        return validate_phone(value)


class PlatformAdminRead(BaseModel):
    """A platform admin as returned by the API (never includes the password hash)."""

    id: uuid.UUID
    email: str
    display_name: str
    phone: str | None = None
    role: PlatformAdminRole
    is_active: bool
    permissions: list[str] = Field(default_factory=list)
    created_at: datetime
    updated_at: datetime

    model_config = {"from_attributes": True}
